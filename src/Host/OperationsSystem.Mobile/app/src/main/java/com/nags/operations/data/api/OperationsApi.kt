package com.nags.operations.data.api

import com.nags.operations.data.ApiException
import com.nags.operations.data.AssignedEmployee
import com.nags.operations.data.FlightCategory
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightDetailsBatch
import com.nags.operations.data.FlightPage
import com.nags.operations.data.InviteEmployeesRequest
import com.nags.operations.data.TokenStore
import com.nags.operations.data.CustomerLogoDownload
import io.ktor.http.HttpHeaders
import com.nags.operations.data.api.HttpClientFactory.bodyOrThrow
import io.ktor.client.HttpClient
import io.ktor.client.request.accept
import io.ktor.client.request.get
import io.ktor.client.request.headers
import io.ktor.client.request.parameter
import io.ktor.client.request.post
import io.ktor.client.request.put
import com.nags.operations.data.FlightCancellationSaved
import com.nags.operations.data.FlightCancellationReverted
import com.nags.operations.data.SaveFlightCancellationRequest
import io.ktor.client.request.delete
import com.nags.operations.data.FlightArrivalSaved
import com.nags.operations.data.FlightTaskSaved
import com.nags.operations.data.FlightTaskDeleted
import com.nags.operations.data.SaveFlightTaskRequest
import com.nags.operations.data.FlightServiceSaved
import com.nags.operations.data.FlightServiceDeleted
import com.nags.operations.data.SaveFlightServiceRequest
import com.nags.operations.data.FlightDepartureSaved
import com.nags.operations.data.SaveFlightDepartureRequest
import com.nags.operations.data.SaveFlightArrivalRequest
import com.nags.operations.data.SaveFlightOperationsBatchRequest
import io.ktor.client.request.prepareGet
import io.ktor.client.request.setBody
import io.ktor.client.statement.bodyAsText
import io.ktor.client.statement.bodyAsChannel
import io.ktor.http.HttpStatusCode
import io.ktor.http.ContentDisposition
import io.ktor.utils.io.readAvailable
import io.ktor.utils.io.readBuffer
import kotlinx.io.readByteArray
import java.io.IOException
import java.io.OutputStream
import java.util.UUID
import java.util.concurrent.TimeUnit
import io.ktor.http.ContentType
import io.ktor.http.contentType
import io.ktor.http.isSuccess
import kotlinx.serialization.Serializable

/** Station- and time-bounded mobile flight reads and flight operations. */
class OperationsApi internal constructor(private val client: HttpClient) {
    @Volatile private var batchRouteUnavailableAt: Long? = null

    suspend fun saveReturnToRamp(flightId: String, occurrenceId: String,
        input: com.nags.operations.data.SaveFlightReturnToRampRequest, rowVersion: String): FlightDetail =
        client.put(HttpClientFactory.url("api/v1/operations/flights/${UUID.fromString(flightId)}/returns-to-ramp/${UUID.fromString(occurrenceId)}")) {
            contentType(ContentType.Application.Json)
            headers { append("If-Match", "\"$rowVersion\"") }
            setBody(input)
        }.bodyOrThrow()

    suspend fun returnToRampSignature(flightId: String, occurrenceId: String, expectedUpdatedAt: String): ByteArray? =
        client.prepareGet(HttpClientFactory.url("api/v1/operations/flights/mobile/${UUID.fromString(flightId)}/returns-to-ramp/${UUID.fromString(occurrenceId)}/signature")) {
            parameter("expectedUpdatedAt", expectedUpdatedAt)
        }.execute { response ->
            if (response.status == HttpStatusCode.NotFound) return@execute null
            if (!response.status.isSuccess()) throw ApiException(response.status.value, "Could not load the return-to-ramp signature.")
            val bytes = response.bodyAsChannel().readBuffer(2 * 1024 * 1024 + 1L).readByteArray()
            if (bytes.size > 2 * 1024 * 1024) throw IOException("Customer signature exceeds the size limit.")
            bytes.takeIf { it.isNotEmpty() }
        }

