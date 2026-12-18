package com.nags.operations.ui.flights

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Build
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material3.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightResourceBatchChange
import com.nags.operations.data.FlightResourceCollections
import com.nags.operations.data.FlightTaskResourceRecord
import com.nags.operations.data.PendingFlightResources
import com.nags.operations.data.ResourceCatalogItem
import com.nags.operations.data.SaveFlightTaskResourceRequest
import com.nags.operations.data.saveInput
import com.nags.operations.data.taskCalculationType
import com.nags.operations.data.validateResourceCollection
import com.nags.operations.ui.components.ConnectionNotice
import com.nags.operations.ui.sync.savedWork
import com.nags.operations.ui.util.operationLocalTime
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.flow.Flow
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

internal fun FlightResourceCollections.rows(kind: FlightWorkResourceKind) = when (kind) {
    FlightWorkResourceKind.Tool -> tools
    FlightWorkResourceKind.Material -> materials
    FlightWorkResourceKind.GeneralSupport -> generalSupports
}.orEmpty()

internal fun FlightResourceDrafts.rows(kind: FlightWorkResourceKind) = when (kind) {
    FlightWorkResourceKind.Tool -> tools
    FlightWorkResourceKind.Material -> materials
    FlightWorkResourceKind.GeneralSupport -> generalSupports
}

internal fun FlightResourceDrafts.withRows(kind: FlightWorkResourceKind, rows: List<FlightResourceDraft>) = when (kind) {
    FlightWorkResourceKind.Tool -> copy(tools = rows)
    FlightWorkResourceKind.Material -> copy(materials = rows)
    FlightWorkResourceKind.GeneralSupport -> copy(generalSupports = rows)
}

internal fun FlightOperationsCatalogs.options(kind: FlightWorkResourceKind) = when (kind) {
    FlightWorkResourceKind.Tool -> tools
    FlightWorkResourceKind.Material -> materials
    FlightWorkResourceKind.GeneralSupport -> generalSupports
}

/** Each changed collection also carries its unchanged rows. Only label actual additions and edits. */
internal fun FlightResourceBatchChange.changedResourceIds(kind: FlightWorkResourceKind): Set<String> =
    (desired.rows(kind) - reviewed.rows(kind).toSet()).mapTo(mutableSetOf()) { it.id }

/** A legacy quantity row can still have timestamps until the user reviews it. */
internal val FlightResourceDraft.activePeriod: Boolean?
    get() = if (calculationType == 1 && period.start.isNotBlank()) period.end.isBlank() else null

@Composable
internal fun FlightWorkResourceKind.updateLabel() = stringResource(when (this) {
    FlightWorkResourceKind.Tool -> R.string.work_form_update_tool
    FlightWorkResourceKind.Material -> R.string.work_form_update_material
    FlightWorkResourceKind.GeneralSupport -> R.string.work_form_update_support
})

@Composable
internal fun FlightResourceSections(
    drafts: FlightResourceDrafts,
    catalogs: FlightOperationsCatalogs,
    zone: ZoneId,
    enabled: Boolean,
    errors: Map<String, Int>,
    pending: PendingFlightResources?,
    reloaded: Boolean,
    flight: FlightDetail,
    baseline: FlightResourceCollections,
    loadCustomerLogo: (String) -> Flow<ByteArray?>,
    online: Boolean,
    reloadAllowed: Boolean,
    loading: Boolean,
    onReload: () -> Unit,
    onChange: (FlightResourceDrafts) -> Unit,
) {
    val year = LocalDate.now(zone).year
    val current = pending?.takeUnless { reloaded }
    val status = when (current?.status) {
        null -> null
        "pending", "waiting-creation" -> "pending"
        else -> "review"
    }
    val changed = FlightWorkResourceKind.entries.associateWith { current?.change?.changedResourceIds(it).orEmpty() }
    Column(Modifier.flightFormNavigationTarget("resources", highlight = status != "review"),
        verticalArrangement = Arrangement.spacedBy(21.dp)) {
        if (reloaded) {
            FlightReviewStrip(stringResource(R.string.review_resources_loaded), stringResource(R.string.review_resources_ready), ReviewTone.Success)
        } else if (current != null && status == "review") {
            var confirm by rememberSaveable(current.changeId) { mutableStateOf(false) }
            val removal = current.savedWork().removing
            val canReload = current.canDiscard && online && reloadAllowed && !loading
            Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                if (!current.canDiscard) FlightReviewIntro(stringResource(R.string.review_unconfirmed),
                    stringResource(R.string.review_unconfirmed_hint), Icons.Outlined.Lock, ReviewTone.Danger)
                else {
                    FlightReviewIntro(stringResource(if (removal) R.string.review_removal else R.string.review_resources),
                        if (!online) "" else stringResource(if (reloadAllowed) R.string.review_resources_online
                            else R.string.review_resources_locked), Icons.Outlined.Build)
                    if (!online) ConnectionNotice(stringResource(R.string.review_resources_reconnect))
                    Button(onClick = { confirm = true }, enabled = canReload, modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(15.dp), colors = ButtonDefaults.buttonColors(
                            containerColor = ReviewTone.Danger.fill(), contentColor = MaterialTheme.colorScheme.primary)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                            Icon(Icons.Outlined.Sync, null, Modifier.size(18.dp).flightFormRotating(loading))
                            Text(stringResource(R.string.review_resources_reload), fontWeight = FontWeight.SemiBold)
                        }
                    }
                    if (confirm && canReload) ReviewConfirmation(stringResource(R.string.review_resources_reload_title),
                        stringResource(R.string.review_resources_confirm), stringResource(R.string.review_resources_reload),
                        onConfirm = { confirm = false; onReload() }, onDismiss = { confirm = false })
                }
            }
        } else if (status == "pending" && changed.none { (kind, ids) -> drafts.rows(kind).any { it.id in ids } }) {
            // A saved removal or empty work order has no visible resource to carry the status.
            FlightFormFieldGroup { SubmittedWorkPending("pending", null) }
        }
        FlightWorkResourceKind.entries.forEach { kind -> key(kind) {
            val items = drafts.rows(kind)
            val changes = changed.getValue(kind)
            var editingId by rememberSaveable(flight.id, kind) { mutableStateOf<String?>(null) }
            FlightWorkResourceList(kind, items, catalogs.options(kind), year, zone,
                onChange = { onChange(drafts.withRows(kind, it)) }, enabled = enabled, fieldErrors = errors,
                showEditingControls = enabled, nested = false,
                savedIds = baseline.rows(kind).mapTo(mutableSetOf()) { it.id },
                syncStatus = { id -> status.takeIf { id in changes } },
                onUpdate = if (enabled) ({ editingId = it }) else null)
            items.firstOrNull { it.id == editingId }?.let { item -> key(item.id) {
                FlightResourceUpdateForm(flight, catalogs, zone, kind, item, drafts, enabled,
                    pending = status == "pending" && item.id in changes, loadCustomerLogo = loadCustomerLogo,
                    onApply = { onChange(it); editingId = null }, onClose = { editingId = null })
            } }
        } }
    }
}
