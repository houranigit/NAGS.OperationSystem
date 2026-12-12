import 'work_rules.dart';

part 'return_to_ramp_review.dart';

enum WorkRecordReviewProblem {
  invalidInput,
  missingTarget,
  identityConflict,
  concurrentEdit,
  changedDeletion,
  unavailableAttachment,
}

const _attachments = 'attachments';
const _usage = {'quantity', 'startUtc', 'endUtc'};
const _identities = {
  'performers': 'staffMemberId',
  'tools': 'resourceId',
  'materials': 'resourceId',
  'generalSupports': 'resourceId',
};

Iterable<String> _lists(bool task) sync* {
  yield 'performers';
  if (task) yield* workResourceKinds.keys;
  yield _attachments;
}

/// Stages one identified saved change against an authorized live record.
/// A null base represents a known create. Select [legacy] explicitly for an
/// update whose base was never captured. A null change with no problem means
/// the authorized record already reflects the requested result.
({WorkJson? change, WorkRecordReviewProblem? problem}) mergeWorkRecordReview({
  required bool task,
  required WorkJson change,
  required WorkJson? base,
  required WorkJson? recorded,
  bool legacy = false,
  bool preferSaved = false,
  bool preferRecorded = false,
  bool allowChangedDeletion = false,
  bool useStableChildIds = false,
}) {
  try {
    final target = _id(change['recordId']);
    final input = asWorkJson(change['input']);
    if ((preferRecorded && (preferSaved || allowChangedDeletion)) ||
        target == null ||
        !change.containsKey('input') ||
        (change['input'] != null && input == null)) {
      throw WorkRecordReviewProblem.invalidInput;
    }
    if (base != null && _id(base['id']) != target ||
        recorded != null && _id(recorded['id']) != target) {
      throw WorkRecordReviewProblem.identityConflict;
    }

    final prior = base == null
        ? null
        : _project(
            base,
            task,
            recorded: true,
            useStableChildIds: useStableChildIds,
          );
    final live = recorded == null
        ? null
        : _project(
            recorded,
            task,
            recorded: true,
            useStableChildIds: useStableChildIds,
          );
    if (input == null) {
      if (live == null) return (change: null, problem: null);
      if (!allowChangedDeletion &&
          (prior == null ||
              !_sameRecord(
                prior,
                live,
                task,
                useStableChildIds: useStableChildIds,
              ))) {
        if (preferRecorded) return (change: null, problem: null);
        throw WorkRecordReviewProblem.changedDeletion;
      }
      return (
        change: {'recordId': recorded!['id'], 'input': null},
        problem: null,
      );
    }

    if (live == null && (prior != null || legacy)) {
      if (preferRecorded && prior != null) {
        return (change: null, problem: null);
      }
      throw WorkRecordReviewProblem.missingTarget;
    }
    final saved = _project(
      input,
      task,
      sparse: legacy,
      useStableChildIds: useStableChildIds,
    );
    if (live == null) {
      _requireAttachmentContent(saved);
      return (
        change: {'recordId': change['recordId'], 'input': saved},
        problem: null,
      );
    }
    if (prior == null && !legacy) {
      if (!_sameRecord(
            saved,
            live,
            task,
            compareUploadedAt: false,
            useStableChildIds: useStableChildIds,
          ) ||
          _hasAttachmentContent(saved)) {
        throw WorkRecordReviewProblem.identityConflict;
      }
      return (change: null, problem: null);
    }

    final proposal = _mergeFields(
      prior ?? const {},
      saved,
      live,
      skip: _lists(task).toSet(),
      legacy: legacy,
      preferSaved: preferSaved,
      preferRecorded: preferRecorded,
    );
    for (final key in _lists(task)) {
      if (key == _attachments && !saved.containsKey(key)) continue;
      final rows = _mergeList(
        key,
        _indexed(prior?[key], key, useStableChildIds: useStableChildIds),
        _indexed(
          saved[key],
          key,
          sparse: legacy,
          useStableChildIds: useStableChildIds,
        ),
        _indexed(live[key], key, useStableChildIds: useStableChildIds),
        legacy: legacy,
        preferSaved: preferSaved,
        preferRecorded: preferRecorded,
        allowChangedDeletion: allowChangedDeletion,
        useStableChildIds: useStableChildIds,
      );
      if (key != _attachments ||
          !_sameList(
            rows,
            _indexed(live[key], key, useStableChildIds: useStableChildIds),
            compareUploadedAt: false,
          ) ||
          rows.values.any((row) => workText(row['content']) != null)) {
        proposal[key] = rows.values.toList();
      }
    }
    final merged = workRecordInput(
      proposal,
      task: task,
      preserveAttachments: proposal.containsKey(_attachments),
    );
    if (_sameRecord(
          merged,
          live,
          task,
          compareUploadedAt: false,
          useStableChildIds: useStableChildIds,
        ) &&
        !_hasAttachmentContent(merged)) {
      return (change: null, problem: null);
    }
    return (
      change: {'recordId': recorded!['id'], 'input': merged},
      problem: null,
    );
  } on WorkRecordReviewProblem catch (problem) {
    return (change: null, problem: problem);
  }
}

