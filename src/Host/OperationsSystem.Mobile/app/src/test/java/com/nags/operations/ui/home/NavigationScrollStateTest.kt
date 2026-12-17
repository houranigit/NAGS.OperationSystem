package com.nags.operations.ui.home

import org.junit.Assert.assertEquals
import org.junit.Test

class NavigationScrollStateTest {
    @Test fun smallMovementsChangeTheFractionContinuouslyAcrossTheOldThreshold() {
        val initial = NavigationScrollState()
        assertEquals(0f, initial.collapseFraction, .0001f)
        val almost = initial.onConsumedScroll(-5f, 100f)
        val crossed = almost.onConsumedScroll(-2f, 100f)
        assertEquals(.05f, almost.collapseFraction, .0001f)
        assertEquals(.07f, crossed.collapseFraction, .0001f)
        assertEquals(.06f, crossed.onConsumedScroll(1f, 100f).collapseFraction, .0001f)
    }

    @Test fun longFlingDoesNotBuildUpReversalDebtAndDeliberateReverseSettlesOpen() {
        val hidden = NavigationScrollState().onConsumedScroll(-5000f, 100f)
        assertEquals(1f, hidden.collapseFraction, .0001f)
        val reverse = hidden.onConsumedScroll(5f, 100f)
        assertEquals(.95f, reverse.collapseFraction, .0001f)
        assertEquals(1f, reverse.settled().collapseFraction, .0001f)
        val returning = reverse.onConsumedScroll(11f, 100f)
        assertEquals(.84f, returning.collapseFraction, .0001f)
        assertEquals(0f, returning.settled().collapseFraction, .0001f)
    }

    @Test fun headerSettlesToWholeRowsAndMustRevealAtTop() {
        val partial = NavigationScrollState().onConsumedScroll(-86f, 140f)
        assertEquals(91f / 140f, partial.settled(stops = listOf(0f, 48f / 140f, 91f / 140f, 1f)).collapseFraction, .0001f)
        assertEquals(NavigationScrollState(), partial.settled(atTop = true))
        assertEquals(0f, partial.onConsumedScroll(150f, 140f).collapseFraction, .0001f)
    }

    @Test fun zeroInvalidAndUnmeasuredMovementDoesNothing() {
        val state = NavigationScrollState().onConsumedScroll(-4f)
        assertEquals(state, state.onConsumedScroll(0f))
        assertEquals(state, state.onConsumedScroll(Float.NaN))
        assertEquals(state, state.onConsumedScroll(Float.POSITIVE_INFINITY))
        assertEquals(state, state.onConsumedScroll(Float.NEGATIVE_INFINITY))
        assertEquals(state, state.onConsumedScroll(-2f, 0f))
    }

    @Test fun slowDockReleaseUsesNearestPageAndFlicksCannotSkipTheAdjacentDestination() {
        assertEquals(StationPage, dockSnapPage(1.42f, 0f))
        assertEquals(NonFlightsPage, dockSnapPage(1.58f, -20f))
        assertEquals(StationPage, dockSnapPage(1.86f, -5000f))
        assertEquals(NonFlightsPage, dockSnapPage(1.12f, 5000f))
        assertEquals(MePage, dockSnapPage(0f, -5000f))
        assertEquals(ProfilePage, dockSnapPage(4f, 5000f))
    }
}
