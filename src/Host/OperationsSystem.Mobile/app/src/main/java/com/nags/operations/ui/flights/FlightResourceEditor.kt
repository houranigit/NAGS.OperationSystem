package com.nags.operations.ui.flights

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightResourceCollections
import com.nags.operations.data.FlightTaskResourceRecord
import com.nags.operations.data.PendingFlightResources
import com.nags.operations.data.ResourceCatalogItem
import com.nags.operations.data.SaveFlightTaskResourceRequest
import com.nags.operations.data.saveInput
import com.nags.operations.data.taskCalculationType
import com.nags.operations.data.validateResourceCollection
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import com.nags.operations.ui.util.operationLocalTime
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.serialization.Serializable

@Serializable
internal data class FlightResourceDrafts(
    val tools: List<FlightResourceDraft>,
    val materials: List<FlightResourceDraft>,
    val generalSupports: List<FlightResourceDraft>,
) {
    fun inputs(zone: ZoneId) = FlightResourceCollections(
        tools.map { it.resourceInput(zone) }.sortedBy { it.id },
        materials.map { it.resourceInput(zone) }.sortedBy { it.id },
        generalSupports.map { it.resourceInput(zone) }.sortedBy { it.id },
    )

    fun validationErrors(flight: FlightDetail, catalogs: FlightOperationsCatalogs, zone: ZoneId): Map<String, Int> =
        buildMap {
            val inputs = inputs(zone)
            val resourceTypes = taskResourceCatalogs(catalogs)
            fun validate(kind: FlightWorkResourceKind, drafts: List<FlightResourceDraft>,
                values: List<SaveFlightTaskResourceRequest>, types: Map<String, Int>, saved: List<FlightTaskResourceRecord>) {
                val failures = buildSet {
                    validateResourceCollection(kind.fieldKey, values, types, saved, kind.unknownResourceId)
                }
                if (kind.fieldKey in failures) put(kind.fieldKey, R.string.task_validation_resources)
                for (draft in drafts) {
                    val prefix = "${kind.fieldKey}.${draft.id}."
                    val savedType = saved.firstOrNull { it.id == draft.id && it.resourceId.equals(draft.resourceId, true) }?.calculationType
                    val currentType = types.entries.firstOrNull { it.key.equals(draft.resourceId, true) }?.value
                    if (prefix + "id" in failures || prefix + "resourceId" in failures)
                        put(prefix + "resourceId", R.string.task_validation_resource)
                    if (savedType == null && draft.calculationType != null && currentType != null && draft.calculationType != currentType)
                        put(prefix + "resourceId", R.string.task_validation_resource_type_changed)
                    if (prefix + "quantity" in failures)
                        put(prefix + "quantity", if ((savedType ?: currentType) == 1) R.string.task_validation_duration_quantity else R.string.task_validation_quantity)
                    if (prefix + "startUtc" in failures) put(prefix + "startUtc", R.string.task_validation_resource_period)
                    if (prefix + "endUtc" in failures) put(prefix + "endUtc", R.string.task_validation_resource_period)
                    if (prefix + "notes" in failures) put(prefix + "notes",
                        if (draft.remarks.isBlank()) R.string.task_validation_unknown_notes else R.string.task_validation_notes)
                }
            }
            validate(FlightWorkResourceKind.Tool, tools, inputs.tools.orEmpty(), resourceTypes.tools, flight.tools)
            validate(FlightWorkResourceKind.Material, materials, inputs.materials.orEmpty(), resourceTypes.materials, flight.materials)
            validate(FlightWorkResourceKind.GeneralSupport, generalSupports, inputs.generalSupports.orEmpty(), resourceTypes.generalSupports, flight.generalSupports)
        }
}

internal fun FlightDetail.resourceDrafts(pending: FlightResourceCollections?, catalogs: FlightOperationsCatalogs, zone: ZoneId): FlightResourceDrafts {
    fun rows(inputs: List<SaveFlightTaskResourceRequest>?, saved: List<FlightTaskResourceRecord>, options: List<ResourceCatalogItem>) =
        (inputs ?: saved.map { it.saveInput() }).map { input ->
            val original = saved.firstOrNull { it.id == input.id && it.resourceId.equals(input.resourceId, true) }
            val option = options.firstOrNull { it.id.equals(input.resourceId, true) }
            FlightResourceDraft(input.id, input.resourceId, original?.name ?: option?.name.orEmpty(),
                FlightWorkPeriod(operationLocalTime(input.startUtc, zone), operationLocalTime(input.endUtc, zone), input.startUtc, input.endUtc),
                input.notes.orEmpty(), original?.calculationType ?: option?.taskCalculationType(), input.quantity.orEmpty())
        }
    return FlightResourceDrafts(rows(pending?.tools, tools, catalogs.tools),
        rows(pending?.materials, materials, catalogs.materials),
        rows(pending?.generalSupports, generalSupports, catalogs.generalSupports))
}

internal fun FlightResourceCollections.changedSince(baseline: FlightResourceCollections) =
    FlightResourceCollections(tools.takeIf { it != baseline.tools }, materials.takeIf { it != baseline.materials },
        generalSupports.takeIf { it != baseline.generalSupports })

@Composable
internal fun FlightResourceSections(
    drafts: FlightResourceDrafts,
    catalogs: FlightOperationsCatalogs,
    zone: ZoneId,
    enabled: Boolean,
    errors: Map<String, Int>,
    pending: PendingFlightResources?,
    reloaded: Boolean,
    onReload: () -> Unit,
    onChange: (FlightResourceDrafts) -> Unit,
) {
    val year = LocalDate.now(zone).year
    Column(Modifier.flightFormNavigationTarget("resources", highlight = true), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (pending != null && !reloaded) {
            val needsReview = pending.status != "pending" && pending.status != "waiting-creation"
            InlineNotice(
                pending.error ?: stringResource(if (needsReview) R.string.flight_card_needs_review else R.string.flight_card_pending_sync),
                kind = if (needsReview) InlineNoticeKind.Warning else InlineNoticeKind.Info,
                onRetry = onReload.takeIf { needsReview && pending.canDiscard },
            )
        }
        FlightFormFieldGroup {
            FlightWorkResourceList(FlightWorkResourceKind.Tool, drafts.tools, catalogs.tools, year, zone,
                onChange = { onChange(drafts.copy(tools = it)) }, enabled = enabled, fieldErrors = errors, showEditingControls = enabled)
        }
        FlightFormFieldGroup {
            FlightWorkResourceList(FlightWorkResourceKind.Material, drafts.materials, catalogs.materials, year, zone,
                onChange = { onChange(drafts.copy(materials = it)) }, enabled = enabled, fieldErrors = errors, showEditingControls = enabled)
        }
        FlightFormFieldGroup {
            FlightWorkResourceList(FlightWorkResourceKind.GeneralSupport, drafts.generalSupports, catalogs.generalSupports, year, zone,
                onChange = { onChange(drafts.copy(generalSupports = it)) }, enabled = enabled, fieldErrors = errors, showEditingControls = enabled)
        }
    }
}
