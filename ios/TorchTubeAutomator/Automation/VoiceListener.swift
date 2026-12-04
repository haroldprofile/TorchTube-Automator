import AVFoundation
import Foundation
import Speech

public enum VoiceCommand: String, CaseIterable, Equatable, Sendable {
    case start = "START"
    case stop = "STOP"
    case volumeUp = "VOLUME_UP"
    case volumeDown = "VOLUME_DOWN"
    case torchBrighter = "TORCH_BRIGHTER"
    case torchDimmer = "TORCH_DIMMER"
}

public enum VoiceCommandParser {
    public static let routineDebounceMs: Int64 = 2000
    public static let adjustDebounceMs: Int64 = 1200

    public static func parse(_ matches: [String], startPhrase: String) -> VoiceCommand? {
        let normalizedPhrase = startPhrase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for raw in matches {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if text.isEmpty { continue }

            if text.contains("stop routine") || text.contains("turn off") {
                return .stop
            }
            if text.contains("volume up") || text.contains("louder") || text.contains("increase volume") {
                return .volumeUp
            }
            if text.contains("volume down") || text.contains("quieter") ||
                text.contains("lower volume") || text.contains("decrease volume") {
                return .volumeDown
            }
            if text.contains("flashlight brighter") || text.contains("torch brighter") ||
                text.contains("brighter light") || text.contains("increase brightness") {
                return .torchBrighter
            }
            if text.contains("flashlight dimmer") || text.contains("torch dimmer") ||
                text.contains("dimmer light") || text.contains("decrease brightness") {
                return .torchDimmer
            }
            if !normalizedPhrase.isEmpty && text.contains(normalizedPhrase) {
                return .start
            }
        }
        return nil
    }

    public static func parse(_ transcript: String, startPhrase: String) -> VoiceCommand? {
        parse([transcript], startPhrase: startPhrase)
    }

    public static func debounceIntervalMs(for command: VoiceCommand) -> Int64 {
        switch command {
        case .start, .stop:
            return routineDebounceMs
        case .volumeUp, .volumeDown, .torchBrighter, .torchDimmer:
            return adjustDebounceMs
        }
    }
}

public final class VoiceCommandDebouncer {
    private var lastTriggerMs: Int64?

    public init() {}

    public func shouldAccept(_ command: VoiceCommand, nowMs: Int64) -> Bool {
        let interval = VoiceCommandParser.debounceIntervalMs(for: command)
        if let last = lastTriggerMs, nowMs - last < interval {
            return false
        }
        lastTriggerMs = nowMs
        return true
    }

    public func reset() {
        lastTriggerMs = nil
    }
}

public final class VoiceListener {
    private static let normalRestartDelay: TimeInterval = 0.3
    private static let errorRestartDelay: TimeInterval = 1.0
    private static let maxTaskDuration: TimeInterval = 55.0

    private let phraseProvider: () -> String
    private let onCommand: (VoiceCommand) -> Void

    private let speechRecognizer: SFSpeechRecognizer?
    private let debouncer = VoiceCommandDebouncer()

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var restartWorkItem: DispatchWorkItem?
    private var renewalWorkItem: DispatchWorkItem?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var active = false
    private var sessionToken: Int = 0

    public init(
        phraseProvider: @escaping () -> String,
        onCommand: @escaping (VoiceCommand) -> Void,
        locale: Locale = Locale(identifier: "en-US")
    ) {
        self.phraseProvider = phraseProvider
        self.onCommand = onCommand
        self.speechRecognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer()
    }

    deinit {
        active = false
        restartWorkItem?.cancel()
        renewalWorkItem?.cancel()
        let center = NotificationCenter.default
        if let obs = interruptionObserver {
            center.removeObserver(obs)
        }
        if let obs = routeChangeObserver {
            center.removeObserver(obs)
        }
        recognitionTask?.cancel()
        recognitionRequest?.endAudio()
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
    }

