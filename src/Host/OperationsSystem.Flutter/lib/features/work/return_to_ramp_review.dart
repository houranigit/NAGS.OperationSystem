part of 'work_record_review.dart';

/// Proposes a complete RTR request for an existing, authorized occurrence.
/// [base] is the recorded occurrence captured at the original Save, [saved]
/// is the retained full request, and [recorded] is the current occurrence.
/// Both result fields are null when the recorded occurrence already matches.
/// [preferRecorded] drops overlapping edits while preserving independent ones.
({WorkJson? body, WorkRecordReviewProblem? problem}) mergeReturnToRampReview({
  required String occurrenceId,
  required WorkJson base,
  required WorkJson saved,
  required WorkJson recorded,
  bool preferSaved = false,
  bool preferRecorded = false,
  bool allowChangedDeletion = false,
}) {
  try {
    if (preferRecorded && (preferSaved || allowChangedDeletion)) {
      throw WorkRecordReviewProblem.invalidInput;
    }
    final id = _id(occurrenceId);
    final sequence = base['sequence'];
    if (id == null ||
        _id(base['id']) != id ||
        _id(recorded['id']) != id ||
        sequence is! int ||
        sequence < 1 ||
        recorded['sequence'] != sequence) {
      throw WorkRecordReviewProblem.identityConflict;
    }
    final original = _recordedReturnActuals(base);
    final current = _recordedReturnActuals(recorded);
    final savedArrival = _returnActual(saved['arrival'], 'arrivedAtUtc');
    final savedDeparture = saved['departure'] == null
        ? null
        : _returnActual(saved['departure'], 'departedAtUtc');
    final signature = _savedReturnSignature(asWorkJson(saved['departure']));
    final arrival = _mergeFields(
      original.arrival,
      savedArrival,
      current.arrival,
      skip: const {},
      legacy: false,
      preferSaved: preferSaved,
      preferRecorded: preferRecorded,
    );
    final departure = _mergeReturnDeparture(
      base: original.departure,
      saved: savedDeparture,
      recorded: current.departure,
      originalSignature: original.signature,
      recordedSignature: current.signature,
      savedSignature: signature,
      preferSaved: preferSaved,
      preferRecorded: preferRecorded,
      allowChangedDeletion: allowChangedDeletion,
    );
    if (departure != null &&
        _ticks(departure['departedAtUtc'])! <
            _ticks(arrival['arrivedAtUtc'])!) {
      throw WorkRecordReviewProblem.concurrentEdit;
    }
    final services = _mergeReturnRows(
      base['services'],
      saved['services'],
      recorded['services'],
      task: false,
      preferSaved: preferSaved,
      preferRecorded: preferRecorded,
      allowChangedDeletion: allowChangedDeletion,
    );
    final tasks = _mergeReturnRows(
      base['tasks'],
      saved['tasks'],
      recorded['tasks'],
      task: true,
      preferSaved: preferSaved,
      preferRecorded: preferRecorded,
      allowChangedDeletion: allowChangedDeletion,
    );
    if (services.rows.length + tasks.rows.length > 100) {
      throw WorkRecordReviewProblem.invalidInput;
    }
    if (_sameFields(arrival, current.arrival) &&
        _sameReturnActual(departure, current.departure) &&
        !services.changed &&
        !tasks.changed) {
      return (body: null, problem: null);
    }
    return (
      body: {
        'arrival': arrival,
        'departure': departure,
        'services': services.rows,
        'tasks': tasks.rows,
      },
      problem: null,
    );
  } on WorkRecordReviewProblem catch (problem) {
    return (body: null, problem: problem);
  }
}

({WorkJson arrival, WorkJson? departure, WorkJson signature})
_recordedReturnActuals(WorkJson occurrence) {
  final open = occurrence['isOpen'];
  final hasSignature = occurrence['hasSignature'];
  final depart = occurrence['departedAtUtc'];
  final signed = occurrence['signatureSignedAtUtc'];
  if (open is! bool ||
      open != (depart == null) ||
      hasSignature is! bool ||
      (hasSignature && (open || _ticks(signed) == null)) ||
      (!hasSignature && signed != null)) {
    throw WorkRecordReviewProblem.invalidInput;
  }
  return (
    arrival: _returnActual({
      'arrivedAtUtc': occurrence['arrivedAtUtc'],
      'remarks': occurrence['arrivalRemarks'],
    }, 'arrivedAtUtc'),
    departure: open
        ? null
        : _returnActual({
            'departedAtUtc': depart,
            'remarks': occurrence['departureRemarks'],
          }, 'departedAtUtc'),
    signature: {'hasSignature': hasSignature, 'signatureSignedAtUtc': signed},
  );
}

WorkJson _returnActual(Object? source, String timeKey) {
  final actual = asWorkJson(source);
  if (actual == null ||
      _ticks(actual[timeKey]) == null ||
      (actual['remarks'] != null && actual['remarks'] is! String)) {
    throw WorkRecordReviewProblem.invalidInput;
  }
  return {timeKey: actual[timeKey], 'remarks': workText(actual['remarks'])};
}