/// The caller checks the current permission flags and submitted row version.
/// Search close-only allows filling missing child Ends while closing an open
/// parent. An End-only grant otherwise permits changing only the parent End.
bool isWorkRecordCompletion({
  required bool task,
  required WorkJson recorded,
  required WorkJson input,
  required bool closeOnly,
}) {
  try {
    final current = _project(recorded, task, recorded: true);
    final desired = _project(input, task);
    if (closeOnly &&
        (current['endUtc'] != null || workTime(desired['endUtc']) == null)) {
      return false;
    }
    if (!_sameFields(current, desired, skip: {..._lists(task), 'endUtc'})) {
      return false;
    }
    for (final key in _lists(task)) {
      if (key == _attachments && !desired.containsKey(key)) continue;
      final before = _indexed(current[key], key);
      final after = _indexed(desired[key], key);
      if (key == _attachments || !closeOnly) {
        if (!_sameList(before, after, compareUploadedAt: false) ||
            key == _attachments && _hasAttachmentContent(desired)) {
          return false;
        }
        continue;
      }
      if (before.length != after.length) return false;
      for (final id in before.keys) {
        final old = before[id]!;
        final next = after[id];
        if (next == null || !_sameFields(old, next, skip: {'endUtc'})) {
          return false;
        }
        if (old['quantity'] != null || old['endUtc'] != null) {
          if (!_sameValue('endUtc', old['endUtc'], next['endUtc'])) {
            return false;
          }
        } else if (workTime(next['endUtc']) == null) {
          return false;
        }
      }
    }
    return true;
  } on WorkRecordReviewProblem {
    return false;
  }
}

WorkJson _project(
  WorkJson row,
  bool task, {
  bool recorded = false,
  bool sparse = false,
  bool useStableChildIds = false,
}) {
  if (!sparse &&
      (workTime(row['startUtc']) == null ||
          (row['endUtc'] != null && workTime(row['endUtc']) == null) ||
          (task ? row['taskType'] is! int : _id(row['serviceId']) == null))) {
    throw WorkRecordReviewProblem.invalidInput;
  }
  for (final key in _lists(task)) {
    if (row[key] == null && (sparse || key == _attachments && !recorded)) {
      continue;
    }
    if (row[key] is! List) throw WorkRecordReviewProblem.invalidInput;
    _indexed(
      row[key],
      key,
      sparse: sparse,
      useStableChildIds: useStableChildIds,
    );
  }
  final result = workRecordInput(
    row,
    task: task,
    preserveAttachments: row[_attachments] is List,
  );
  if (recorded) {
    result[_attachments] = [
      for (final media in workRows(row[_attachments]))
        {
          'id': media['id'],
          'kind': media['kind'],
          'fileName': media['fileName'],
          'contentType': media['contentType'],
          'uploadedAtUtc': media['uploadedAtUtc'],
        },
    ];
  } else if (row[_attachments] == null) {
    result.remove(_attachments);
  }
  return result;
}

Map<String, WorkJson> _indexed(
  Object? source,
  String key, {
  bool sparse = false,
  bool useStableChildIds = false,
}) {
  final rows = <String, WorkJson>{};
  final identities = <String>{};
  final identityField = _identities[key];
  for (final item in source as List? ?? const []) {
    final row = asWorkJson(item);
    final id = _id(row?['id']);
    if (row == null || id == null || rows.containsKey(id)) {
      throw WorkRecordReviewProblem.invalidInput;
    }
    if (identityField != null) {
      final identity = _id(row[identityField]);
      if (identity == null
          ? !sparse
          : (key != 'performers' || !useStableChildIds) &&
                !identities.add(identity)) {
        throw WorkRecordReviewProblem.identityConflict;
      }
    } else if (row['kind'] is! int ||
        workText(row['fileName']) == null ||
        workText(row['contentType']) == null) {
      throw WorkRecordReviewProblem.invalidInput;
    }
    rows[id] = row;
  }
  return rows;
}

