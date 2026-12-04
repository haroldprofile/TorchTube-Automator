import AVFoundation
import Foundation

public final class ClapStateMachine {
    public static let maxSpikeDurationMs: Int64 = 120
    public static let minClapIntervalMs: Int64 = 200
    public static let maxClapIntervalMs: Int64 = 900
    public static let totalWindowMs: Int64 = 2500
    public static let cooldownMs: Int64 = 2000
    public static let requiredClaps: Int = 3
    public static let hysteresisRatio: Double = 0.65

    public private(set) var threshold: Double
    private let onTripleClap: () -> Void

    private var clapTimestamps: [Int64] = []
    private var inSpike = false
    private var spikeStartMs: Int64 = 0
    private var spikeInvalidated = false
    private var cooldownUntilMs: Int64 = 0

    public init(initialSensitivity: Int = 60, onTripleClap: @escaping () -> Void) {
        self.threshold = Self.sensitivityToThreshold(initialSensitivity)
        self.onTripleClap = onTripleClap
    }

    public static func sensitivityToThreshold(_ sensitivity: Int) -> Double {
        let clamped = min(max(sensitivity, 1), 100)
        let fraction = Double(clamped - 1) / 99.0
        return 14000.0 * pow(700.0 / 14000.0, fraction)
    }

    public func updateSensitivity(_ sensitivity: Int) {
        threshold = Self.sensitivityToThreshold(sensitivity)
    }

    @discardableResult
    public func onFrame(rms: Double, timestampMs: Int64) -> Bool {
        if timestampMs < cooldownUntilMs {
            inSpike = false
            spikeInvalidated = false
            return false
        }

        let onThresh = threshold
        let offThresh = onThresh * Self.hysteresisRatio

        if !inSpike {
            if rms >= onThresh {
                inSpike = true
                spikeStartMs = timestampMs
                spikeInvalidated = false
            }
            return false
        }

        if rms >= offThresh {
            if timestampMs - spikeStartMs >= Self.maxSpikeDurationMs {
                spikeInvalidated = true
            }
            return false
        }

        let duration = timestampMs - spikeStartMs
        inSpike = false
        if spikeInvalidated || duration >= Self.maxSpikeDurationMs {
            return false
        }

        return registerClap(timestampMs: timestampMs)
    }

    private func registerClap(timestampMs: Int64) -> Bool {
        if let last = clapTimestamps.last {
            let dt = timestampMs - last
            if dt < Self.minClapIntervalMs {
                return false
            }
            if dt > Self.maxClapIntervalMs {
                clapTimestamps.removeAll()
            }
        }

        clapTimestamps.append(timestampMs)
        while let first = clapTimestamps.first, timestampMs - first > Self.totalWindowMs {
            clapTimestamps.removeFirst()
        }

        if clapTimestamps.count >= Self.requiredClaps {
            clapTimestamps.removeAll()
            cooldownUntilMs = timestampMs + Self.cooldownMs
            onTripleClap()
            return true
        }
        return false
    }
}

public final class ClapDetector {
    public static let targetSampleRate: Double = 16_000.0
    public static let frameDurationMs: Int64 = 20
    public static let frameSamples: Int = 320 // 16000 * 20 / 1000

    private let sensitivityProvider: () -> Int
    private let onTripleClap: () -> Void
    private let stateQueue = DispatchQueue(label: "com.torchtube.automator.clap")

    private var audioEngine: AVAudioEngine?
    private var stateMachine: ClapStateMachine?
    private var simTimeMs: Int64 = 0
    private var pendingSamples: [Float] = []
    private var isRunning = false
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?

    public init(
        sensitivityProvider: @escaping () -> Int,
        onTripleClap: @escaping () -> Void
    ) {
        self.sensitivityProvider = sensitivityProvider
        self.onTripleClap = onTripleClap
    }

    deinit {
        isRunning = false
        let center = NotificationCenter.default
        if let obs = interruptionObserver {
            center.removeObserver(obs)
        }
        if let obs = routeChangeObserver {
            center.removeObserver(obs)
        }
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
    }

