import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:image_picker/image_picker.dart';

import '../../data/operations_api.dart';
import '../../data/session.dart' show OperationsException;
import '../flights/flight_media.dart';
import '../flights/flights_repository.dart';
import 'work_fields.dart';
import 'work_rules.dart';

enum WorkAttachmentSource { camera, photoLibrary, voice, files }

class WorkAttachmentType {
  const WorkAttachmentType(this.kind, this.contentType, this.limit);
  final int kind;
  final String contentType;
  final int limit;
}

const _imageLimit = 10 * 1024 * 1024;
const _voiceLimit = 25 * 1024 * 1024;
const _pdfLimit = 2 * 1024 * 1024;

int? workAttachmentLimit(Object? kind) => switch (kind) {
  0 => _imageLimit,
  1 => _voiceLimit,
  2 => _pdfLimit,
  _ => null,
};

const _types = {
  'png': WorkAttachmentType(0, 'image/png', _imageLimit),
  'jpg': WorkAttachmentType(0, 'image/jpeg', _imageLimit),
  'jpeg': WorkAttachmentType(0, 'image/jpeg', _imageLimit),
  'webp': WorkAttachmentType(0, 'image/webp', _imageLimit),
  'm4a': WorkAttachmentType(1, 'audio/mp4', _voiceLimit),
  'mp3': WorkAttachmentType(1, 'audio/mpeg', _voiceLimit),
  'ogg': WorkAttachmentType(1, 'audio/ogg', _voiceLimit),
  'webm': WorkAttachmentType(1, 'audio/webm', _voiceLimit),
  'pdf': WorkAttachmentType(2, 'application/pdf', _pdfLimit),
};

bool _starts(Uint8List bytes, List<int> prefix, [int offset = 0]) {
  if (bytes.length < offset + prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[i + offset] != prefix[i]) return false;
  }
  return true;
}

bool _matchesType(Uint8List bytes, String mime) => switch (mime) {
  'image/png' => bytes.length >= 12 && _starts(bytes, [0x89, 0x50, 0x4e, 0x47]),
  'image/jpeg' => bytes.length >= 12 && _starts(bytes, [0xff, 0xd8, 0xff]),
  'image/webp' =>
    _starts(bytes, 'RIFF'.codeUnits) && _starts(bytes, 'WEBP'.codeUnits, 8),
  'audio/mp4' => bytes.length >= 12 && _starts(bytes, 'ftyp'.codeUnits, 4),
  'audio/mpeg' =>
    bytes.length >= 4 &&
        (_starts(bytes, 'ID3'.codeUnits) ||
            (bytes[0] == 0xff && (bytes[1] & 0xe0) == 0xe0)),
  'audio/ogg' => _starts(bytes, 'OggS'.codeUnits),
  'audio/webm' => _starts(bytes, [0x1a, 0x45, 0xdf, 0xa3]),
  'application/pdf' => _starts(bytes, '%PDF-'.codeUnits),
  _ => false,
};

Future<WorkJson?> selectWorkAttachment(WorkAttachmentSource source) async {
  if (source == WorkAttachmentSource.voice) {
    throw ArgumentError('Record voice notes with the voice editor.');
  }
  String fileName;
  int? length;
  Future<Uint8List> Function() read;
  if (source == WorkAttachmentSource.files) {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: _types.keys.toList(),
    );
    if (picked == null) return null;
    fileName = picked.name;
    length = await picked.length();
    read = picked.readAsBytes;
  } else {
    final picked = await ImagePicker().pickImage(
      source: source == WorkAttachmentSource.camera
          ? ImageSource.camera
          : ImageSource.gallery,
      requestFullMetadata: false,
    );
    if (picked == null) return null;
    fileName = picked.name;
    length = await picked.length();
    read = picked.readAsBytes;
  }

  var name = fileName.replaceAll('\\', '/').split('/').last;
  if (name.length > 255) {
    // Retain the extension when shortening the display name.
    name = '${name.substring(0, 220)}${name.substring(name.length - 35)}';
  }
  final type = _types[name.split('.').last.toLowerCase()];
  if (type == null) {
    throw const FormatException(
      'Choose a JPEG, PNG, WebP, PDF or supported voice file.',
    );
  }
  if (length == null || length == 0 || length > type.limit) {
    throw FormatException(
      'Choose a readable file no larger than ${type.limit ~/ (1024 * 1024)} MB.',
    );
  }
  return createWorkAttachment(name, await read());
}

