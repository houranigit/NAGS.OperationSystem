package com.nags.operations.data.api

import com.nags.operations.data.AdHocFlightContext
import com.nags.operations.data.AdHocFlightInput
import com.nags.operations.data.ApiException
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.api.HttpClientFactory.bodyOrThrow
import io.ktor.client.HttpClient
import io.ktor.client.request.get
import io.ktor.client.request.headers
import io.ktor.client.request.post
import io.ktor.client.request.put
import io.ktor.client.request.setBody
import io.ktor.client.statement.bodyAsText
import io.ktor.http.ContentType
import io.ktor.http.contentType
import io.ktor.http.isSuccess
import java.util.UUID

class AdHocFlightsApi(private val client: HttpClient) {
    suspend fun context(): AdHocFlightContext = client.get(HttpClientFactory.url("api/v1/operations/flights/mobile/adhoc/context")).bodyOrThrow()
    suspend fun checkDuplicate(id: String, input: AdHocFlightInput) {
        val response = client.post(HttpClientFactory.url("api/v1/operations/flights/mobile/adhoc/${UUID.fromString(id)}/check")) {
            contentType(ContentType.Application.Json)
            setBody(input)
        }
        if (!response.status.isSuccess()) throw ApiException(response.status.value, response.bodyAsText())
    }
    suspend fun create(id: String, input: AdHocFlightInput): FlightDetail = client.put(
        HttpClientFactory.url("api/v1/operations/flights/mobile/adhoc/${UUID.fromString(id)}")) {
        contentType(ContentType.Application.Json); setBody(input)
    }.bodyOrThrow()
    suspend fun update(id: String, input: AdHocFlightInput, version: String): FlightDetail = client.put(
        HttpClientFactory.url("api/v1/operations/flights/mobile/adhoc/${UUID.fromString(id)}/details")) {
        contentType(ContentType.Application.Json)
        headers { append("If-Match", "\"$version\"") }
        setBody(input)
    }.bodyOrThrow()
}
