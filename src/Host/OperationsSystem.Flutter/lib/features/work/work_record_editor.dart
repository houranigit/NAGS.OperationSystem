import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../data/catalogs.dart';
import '../../data/session.dart';
import '../../ui/pdf_preview.dart';
import 'work_fields.dart';
import 'work_media.dart';
import 'work_rules.dart';
import 'work_voice.dart';

class WorkRecordEditor extends StatefulWidget {
  const WorkRecordEditor({
    super.key,
    required this.record,
    this.recordedBase,
    this.loadRecordedAttachment,
    required this.flight,
    required this.catalogs,
    required this.station,
    required this.task,
    required this.arrival,
    required this.departure,
  });

  final WorkJson record;
  final WorkJson? recordedBase;
  final Future<Uint8List?> Function(WorkJson attachment)?
  loadRecordedAttachment;
  final WorkJson flight;
  final WorkCatalogs catalogs;
  final tz.Location station;
  final bool task;
  final DateTime? arrival;
  final DateTime? departure;

  @override
  State<WorkRecordEditor> createState() => _WorkRecordEditorState();
}

class _WorkRecordEditorState extends State<WorkRecordEditor> {
  final _endField = GlobalKey();
  final _resourceTypes = <String, Map<String, Object>>{};
  late final WorkJson row = Map.of(widget.record);
  late final List<WorkJson> performers = workRows(row['performers'])
      .map((item) => Map<String, dynamic>.of(item))
      .toList();
  late final List<WorkJson> attachments = workRows(row['attachments']);
  String? error;
  bool _endRequired = false;
  bool mediaBusy = false;

  bool get closeOnly => workFlag(row, 'canCloseOnly');

  bool get core =>
      !workFlag(row, '_recorded') || (workFlag(row, 'canEdit') && !closeOnly);

  bool get _canChangeOpenPeriods => closeOnly || workFlag(row, 'canSetEnd');

  bool get _canSetEnd =>
      !workFlag(row, '_recorded') ||
      switch (row['canSetEnd']) {
        final bool allowed => allowed,
        _ => core || closeOnly,
      };

  String? get _endBlocker {
    if (!_canSetEnd || workTime(row['endUtc']) != null) return null;
    final staff = performers.any(
      (person) => workTime(person['endUtc']) == null,
    );
    final resources =
        widget.task &&
        workResourceKinds.keys.any((kind) {
          final types = _resourceTypes[kind];
          return workRows(row[kind]).any(
            (resource) =>
                workTime(resource['endUtc']) == null &&
                !_isQuantityResource(resource, types),
          );
        });
    return switch ((staff, resources)) {
      (true, true) => 'Close staff and resource periods first',
      (true, false) => 'Close staff periods first',
      (false, true) => 'Close resource periods first',
      (false, false) => null,
    };
  }

  _WorkTimeBounds get _actualBounds =>
      _WorkTimeBounds(lower: widget.arrival, upper: widget.departure);

  _WorkTimeBounds get _periodBounds => _actualBounds.within(
    start: workTime(row['startUtc']),
    end: workTime(row['endUtc']),
  );

  WorkJson get _recordedBase => widget.recordedBase ?? widget.record;

  late final _openPerformerIds = {
    for (final person in workRows(_recordedBase['performers']))
      if (_wasOpenPeriod(person)) ?workText(person['id']),
  };

  Set<String> _openResourceIds(String kind) => {
    for (final resource in workRows(_recordedBase[kind]))
      if (_wasOpenPeriod(resource) &&
          !_isQuantityResource(resource, _resourceTypes[kind]))
        ?workText(resource['id']),
  };

  bool _wasOpenPeriod(WorkJson record) =>
      record['startUtc'] != null && record['endUtc'] == null;

  bool get typeEditable =>
      !workFlag(row, '_recorded') ||
      (core &&
          (widget.task
              ? row['canChangeType'] == true
              : row['canChangeService'] != false));