Uint8List workAttachmentBytes(WorkJson item) =>
    base64Decode(item['content'] as String);

WorkJson createWorkAttachment(String name, Uint8List bytes) {
  final type = _types[name.split('.').last.toLowerCase()];
  if (type == null ||
      bytes.isEmpty ||
      bytes.length > type.limit ||
      !_matchesType(bytes, type.contentType)) {
    throw const FormatException(
      'The file content does not match the selected type or size limit.',
    );
  }
  return {
    'id': newWorkId(),
    'kind': type.kind,
    'fileName': name,
    'contentType': type.contentType,
    'content': base64Encode(bytes),
  };
}

final _iosPickerPhotoName = RegExp(
  r'^image_picker_[0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}'
  r'-[0-9]+-[0-9A-Fa-f]{16}\.(?:png|jpe?g|webp)$',
);

String? generatedWorkPhotoTitle(
  BuildContext context,
  WorkJson item,
  List<WorkJson> attachments,
) {
  // The iOS picker uses ProcessInfo.globallyUniqueString for its temporary basename.
  bool generated(WorkJson attachment) =>
      attachment['kind'] == 0 &&
      (workText(attachment['contentType'])?.startsWith('image/') ?? false) &&
      _iosPickerPhotoName.hasMatch(workText(attachment['fileName']) ?? '');
  if (!generated(item)) return null;
  final title = workLabel(context, 'Photo');
  final photos = attachments.where(generated).toList();
  final index = photos.indexOf(item);
  if (photos.length < 2 || index < 0) return title;
  final ordinal = MaterialLocalizations.of(context).formatDecimal(index + 1);
  return '$title $ordinal';
}

Future<void> showWorkImage(
  BuildContext context,
  Uint8List bytes, {
  required String title,
}) => openWorkPage<void>(
  context,
  Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
    appBar: AppBar(
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
    body: SafeArea(
      top: false,
      minimum: const EdgeInsets.all(12),
      child: Center(
        child: InteractiveViewer(
          child: Image.memory(
            bytes,
            semanticLabel: title,
            errorBuilder: (context, _, _) => const WorkNotice(
              'This image could not be opened.',
              error: true,
            ),
          ),
        ),
      ),
    ),
  ),
);

Future<Uint8List?> recordedWorkAttachment(
  FlightsRepository repository,
  WorkJson openedFlight, {
  required bool task,
  required String recordId,
  required String? occurrenceId,
  required WorkJson attachment,
}) async {
  String? id(Object? value) => workText(value)?.toLowerCase();
  final flightId = workText(openedFlight['id']);
  final stationId = id(openedFlight['stationId']);
  final employeeId = id(openedFlight['currentStaffMemberId']);
  final attachmentId = id(attachment['id']);
  final uploadedAt = workText(attachment['uploadedAtUtc']);
  if (flightId == null ||
      stationId == null ||
      employeeId == null ||
      attachmentId == null ||
      uploadedAt == null) {
    return null;
  }

  WorkJson? recordById(Object? rows, String recordId) =>
      workRows(rows)
          .where((row) => id(row['id']) == recordId.toLowerCase())
          .singleOrNull;

  Future<({WorkJson flight, FlightMedia media})?> recordedTarget() async {
    final flight = (await repository.cachedDetail(flightId))?.data;
    if (flight == null ||
        id(flight['id']) != id(flightId) ||
        id(flight['stationId']) != stationId ||
        id(flight['currentStaffMemberId']) != employeeId) {
      return null;
    }
    final group = task ? 'tasks' : 'services';
    final work = occurrenceId == null
        ? flight
        : recordById(flight['returnToRamps'], occurrenceId);
    final record = recordById(work?[group], recordId);
    final saved = recordById(record?['attachments'], attachmentId);
    if (record == null || saved == null) return null;
    final media = flightAttachments({
      ...record,
      'attachments': [saved],
    }, group).singleOrNull;
    if (media == null ||
        media.version != uploadedAt ||
        media.localContent != null ||
        media.contentType != attachment['contentType']) {
      return null;
    }
    return (flight: flight, media: media);
  }

  final target = await recordedTarget();
  if (target == null) return null;
  Uint8List? bytes;
  try {
    bytes = (await repository.fetchMedia(target.flight, target.media)).bytes;
  } on Exception catch (failure) {
    if (!isFlightTransient(failure)) rethrow;
    bytes = await readTimestampWorkMediaCache(
      repository.api,
      target.flight['id'] as String,
      target.media,
    );
  }
  // Preparation can replace or revoke the exact attachment while it is loading.
  final current = await recordedTarget();
  return current == null ? null : bytes;
}