    public static func computeInt16ScaledRms(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0.0 }
        var sumSq: Double = 0.0
        for sample in samples {
            let scaled = Double(sample) * 32768.0
            sumSq += scaled * scaled
        }
        return sqrt(sumSq / Double(samples.count))
    }

    public func start() {
        stateQueue.async { [weak self] in
            guard let self = self, !self.isRunning else { return }
            self.isRunning = true
            self.simTimeMs = 0
            self.pendingSamples.removeAll()
            self.stateMachine = ClapStateMachine(
                initialSensitivity: self.sensitivityProvider(),
                onTripleClap: { [weak self] in
                    DispatchQueue.main.async {
                        self?.onTripleClap()
                    }
                }
            )
            self.registerObservers()
            self.startEngineInternal()
        }
    }

    public func stop() {
        stateQueue.async { [weak self] in
            guard let self = self else { return }
            self.isRunning = false
            self.unregisterObservers()
            self.teardownEngineInternal()
            self.stateMachine = nil
            self.pendingSamples.removeAll()
        }
    }

    private func startEngineInternal() {
        guard isRunning else { return }
        teardownEngineInternal()

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.defaultToSpeaker, .mixWithOthers, .allowBluetooth]
            )
            try session.setActive(true)
        } catch {
            // Continue attempting engine start; caller handles permission errors
        }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            return
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: false
        ) else {
            return
        }

        let converter = AVAudioConverter(from: inputFormat, to: targetFormat)
        let bufferSize: AVAudioFrameCount = 1024

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: bufferSize, format: inputFormat) { [weak self] buffer, _ in
            guard let self = self else { return }
            let samples = self.convertTo16kMonoFloat(buffer: buffer, targetFormat: targetFormat, converter: converter)
            guard !samples.isEmpty else { return }
            self.stateQueue.async { [weak self] in
                self?.processConvertedSamples(samples)
            }
        }

        engine.prepare()
        do {
            try engine.start()
            self.audioEngine = engine
        } catch {
            inputNode.removeTap(onBus: 0)
            self.audioEngine = nil
        }
    }

    private func teardownEngineInternal() {
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            audioEngine = nil
        }
    }

    private func convertTo16kMonoFloat(
        buffer: AVAudioPCMBuffer,
        targetFormat: AVAudioFormat,
        converter: AVAudioConverter?
    ) -> [Float] {
        guard buffer.frameLength > 0 else { return [] }

        if abs(buffer.format.sampleRate - Self.targetSampleRate) < 1.0 &&
            buffer.format.channelCount == 1,
           let channelData = buffer.floatChannelData?[0] {
            return Array(UnsafeBufferPointer(start: channelData, count: Int(buffer.frameLength)))
        }

        guard let converter = converter else { return [] }
        let ratio = Self.targetSampleRate / buffer.format.sampleRate
        let outCapacity = AVAudioFrameCount(max(1.0, ceil(Double(buffer.frameLength) * ratio))) + 16
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
            return []
        }

        var consumed = false
        var error: NSError?
        let status = converter.convert(to: outputBuffer, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return buffer
        }

        guard status != .error,
              error == nil,
              outputBuffer.frameLength > 0,
              let channelData = outputBuffer.floatChannelData?[0] else {
            return []
        }
        return Array(UnsafeBufferPointer(start: channelData, count: Int(outputBuffer.frameLength)))
    }

    private func processConvertedSamples(_ samples: [Float]) {
        guard isRunning, let machine = stateMachine else { return }
        pendingSamples.append(contentsOf: samples)

        while pendingSamples.count >= Self.frameSamples {
            let frame = Array(pendingSamples.prefix(Self.frameSamples))
            pendingSamples.removeFirst(Self.frameSamples)
            let rms = Self.computeInt16ScaledRms(frame)
            machine.updateSensitivity(sensitivityProvider())
            simTimeMs += Self.frameDurationMs
            _ = machine.onFrame(rms: rms, timestampMs: simTimeMs)
        }
    }

    private func registerObservers() {
        unregisterObservers()
        let center = NotificationCenter.default
        interruptionObserver = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard let self = self,
                  let info = notification.userInfo,
                  let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else {
                return
            }
            self.stateQueue.async { [weak self] in
                guard let self = self, self.isRunning else { return }
                switch type {
                case .began:
                    self.teardownEngineInternal()
                case .ended:
                    let optionsRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                    if options.contains(.shouldResume) || self.isRunning {
                        self.startEngineInternal()
                    }
                @unknown default:
                    break
                }
            }
        }

        routeChangeObserver = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard let self = self,
                  let info = notification.userInfo,
                  let reasonRaw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) else {
                return
            }
            switch reason {
            case .newDeviceAvailable, .oldDeviceUnavailable, .categoryChange:
                self.stateQueue.async { [weak self] in
                    guard let self = self, self.isRunning else { return }
                    self.startEngineInternal()
                }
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
