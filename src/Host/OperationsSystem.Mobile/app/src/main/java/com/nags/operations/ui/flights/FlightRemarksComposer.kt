package com.nags.operations.ui.flights

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.provider.OpenableColumns
import android.text.format.Formatter
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AttachFile
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.automirrored.outlined.InsertDriveFile
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Pause
import androidx.compose.material.icons.outlined.PhotoCamera
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Stop
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.net.toUri
import androidx.exifinterface.media.ExifInterface
import com.nags.operations.R
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import java.util.Locale
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Local media operations are supplied separately; none of these actions submits a form. */
internal interface FlightComposerMedia {
    val isRecording: Boolean
    val recordingMillis: Long
    val error: String?
    /** The loaded clip remains selected while paused so its progress stays visible. */
    val playingAttachmentId: String?
    val isPlaying: Boolean
    val playbackPositionMillis: Long
    val playbackDurationMillis: Long
    val canAdd: Boolean
    fun pickFiles()
    fun pickImages()
    fun takePhoto()
    fun startRecording()
    fun stopRecording()
    fun cancelRecording()
    fun open(item: FlightAttachmentDraft)
    fun togglePlayback(item: FlightAttachmentDraft)
    fun remove(item: FlightAttachmentDraft)
    fun dismissError()
}

/** One remarks value and its local attachments, kept together in a compact composer. */
@Composable
internal fun FlightRemarksComposer(
    remarks: String,
    onRemarksChange: (String) -> Unit,
    attachments: List<FlightAttachmentDraft>,
    onAttachmentsChange: (List<FlightAttachmentDraft>) -> Unit,
    description: String,
    enabled: Boolean = true,
    errorMessage: String? = null,
    required: Boolean = false,
) {
    val media = rememberFlightComposerMedia(attachments) { if (enabled) onAttachmentsChange(it) }
    var menuOpen by rememberSaveable { mutableStateOf(false) }
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val limitMessage = if (remarks.length > 2000) stringResource(R.string.composer_remarks_too_long, remarks.length) else null
    fun prepareMedia(action: () -> Unit) { focus.clearFocus(); keyboard?.hide(); action() }
    val colors = MaterialTheme.colorScheme
    val canAdd = enabled && media.canAdd
    FlightFormValidation(errorMessage ?: limitMessage) {
        Column(Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, top = 11.dp, bottom = 5.dp)) {
            FlightNoteBox(remarks, onRemarksChange, description, enabled, required,
                readOnly = media.isRecording, limited = true)
            attachments.forEach { item -> key(item.id) {
                Spacer(Modifier.height(8.dp))
                if (composerAttachmentIsAudio(item)) ComposerAudioRow(item, media, enabled)
                else ComposerFileRow(item, media, enabled)
            } }
            media.error?.let { message ->
                InlineNotice(message, modifier = Modifier.padding(vertical = 6.dp),
                    kind = InlineNoticeKind.Error, onDismiss = media::dismissError)
            }
            Spacer(Modifier.height(4.dp))
            if (media.isRecording) ComposerRecordingToolbar(media)
            else Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Row(Modifier.heightIn(min = 44.dp).alpha(if (canAdd) 1f else 0.4f)
                    .clickable(enabled = canAdd, role = Role.Button) { prepareMedia { menuOpen = true } },
                    horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.AttachFile, stringResource(R.string.composer_add_attachment),
                        Modifier.size(18.dp).rotate(38f), tint = colors.primary)
                    Text(stringResource(R.string.flight_media_attach), color = colors.primary,
                        fontSize = 13.sp, fontWeight = FontWeight.Medium)
                }
                if (attachments.isNotEmpty()) Text(stringResource(R.string.composer_attachment_count, attachments.size),
                    style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                Spacer(Modifier.weight(1f))
                IconButton(onClick = { prepareMedia(media::takePhoto) }, enabled = canAdd, modifier = Modifier.size(44.dp)) {
                    Icon(Icons.Outlined.PhotoCamera, stringResource(R.string.composer_camera), Modifier.size(21.dp))
                }
                VoiceAction(stopping = false, enabled = canAdd) { prepareMedia(media::startRecording) }
            }
        }
    }
    if (menuOpen) FlightFormModalSheet(stringResource(R.string.composer_add_attachment), onDismiss = { menuOpen = false }) { close ->
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
            Box(Modifier.fillMaxWidth().padding(horizontal = 12.dp).heightIn(min = 52.dp), contentAlignment = Alignment.Center) {
                Text(stringResource(R.string.flight_media_close), Modifier.align(Alignment.CenterStart)
                    .clickable(role = Role.Button, onClick = close).padding(horizontal = 6.dp, vertical = 12.dp),
                    color = colors.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
                Text(stringResource(R.string.composer_add_attachment), Modifier.padding(horizontal = 55.dp),
                    style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center, fontWeight = FontWeight.SemiBold)
            }
            HorizontalDivider(color = colors.outlineVariant)
            Row(Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, top = 15.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                ComposerMenuItem(Icons.Outlined.PhotoLibrary, stringResource(R.string.composer_photos), Modifier.weight(1f)) { close(); media.pickImages() }
                ComposerMenuItem(Icons.Outlined.PhotoCamera, stringResource(R.string.composer_camera), Modifier.weight(1f)) { close(); media.takePhoto() }
                ComposerMenuItem(Icons.AutoMirrored.Outlined.InsertDriveFile, stringResource(R.string.composer_document), Modifier.weight(1f)) { close(); media.pickFiles() }
            }
            Text(stringResource(R.string.flight_media_limits), Modifier.padding(horizontal = 14.dp, vertical = 14.dp),
                style = MaterialTheme.typography.bodySmall, lineHeight = 17.sp, color = colors.onSurfaceVariant)
        }
    }
}