    public func start() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.active else { return }
            guard let recognizer = self.speechRecognizer, recognizer.isAvailable else {
                return
            }
            self.active = true
            self.debouncer.reset()
            self.registerObservers()
            self.startListeningInternal()
        }
    }

    public func stop() {
        let cleanup = { [weak self] in
            guard let self = self else { return }
            self.active = false
            self.sessionToken &+= 1
            self.cancelTimers()
            self.unregisterObservers()
            self.teardownRecognition()
        }
        if Thread.isMainThread {
            cleanup()
        } else {
            DispatchQueue.main.async(execute: cleanup)
        }
    }

    private func startListeningInternal() {
        guard active, let recognizer = speechRecognizer, recognizer.isAvailable else { return }

        sessionToken &+= 1
        let expectedToken = sessionToken
        cancelTimers()
        teardownRecognition()

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.defaultToSpeaker, .mixWithOthers, .allowBluetooth]
            )
            try session.setActive(true)
        } catch {
            scheduleRestart(delay: Self.errorRestartDelay)
            return
        }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            scheduleRestart(delay: Self.errorRestartDelay)
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak request] buffer, _ in
            request?.append(buffer)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            scheduleRestart(delay: Self.errorRestartDelay)
            return
        }

        self.audioEngine = engine
        self.recognitionRequest = request

        self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self = self, self.active, self.sessionToken == expectedToken else { return }

                if let result = result {
                    var candidates = [result.bestTranscription.formattedString]
                    for alt in result.transcriptions.prefix(3) {
                        candidates.append(alt.formattedString)
                    }
                    self.handleMatches(candidates)
                    if result.isFinal {
                        self.scheduleRestart(delay: Self.normalRestartDelay)
                        return
                    }
                }

                if error != nil {
                    self.scheduleRestart(delay: Self.errorRestartDelay)
                }
            }
        }

        // Proactively cycle before Apple's ~60s continuous recognition cap
        let renewal = DispatchWorkItem { [weak self] in
            guard let self = self, self.active, self.sessionToken == expectedToken else { return }
            self.startListeningInternal()
        }
        renewalWorkItem = renewal
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.maxTaskDuration, execute: renewal)
    }

    private func teardownRecognition() {
        recognitionTask?.cancel()
        recognitionTask = nil

        recognitionRequest?.endAudio()
        recognitionRequest = nil

        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            audioEngine = nil
        }
    }

    private func cancelTimers() {
        restartWorkItem?.cancel()
        restartWorkItem = nil
        renewalWorkItem?.cancel()
        renewalWorkItem = nil
    }

    private func scheduleRestart(delay: TimeInterval) {
        guard active else { return }
        cancelTimers()
        teardownRecognition()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.active else { return }
            self.startListeningInternal()
        }
        restartWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func handleMatches(_ matches: [String]) {
        guard let command = VoiceCommandParser.parse(matches, startPhrase: phraseProvider()) else {
            return
        }
        let nowMs = Int64(ProcessInfo.processInfo.systemUptime * 1000.0)
        guard debouncer.shouldAccept(command, nowMs: nowMs) else {
            return
        }
        onCommand(command)
    }

    private func registerObservers() {
        unregisterObservers()
        let center = NotificationCenter.default
        interruptionObserver = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self = self, self.active,
                  let info = notification.userInfo,
                  let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else {
                return
            }
            switch type {
            case .began:
                self.cancelTimers()
                self.teardownRecognition()
            case .ended:
                self.scheduleRestart(delay: Self.normalRestartDelay)
            @unknown default:
                break
            }
        }

        routeChangeObserver = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self = self, self.active,
                  let info = notification.userInfo,
                  let reasonRaw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) else {
                return
            }
            switch reason {
            case .newDeviceAvailable, .oldDeviceUnavailable, .categoryChange:
                self.scheduleRestart(delay: Self.normalRestartDelay)
            default:
                break
            }
        }
    }

    private func unregisterObservers() {
        let center = NotificationCenter.default
        if let obs = interruptionObserver {
            center.removeObserver(obs)
            interruptionObserver = nil
        }
        if let obs = routeChangeObserver {
            center.removeObserver(obs)
            routeChangeObserver = nil
        }
    }
}