    suspend fun saveOperationsBatch(flightId: String, input: SaveFlightOperationsBatchRequest, rowVersion: String): FlightDetail =
        client.put(HttpClientFactory.url("api/v1/operations/flights/${UUID.fromString(flightId)}/operations-batch")) {
            contentType(ContentType.Application.Json)
            headers { append("If-Match", "\"$rowVersion\"") }
            setBody(input)
        }.bodyOrThrow()

    constructor(tokenStore: TokenStore, client: HttpClient = HttpClientFactory.create(tokenStore)) : this(client)

    /** The authenticated API proxies raster logo bytes; no storage URL or bearer is exposed to UI. */
    suspend fun customerLogo(customerId: String, expectedVersion: String? = null): CustomerLogoDownload? {
        val id = UUID.fromString(customerId)
        return client.prepareGet(HttpClientFactory.url("api/v1/operations/flights/mobile/customer-logos/$id")) {
            expectedVersion?.let { parameter("expectedVersion", it) }
        }.execute { response ->
            if (response.status == HttpStatusCode.NotFound) return@execute null
            if (!response.status.isSuccess()) throw ApiException(response.status.value, "Could not load customer logo.")
            val etag = response.headers[HttpHeaders.ETag]
            val version = etag?.takeIf { it.startsWith('"') && it.endsWith('"') }?.removeSurrounding("\"")
                ?.takeIf { it.isNotBlank() && it != "none" }
                ?: throw IOException("Customer logo has no valid version.")
            if (expectedVersion != null && version != expectedVersion) throw IOException("Customer logo version changed.")
            val bytes = response.bodyAsChannel().readBuffer(MAX_LOGO_BYTES + 1L).readByteArray()
            if (bytes.size > MAX_LOGO_BYTES) throw IOException("Customer logo exceeds the size limit.")
            bytes.takeIf { it.isNotEmpty() }?.let { CustomerLogoDownload(version, it) }
        }
    }

    suspend fun flights(page: Int = 1, pageSize: Int = 20, search: String? = null, category: FlightCategory? = null): FlightPage =
        client.get(HttpClientFactory.url("api/v1/operations/flights/mobile")) {
            parameter("page", page)
            parameter("pageSize", pageSize)
            category?.let { parameter("category", it.name) }
            search?.trim()?.takeIf(String::isNotEmpty)?.let { parameter("search", it) }
        }.bodyOrThrow()

    suspend fun flight(id: String): FlightDetail =
        client.get(HttpClientFactory.url("api/v1/operations/flights/mobile/$id")).bodyOrThrow()

    internal suspend fun downloadWorkOrder(flightId: String, output: OutputStream): String? =
        client.prepareGet(HttpClientFactory.url("api/v1/operations/flights/mobile/${UUID.fromString(flightId)}/print")) {
            accept(ContentType.Application.Pdf)
        }.execute { response ->
            if (!response.status.isSuccess()) {
                val error = response.bodyAsChannel().readBuffer(8_192L).readByteArray().decodeToString()
                throw ApiException(response.status.value, error)
            }
            check(response.contentType()?.withoutParameters() == ContentType.Application.Pdf) {
                "The server did not return a Work Order PDF."
            }
            val expectedLength = response.headers[HttpHeaders.ContentLength]?.toLongOrNull()
            check(expectedLength == null || expectedLength <= MAX_WORK_ORDER_BYTES) {
                "This Work Order PDF is too large to export."
            }

            val body = response.bodyAsChannel()
            val signature = body.readBuffer(5L).readByteArray()
            check(signature.contentEquals("%PDF-".encodeToByteArray())) { "The Work Order PDF could not be read." }
            output.write(signature)
            val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
            var size = signature.size.toLong()
            while (true) {
                val count = body.readAvailable(buffer)
                if (count < 0) break
                size += count
                check(size <= MAX_WORK_ORDER_BYTES) { "This Work Order PDF is too large to export." }
                output.write(buffer, 0, count)
            }
            body.closedCause?.let { throw it }
            check(expectedLength == null || size == expectedLength) { "The Work Order PDF download was incomplete." }

            response.headers[HttpHeaders.ContentDisposition]?.let { header ->
                ContentDisposition.parse(header).parameter(ContentDisposition.Parameters.FileName)
            }
        }