  Set<String>? get allowedServices {
    final values = widget.flight['allowedServiceIds'];
    return values is List ? values.whereType<String>().toSet() : null;
  }

  @override
  void initState() {
    super.initState();
    if (widget.task) unawaited(_restoreResourceTypes());
  }

  Future<void> _restoreResourceTypes() async {
    for (final kind in workResourceKinds.keys) {
      final ids = {
        for (final resource in [
          ...workRows(row[kind]),
          ...workRows(_recordedBase[kind]),
        ])
          if (resource['calculationType'] == null) ?_resourceId(resource),
      };
      if (ids.isEmpty) continue;
      final catalog = SharedCatalog.values.firstWhere(
        (catalog) => catalog.key == workResourceCatalogs[kind],
      );
      try {
        final choices = await Catalogs.availableOptions(
          widget.catalogs.api,
          catalog,
        );
        if (!mounted) return;
        final types = <String, Object>{
          for (final choice in choices)
            if (workText(choice['id'])?.toLowerCase() case final id?
                when ids.contains(id))
              if (choice['calculationType'] case final Object type) id: type,
        };
        if (types.isNotEmpty) setState(() => _resourceTypes[kind] = types);
      } on OperationsException {
        // An unavailable catalog cannot establish an older resource's type.
      }
    }
  }

  void _apply() {
    row['performers'] = performers;
    row['attachments'] = attachments;
    // An untouched recent/planned row without Start is a device-only draft.
    if (row['startUtc'] == null && !workFlag(row, '_recorded')) {
      Navigator.pop(context, row);
      return;
    }
    if (closeOnly && workTime(row['endUtc']) == null) {
      setState(() {
        _endRequired = true;
        error = null;
      });
      unawaited(_revealEnd());
      return;
    }
    final serviceChanged =
        row['serviceId'] != widget.record['serviceId'] ||
        !workFlag(row, '_recorded');
    final problem = validateWorkRecord(
      row,
      task: widget.task,
      arrival: widget.arrival,
      departure: widget.departure,
      allowedServices: serviceChanged ? allowedServices : null,
    );
    if (problem != null) {
      setState(() => error = problem);
      return;
    }
    Navigator.pop(context, row);
  }

