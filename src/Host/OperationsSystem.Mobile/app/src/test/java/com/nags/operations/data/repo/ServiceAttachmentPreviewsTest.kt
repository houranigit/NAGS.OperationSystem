package com.nags.operations.data.repo

import com.nags.operations.data.ApiException
import com.nags.operations.data.FlightServiceAttachmentRecord
import com.nags.operations.data.FlightServiceRecord
import com.nags.operations.data.FlightServiceSaved
import java.nio.file.Files
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

class ServiceAttachmentPreviewsTest {
    private val directory = Files.createTempDirectory("service-previews").toFile()
    private var owner: String? = "api|account"
    private var online = true
    private var requests = 0
    private val content = byteArrayOf(1, 2, 3, 4)
    private var fetch: suspend (String, String, String, String) -> ByteArray? = { _, _, _, _ -> content }
    private fun previews() = ServiceAttachmentPreviews(directory, { owner }, { online }, { flight, service, attachment, uploadedAt ->
        requests++; fetch(flight, service, attachment, uploadedAt)
    })

    @After fun cleanup() { directory.deleteRecursively() }

    @Test fun downloadedMediaSurvivesRestartOfflineAndVersionsAndAccountsStayIsolated() = runBlocking {
        assertArrayEquals(content, previews().load("flight", "service", "attachment", "v1")!!.readBytes())
        online = false
        assertArrayEquals(content, previews().load("flight", "service", "attachment", "v1")!!.readBytes())
        assertNull(previews().load("flight", "service", "attachment", "v2"))
        assertNull(previews().load("flight", "other-service", "attachment", "v1"))
        for (differentOwner in listOf("api|other-account", "other-api|account")) {
            owner = differentOwner
            assertNull(previews().load("flight", "service", "attachment", "v1"))
        }
        assertEquals(1, requests)
    }

    @Test fun acknowledgedUploadIsAvailableOfflineAfterTheQueueReleasesItsFiles() = runBlocking {
        val media = FlightServiceAttachmentRecord("attachment", 2, "document.pdf", "application/pdf", content.size.toLong(),
            uploadedByUserId = "actor", uploadedAtUtc = "2026-11-11T12:00:00Z")
        val service = FlightServiceRecord("service", "catalog-service", "Maintenance", "2026-11-11T11:00:00Z",
            createdByUserId = "actor", createdAtUtc = "2026-11-11T12:00:00Z", attachments = listOf(media))
        previews().recordAcknowledged("flight", FlightServiceSaved(service, "new-version"), mapOf(media.id to content))
        online = false
        assertArrayEquals(content, previews().load("flight", service.id, media.id, media.uploadedAtUtc)!!.readBytes())
        assertEquals(0, requests)
    }

    @Test fun fullPreparationPersistsEveryMediaKindAndExactVersionAcrossRestart() = runBlocking {
        val attachments = listOf(
            FlightServiceAttachmentRecord("photo", 0, "image.jpg", "image/jpeg", content.size.toLong(), uploadedAtUtc = "v1"),
            FlightServiceAttachmentRecord("document", 2, "document.pdf", "application/pdf", content.size.toLong(), uploadedAtUtc = "v1"),
            FlightServiceAttachmentRecord("voice", 1, "recording.m4a", "audio/mp4", content.size.toLong(), uploadedAtUtc = "v1"),
        )
        assertTrue(previews().prefetch("flight", "service", attachments))
        assertEquals(3, requests)
        online = false
        assertTrue(previews().prefetch("flight", "service", attachments))
        for (attachment in attachments) assertArrayEquals(content,
            previews().load("flight", "service", attachment.id, attachment.uploadedAtUtc)!!.readBytes())
        assertEquals(3, requests)
        assertFalse(previews().prefetch("flight", "service", listOf(attachments.first().copy(uploadedAtUtc = "v2"))))
    }

    @Test fun missingAttachmentDoesNotSkipLaterFilesAndOnlyTheFailedFileIsRetried() = runBlocking {
        val first = FlightServiceAttachmentRecord("first", 0, "image.jpg", "image/jpeg", content.size.toLong(), uploadedAtUtc = "v1")
        val second = first.copy(id = "second")
        val attachments = listOf(first, second)
        fetch = { _, _, id, _ -> if (id == first.id) null else content }
        assertFalse(previews().prefetch("flight", "service", attachments))
        online = false
        assertArrayEquals(content, previews().load("flight", "service", second.id, second.uploadedAtUtc)!!.readBytes())

        online = true
        fetch = { _, _, id, _ -> assertEquals(first.id, id); content }
        assertTrue(previews().prefetch("flight", "service", attachments))
        assertEquals(3, requests)
    }

    @Test fun truncatedDownloadsAndStorageFailuresCannotReportCompletePreparation() = runBlocking {
        val first = FlightServiceAttachmentRecord("first", 0, "image.jpg", "image/jpeg", content.size.toLong(), uploadedAtUtc = "v1")
        assertTrue(previews().prefetch("flight", "service", listOf(first)))
        // A truncated same-version cache is not accepted as complete; the declared length is checked.
        directory.walkTopDown().single { it.isFile }.writeBytes(byteArrayOf(1))
        fetch = { _, _, _, _ -> byteArrayOf(1) }
        assertFalse(previews().prefetch("flight", "service", listOf(first)))
        directory.deleteRecursively()
        directory.writeText("A file prevents private cache directory creation")
        fetch = { _, _, _, _ -> content }
        assertFalse(previews().prefetch("flight", "service", listOf(first)))
    }

    @Test fun cancellationAndAccessDenialsStopPreparationImmediately() = runBlocking {
        val first = FlightServiceAttachmentRecord("first", 0, "image.jpg", "image/jpeg", content.size.toLong(), uploadedAtUtc = "v1")
        val attachments = listOf(first, first.copy(id = "second"))
        for (error in listOf(CancellationException("stopped"), ApiException(401, "Unauthorized"), ApiException(403, "Forbidden"))) {
            fetch = { _, _, _, _ -> throw error }
            assertSame(error, runCatching { previews().prefetch("flight", "service", attachments) }.exceptionOrNull())
        }
        assertEquals(3, requests)
    }

    @Test fun clearedOrChangedSessionCannotPublishAnOldInFlightDownload() = runBlocking {
        val started = CompletableDeferred<Unit>()
        val response = CompletableDeferred<ByteArray?>()
        fetch = { _, _, _, _ -> started.complete(Unit); response.await() }
        val previews = previews()
        val late = async { previews.load("flight", "service", "attachment", "v1") }
        started.await()
        previews.clear()
        owner = "api|other-account"
        response.complete(content)
        assertNull(late.await())
        assertFalse(directory.walkTopDown().any { it.isFile })
    }
}
