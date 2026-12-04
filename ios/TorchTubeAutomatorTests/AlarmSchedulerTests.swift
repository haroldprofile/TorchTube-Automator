import XCTest
@testable import TorchTubeAutomator

final class AlarmSchedulerTests: XCTestCase {

    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func dateUtc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var comps = DateComponents()
        comps.calendar = utcCalendar
        comps.timeZone = utcCalendar.timeZone
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        comps.nanosecond = 0
        return comps.date!
    }

    func testOneTimeSchedulesTodayWhenInFutureAndTomorrowWhenPast() {
        let now = dateUtc(2026, 12, 2, 10, 0) // Wed 10:00 UTC

        let futureToday = AlarmScheduler.computeNextTriggerDate(
            hour: 18,
            minute: 30,
            repeatDays: [],
            now: now,
            calendar: utcCalendar
        )
        XCTAssertEqual(dateUtc(2026, 12, 2, 18, 30), futureToday)

        let pastToday = AlarmScheduler.computeNextTriggerDate(
            hour: 8,
            minute: 15,
            repeatDays: [],
            now: now,
            calendar: utcCalendar
        )
        XCTAssertEqual(dateUtc(2026, 12, 3, 8, 15), pastToday)
    }

    func testRepeatDaysSelectsSoonestMatchingWeekdayAcrossWeekBoundary() {
        // 2026-12-04 is Friday (weekday = 6) 20:00 UTC
        let fridayNight = dateUtc(2026, 12, 4, 20, 0)
        // 2 = Monday, 6 = Friday
        let nextMonday = AlarmScheduler.computeNextTriggerDate(
            hour: 7,
            minute: 0,
            repeatDays: [2, 6],
            now: fridayNight,
            calendar: utcCalendar
        )
        XCTAssertEqual(dateUtc(2026, 12, 7, 7, 0), nextMonday)
    }

    func testOvernightStopShiftsRepeatDaysForwardByOneDay() {
        let monThroughFri: Set<Int> = [2, 3, 4, 5, 6]
        XCTAssertTrue(
            AlarmScheduler.shouldShiftStopDay(
                startEnabled: true,
                stopEnabled: true,
                startHour: 23,
                startMinute: 30,
                stopHour: 0,
                stopMinute: 30,
                repeatDays: monThroughFri
            )
        )
        XCTAssertFalse(
            AlarmScheduler.shouldShiftStopDay(
                startEnabled: true,
                stopEnabled: true,
                startHour: 7,
                startMinute: 0,
                stopHour: 8,
                stopMinute: 0,
                repeatDays: monThroughFri
            )
        )

        // Friday 23:45 UTC -> shifted Mon-Fri means Saturday (7) 00:30 UTC matches
        let fridayLate = dateUtc(2026, 12, 4, 23, 45)
        let nextStop = AlarmScheduler.computeNextTriggerDate(
            hour: 0,
            minute: 30,
            repeatDays: monThroughFri,
            shiftDaysByOne: true,
            now: fridayLate,
            calendar: utcCalendar
        )
        XCTAssertEqual(dateUtc(2026, 12, 5, 0, 30), nextStop)

        // Saturday (7) overnight stop shifts to Sunday (1)
        let saturdayLate = dateUtc(2026, 12, 5, 23, 45)
        let sundayStop = AlarmScheduler.computeNextTriggerDate(
            hour: 0,
            minute: 15,
            repeatDays: [7],
            shiftDaysByOne: true,
            now: saturdayLate,
            calendar: utcCalendar
        )
        XCTAssertEqual(dateUtc(2026, 12, 6, 0, 15), sundayStop)
    }

    func testEvaluateMinuteTickFiresOncePerMinuteAndRespectsShiftedStopDay() {
        let fridayStart = dateUtc(2026, 12, 4, 23, 30) // Friday (6)
        let saturdayStop = dateUtc(2026, 12, 5, 0, 30) // Saturday (7)
        let weekdays: Set<Int> = [2, 3, 4, 5, 6]

        let firstEval = AlarmScheduler.evaluateMinuteTick(
            now: fridayStart,
            startEnabled: true,
            startHour: 23,
            startMinute: 30,
            stopEnabled: true,
            stopHour: 0,
            stopMinute: 30,
            repeatDays: weekdays,
            lastStartKey: nil,
            lastStopKey: nil,
            calendar: utcCalendar
        )
        XCTAssertTrue(firstEval.fireStart)
        XCTAssertFalse(firstEval.fireStop)
        XCTAssertEqual("2026-12-04-23-30", firstEval.updatedStartKey)

        // Same minute must not re-fire
        let duplicateEval = AlarmScheduler.evaluateMinuteTick(
            now: fridayStart.addingTimeInterval(20),
            startEnabled: true,
            startHour: 23,
            startMinute: 30,
            stopEnabled: true,
            stopHour: 0,
            stopMinute: 30,
            repeatDays: weekdays,
            lastStartKey: firstEval.updatedStartKey,
            lastStopKey: firstEval.updatedStopKey,
            calendar: utcCalendar
        )
        XCTAssertFalse(duplicateEval.fireStart)
        XCTAssertFalse(duplicateEval.fireStop)

        // Overnight stop fires on Saturday 00:30 because Mon-Fri shifts to Tue-Sat
        let stopEval = AlarmScheduler.evaluateMinuteTick(
            now: saturdayStop,
            startEnabled: true,
            startHour: 23,
            startMinute: 30,
            stopEnabled: true,
            stopHour: 0,
            stopMinute: 30,
            repeatDays: weekdays,
            lastStartKey: firstEval.updatedStartKey,
            lastStopKey: firstEval.updatedStopKey,
            calendar: utcCalendar
        )
        XCTAssertFalse(stopEval.fireStart)
        XCTAssertTrue(stopEval.fireStop)
        XCTAssertEqual("2026-12-05-00-30", stopEval.updatedStopKey)
    }

    func testNotificationIdentifiersMatchContract() {
        XCTAssertEqual("TORCHTUBE_ALARM_CATEGORY", AlarmScheduler.categoryIdentifier)
        XCTAssertEqual("TORCHTUBE_ALARM_START", AlarmScheduler.startActionIdentifier)
        XCTAssertEqual("TORCHTUBE_ALARM_STOP", AlarmScheduler.stopActionIdentifier)
    }
}