  Future<void> _revealEnd() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !_endRequired) return;
    if (_endField.currentContext case final field? when field.mounted) {
      await Scrollable.ensureVisible(
        field,
        // The inline error follows the date even when the row exceeds the viewport.
        alignment: 1,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
  }

  void _newPerformer() {
    setState(
      () => performers.add({
        'id': newWorkId(),
        'staffMemberId': widget.flight['currentStaffMemberId'],
        'startUtc': row['startUtc'],
      }),
    );
  }

  Future<WorkAttachmentSource?> _attachmentSource() {
    const options = [
      (WorkAttachmentSource.camera, Icons.photo_camera_outlined, 'Take photo'),
      (
        WorkAttachmentSource.photoLibrary,
        Icons.photo_library_outlined,
        'Choose photo',
      ),
      (WorkAttachmentSource.voice, Icons.mic_none_rounded, 'Record voice note'),
      (WorkAttachmentSource.files, Icons.folder_outlined, 'Choose a file'),
    ];
    if (useAppleWorkWidgets(context)) {
      return showCupertinoModalPopup<WorkAttachmentSource>(
        context: context,
        builder: (sheet) => CupertinoActionSheet(
          title: Text(workLabel(sheet, 'Attachment options')),
          actions: [
            for (final (choice, _, label) in options)
              CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(sheet, choice),
                child: Text(workLabel(sheet, label)),
              ),
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(sheet),
            child: Text(workLabel(sheet, 'Cancel')),
          ),
        ),
      );
    }
    return showModalBottomSheet<WorkAttachmentSource>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 6),
                child: Semantics(
                  header: true,
                  child: Text(
                    workLabel(sheet, 'Attachment options'),
                    style: Theme.of(sheet).textTheme.titleMedium,
                  ),
                ),
              ),
              for (final (choice, icon, label) in options)
                ListTile(
                  minTileHeight: 54,
                  leading: Icon(icon),
                  title: Text(workLabel(sheet, label)),
                  onTap: () => Navigator.pop(sheet, choice),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _attach() async {
    if (mediaBusy) return;
    final source = await _attachmentSource();
    if (source == null || !mounted) return;
    setState(() => mediaBusy = true);
    try {
      final media = source == WorkAttachmentSource.voice
          ? await recordWorkVoice(context)
          : await selectWorkAttachment(source);
      if (media != null && mounted) {
        setState(() {
          error = null;
          attachments.add(media);
          row['_attachmentsEdited'] = true;
        });
      }
    } on FormatException catch (failure) {
      if (mounted) setState(() => error = failure.message);
    } on Exception {
      if (mounted) {
        setState(
          () => error = 'Could not open that attachment. Check file and camera access, then try again.',
        );
      }
    } finally {
      if (mounted) setState(() => mediaBusy = false);
    }
  }

  Future<void> _preview(WorkJson item, String title) async {
    final embedded = workText(item['content']);
    final id = workText(item['id']);
    final updated = workText(item['uploadedAtUtc']);
    final flightId = workText(widget.flight['id']);
    final workId = workText(row['id']);
    final name = workText(item['fileName']) ?? 'Attachment';
    final kind = item['kind'];
    final limit = workAttachmentLimit(kind);
    if (mediaBusy ||
        limit == null ||
        id == null ||
        flightId == null ||
        workId == null) {
      return;
    }
    setState(() => mediaBusy = true);
    try {
      final recordedLoader = widget.loadRecordedAttachment;
      final bytes = embedded != null
          ? base64Decode(embedded)
          : updated == null
          ? null
          : await (recordedLoader?.call(item) ??
                workRemoteMedia(
                  widget.catalogs.api,
                  '/api/v1/operations/flights/mobile/$flightId/${widget.task ? 'tasks' : 'services'}/$workId/attachments/$id',
                  {'expectedUploadedAt': updated},
                  limit: limit,
                ));
      if (!mounted) return;
      if (bytes == null || (kind == 2 && bytes.length > limit)) {
        _showUnavailablePreview();
        return;
      }
      if (embedded == null && recordedLoader != null) {
        widget.catalogs.api.requireActive();
      }
      await switch (kind) {
        1 => showWorkAudio(
          context,
          bytes,
          title: name,
          contentType: workText(item['contentType']) ?? 'audio/mp4',
        ),
        2 => showAttachmentPdf(
          context,
          bytes: bytes,
          fileName: name,
          requireActive: widget.catalogs.api.requireActive,
        ),
        _ => showWorkImage(context, bytes, title: title),
      };
    } on Exception {
      if (mounted) _showUnavailablePreview();
    } finally {
      if (mounted) setState(() => mediaBusy = false);
    }
  }

  void _showUnavailablePreview() => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(workLabel(context, 'This preview is unavailable.'))),
  );

  Widget _attachmentRow(WorkJson item) {
    final photoTitle = generatedWorkPhotoTitle(context, item, attachments);
    final title =
        photoTitle ??
        workText(item['fileName']) ??
        workLabel(context, 'Attachment');
    final kind = item['kind'];
    return ListTile(
      minTileHeight: 54,
      title: Text(title),
      subtitle: photoTitle == null
          ? Text(
              workLabel(context, switch (kind) {
                0 => 'Photo',
                1 => 'Voice note',
                _ => 'PDF document',
              }),
            )
          : null,
      leading: Icon(switch (kind) {
        0 => Icons.image_outlined,
        1 => Icons.audio_file_outlined,
        _ => Icons.picture_as_pdf_outlined,
      }),
      onTap: workAttachmentLimit(kind) != null && !mediaBusy
          ? () => _preview(item, title)
          : null,
      trailing: !core
          ? null
          : IconButton(
              onPressed: mediaBusy
                  ? null
                  : () => setState(() {
                      attachments.remove(item);
                      row['_attachmentsEdited'] = true;
                    }),
              icon: const Icon(Icons.remove_circle_outline),
              color: Theme.of(context).colorScheme.error,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              tooltip: '${workLabel(context, 'Remove')} $title',
            ),
    );
  }

  String _periodLabel(WorkJson values) => workTime(values['startUtc']) == null
      ? 'Start needed'
      : workTime(values['endUtc']) == null
      ? 'Start entered'
      : 'Start and end entered';

  @override
  Widget build(BuildContext context) {
    final endBlocker = _endBlocker;
    return WorkFormScaffold(
      title: switch ((closeOnly, widget.task)) {
        (true, true) => 'Complete task',
        (true, false) => 'Complete service',
        (false, true) => 'Task',
        (false, false) => 'Service',
      },
      busy: mediaBusy,
      busyLabel: 'Working with attachment',
      onSubmit: _apply,
      submitLabel: 'Done',
      body: WorkFormBody(
        error: error,
        keepFieldsMounted: closeOnly,
        children: [
          if (closeOnly)
            const WorkNotice(
              'Only the work end and open performer or resource ends can be changed.',
            ),
          _WorkRecordSummary(
            title: widget.task
                ? workLabel(
                    context,
                    row['taskType'] == 1 ? 'Minor task' : 'Major task',
                  )
                : workText(row['serviceName']) ?? workLabel(context, 'Service'),
            status: _periodLabel(row),
            icon: widget.task
                ? Icons.assignment_outlined
                : Icons.build_outlined,
          ),
          WorkSection(
            widget.task ? 'Task details' : 'Service details',
            children: [
              if (widget.task)
                _TaskTypeField(
                  selection: row['taskType'] == 1 ? 1 : 0,
                  onChanged: typeEditable
                      ? (value) => setState(() => row['taskType'] = value)
                      : null,
                )
              else
                WorkOptionRow(
                  label: 'Service',
                  catalog: 'services',
                  catalogs: widget.catalogs,
                  selected: row['serviceId'],
                  allowedIds: allowedServices,
                  currentName: workText(row['serviceName']),
                  onChanged: typeEditable
                      ? (option) => setState(() {
                          row['serviceId'] = option?['id'];
                          row['serviceName'] = option?['name'];
                        })
                      : null,
                ),
              if (widget.task)
                WorkOptionRow(
                  label: 'ATA chapter',
                  catalog: 'ata-chapters',
                  catalogs: widget.catalogs,
                  selected: row['ataChapterId'],
                  optional: true,
                  currentName: workText(row['ataChapterTitle']),
                  onChanged: core
                      ? (option) => setState(() {
                          row['ataChapterId'] = option?['id'];
                          row['ataChapterTitle'] = option?['title'];
                        })
                      : null,
                ),
              WorkDateRow(
                label: 'Start',
                station: widget.station,
                value: row['startUtc'],
                seedAtOpen: _actualBounds.pickerSeed,
                onChanged: core
                    ? (value) => setState(() {
                        for (final person in performers) {
                          if (person['startUtc'] == null &&
                              !workFlag(row, '_recorded')) {
                            person['startUtc'] = value;
                          }
                        }
                        row['startUtc'] = value;
                      })
                    : null,
              ),
              WorkDateRow(
                key: _endField,
                label: 'End',
                station: widget.station,
                value: row['endUtc'],
                seedAtOpen: _periodBounds.pickerSeed,
                unavailableMessage: _endRequired ? null : endBlocker,
                error: _endRequired
                    ? endBlocker ??
                          (_canSetEnd
                              ? 'Choose an end time to complete this work.'
                              : 'End is read-only for this record.')
                    : null,
                onChanged: _canSetEnd && endBlocker == null
                    ? (value) => setState(() {
                        row['endUtc'] = value;
                        _endRequired = false;
                        error = null;
                      })
                    : null,
              ),
              WorkTextRow(
                label: 'Customer reference',
                value: row['customerReferenceNumber'],
                maxLength: 200,
                uppercase: true,
                onChanged: core
                    ? (value) => row['customerReferenceNumber'] = value
                    : null,
              ),
              WorkTextRow(
                label: 'Remarks',
                value: row['notes'],
                maxLength: 2000,
                multiline: true,
                onChanged: core ? (value) => row['notes'] = value : null,
              ),
            ],
          ),
          WorkSection(
            'Performed by',
            children: [
              for (final person in performers)
                ExpansionTile(
                  key: ValueKey(person['id']),
                  title: Text(
                    workText(person['fullName']) ??
                        workLabel(
                          context,
                          person['staffMemberId'] != null &&
                                  person['staffMemberId'] ==
                                      widget.flight['currentStaffMemberId']
                              ? 'Me'
                              : 'Employee',
                        ),
                  ),
                  leading: const Icon(Icons.person_outline_rounded),
                  initiallyExpanded: performers.length == 1,
                  subtitle: Text(
                    [
                      formatWorkTime(
                            context,
                            widget.station,
                            person['startUtc'],
                          ) ??
                          workLabel(context, 'Start needed'),
                      ?formatWorkTime(
                        context,
                        widget.station,
                        person['endUtc'],
                      ),
                    ].join(' · '),
                  ),
                  children: [
                    WorkOptionRow(
                      label: 'Employee',
                      catalog: 'staff-members',
                      catalogs: widget.catalogs,
                      selected: person['staffMemberId'],
                      currentName: workText(person['fullName']),
                      onChanged: core
                          ? (option) => setState(() {
                              person['staffMemberId'] = option?['id'];
                              person['fullName'] = option?['fullName'];
                            })
                          : null,
                    ),
                    WorkDateRow(
                      label: 'Performer start',
                      station: widget.station,
                      value: person['startUtc'],
                      seedAtOpen: _periodBounds.pickerSeed,
                      onChanged: core
                          ? (value) =>
                                setState(() => person['startUtc'] = value)
                          : null,
                    ),
                    WorkDateRow(
                      label: 'Performer end',
                      station: widget.station,
                      value: person['endUtc'],
                      seedAtOpen: () {
                        final start = workTime(person['startUtc']);
                        return _periodBounds
                            .within(start: start)
                            .pickerSeed(preferred: start);
                      },
                      onChanged:
                          core ||
                              (_canChangeOpenPeriods &&
                                  _openPerformerIds.contains(
                                    workText(person['id']),
                                  ))
                          ? (value) => setState(() {
                              person['endUtc'] = value;
                              error = null;
                            })
                          : null,
                    ),
                    if (widget.task)
                      WorkTextRow(
                        label: 'Performer remarks',
                        value: person['notes'],
                        maxLength: 2000,
                        multiline: true,
                        onChanged: core
                            ? (value) => person['notes'] = value
                            : null,
                      ),
                    if (core)
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          foregroundColor: Theme.of(context).colorScheme.error,
                        ),
                        onPressed: () =>
                            setState(() => performers.remove(person)),
                        child: Text(workLabel(context, 'Remove performer')),
                      ),
                  ],
                ),
              if (core) WorkActionRow('Add performer', onTap: _newPerformer),
              if (!core && performers.isEmpty)
                ListTile(
                  title: Text(workLabel(context, 'No performers added')),
                ),
            ],
          ),
          if (widget.task)
            for (final kind in workResourceKinds.keys)
              WorkResourcesSection(
                kind: kind,
                catalogs: widget.catalogs,
                station: widget.station,
                rows: workRows(row[kind]),
                parentStart: workTime(row['startUtc']),
                parentEnd: workTime(row['endUtc']),
                arrival: widget.arrival,
                departure: widget.departure,
                editable: core,
                calculationTypes: _resourceTypes[kind],
                endEditableIds: !core && _canChangeOpenPeriods
                    ? _openResourceIds(kind)
                    : const {},
                onChanged: (items) => setState(() {
                  row[kind] = items;
                  error = null;
                }),
              ),
          WorkSection(
            'Attachments',
            children: [
              for (final item in attachments) _attachmentRow(item),
              if (core)
                WorkActionRow(
                  'Add attachment',
                  icon: Icons.attach_file,
                  reason: attachments.length >= 10
                      ? 'Attachment limit reached'
                      : null,
                  onTap: !mediaBusy && attachments.length < 10 ? _attach : null,
                )
              else if (attachments.isEmpty)
                ListTile(title: Text(workLabel(context, 'No attachments'))),
            ],
          ),
        ],
      ),
    );
  }
}

