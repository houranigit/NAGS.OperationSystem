package com.nags.operations.flutter

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SyncIssueNotificationsTest {
    private val scope = "a1".repeat(32)
    private val alert = mapOf(
        "scope" to scope,
        "title" to "Saved work needs attention",
        "message" to "Open Sync Hub to review your work.",
    )
    private val posted = mutableListOf<List<String>>()
    private val dismissed = mutableListOf<String>()
    private var notificationsEnabled = true

    @Test
    fun postsAndDismissesOnlyTheAdmittedScope() {
        assertEquals(true, dispatch("postSyncIssue"))
        assertEquals(listOf(listOf(scope, alert.getValue("title"), alert.getValue("message"))), posted)

        assertEquals(true, dispatch("dismissAlert", mapOf("scope" to scope)))
        assertEquals(listOf(scope), dismissed)
    }

    @Test
    fun refusesMismatchedScopeOrAHeadlessRunWithoutAdmission() {
        val wrongScope = alert + ("scope" to "2f".repeat(32))
        for (method in listOf("postSyncIssue", "dismissAlert")) {
            assertEquals(false, dispatch(method, wrongScope))
            assertEquals(false, dispatch(method, admittedScope = null))
            assertEquals(false, dispatch(method, alert + ("scope" to scope + "\n")))
            assertEquals(false, dispatch(method, arguments = null))
        }
        assertTrue(posted.isEmpty())
        assertTrue(dismissed.isEmpty())
    }

    @Test
    fun leavesTapAndPermissionMethodsUnimplemented() {
        for (method in listOf("activate", "deactivate", "peekTap", "ackTap", "clear", "requestNotificationPermission")) {
            assertNull(dispatch(method))
        }
        assertTrue(posted.isEmpty())
        assertTrue(dismissed.isEmpty())
    }

    @Test
    fun requiresTextFieldsAndReportsARejectedPost() {
        assertEquals(false, dispatch("postSyncIssue", alert - "message"))
        assertEquals(false, dispatch("postSyncIssue", alert + ("title" to 3)))
        assertTrue(posted.isEmpty())

        notificationsEnabled = false
        assertEquals(false, dispatch("postSyncIssue"))
        assertEquals(1, posted.size)
    }

    private fun dispatch(
        method: String,
        arguments: Any? = alert,
        admittedScope: String? = scope,
    ) = dispatchHeadlessSyncIssueAlert(
        method, arguments, admittedScope,
        post = { scope, title, message ->
            posted.add(listOf(scope, title, message))
            notificationsEnabled
        },
        dismiss = { dismissed.add(it) },
    )
}