/** The submitted-card view keeps existing document/photo and inline audio behavior. */
@Composable
internal fun FlightReadOnlyAttachmentRow(item: FlightAttachmentDraft, media: FlightComposerMedia) {
    val currentMedia by rememberUpdatedState(media)
    val session = LocalFlightMediaSession.current
    DisposableEffect(item.id, session) {
        onDispose { if (currentMedia.playingAttachmentId == item.id) session.stopAudio() }
    }
    if (composerAttachmentIsAudio(item)) ComposerAudioRow(item, media, enabled = false, showRemove = false)
    else ComposerFileRow(item, media, enabled = false, showRemove = false)
}

@Composable
private fun VoiceAction(stopping: Boolean, enabled: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val ink = if (stopping) colors.onError else colors.onPrimary
    Box(Modifier.heightIn(min = 44.dp).alpha(if (enabled) 1f else 0.4f)
        .clickable(enabled = enabled, role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center) {
        Row(Modifier.background(if (stopping) colors.error else colors.primary, CircleShape)
            .padding(horizontal = 13.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(if (stopping) Icons.Outlined.Stop else Icons.Outlined.Mic,
                stringResource(if (stopping) R.string.composer_stop_recording else R.string.composer_record_voice),
                Modifier.size(16.dp), tint = ink)
            Text(stringResource(if (stopping) R.string.flight_media_stop else R.string.flight_media_record),
                color = ink, fontSize = 13.sp, lineHeight = 17.sp, fontWeight = FontWeight.Medium, maxLines = 1)
        }
    }
}

@Composable
private fun ComposerRecordingToolbar(media: FlightComposerMedia) {
    val colors = MaterialTheme.colorScheme
    val elapsed = media.recordingMillis
    val motion = rememberCoroutineScope().coroutineContext[MotionDurationScale]
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        IconButton(onClick = media::cancelRecording, modifier = Modifier.size(44.dp)) {
            Icon(Icons.Outlined.DeleteOutline, stringResource(R.string.composer_cancel_recording), Modifier.size(19.dp),
                tint = colors.error)
        }
        Box(Modifier.size(7.dp).background(colors.error, CircleShape))
        Column {
            Text(composerDuration(elapsed), style = MaterialTheme.typography.bodySmall.copy(fontFeatureSettings = "tnum"),
                fontSize = 13.sp, fontWeight = FontWeight.Medium)
            Text(stringResource(R.string.composer_recording), style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant)
        }
        VoiceProgress(Modifier.weight(1f), colors.error, progress = 1f,
            phase = if (motion?.scaleFactor == 0f) 0f else elapsed / 1000f)
        VoiceAction(stopping = true, enabled = true, onClick = media::stopRecording)
    }
}

/** Decorative bars follow the mockup. Their fill tracks the actual playback position. */
@Composable
private fun VoiceProgress(modifier: Modifier, tint: Color, progress: Float, phase: Float = 0f) {
    Canvas(modifier.height(27.dp)) {
        val count = 30
        val step = size.width / count
        val width = minOf(3.dp.toPx(), step * 0.65f)
        repeat(count) { i ->
            val x = (i + 0.5f) * step
            val amplitude = abs(sin(i * 0.72f + phase * 5) * cos(i * 0.17f - phase))
            val half = ((4 + 19 * amplitude).dp.toPx() - width) / 2
            drawLine(tint, Offset(x, center.y - half), Offset(x, center.y + half), width, StrokeCap.Round,
                alpha = if (i < count * progress) 1f else 0.32f)
        }
    }
}

@Composable
private fun ComposerFileRow(item: FlightAttachmentDraft, media: FlightComposerMedia, enabled: Boolean, showRemove: Boolean = true) {
    val image = item.mimeType.startsWith("image/", true) || (item.mimeType.isBlank() &&
        item.name.substringAfterLast('.', "").lowercase(Locale.ROOT) in setOf("jpg", "jpeg", "png", "webp", "gif", "heic", "heif", "bmp"))
    val colors = MaterialTheme.colorScheme
    val context = LocalContext.current
    val bytes by produceState<Long?>(null, item.uri, context) {
        value = if (item.uri.isBlank()) null else withContext(Dispatchers.IO) {
            runCatching {
                context.contentResolver.query(item.uri.toUri(), arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                    val index = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (index >= 0 && cursor.moveToFirst() && !cursor.isNull(index)) cursor.getLong(index).takeIf { it > 0 } else null
                }
            }.getOrNull()
        }
    }
    val extension = item.name.substringAfterLast('.', "").uppercase(Locale.ROOT).take(12)
    val kind = when {
        item.uri.isBlank() && item.uploadedAtUtc != null -> stringResource(R.string.composer_file_unavailable)
        image -> stringResource(R.string.flight_media_image)
        else -> extension.ifBlank { stringResource(R.string.composer_document) }
    }
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(15.dp)).background(colors.surface),
        verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).heightIn(min = 52.dp)
            .clickable(enabled = !media.isRecording && item.uri.isNotBlank(), role = Role.Button) { media.open(item) }
            .padding(start = 9.dp, top = 6.dp, end = if (showRemove) 0.dp else 12.dp, bottom = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(35.dp).clip(RoundedCornerShape(10.dp)).background(colors.primaryContainer), contentAlignment = Alignment.Center) {
                if (image) ComposerThumbnail(item.uri)
                else Icon(Icons.AutoMirrored.Outlined.InsertDriveFile, null, Modifier.size(19.dp), tint = colors.primary)
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(item.name.ifBlank { stringResource(R.string.composer_file) }, style = MaterialTheme.typography.bodyMedium,
                    fontSize = 13.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(bytes?.let { stringResource(R.string.flight_media_type_and_size, kind, Formatter.formatShortFileSize(context, it)) } ?: kind,
                    style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        if (showRemove) ComposerRemove(item, media, enabled)
    }
}

@Composable
private fun ComposerAudioRow(item: FlightAttachmentDraft, media: FlightComposerMedia, enabled: Boolean, showRemove: Boolean = true) {
    val selected = media.playingAttachmentId == item.id
    val playing = selected && media.isPlaying
    val duration = if (selected && media.playbackDurationMillis > 0) media.playbackDurationMillis else item.durationMillis
    val position = if (selected) media.playbackPositionMillis.coerceIn(0, duration.coerceAtLeast(0)) else 0L
    val progress = if (duration > 0) position.toFloat() / duration else 0f
    val colors = MaterialTheme.colorScheme
    val timing = when {
        item.uri.isBlank() && item.uploadedAtUtc != null -> stringResource(R.string.composer_file_unavailable)
        duration <= 0 -> stringResource(R.string.composer_audio)
        selected -> composerDuration(position) + " / " + composerDuration(duration)
        else -> composerDuration(duration)
    }
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(15.dp)).background(colors.surface),
        verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).heightIn(min = 52.dp)
            .clickable(enabled = !media.isRecording && item.uri.isNotBlank(), role = Role.Button) { media.togglePlayback(item) }
            .padding(start = 9.dp, end = if (showRemove) 0.dp else 12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(35.dp).background(colors.primaryContainer, CircleShape), contentAlignment = Alignment.Center) {
                Icon(if (playing) Icons.Outlined.Pause else Icons.Outlined.PlayArrow,
                    stringResource(if (playing) R.string.composer_pause else R.string.composer_play),
                    Modifier.size(19.dp), tint = colors.primary)
            }
            VoiceProgress(Modifier.weight(1f), colors.primary, progress)
            Text(timing, style = MaterialTheme.typography.bodySmall.copy(fontFeatureSettings = "tnum"),
                fontWeight = FontWeight.Medium, color = colors.onSurfaceVariant)
        }
        if (showRemove) ComposerRemove(item, media, enabled)
    }
}