class _WorkRecordSummary extends StatelessWidget {
  const _WorkRecordSummary({
    required this.title,
    required this.status,
    required this.icon,
  });

  final String title;
  final String status;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: ListTile(
          minTileHeight: 64,
          leading: Icon(icon, color: colors.onSurfaceVariant),
          title: Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: Text(workLabel(context, status)),
        ),
      ),
    );
  }
}

class _TaskTypeField extends StatelessWidget {
  const _TaskTypeField({required this.selection, required this.onChanged});

  final int selection;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final major = workLabel(context, 'Major');
    final minor = workLabel(context, 'Minor');
    final label = workLabel(context, 'Task type');
    final onChange = onChanged;
    if (onChange == null) {
      return ListTile(
        title: Text(label),
        subtitle: Text(selection == 0 ? major : minor),
      );
    }
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          Semantics(
            label: label,
            child: useAppleWorkWidgets(context)
                ? CupertinoSlidingSegmentedControl<int>(
                    groupValue: selection,
                    children: {
                      for (final (value, caption) in [(0, major), (1, minor)])
                        value: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Center(child: Text(caption)),
                        ),
                    },
                    onValueChanged: (value) {
                      if (value != null) onChange(value);
                    },
                  )
                : SegmentedButton<int>(
                    style: ButtonStyle(
                      minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
                      foregroundColor: WidgetStatePropertyAll(colors.onSurface),
                      backgroundColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? colors.surfaceContainerHighest
                            : colors.surface,
                      ),
                    ),
                    segments: [
                      ButtonSegment(value: 0, label: Text(major)),
                      ButtonSegment(value: 1, label: Text(minor)),
                    ],
                    selected: {selection},
                    onSelectionChanged: (value) => onChange(value.single),
                  ),
          ),
        ],
      ),
    );
  }
}

