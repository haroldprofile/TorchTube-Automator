import Foundation
import UserNotifications

public final class AlarmScheduler {
    public static let shared = AlarmScheduler()

    public static let categoryIdentifier = "TORCHTUBE_ALARM_CATEGORY"
    public static let startActionIdentifier = "TORCHTUBE_ALARM_START"
    public static let stopActionIdentifier = "TORCHTUBE_ALARM_STOP"

    private static let startRequestPrefix = "torchtube_alarm_start"
    private static let stopRequestPrefix = "torchtube_alarm_stop"

    private var timer: DispatchSourceTimer?
    private var lastFiredStartMinuteKey: String?
    private var lastFiredStopMinuteKey: String?
    private var lastStartTriggerAction: (() -> Void)?
    private var lastStopTriggerAction: (() -> Void)?

    public init() {}

    deinit {
        stopInAppTimer()
    }

    // MARK: - Pure Scheduling Math (Exact Android Parity)

    public static func shouldShiftStopDay(
        startEnabled: Bool,
        stopEnabled: Bool,
        startHour: Int,
        startMinute: Int,
        stopHour: Int,
        stopMinute: Int,
        repeatDays: Set<Int>
    ) -> Bool {
        guard startEnabled, stopEnabled, !repeatDays.isEmpty else { return false }
        let startTotal = startHour * 60 + startMinute
        let stopTotal = stopHour * 60 + stopMinute
        return stopTotal <= startTotal
    }