    /** Older servers can still prepare flights using the individual detail route. */
    internal suspend fun flightDetailsBatch(ids: List<String>): FlightDetailsBatch? {
        val missedAt = batchRouteUnavailableAt
        if (missedAt != null && System.nanoTime() - missedAt < TimeUnit.MINUTES.toNanos(5)) return null
        val response = client.post(HttpClientFactory.url("api/v1/operations/flights/mobile/details/batch")) {
            contentType(ContentType.Application.Json)
            setBody(FlightDetailsBatchRequest(ids))
        }
        if (response.status == HttpStatusCode.NotFound || response.status == HttpStatusCode.MethodNotAllowed) {
            batchRouteUnavailableAt = System.nanoTime()
            return null
        }
        return response.bodyOrThrow<FlightDetailsBatch>()
    }

    suspend fun deleteFlight(id: String, rowVersion: String) {
        val response = client.delete(HttpClientFactory.url("api/v1/operations/flights/${UUID.fromString(id)}")) {
            headers { append("If-Match", "\"$rowVersion\"") }
        }
        if (!response.status.isSuccess()) throw ApiException(response.status.value, response.bodyAsText())
    }

    suspend fun invitationOptions(id: String): List<AssignedEmployee> =
        client.get(HttpClientFactory.url("api/v1/operations/flights/mobile/$id/invitation-options")).bodyOrThrow()

    suspend fun invite(id: String, staffMemberIds: List<String>, rowVersion: String) {
        val response = client.post(HttpClientFactory.url("api/v1/operations/flights/mobile/$id/invite")) {
            contentType(ContentType.Application.Json)
            headers { append("If-Match", "\"$rowVersion\"") }
            setBody(InviteEmployeesRequest(staffMemberIds))
        }
        if (!response.status.isSuccess()) {
            throw ApiException(response.status.value, response.bodyAsText())
        }
    }

    suspend fun departureSignature(flightId: String, submissionId: String, expectedUpdatedAt: String): ByteArray? =
        client.prepareGet(HttpClientFactory.url("api/v1/operations/flights/mobile/${UUID.fromString(flightId)}/departure-signatures/${UUID.fromString(submissionId)}")) {
            parameter("expectedUpdatedAt", expectedUpdatedAt)
        }.execute { response ->
            if (response.status == HttpStatusCode.NotFound) return@execute null
            if (!response.status.isSuccess()) throw ApiException(response.status.value, "Could not load the customer signature.")
            val bytes = response.bodyAsChannel().readBuffer(MAX_LOGO_BYTES + 1L).readByteArray()
            if (bytes.size > MAX_LOGO_BYTES) throw IOException("Customer signature exceeds the size limit.")
            bytes.takeIf { it.isNotEmpty() }
        }

    suspend fun serviceAttachment(flightId: String, serviceId: String, attachmentId: String, expectedUploadedAt: String): ByteArray? =
        client.prepareGet(HttpClientFactory.url("api/v1/operations/flights/mobile/${UUID.fromString(flightId)}/services/${UUID.fromString(serviceId)}/attachments/${UUID.fromString(attachmentId)}")) {
            parameter("expectedUploadedAt", expectedUploadedAt)
        }.execute { response ->
            if (response.status == HttpStatusCode.NotFound) return@execute null
            if (!response.status.isSuccess()) throw ApiException(response.status.value, "Could not load the service attachment.")
            val bytes = response.bodyAsChannel().readBuffer(25 * 1024 * 1024 + 1L).readByteArray()
            if (bytes.size > 25 * 1024 * 1024) throw IOException("Service attachment exceeds the size limit.")
            bytes.takeIf { it.isNotEmpty() }
        }

    suspend fun saveService(flightId: String, recordId: String, input: SaveFlightServiceRequest, rowVersion: String): FlightServiceSaved =
        client.put(HttpClientFactory.url("api/v1/operations/flights/${UUID.fromString(flightId)}/services/${UUID.fromString(recordId)}")) {
            contentType(ContentType.Application.Json)
            headers { append("If-Match", "\"$rowVersion\"") }
            setBody(input)
        }.bodyOrThrow()