class _WorkTimeBounds {
  const _WorkTimeBounds({this.lower, this.upper});

  final DateTime? lower;
  final DateTime? upper;

  _WorkTimeBounds within({DateTime? start, DateTime? end}) => _WorkTimeBounds(
    lower: start != null && (lower == null || start.isAfter(lower!))
        ? start
        : lower,
    upper: end != null && (upper == null || end.isBefore(upper!)) ? end : upper,
  );

  DateTime pickerSeed({DateTime? preferred}) {
    final candidate = _wholeMinute(preferred ?? DateTime.now());
    final first = lower == null ? null : _firstWholeMinute(lower!);
    final last = upper == null ? null : _wholeMinute(upper!);
    // Keep the ordinary default if the existing bounds fit no whole minute.
    if (first != null && last != null && first.isAfter(last)) return candidate;
    if (first != null && candidate.isBefore(first)) return first;
    if (last != null && candidate.isAfter(last)) return last;
    return candidate;
  }

  DateTime _wholeMinute(DateTime instant) {
    final micros = instant.microsecondsSinceEpoch;
    return DateTime.fromMicrosecondsSinceEpoch(
      micros - micros % Duration.microsecondsPerMinute,
      isUtc: true,
    );
  }

  DateTime _firstWholeMinute(DateTime instant) {
    final minute = _wholeMinute(instant);
    return minute.isBefore(instant)
        ? minute.add(const Duration(minutes: 1))
        : minute;
  }
}

