package com.nags.operations.flutter

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class OperationsEngineArbiterTest {
    @Test
    fun foregroundWaitsForHeadlessDestruction() {
        val arbiter = OperationsEngineArbiter<Any>()
        val foreground = Any()
        val replies = mutableListOf<Boolean>()

        assertTrue(arbiter.claimHeadless())
        arbiter.claimForeground(foreground, replies::add)
        assertNull(arbiter.foreground)
        assertTrue(replies.isEmpty())
        assertFalse(arbiter.claimHeadless())

        arbiter.headlessDestroyed()
        assertEquals(listOf(true), replies)
        assertSame(foreground, arbiter.foreground)
        assertFalse(arbiter.claimHeadless())
    }

    @Test
    fun detachedOwnerRetainsLeaseUntilDestroyed() {
        val arbiter = OperationsEngineArbiter<Any>()
        val first = Any()
        val next = Any()
        val replies = mutableListOf<String>()

        arbiter.claimForeground(first) { replies.add("first:$it") }
        arbiter.claimForeground(next) { replies.add("next:$it") }
        arbiter.detachForeground(first)
        assertEquals(listOf("first:true"), replies)
        assertFalse(arbiter.claimHeadless())

        arbiter.foregroundDestroyed(first)
        assertSame(next, arbiter.foreground)
        assertEquals(listOf("first:true", "next:true"), replies)
    }

    @Test
    fun droppingAnUnclaimedActivityDoesNotTakeOverAnotherOwner() {
        val arbiter = OperationsEngineArbiter<Any>()
        val destroyed = Any()
        val remaining = Any()
        val replies = mutableListOf<String>()

        assertTrue(arbiter.claimHeadless())
        arbiter.claimForeground(destroyed) { replies.add("destroyed:$it") }
        arbiter.claimForeground(remaining) { replies.add("remaining:$it") }
        arbiter.detachForeground(destroyed)
        arbiter.foregroundDestroyed(destroyed)
        assertEquals(listOf("destroyed:false"), replies)
        assertNull(arbiter.foreground)

        arbiter.headlessDestroyed()
        assertSame(remaining, arbiter.foreground)
        assertEquals(listOf("destroyed:false", "remaining:true"), replies)
    }

    @Test
    fun engineDestructionWaitsForStartedCredentialCalls() {
        val arbiter = OperationsEngineArbiter<Any>()
        val calls = OperationsCredentialCalls()
        val events = mutableListOf<String>()
        assertTrue(arbiter.claimHeadless())
        assertTrue(calls.start())
        assertTrue(calls.start())
        arbiter.claimForeground(Any()) { events.add("foreground:$it") }
        calls.stopWhenIdle {
            events.add("destroyed")
            arbiter.headlessDestroyed()
        }
        assertFalse(calls.start())
        assertTrue(events.isEmpty())

        calls.finish()
        assertTrue(events.isEmpty())
        calls.finish()
        assertEquals(listOf("destroyed", "foreground:true"), events)
    }

    @Test
    fun expiredClaimCanRetryWithoutTakingOwnershipFromAnActiveEngine() {
        val arbiter = OperationsEngineArbiter<Any>()
        val foreground = Any()
        val replies = mutableListOf<Boolean>()
        val firstClaim: (Boolean) -> Unit = { replies.add(it) }

        assertTrue(arbiter.claimHeadless())
        arbiter.claimForeground(foreground, firstClaim)
        arbiter.expireForegroundClaim(foreground, firstClaim)
        assertEquals(listOf(false), replies)
        assertNull(arbiter.foreground)
        assertFalse(arbiter.claimHeadless())

        arbiter.claimForeground(foreground, replies::add)
        arbiter.headlessDestroyed()
        assertEquals(listOf(false, true), replies)
        assertSame(foreground, arbiter.foreground)
    }

    @Test
    fun schedulerOnlyAcceptsExactHashedScope() {
        val scope = "1a".repeat(32)
        assertEquals(scope, OperationsBackgroundWorker.validScope(scope))
        assertNull(OperationsBackgroundWorker.validScope("account@example.test"))
        assertNull(OperationsBackgroundWorker.validScope(scope.uppercase()))
        assertNull(OperationsBackgroundWorker.validScope(scope + "\n"))
        assertNull(OperationsBackgroundWorker.validScope(64))
    }
}