/// Reads older media for a report already verified by the caller.
Future<Uint8List?> readTimestampWorkMediaCache(
  OperationsApi api,
  String flightId,
  FlightMedia media,
) async {
  final timestamp = media.requestVersion ?? media.version;
  if (media.localContent != null ||
      timestamp.isEmpty ||
      timestamp != media.version) {
    return null;
  }
  final key = _workMediaKey('$flightsPath/$flightId/${media.route}', {
    media.versionParameter: timestamp,
  });
  final saved = (await api.cached(key))?.value;
  if (saved is! String) return null;
  try {
    final bytes = base64Decode(saved);
    return bytes.length <= media.limit && _matchesType(bytes, media.contentType)
        ? bytes
        : null;
  } on FormatException {
    return null;
  }
}

String _workMediaKey(String path, Map<String, String> query) =>
    'work-media:$path:${jsonEncode(query)}';

Future<Uint8List?> workRemoteMedia(
  OperationsApi api,
  String path,
  Map<String, String> query, {
  required int limit,
}) async {
  final key = _workMediaKey(path, query);
  try {
    final response = await api.send('GET', path, query: query);

    if (response.statusCode != 200 ||
        response.bodyBytes.isEmpty ||
        response.bodyBytes.length > limit) {
      return null;
    }
    await api.cache(key, base64Encode(response.bodyBytes));
    return response.bodyBytes;
  } on OperationsException catch (error) {
    final status = error.statusCode;
    if (status != null && status < 500 && status != 408 && status != 429) {
      if (api.isActive) await api.removeCached(key);
      return null;
    }
    final cached = (await api.cached(key))?.value;
    return cached is String ? base64Decode(cached) : null;
  }
}

Future<Uint8List?> captureWorkSignature(
  BuildContext context, {
  Uint8List? original,
}) => openWorkPage<Uint8List>(context, _SignaturePage(original: original));

class _SignaturePage extends StatefulWidget {
  const _SignaturePage({this.original});
  final Uint8List? original;

  @override
  State<_SignaturePage> createState() => _SignaturePageState();
}