String? _resourceId(WorkJson? row) =>
    workText(row?['resourceId'])?.toLowerCase();

bool _isQuantityResource(WorkJson row, [Map<String, Object>? types]) {
  final type = row['calculationType'] ?? types?[_resourceId(row)];
  return switch (type?.toString().trim().toLowerCase()) {
    '0' || 'quantity' => true,
    '1' || 'duration' => false,
    _ => row['quantity'] != null,
  };
}

class WorkResourcesSection extends StatelessWidget {
  const WorkResourcesSection({
    super.key,
    required this.kind,
    required this.catalogs,
    required this.station,
    required this.rows,
    this.parentStart,
    this.parentEnd,
    this.arrival,
    this.departure,
    this.editable = true,
    this.calculationTypes,
    this.endEditableIds = const {},
    required this.onChanged,
  });
  final String kind;
  final WorkCatalogs catalogs;
  final tz.Location station;
  final List<WorkJson> rows;
  final DateTime? parentStart;
  final DateTime? parentEnd;
  final DateTime? arrival;
  final DateTime? departure;
  final bool editable;
  final Map<String, Object>? calculationTypes;
  final Set<String> endEditableIds;
  final ValueChanged<List<WorkJson>> onChanged;

  Future<void> _edit(BuildContext context, WorkJson? existing) async {
    final type = calculationTypes?[_resourceId(existing)];
    final row = await openWorkPage<WorkJson>(
      context,
      _WorkResourceEditor(
        kind: kind,
        catalogs: catalogs,
        station: station,
        initial: existing == null
            ? {'id': newWorkId()}
            : {
                ...existing,
                if (existing['calculationType'] == null && type != null)
                  'calculationType': type,
              },
        parentStart: parentStart,
        parentEnd: parentEnd,
        timeBounds: _WorkTimeBounds(
          lower: arrival,
          upper: departure,
        ).within(start: parentStart, end: parentEnd),
        closeOnly: !editable,
      ),
    );
    if (row == null || !context.mounted) return;
    onChanged(
      existing == null
          ? [...rows, row]
          : rows.map((item) => item == existing ? row : item).toList(),
    );
  }

