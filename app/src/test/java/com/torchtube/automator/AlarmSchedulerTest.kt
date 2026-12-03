package com.torchtube.automator

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

class AlarmSchedulerTest {

    private val utc = TimeZone.getTimeZone("UTC")

    private fun calUtc(year: Int, month: Int, day: Int, hour: Int, minute: Int): Long {
        return Calendar.getInstance(utc).apply {
            set(year, month, day, hour, minute, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
    }

    @Test
    fun oneTimeSchedulesTodayWhenInFutureAndTomorrowWhenPast() {
        val now = calUtc(2026, Calendar.DECEMBER, 2, 10, 0) // Wed 10:00

        val futureToday = AlarmScheduler.computeNextTriggerMillis(
            nowMillis = now,
            targetHour = 18,
            targetMinute = 30,
            repeatDays = emptySet(),
            timeZone = utc
        )
        assertEquals(calUtc(2026, Calendar.DECEMBER, 2, 18, 30), futureToday)

        val pastToday = AlarmScheduler.computeNextTriggerMillis(
            nowMillis = now,
            targetHour = 8,
            targetMinute = 15,
            repeatDays = emptySet(),
            timeZone = utc
        )
        assertEquals(calUtc(2026, Calendar.DECEMBER, 3, 8, 15), pastToday)
    }

    @Test
    fun repeatDaysSelectsSoonestMatchingWeekdayAcrossWeekBoundary() {
        // 2026-12-04 is Friday 20:00 UTC
        val fridayNight = calUtc(2026, Calendar.DECEMBER, 4, 20, 0)
        val nextMonday = AlarmScheduler.computeNextTriggerMillis(
            nowMillis = fridayNight,
            targetHour = 7,
            targetMinute = 0,
            repeatDays = setOf(Calendar.MONDAY, Calendar.FRIDAY),
            timeZone = utc
        )
        assertEquals(calUtc(2026, Calendar.DECEMBER, 7, 7, 0), nextMonday)
    }

    @Test
    fun overnightStopShiftsRepeatDaysForwardByOneDay() {
        val days = setOf(Calendar.MONDAY, Calendar.TUESDAY, Calendar.WEDNESDAY, Calendar.THURSDAY, Calendar.FRIDAY)
        assertTrue(
            AlarmScheduler.shouldShiftStopDay(
                startEnabled = true,
                stopEnabled = true,
                startHour = 23,
                startMinute = 30,
                stopHour = 0,
                stopMinute = 30,
                repeatDays = days
            )
        )
        assertFalse(
            AlarmScheduler.shouldShiftStopDay(
                startEnabled = true,
                stopEnabled = true,
                startHour = 7,
                startMinute = 0,
                stopHour = 8,
                stopMinute = 0,
                repeatDays = days
            )
        )

        // Friday 23:45 UTC -> shifted Mon-Fri means Saturday 00:30 UTC matches!
        val fridayLate = calUtc(2026, Calendar.DECEMBER, 4, 23, 45)
        val nextStop = AlarmScheduler.computeNextTriggerMillis(
            nowMillis = fridayLate,
            targetHour = 0,
            targetMinute = 30,
            repeatDays = days,
            shiftDaysByOne = true,
            timeZone = utc
        )
        assertEquals(calUtc(2026, Calendar.DECEMBER, 5, 0, 30), nextStop)
    }
}