class _SignaturePageState extends State<_SignaturePage> {
  final boundaryKey = GlobalKey();
  List<List<Offset>> strokes = [];
  final undoFrames = <List<List<Offset>>>[];
  final redoFrames = <List<List<Offset>>>[];
  List<Offset>? active;
  bool drawing = false;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    drawing = widget.original == null;
  }

  void _record(List<List<Offset>> updated) {
    undoFrames.add(strokes);
    if (undoFrames.length > 32) undoFrames.removeAt(0);
    redoFrames.clear();
    strokes = updated;
  }

  Future<void> _save() async {
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null || strokes.isEmpty) return;
    setState(() => saving = true);
    ui.Image? image;
    try {
      image = await boundary.toImage(pixelRatio: 1.5);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (!mounted) return;
      if (data != null && data.lengthInBytes <= 2 * 1024 * 1024) {
        Navigator.pop(
          context,
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        return;
      }
    } on Exception {
      // The drawing stays open so staff can retry without recapturing it.
    } finally {
      image?.dispose();
    }
    if (mounted) {
      setState(() => saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            workLabel(context, 'The signature could not be saved.'),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
    appBar: AppBar(title: Text(workLabel(context, 'Customer signature'))),
    bottomNavigationBar: Material(
      color: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: drawing
                ? (strokes.isEmpty || saving ? null : _save)
                : () => setState(() => drawing = true),
            child: Text(
              workLabel(
                context,
                saving
                    ? 'Preparing signature'
                    : drawing
                    ? 'Save signature'
                    : 'Replace signature',
              ),
            ),
          ),
        ),
      ),
    ),
    body: SafeArea(
      top: false,
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (drawing)
              Text(
                workLabel(context, 'Sign inside the box.'),
                style: Theme.of(context).textTheme.bodyLarge,
                textAlign: TextAlign.center,
              ),
            Expanded(
              child: Center(
                child: AspectRatio(
                  aspectRatio: 1.65,
                  child: drawing
                      ? Semantics(
                          label: workLabel(context, 'Signature drawing area'),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Theme.of(context)
                                    .colorScheme
                                    .outlineVariant,
                              ),
                            ),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final size = Size(
                                  constraints.maxWidth,
                                  constraints.maxHeight,
                                );
                                Offset fraction(Offset p) => Offset(
                                  (p.dx / size.width).clamp(0, 1),
                                  (p.dy / size.height).clamp(0, 1),
                                );
                                return GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onPanStart: saving
                                      ? null
                                      : (event) => setState(
                                          () => active = [
                                            fraction(event.localPosition),
                                          ],
                                        ),
                                  onPanUpdate: saving
                                      ? null
                                      : (event) {
                                          if ((active?.length ?? 0) >= 1500) {
                                            return;
                                          }
                                          setState(
                                            () => active = [
                                              ...?active,
                                              fraction(event.localPosition),
                                            ],
                                          );
                                        },
                                  onPanEnd: saving
                                      ? null
                                      : (_) {
                                          final points = active;
                                          if (points == null ||
                                              points.length < 2) {
                                            return;
                                          }
                                          setState(() {
                                            _record([...strokes, points]);
                                            active = null;
                                          });
                                        },
                                  onPanCancel: () =>
                                      setState(() => active = null),
                                  child: RepaintBoundary(
                                    key: boundaryKey,
                                    child: CustomPaint(
                                      painter: _SignaturePainter([
                                        ...strokes,
                                        ?active,
                                      ]),
                                      child: const SizedBox.expand(),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        )
                      : Image.memory(
                          widget.original!,
                          semanticLabel: workLabel(
                            context,
                            'Recorded customer signature',
                          ),
                        ),
                ),
              ),
            ),
            if (drawing)
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: undoFrames.isEmpty || saving
                        ? null
                        : () => setState(() {
                            redoFrames.add(strokes);
                            strokes = undoFrames.removeLast();
                          }),
                    icon: const Icon(Icons.undo),
                    label: Text(workLabel(context, 'Undo')),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: redoFrames.isEmpty || saving
                        ? null
                        : () => setState(() {
                            undoFrames.add(strokes);
                            strokes = redoFrames.removeLast();
                          }),
                    icon: const Icon(Icons.redo),
                    label: Text(workLabel(context, 'Redo')),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                    onPressed: strokes.isEmpty || saving
                        ? null
                        : () => setState(() => _record([])),
                    child: Text(workLabel(context, 'Clear')),
                  ),
                ],
              ),
          ],
        ),
      ),
    ),
  );
}

class _SignaturePainter extends CustomPainter {
  _SignaturePainter(this.strokes);
  final List<List<Offset>> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(Colors.white, BlendMode.src);
    final ink = Paint()
      ..color = const Color(0xff141414)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final stroke in strokes.where((item) => item.length >= 2)) {
      final path = Path()
        ..moveTo(stroke.first.dx * size.width, stroke.first.dy * size.height);
      for (final point in stroke.skip(1)) {
        path.lineTo(point.dx * size.width, point.dy * size.height);
      }
      canvas.drawPath(path, ink);
    }
  }

  @override
  bool shouldRepaint(covariant _SignaturePainter oldDelegate) => true;
}