  @override
  Widget build(BuildContext context) => WorkSection(
    workResourceKinds[kind]!,
    children: [
      for (final row in rows)
        ListTile(
          minTileHeight: 54,
          leading: Icon(switch (kind) {
            'tools' => Icons.build_outlined,
            'materials' => Icons.inventory_2_outlined,
            _ => Icons.handyman_outlined,
          }),
          title: Text(
            workText(row['name']) ?? workLabel(context, 'Recorded resource'),
          ),
          subtitle: Text(
            row['quantity'] != null
                ? '${workLabel(context, 'Quantity')} · ${row['quantity']}'
                : [
                    formatWorkTime(context, station, row['startUtc']) ??
                        workLabel(context, 'Start needed'),
                    ?formatWorkTime(context, station, row['endUtc']),
                  ].join(' · '),
          ),
          onTap: editable || endEditableIds.contains(workText(row['id']))
              ? () => _edit(context, row)
              : null,
          trailing: editable
              ? IconButton(
                  tooltip:
                      '${workLabel(context, 'Remove')} ${workText(row['name']) ?? workLabel(context, 'Resource')}',
                  color: Theme.of(context).colorScheme.error,
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: () =>
                      onChanged(rows.where((item) => item != row).toList()),
                  icon: const Icon(Icons.remove_circle_outline),
                )
              : endEditableIds.contains(workText(row['id']))
              ? const Icon(Icons.chevron_right)
              : null,
        ),
      if (editable)
        WorkActionRow('Add resource', onTap: () => _edit(context, null))
      else if (rows.isEmpty)
        ListTile(title: Text(workLabel(context, 'No resources recorded'))),
    ],
  );
}