Map<String, WorkJson> _mergeList(
  String key,
  Map<String, WorkJson> base,
  Map<String, WorkJson> saved,
  Map<String, WorkJson> live, {
  required bool legacy,
  required bool preferSaved,
  required bool preferRecorded,
  required bool allowChangedDeletion,
  required bool useStableChildIds,
}) {
  final result = {...live};
  if (!legacy) {
    for (final id in base.keys.where((id) => !saved.containsKey(id))) {
      final current = live[id];
      if (current != null &&
          !allowChangedDeletion &&
          !_sameFields(base[id]!, current)) {
        if (preferRecorded) continue;
        throw WorkRecordReviewProblem.changedDeletion;
      }
      result.remove(id);
    }
  }

  final identityField = useStableChildIds ? null : _identities[key];
  for (final MapEntry(key: id, value: desired) in saved.entries) {
    final old = base[id];
    final recorded = result[id];
    final semantic = identityField == null ? null : _id(desired[identityField]);
    final matching = semantic == null
        ? null
        : result.entries
              .where((entry) => _id(entry.value[identityField]) == semantic)
              .firstOrNull;

    // Published media cannot be replaced in place. Keep the server reference.
    if (key == _attachments) {
      if (useStableChildIds &&
          ((recorded != null || old != null) && desired['content'] != null ||
              old != null &&
                  !_sameFields(
                    desired,
                    old,
                    skip: {'content', 'uploadedAtUtc'},
                  ))) {
        throw WorkRecordReviewProblem.identityConflict;
      }
      if (recorded != null &&
          old == null &&
          !legacy &&
          !_sameFields(desired, recorded, skip: {'content', 'uploadedAtUtc'})) {
        throw WorkRecordReviewProblem.identityConflict;
      }
      if (recorded != null || old != null) continue;
      if (workText(desired['content']) == null) {
        throw WorkRecordReviewProblem.unavailableAttachment;
      }
      result[id] = desired;
      continue;
    }

    if (legacy) {
      if (recorded != null && matching != null && matching.key != id) {
        throw WorkRecordReviewProblem.identityConflict;
      }
      final actualId = matching?.key ?? id;
      final current = result[actualId];
      result[actualId] = current == null
          ? desired
          : _mergeChild(
              const {},
              desired,
              current,
              legacy: true,
              preferSaved: true,
              preferRecorded: false,
              useStableChildIds: useStableChildIds,
            );
      continue;
    }

    if (old == null) {
      final existing = recorded ?? matching?.value;
      if (existing == null) {
        result[id] = desired;
      } else if (!_sameFields(desired, existing, skip: {'id'})) {
        throw WorkRecordReviewProblem.identityConflict;
      }
    } else if (recorded != null) {
      result[id] = _mergeChild(
        old,
        desired,
        recorded,
        legacy: false,
        preferSaved: preferSaved,
        preferRecorded: preferRecorded,
        useStableChildIds: useStableChildIds,
      );
    } else if (!preferRecorded && !_sameFields(old, desired)) {
      throw WorkRecordReviewProblem.missingTarget;
    }
  }
  return _indexed(
    result.values.toList(),
    key,
    useStableChildIds: useStableChildIds,
  );
}

WorkJson _mergeChild(
  WorkJson base,
  WorkJson saved,
  WorkJson live, {
  required bool legacy,
  required bool preferSaved,
  required bool preferRecorded,
  required bool useStableChildIds,
}) {
  final modeChanged =
      useStableChildIds &&
      base.containsKey('resourceId') &&
      [saved, live].any(
        (row) =>
            !_sameValue('resourceId', row['resourceId'], base['resourceId']) ||
            (row['quantity'] != null) != (base['quantity'] != null),
      );
  const usageFields = {'resourceId', ..._usage};
  final merged = _mergeFields(
    base,
    saved,
    live,
    skip: {'id', if (modeChanged) ...usageFields},
    legacy: legacy,
    preferSaved: preferSaved,
    preferRecorded: preferRecorded,
  );
  merged['id'] = live['id'];
  if (modeChanged) {
    WorkJson usage(WorkJson row) => {
      for (final field in usageFields) field: row[field],
    };
    final originalUsage = usage(base);
    final savedUsage = usage(saved);
    final liveUsage = usage(live);
    final savedChanged = !_sameFields(originalUsage, savedUsage);
    final concurrent =
        savedChanged &&
        !_sameFields(originalUsage, liveUsage) &&
        !_sameFields(savedUsage, liveUsage);
    if (concurrent && !preferSaved && !preferRecorded) {
      throw WorkRecordReviewProblem.concurrentEdit;
    }
    merged.addAll(
      savedChanged && !(concurrent && preferRecorded) ? savedUsage : liveUsage,
    );
  } else if (merged['resourceId'] != null && legacy) {
    if (workText(saved['quantity']?.toString()) != null) {
      merged['startUtc'] = merged['endUtc'] = null;
    } else if (workText(saved['startUtc']) != null ||
        workText(saved['endUtc']) != null) {
      merged['quantity'] = null;
    }
  } else if (merged['quantity'] != null &&
      (merged['startUtc'] != null || merged['endUtc'] != null)) {
    if (!preferSaved && !preferRecorded) {
      throw WorkRecordReviewProblem.concurrentEdit;
    }
    final preferred = preferSaved ? saved : live;
    for (final key in _usage) {
      merged[key] = preferred[key];
    }
  }
  return merged;
}