@Composable
private fun ComposerRemove(item: FlightAttachmentDraft, media: FlightComposerMedia, enabled: Boolean) {
    IconButton(onClick = { media.remove(item) }, enabled = enabled && !media.isRecording, modifier = Modifier.size(44.dp)) {
        Icon(Icons.Outlined.Close, stringResource(R.string.composer_remove_attachment, item.name), Modifier.size(17.dp),
            tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun ComposerMenuItem(icon: ImageVector, label: String, modifier: Modifier, onClick: () -> Unit) {
    Surface(onClick = onClick, modifier = modifier, color = FlightFormGround, shape = RoundedCornerShape(16.dp)) {
        Column(Modifier.fillMaxWidth().heightIn(min = 85.dp).padding(horizontal = 4.dp, vertical = 8.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically)) {
            Icon(icon, null, Modifier.size(25.dp), tint = MaterialTheme.colorScheme.primary)
            Text(label, style = MaterialTheme.typography.bodyMedium, fontSize = 13.sp, fontWeight = FontWeight.Medium,
                textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun ComposerThumbnail(uri: String) {
    val resolver = LocalContext.current.contentResolver
    val bitmap by produceState<ImageBitmap?>(null, uri, resolver) {
        value = if (uri.isBlank()) null else withContext(Dispatchers.IO) {
            runCatching { composerThumbnail(resolver, uri)?.asImageBitmap() }.getOrNull()
        }
    }
    Box(Modifier.size(35.dp), contentAlignment = Alignment.Center) {
        if (bitmap != null) Image(bitmap!!, null, Modifier.size(35.dp), contentScale = ContentScale.Crop)
        else Icon(Icons.Outlined.Image, null, Modifier.size(19.dp), tint = MaterialTheme.colorScheme.primary)
    }
}

/** Bound allocations before decoding; EXIF correction also stays off the UI thread. */
private fun composerThumbnail(resolver: ContentResolver, rawUri: String): Bitmap? {
    val uri = rawUri.toUri()
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    val boundsStream = resolver.openInputStream(uri) ?: return null
    boundsStream.use { BitmapFactory.decodeStream(it, null, bounds) }
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
    var sample = 1
    while (bounds.outWidth / sample > 256 || bounds.outHeight / sample > 256) sample *= 2
    val bitmap = resolver.openInputStream(uri)?.use {
        BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample })
    } ?: return null
    val orientation = runCatching { resolver.openInputStream(uri)?.use {
        ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
    } }.getOrNull()
    val matrix = Matrix()
    when (orientation) {
        ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
        ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
        ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.setScale(1f, -1f)
        ExifInterface.ORIENTATION_TRANSPOSE -> { matrix.setRotate(90f); matrix.postScale(-1f, 1f) }
        ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
        ExifInterface.ORIENTATION_TRANSVERSE -> { matrix.setRotate(270f); matrix.postScale(-1f, 1f) }
        ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(270f)
        else -> return bitmap
    }
    return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true).also { if (it !== bitmap) bitmap.recycle() }
}

private fun composerAttachmentIsAudio(item: FlightAttachmentDraft): Boolean = item.mimeType.startsWith("audio/", true) ||
    (item.mimeType.isBlank() && item.name.substringAfterLast('.', "").lowercase(Locale.ROOT) in setOf("m4a", "mp3", "aac", "wav", "ogg", "opus"))

private fun composerDuration(millis: Long): String {
    val seconds = millis.coerceAtLeast(0) / 1000
    return String.format(Locale.ROOT, "%d:%02d", seconds / 60, seconds % 60)
}