class _WorkResourceEditor extends StatefulWidget {
  const _WorkResourceEditor({
    required this.kind,
    required this.catalogs,
    required this.station,
    required this.initial,
    required this.parentStart,
    required this.parentEnd,
    required this.timeBounds,
    required this.closeOnly,
  });
  final String kind;
  final WorkCatalogs catalogs;
  final tz.Location station;
  final WorkJson initial;
  final DateTime? parentStart;
  final DateTime? parentEnd;
  final _WorkTimeBounds timeBounds;
  final bool closeOnly;

  @override
  State<_WorkResourceEditor> createState() => _WorkResourceEditorState();
}

class _WorkResourceEditorState extends State<_WorkResourceEditor> {
  late final WorkJson row = Map.of(widget.initial);
  String? error;
  bool get quantity => _isQuantityResource(row);

  @override
  Widget build(BuildContext context) => WorkFormScaffold(
    title: workResourceKinds[widget.kind]!,
    onSubmit: () {
      final issue = validateWorkResource(
        row,
        parentStart: widget.parentStart,
        parentEnd: widget.parentEnd,
        close: widget.closeOnly || widget.parentEnd != null,
      );
      if (issue == null) {
        Navigator.pop(context, row);
      } else {
        setState(() => error = issue);
      }
    },
    submitLabel: 'Done',
    body: WorkFormBody(
      error: error,
      children: [
        WorkSection(
          'Resource details',
          children: [
            WorkOptionRow(
              label: 'Resource',
              catalog: workResourceCatalogs[widget.kind]!,
              catalogs: widget.catalogs,
              selected: row['resourceId'],
              currentName: workText(row['name']),
              onChanged: widget.closeOnly
                  ? null
                  : (option) => setState(() {
                      row['resourceId'] = option?['id'];
                      row['name'] = option?['name'];
                      row['calculationType'] = option?['calculationType'];
                      row['quantity'] = null;
                      if (quantity) {
                        row['quantity'] = '1';
                        row['startUtc'] = null;
                        row['endUtc'] = null;
                      } else {
                        row['startUtc'] ??= widget.parentStart
                            ?.toIso8601String();
                      }
                    }),
            ),
            if (row['resourceId'] != null)
              if (quantity)
                WorkTextRow(
                  key: ValueKey(row['resourceId']),
                  label: 'Quantity',
                  number: true,
                  value: row['quantity']?.toString(),
                  maxLength: 19,
                  onChanged: (value) {
                    row['quantity'] = value;
                    if (value != null && validWorkQuantity(value)) {
                      row['startUtc'] = null;
                      row['endUtc'] = null;
                    }
                  },
                )
              else ...[
                WorkDateRow(
                  label: 'Start',
                  station: widget.station,
                  value: row['startUtc'],
                  seedAtOpen: widget.timeBounds.pickerSeed,
                  onChanged: widget.closeOnly
                      ? null
                      : (value) => setState(() => row['startUtc'] = value),
                ),
                WorkDateRow(
                  label: 'End',
                  station: widget.station,
                  value: row['endUtc'],
                  seedAtOpen: () {
                    final start = workTime(row['startUtc']);
                    return widget.timeBounds
                        .within(start: start)
                        .pickerSeed(preferred: start);
                  },
                  onChanged: (value) => setState(() {
                    row['endUtc'] = value;
                    error = null;
                  }),
                ),
              ],
            WorkTextRow(
              label: 'Remarks',
              value: row['notes'],
              maxLength: 2000,
              multiline: true,
              onChanged: widget.closeOnly
                  ? null
                  : (value) => row['notes'] = value,
            ),
          ],
        ),
      ],
    ),
  );
}