WorkJson _mergeFields(
  WorkJson base,
  WorkJson saved,
  WorkJson live, {
  required Set<String> skip,
  required bool legacy,
  required bool preferSaved,
  bool preferRecorded = false,
}) {
  final merged = {
    for (final entry in live.entries)
      if (!skip.contains(entry.key)) entry.key: entry.value,
  };
  for (final MapEntry(key: key, value: local) in saved.entries) {
    if (skip.contains(key)) continue;
    if (legacy) {
      if (local == null ||
          local is String && workText(local) == null ||
          key == 'taskType' && local == -1) {
        continue;
      }
    } else {
      if (_sameValue(key, local, base[key])) continue;
      if (!preferSaved &&
          !_sameValue(key, live[key], base[key]) &&
          !_sameValue(key, local, live[key])) {
        if (preferRecorded) continue;
        throw WorkRecordReviewProblem.concurrentEdit;
      }
    }
    merged[key] = local;
  }
  return merged;
}

bool _sameRecord(
  WorkJson first,
  WorkJson second,
  bool task, {
  bool compareUploadedAt = true,
  bool useStableChildIds = false,
}) {
  if (!_sameFields(first, second, skip: _lists(task).toSet())) return false;
  for (final key in _lists(task)) {
    if (key == _attachments && !first.containsKey(key)) continue;
    if (!_sameList(
      _indexed(first[key], key, useStableChildIds: useStableChildIds),
      _indexed(second[key], key, useStableChildIds: useStableChildIds),
      compareUploadedAt: compareUploadedAt,
    )) {
      return false;
    }
  }
  return true;
}

bool _sameList(
  Map<String, WorkJson> first,
  Map<String, WorkJson> second, {
  required bool compareUploadedAt,
}) =>
    first.length == second.length &&
    first.entries.every((entry) {
      final other = second[entry.key];
      return other != null &&
          _sameFields(
            entry.value,
            other,
            skip: {'content', if (!compareUploadedAt) 'uploadedAtUtc'},
          );
    });

bool _sameFields(
  WorkJson first,
  WorkJson second, {
  Set<String> skip = const {},
}) => {...first.keys, ...second.keys}.every(
  (key) => skip.contains(key) || _sameValue(key, first[key], second[key]),
);

bool _sameValue(String key, Object? first, Object? second) {
  if (first == second) return true;
  if (key == 'id' || key.endsWith('Id')) return _id(first) == _id(second);
  if (key.endsWith('Utc')) {
    final left = _ticks(first);
    return left != null && left == _ticks(second);
  }
  if (key == 'quantity') return _quantity(first) == _quantity(second);
  if (key == 'contentType') return _id(first) == _id(second);
  if (first is String || second is String) {
    return workText(first) == workText(second);
  }
  return false;
}

String? _id(Object? value) => workText(value)?.toLowerCase();

int? _ticks(Object? value) {
  final instant = workTime(value);
  if (value is! String || instant == null) return null;
  // Server timestamps can represent one digit beyond Dart's microseconds.
  final fraction = RegExp(r'\.\d{6}(\d)').firstMatch(value)?.group(1);
  return instant.microsecondsSinceEpoch * 10 +
      (int.tryParse(fraction ?? '') ?? 0);
}

String? _quantity(Object? value) {
  final parts = value?.toString().trim().split('.');
  if (parts == null) return null;
  if (parts.length > 2) return value.toString();
  final whole = parts.first.replaceFirst(RegExp(r'^0+(?=\d)'), '');
  final decimal = parts.length == 2
      ? parts.last.replaceFirst(RegExp(r'0+$'), '')
      : '';
  return decimal.isEmpty ? whole : '$whole.$decimal';
}

bool _hasAttachmentContent(WorkJson input) =>
    workRows(input[_attachments]).any((row) => row['content'] != null);

void _requireAttachmentContent(WorkJson input) {
  if (workRows(input[_attachments])
      .any((row) => workText(row['content']) == null)) {
    throw WorkRecordReviewProblem.unavailableAttachment;
  }
}