    suspend fun removeService(flightId: String, recordId: String, rowVersion: String): FlightServiceDeleted =
        client.delete(HttpClientFactory.url("api/v1/operations/flights/${UUID.fromString(flightId)}/services/${UUID.fromString(recordId)}")) {
            headers { append("If-Match", "\"$rowVersion\"") }
        }.bodyOrThrow()

    suspend fun taskAttachment(flightId: String, taskId: String, attachmentId: String, expectedUploadedAt: String): ByteArray? =
        client.prepareGet(HttpClientFactory.url("api/v1/operations/flights/mobile/${UUID.fromString(flightId)}/tasks/${UUID.fromString(taskId)}/attachments/${UUID.fromString(attachmentId)}")) {
            parameter("expectedUploadedAt", expectedUploadedAt)
        }.execute { response ->
            if (response.status == HttpStatusCode.NotFound) return@execute null
            if (!response.status.isSuccess()) throw ApiException(response.status.value, "Could not load the task attachment.")
            val bytes = response.bodyAsChannel().readBuffer(25 * 1024 * 1024 + 1L).readByteArray()
            if (bytes.size > 25 * 1024 * 1024) throw IOException("Task attachment exceeds the size limit.")
            bytes.takeIf { it.isNotEmpty() }
        }

    suspend fun saveTask(flightId: String, recordId: String, input: SaveFlightTaskRequest, rowVersion: String): FlightTaskSaved =
        client.put(HttpClientFactory.url("api/v1/operations/flights/${UUID.fromString(flightId)}/tasks/${UUID.fromString(recordId)}")) {
            contentType(ContentType.Application.Json)
            headers { append("If-Match", "\"$rowVersion\"") }
            setBody(input)
        }.bodyOrThrow()

    suspend fun removeTask(flightId: String, recordId: String, rowVersion: String): FlightTaskDeleted =
        client.delete(HttpClientFactory.url("api/v1/operations/flights/${UUID.fromString(flightId)}/tasks/${UUID.fromString(recordId)}")) {
            headers { append("If-Match", "\"$rowVersion\"") }
        }.bodyOrThrow()

    suspend fun saveArrival(id: String, input: SaveFlightArrivalRequest, rowVersion: String): FlightArrivalSaved =
        client.put(HttpClientFactory.url("api/v1/operations/flights/${UUID.fromString(id)}/arrival")) {
            contentType(ContentType.Application.Json)
            headers { append("If-Match", "\"$rowVersion\"") }
            setBody(input)
        }.bodyOrThrow()

    suspend fun saveDeparture(id: String, input: SaveFlightDepartureRequest, rowVersion: String): FlightDepartureSaved =
        client.put(HttpClientFactory.url("api/v1/operations/flights/${UUID.fromString(id)}/departure")) {
            contentType(ContentType.Application.Json)
            headers { append("If-Match", "\"$rowVersion\"") }
            setBody(input)
        }.bodyOrThrow()

    suspend fun saveCancellation(id: String, input: SaveFlightCancellationRequest, rowVersion: String): FlightCancellationSaved =
        client.put(HttpClientFactory.url("api/v1/operations/flights/${UUID.fromString(id)}/cancellation")) {
            contentType(ContentType.Application.Json)
            headers { append("If-Match", "\"$rowVersion\"") }
            setBody(input)
        }.bodyOrThrow()

    suspend fun revertCancellation(id: String, submissionId: String, rowVersion: String): FlightCancellationReverted =
        client.delete(HttpClientFactory.url("api/v1/operations/flights/${UUID.fromString(id)}/cancellation/${UUID.fromString(submissionId)}")) {
            headers { append("If-Match", "\"$rowVersion\"") }
        }.bodyOrThrow()

    private companion object {
        const val MAX_LOGO_BYTES = 2 * 1024 * 1024
        const val MAX_WORK_ORDER_BYTES = 50L * 1024 * 1024
    }
}

@Serializable
private data class FlightDetailsBatchRequest(val flightIds: List<String>)