    public static func computeNextTriggerDate(
        hour: Int,
        minute: Int,
        repeatDays: Set<Int>,
        shiftDaysByOne: Bool = false,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Date {
        let clampedHour = min(max(hour, 0), 23)
        let clampedMinute = min(max(minute, 0), 59)

        var comps = calendar.dateComponents([.year, .month, .day], from: now)
        comps.hour = clampedHour
        comps.minute = clampedMinute
        comps.second = 0
        comps.nanosecond = 0

        let candidate = calendar.date(from: comps) ?? now

        if repeatDays.isEmpty {
            if candidate <= now {
                return calendar.date(byAdding: .day, value: 1, to: candidate)
                    ?? candidate.addingTimeInterval(24 * 60 * 60)
            }
            return candidate
        }

        let effectiveDays: Set<Int>
        if shiftDaysByOne {
            effectiveDays = Set(repeatDays.map { day in
                day == 7 ? 1 : day + 1
            })
        } else {
            effectiveDays = repeatDays
        }

        for offset in 0...7 {
            guard let check = calendar.date(byAdding: .day, value: offset, to: candidate) else {
                continue
            }
            let dow = calendar.component(.weekday, from: check)
            if effectiveDays.contains(dow) && check > now {
                return check
            }
        }

        return candidate.addingTimeInterval(24 * 60 * 60)
    }

    public static func minuteKey(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(
            format: "%04d-%02d-%02d-%02d-%02d",
            c.year ?? 0,
            c.month ?? 0,
            c.day ?? 0,
            c.hour ?? 0,
            c.minute ?? 0
        )
    }

    public struct MinuteTickEvaluation: Equatable, Sendable {
        public let fireStart: Bool
        public let fireStop: Bool
        public let updatedStartKey: String?
        public let updatedStopKey: String?
    }

    public static func evaluateMinuteTick(
        now: Date,
        startEnabled: Bool,
        startHour: Int,
        startMinute: Int,
        stopEnabled: Bool,
        stopHour: Int,
        stopMinute: Int,
        repeatDays: Set<Int>,
        lastStartKey: String?,
        lastStopKey: String?,
        calendar: Calendar = .current
    ) -> MinuteTickEvaluation {
        let currentComps = calendar.dateComponents([.hour, .minute, .weekday], from: now)
        let curHour = currentComps.hour ?? -1
        let curMinute = currentComps.minute ?? -1
        let curWeekday = currentComps.weekday ?? 0
        let key = minuteKey(for: now, calendar: calendar)

        var fireStart = false
        var nextStartKey = lastStartKey
        if startEnabled && curHour == startHour && curMinute == startMinute {
            let matchesDay = repeatDays.isEmpty || repeatDays.contains(curWeekday)
            if matchesDay && lastStartKey != key {
                fireStart = true
                nextStartKey = key
            }
        }

        var fireStop = false
        var nextStopKey = lastStopKey
        if stopEnabled && curHour == stopHour && curMinute == stopMinute {
            let shift = shouldShiftStopDay(
                startEnabled: startEnabled,
                stopEnabled: true,
                startHour: startHour,
                startMinute: startMinute,
                stopHour: stopHour,
                stopMinute: stopMinute,
                repeatDays: repeatDays
            )
            let effectiveStopDays: Set<Int>
            if repeatDays.isEmpty {
                effectiveStopDays = []
            } else if shift {
                effectiveStopDays = Set(repeatDays.map { $0 == 7 ? 1 : $0 + 1 })
            } else {
                effectiveStopDays = repeatDays
            }
            let matchesDay = effectiveStopDays.isEmpty || effectiveStopDays.contains(curWeekday)
            if matchesDay && lastStopKey != key {
                fireStop = true
                nextStopKey = key
            }
        }

        return MinuteTickEvaluation(
            fireStart: fireStart,
            fireStop: fireStop,
            updatedStartKey: nextStartKey,
            updatedStopKey: nextStopKey
        )
    }

    // MARK: - UNUserNotificationCenter Scheduling

    public func registerNotificationCategories(
        center: UNUserNotificationCenter = .current()
    ) {
        let startAction = UNNotificationAction(
            identifier: Self.startActionIdentifier,
            title: "Run START",
            options: [.foreground]
        )
        let stopAction = UNNotificationAction(
            identifier: Self.stopActionIdentifier,
            title: "Run STOP",
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryIdentifier,
            actions: [startAction, stopAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    public func scheduleAll(
        prefs: Prefs,
        now: Date = Date(),
        calendar: Calendar = .current,
        center: UNUserNotificationCenter = .current()
    ) {
        registerNotificationCategories(center: center)
        if prefs.startEnabled {
            _ = scheduleStart(prefs: prefs, now: now, calendar: calendar, center: center)
        } else {
            cancelStart(center: center)
        }

        if prefs.stopEnabled {
            _ = scheduleStop(prefs: prefs, now: now, calendar: calendar, center: center)
        } else {
            cancelStop(center: center)
        }
    }

    @discardableResult
    public func scheduleStart(
        prefs: Prefs,
        now: Date = Date(),
        calendar: Calendar = .current,
        center: UNUserNotificationCenter = .current()
    ) -> Date? {
        guard prefs.startEnabled else {
            cancelStart(center: center)
            return nil
        }
        cancelStart(center: center)

        let nextDate = Self.computeNextTriggerDate(
            hour: prefs.startHour,
            minute: prefs.startMinute,
            repeatDays: prefs.repeatDays,
            shiftDaysByOne: false,
            now: now,
            calendar: calendar
        )

        scheduleNotifications(
            prefix: Self.startRequestPrefix,
            title: "TorchTube Scheduled START",
            body: "Tap or choose Run START to start synchronized torch and media playback.",
            actionKind: Self.startActionIdentifier,
            hour: prefs.startHour,
            minute: prefs.startMinute,
            effectiveDays: prefs.repeatDays,
            nextDate: nextDate,
            calendar: calendar,
            center: center
        )
        return nextDate
    }

    @discardableResult
    public func scheduleStop(
        prefs: Prefs,
        now: Date = Date(),
        calendar: Calendar = .current,
        center: UNUserNotificationCenter = .current()
    ) -> Date? {
        guard prefs.stopEnabled else {
            cancelStop(center: center)
            return nil
        }
        cancelStop(center: center)

        let shift = Self.shouldShiftStopDay(
            startEnabled: prefs.startEnabled,
            stopEnabled: true,
            startHour: prefs.startHour,
            startMinute: prefs.startMinute,
            stopHour: prefs.stopHour,
            stopMinute: prefs.stopMinute,
            repeatDays: prefs.repeatDays
        )
        let nextDate = Self.computeNextTriggerDate(
            hour: prefs.stopHour,
            minute: prefs.stopMinute,
            repeatDays: prefs.repeatDays,
            shiftDaysByOne: shift,
            now: now,
            calendar: calendar
        )
        let effectiveDays: Set<Int> = shift
            ? Set(prefs.repeatDays.map { $0 == 7 ? 1 : $0 + 1 })
            : prefs.repeatDays

        scheduleNotifications(
            prefix: Self.stopRequestPrefix,
            title: "TorchTube Scheduled STOP",
            body: "Tap or choose Run STOP to turn off torch and pause media.",
            actionKind: Self.stopActionIdentifier,
            hour: prefs.stopHour,
            minute: prefs.stopMinute,
            effectiveDays: effectiveDays,
            nextDate: nextDate,
            calendar: calendar,
            center: center
        )
        return nextDate
    }

    public func cancelStart(center: UNUserNotificationCenter = .current()) {
        let ids = [Self.startRequestPrefix] + (1...7).map { "\(Self.startRequestPrefix)_\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    public func cancelStop(center: UNUserNotificationCenter = .current()) {
        let ids = [Self.stopRequestPrefix] + (1...7).map { "\(Self.stopRequestPrefix)_\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    private func scheduleNotifications(
        prefix: String,
        title: String,
        body: String,
        actionKind: String,
        hour: Int,
        minute: Int,
        effectiveDays: Set<Int>,
        nextDate: Date,
        calendar: Calendar,
        center: UNUserNotificationCenter
    ) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = Self.categoryIdentifier
        content.userInfo = ["action": actionKind]

        if effectiveDays.isEmpty {
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: nextDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let request = UNNotificationRequest(identifier: prefix, content: content, trigger: trigger)
            center.add(request, withCompletionHandler: nil)
        } else {
            for day in effectiveDays.sorted() {
                var comps = DateComponents()
                comps.weekday = day
                comps.hour = min(max(hour, 0), 23)
                comps.minute = min(max(minute, 0), 59)
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
                let request = UNNotificationRequest(
                    identifier: "\(prefix)_\(day)",
                    content: content,
                    trigger: trigger
                )
                center.add(request, withCompletionHandler: nil)
            }
        }
    }

    // MARK: - In-App Exact Minute Timer

    public func startInAppTimer(
        prefs: Prefs,
        onTriggerStart: @escaping () -> Void,
        onTriggerStop: @escaping () -> Void
    ) {
        stopInAppTimer()
        lastStartTriggerAction = onTriggerStart
        lastStopTriggerAction = onTriggerStop

        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now(), repeating: .seconds(15), leeway: .seconds(1))
        source.setEventHandler { [weak self] in
            self?.checkMinuteTick(prefs: prefs)
        }
        timer = source
        source.resume()
    }

    public func stopInAppTimer() {
        timer?.cancel()
        timer = nil
    }

    private func checkMinuteTick(prefs: Prefs, now: Date = Date()) {
        let eval = Self.evaluateMinuteTick(
            now: now,
            startEnabled: prefs.startEnabled,
            startHour: prefs.startHour,
            startMinute: prefs.startMinute,
            stopEnabled: prefs.stopEnabled,
            stopHour: prefs.stopHour,
            stopMinute: prefs.stopMinute,
            repeatDays: prefs.repeatDays,
            lastStartKey: lastFiredStartMinuteKey,
            lastStopKey: lastFiredStopMinuteKey
        )
        lastFiredStartMinuteKey = eval.updatedStartKey
        lastFiredStopMinuteKey = eval.updatedStopKey

        if eval.fireStart {
            if prefs.repeatDays.isEmpty {
                prefs.startEnabled = false
            }
            lastStartTriggerAction?()
        }
        if eval.fireStop {
            if prefs.repeatDays.isEmpty {
                prefs.stopEnabled = false
            }
            lastStopTriggerAction?()
        }
    }
}
