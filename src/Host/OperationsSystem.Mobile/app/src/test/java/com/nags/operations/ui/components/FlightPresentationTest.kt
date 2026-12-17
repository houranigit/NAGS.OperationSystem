package com.nags.operations.ui.components

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.Instant

class FlightPresentationTest {
    private val now = Instant.parse("2026-12-17T00:00:00Z")

    @Test fun onGroundUsesOnlyCompletedUnitsAtDayAndWeekBoundaries() {
        val cases = mapOf(
            0L to "0m", 30L to "30m", 60L to "1h", 390L to "6h 30m", 1439L to "23h 59m",
            1440L to "1d", 2881L to "2d", 10079L to "6d", 10080L to "1w", 31000L to "3w",
        )
        for ((minutes, label) in cases) {
            assertEquals(label, flightGroundDuration(now.minusSeconds(minutes * 60).toString(), now))
        }
        assertEquals("30m", flightGroundDuration("2026-12-17T02:30:00+03:00", now))
    }

    @Test fun missingInvalidOrFutureActualArrivalHasNoDuration() {
        assertNull(flightGroundDuration(null, now))
        assertNull(flightGroundDuration("invalid", now))
        assertNull(flightGroundDuration(now.plusSeconds(1).toString(), now))
    }

    @Test fun titleCaseOnlyForAllCapsCatalogNames() {
        assertEquals("Royal Jordanian", customerDisplayName("ROYAL JORDANIAN"))
        assertEquals("IndiGo-InterGlobe Aviation Limited", customerDisplayName("INDIGO-INTERGLOBE AVIATION LIMITED"))
        assertEquals("KLM Royal Dutch Airlines", customerDisplayName("KLM ROYAL DUTCH AIRLINES"))
        assertEquals("flydubai", customerDisplayName("flydubai"))
    }
}