WorkJson? _savedReturnSignature(WorkJson? departure) {
  final content = departure?['signatureContent'];
  final remove = departure?['removeSignature'];
  final signed = departure?['signatureSignedAtUtc'];
  if ((remove != null && remove is! bool) ||
      (content == null && signed != null)) {
    throw WorkRecordReviewProblem.invalidInput;
  }
  if (content == null) return remove == true ? {'removeSignature': true} : null;
  if (workText(content) == null || remove == true || _ticks(signed) == null) {
    throw WorkRecordReviewProblem.invalidInput;
  }
  return {
    'signatureContent': content,
    'signatureSignedAtUtc': signed,
    'signatureFileName': 'signature.png',
    'signatureContentType': 'image/png',
  };
}

bool _sameReturnActual(WorkJson? first, WorkJson? second) =>
    first == null || second == null
    ? first == null && second == null
    : _sameFields(first, second);

WorkJson? _mergeReturnDeparture({
  required WorkJson? base,
  required WorkJson? saved,
  required WorkJson? recorded,
  required WorkJson originalSignature,
  required WorkJson recordedSignature,
  required WorkJson? savedSignature,
  required bool preferSaved,
  required bool preferRecorded,
  required bool allowChangedDeletion,
}) {
  final signatureChanged = !_sameFields(originalSignature, recordedSignature);
  final removesSignature = savedSignature?['removeSignature'] == true;
  if (saved == null) {
    if (base == null) return recorded;
    if (recorded != null &&
        !allowChangedDeletion &&
        (!_sameFields(base, recorded) || signatureChanged)) {
      if (preferRecorded) return recorded;
      throw WorkRecordReviewProblem.changedDeletion;
    }
    return null;
  }
  if (recorded == null && base != null) {
    if (_sameFields(saved, base) &&
        (savedSignature == null || removesSignature)) {
      return null;
    }
    if (preferRecorded) return null;
    if (!preferSaved) throw WorkRecordReviewProblem.concurrentEdit;
  }
  final departure = recorded == null
      ? {...saved}
      : _mergeFields(
          base ?? const {},
          saved,
          recorded,
          skip: const {},
          legacy: false,
          preferSaved: preferSaved,
          preferRecorded: preferRecorded,
        );
  if (savedSignature != null &&
      (!removesSignature || recordedSignature['hasSignature'] == true)) {
    if (signatureChanged && !preferSaved) {
      if (preferRecorded) return departure;
      throw WorkRecordReviewProblem.concurrentEdit;
    }
    departure.addAll(savedSignature);
  }
  return departure;
}

/// Normalizes the required whole collections. Missing lists never mean delete.
Map<String, WorkJson> _returnRows(
  Object? source, {
  required bool task,
  required bool recorded,
}) {
  if (source is! List) throw WorkRecordReviewProblem.invalidInput;
  final records = <String, WorkJson>{};
  for (final raw in source) {
    final row = asWorkJson(raw);
    final recordId = row?[recorded ? 'id' : 'recordId'];
    final id = _id(recordId);
    final input = recorded ? row : asWorkJson(row?['input']);
    if (id == null || records.containsKey(id) || input == null) {
      throw WorkRecordReviewProblem.invalidInput;
    }
    records[id] = {
      'id': recordId,
      ..._project(input, task, recorded: recorded, useStableChildIds: true),
    };
  }
  return records;
}

({List<WorkJson> rows, bool changed}) _mergeReturnRows(
  Object? originalRows,
  Object? savedRows,
  Object? recordedRows, {
  required bool task,
  required bool preferSaved,
  required bool preferRecorded,
  required bool allowChangedDeletion,
}) {
  final original = _returnRows(originalRows, task: task, recorded: true);
  final saved = _returnRows(savedRows, task: task, recorded: false);
  final recorded = _returnRows(recordedRows, task: task, recorded: true);
  // A child belongs to its original work record even if a whole-list edit
  // omits that record. An omitted attachment list still retains its live IDs.
  for (final key in _lists(task)) {
    final owners = <String, String>{};
    for (final collection in [original, saved, recorded]) {
      for (final MapEntry(key: recordId, value: row) in collection.entries) {
        for (final id in _indexed(
          row[key],
          key,
          useStableChildIds: true,
        ).keys) {
          if (owners.putIfAbsent(id, () => recordId) != recordId) {
            throw WorkRecordReviewProblem.identityConflict;
          }
        }
      }
    }
  }
  final result = <String, WorkJson>{
    for (final MapEntry(key: id, value: row) in recorded.entries)
      id: {'recordId': row['id'], 'input': workRecordInput(row, task: task)},
  };
  var changed = false;
  for (final id in {...original.keys, ...saved.keys}) {
    final base = original[id];
    final desired = saved[id];
    final live = recorded[id];
    if (base != null &&
        live == null &&
        desired != null &&
        _sameRecord(
          desired,
          base,
          task,
          compareUploadedAt: false,
          useStableChildIds: true,
        ) &&
        !_hasAttachmentContent(desired)) {
      continue;
    }
    final merge = mergeWorkRecordReview(
      task: task,
      change: {'recordId': (live ?? desired ?? base)!['id'], 'input': desired},
      base: base,
      recorded: live,
      preferSaved: preferSaved,
      preferRecorded: preferRecorded,
      allowChangedDeletion: allowChangedDeletion,
      useStableChildIds: true,
    );
    if (merge.problem case final problem?) throw problem;
    final edit = merge.change;
    if (edit == null) continue;
    changed = true;
    if (edit['input'] == null) {
      result.remove(id);
    } else {
      result[id] = edit;
    }
  }
  return (rows: result.values.toList(), changed: changed);
}
