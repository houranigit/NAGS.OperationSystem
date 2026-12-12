import 'dart:convert';
import 'dart:math';

import 'package:timezone/timezone.dart' as tz;

typedef WorkJson = Map<String, dynamic>;

const adHocContextPath = '/api/v1/operations/flights/mobile/adhoc/context';
const adHocTypeId = '30000000-0000-0000-0000-000000000001';
const unknownCustomerId = '50000000-0000-0000-0000-000000000001';
const unknownServiceId = '40000000-0000-0000-0000-000000000003';
const workResourceKinds = {
  'tools': 'Tools',
  'materials': 'Materials',
  'generalSupports': 'General support',
};
const workResourceCatalogs = {
  'tools': 'tools',
  'materials': 'materials',
  'generalSupports': 'general-supports',
};
const unknownResourceIds = {
  '60000000-0000-0000-0000-000000000001',
  '70000000-0000-0000-0000-000000000001',
  '80000000-0000-0000-0000-000000000001',
};

WorkJson? asWorkJson(Object? value) =>
    value is Map<String, dynamic> ? value : null;

List<WorkJson> workRows(Object? value) =>
    value is List ? value.whereType<WorkJson>().toList() : [];

String? workText(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

DateTime? workTime(Object? value) {
  final text = workText(value);
  if (text == null) return null;
  final time = DateTime.tryParse(text);
  return time != null && time.isUtc && time.year > 1 && time.year <= 9999
      ? time
      : null;
}

bool workFlag(WorkJson row, String key) => row[key] == true;

bool validWorkVersion(Object? value) {
  try {
    return value is String && base64Decode(value).length == 8;
  } on FormatException {
    return false;
  }
}

String newWorkId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

tz.Location? workLocation(WorkJson flight) {
  final name = workText(flight['stationTimeZoneId']);
  if (name == null) return null;
  try {
    return tz.getLocation(name);
  } on tz.LocationNotFoundException {
    return null;
  }
}

/// Retains an original instant during the repeated hour. New ambiguous or
/// nonexistent local times must be resolved before recording.
DateTime? stationTimeToUtc(
  tz.Location location,
  DateTime wall, {
  DateTime? original,
}) {
  bool sameWall(DateTime instant) {
    final local = tz.TZDateTime.from(instant, location);
    return local.year == wall.year &&
        local.month == wall.month &&
        local.day == wall.day &&
        local.hour == wall.hour &&
        local.minute == wall.minute;
  }

  if (original != null && sameWall(original)) return original.toUtc();

  final minute = DateTime.utc(
    wall.year,
    wall.month,
    wall.day,
    wall.hour,
    wall.minute,
  );
  final candidates = <DateTime>{};
  for (final offset in location.zones.map((zone) => zone.offset).toSet()) {
    final candidate = minute.subtract(offset);
    if (sameWall(candidate)) candidates.add(candidate);
  }
  return candidates.length == 1 ? candidates.single : null;
}

bool flightLocked(WorkJson flight) =>
    const {'Approved', 'PendingRtr'}.contains(flight['approvalStatus']);

bool flightIsAdHoc(WorkJson flight) =>
    flight['isAdHocFlight'] == true || flight['operationTypeId'] == adHocTypeId;

bool ownWorkReport(WorkJson flight, WorkJson report) {
  final staff = workText(flight['currentStaffMemberId'])?.toLowerCase();
  return staff != null &&
      workText(asWorkJson(report['submittedByEmployee'])?['staffMemberId'])
              ?.toLowerCase() ==
          staff;
}

WorkJson? ownCancellationReport(WorkJson flight) {
  for (final report in workRows(flight['cancellationSubmissions'])) {
    if (ownWorkReport(flight, report)) return report;
  }
  return null;
}

bool hasOwnActuals(WorkJson flight) => [
  ...workRows(flight['arrivalSubmissions']),
  ...workRows(flight['departureSubmissions']),
].any((report) => ownWorkReport(flight, report));

bool hasOwnCancellation(WorkJson flight) =>
    ownCancellationReport(flight) != null ||
    (flight['hasCancellationSubmission'] == true &&
        workRows(flight['cancellationSubmissions']).isEmpty);

WorkJson? preferredReport(WorkJson flight, String key) {
  final reports = workRows(flight[key]);
  return reports.where((report) => ownWorkReport(flight, report)).firstOrNull ??
      reports.where((report) => report['isAccepted'] == true).firstOrNull ??
      reports.firstOrNull;
}

bool mayEditActual(WorkJson flight, WorkJson? report, {required bool arrival}) {
  if (flightLocked(flight) ||
      hasOwnCancellation(flight) ||
      workText(flight['currentStaffMemberId']) == null ||
      !workFlag(flight, arrival ? 'canSaveArrival' : 'canSaveDeparture')) {
    return false;
  }
  return report == null ||
      ownWorkReport(flight, report) ||
      flightIsAdHoc(flight) ||
      workFlag(flight, 'isPerLanding') ||
      workRows(flight['assignedEmployees']).any(
        (employee) =>
            employee['staffMemberId'] == flight['currentStaffMemberId'],
      );
}

bool mayAddRtr(WorkJson flight) =>
    workFlag(flight, 'canSaveReturnsToRamp') &&
    workRows(flight['departureSubmissions']).isNotEmpty &&
    !workFlag(flight, 'hasCancellationSubmission') &&
    workRows(flight['returnToRamps'])
        .every((item) => workTime(item['departedAtUtc']) != null);

bool mayEditRtr(WorkJson flight, WorkJson rtr) =>
    workFlag(flight, 'canSaveReturnsToRamp') &&
    workFlag(rtr, 'canEdit') &&
    !workFlag(flight, 'hasCancellationSubmission') &&
    (!flightLocked(flight) ||
        (rtr['sequence'] as int? ?? 0) >
            (flight['approvedReturnToRampSequence'] as int? ?? 0));

bool workPeriodsOverlap(
  DateTime start,
  DateTime? end,
  DateTime otherStart,
  DateTime? otherEnd,
) {
  if (start == otherStart && end == otherEnd) return true;
  if (end == start || otherEnd == otherStart) return false;
  return (otherEnd == null || start.isBefore(otherEnd)) &&
      (end == null || otherStart.isBefore(end));
}

bool validWorkQuantity(String text) {
  final match = RegExp(r'^(\d{1,16})(?:\.(\d{1,2}))?$').firstMatch(text);
  return match != null && RegExp(r'[1-9]').hasMatch(text);
}

String? validateWorkResource(
  WorkJson resource, {
  DateTime? parentStart,
  DateTime? parentEnd,
  required bool close,
}) {
  if (workText(resource['resourceId']) == null) return 'Choose a resource.';
  final notes = workText(resource['notes']);
  if (unknownResourceIds.contains(resource['resourceId']) && notes == null) {
    return 'Describe the unknown resource in Remarks.';
  }
  if ((notes?.length ?? 0) > 2000) {
    return 'Remarks must be 2,000 characters or fewer.';
  }
  final quantity = workText(resource['quantity']?.toString());
  if (quantity != null) {
    if (!validWorkQuantity(quantity)) {
      return 'Enter a positive quantity with at most two decimal places.';
    }
    if (resource['startUtc'] != null || resource['endUtc'] != null) {
      return 'Quantity resources do not use start or end times.';
    }
    return null;
  }
  final start = workTime(resource['startUtc']);
  final end = workTime(resource['endUtc']);
  if (start == null) return 'Choose the resource start time.';
  if (close && end == null) return 'Close each duration resource.';
  if ((parentStart != null && start.isBefore(parentStart)) ||
      (parentEnd != null && start.isAfter(parentEnd)) ||
      (end != null &&
          (end.isBefore(start) ||
              (parentEnd != null && end.isAfter(parentEnd))))) {
    return 'Keep the resource period within the work period.';
  }
  return null;
}

String? validateWorkRecord(
  WorkJson row, {
  required bool task,
  required DateTime? arrival,
  required DateTime? departure,
  Set<String>? allowedServices,
}) {
  final start = workTime(row['startUtc']);
  final end = workTime(row['endUtc']);
  if (start == null) return 'Choose the start time.';
  if ((arrival != null && start.isBefore(arrival)) ||
      (departure != null && start.isAfter(departure))) {
    return 'Start must be within the actual arrival and departure.';
  }
  if (end != null &&
      (end.isBefore(start) || (departure != null && end.isAfter(departure)))) {
    return 'End must be after Start and within the actual departure.';
  }
  if (departure != null && end == null) {
    return 'Close this work before departure.';
  }
  if (!task) {
    final id = workText(row['serviceId']);
    if (id == null ||
        (allowedServices != null && !allowedServices.contains(id))) {
      return 'Choose an allowed service.';
    }
    if (id == unknownServiceId && workText(row['notes']) == null) {
      return 'Describe the unknown service in Remarks.';
    }
  } else if (!const [0, 1].contains(row['taskType'])) {
    return 'Choose Major or Minor.';
  }
  if ((workText(row['customerReferenceNumber'])?.length ?? 0) > 200 ||
      (workText(row['notes'])?.length ?? 0) > 2000) {
    return 'Check the length of the reference and remarks.';
  }

  final performers = workRows(row['performers']);
  if (performers.isEmpty) return 'Choose at least one performer.';
  final seen = <String, List<(DateTime, DateTime?)>>{};
  for (final performer in performers) {
    final staff = workText(performer['staffMemberId']);
    final from = workTime(performer['startUtc']);
    final to = workTime(performer['endUtc']);
    if (staff == null || from == null) {
      return 'Choose an employee and start time for every performer.';
    }
    if ((workText(performer['notes'])?.length ?? 0) > 2000) {
      return 'Performer remarks must be 2,000 characters or fewer.';
    }
    if (end != null && to == null) {
      return 'Close every performer period before closing this work.';
    }
    if (from.isBefore(start) ||
        (end != null && from.isAfter(end)) ||
        (to != null &&
            (to.isBefore(from) ||
                (end != null && to.isAfter(end)) ||
                (departure != null && to.isAfter(departure))))) {
      return 'Keep performer times within this work period.';
    }
    final periods = seen.putIfAbsent(staff, () => []);
    if (periods.any(
      (period) => workPeriodsOverlap(from, to, period.$1, period.$2),
    )) {
      return 'Times for the same performer cannot overlap.';
    }
    periods.add((from, to));
  }
  if (task) {
    for (final kind in workResourceKinds.keys) {
      final error = validateWorkResources(
        workRows(row[kind]),
        parentStart: start,
        parentEnd: end,
        close: end != null,
      );
      if (error != null) return '${workResourceKinds[kind]}: $error';
    }
  }
  final attachments = workRows(row['attachments']);
  if (attachments.length > 10) return 'Attach at most ten files.';
  int size = 0;
  for (final item in attachments) {
    final content = workText(item['content']);
    if (content != null) size += inlineMediaBytes(content);
  }
  if (size > 25 * 1024 * 1024) {
    return 'New files must total 25 MB or less for this work item.';
  }
  return null;
}

int inlineMediaBytes(String content) {
  final padding = content.endsWith('==') ? 2 : (content.endsWith('=') ? 1 : 0);
  return content.length ~/ 4 * 3 - padding;
}

String? validateWorkResources(
  List<WorkJson> list, {
  DateTime? parentStart,
  DateTime? parentEnd,
  bool close = false,
}) {
  final resources = <Object?>{};
  for (final item in list) {
    if (!resources.add(item['resourceId'])) return 'Use each resource once.';
    final issue = validateWorkResource(
      item,
      parentStart: parentStart,
      parentEnd: parentEnd,
      close: close,
    );
    if (issue != null) return issue;
  }
  return null;
}

WorkJson normalizedResource(WorkJson source) => {
  'id': source['id'],
  'resourceId': source['resourceId'],
  'quantity': source['quantity'],
  'startUtc': source['startUtc'],
  'endUtc': source['endUtc'],
  'notes': source['notes'],
};

WorkJson workRecordInput(
  WorkJson row, {
  required bool task,
  bool preserveAttachments = false,
}) => {
  if (task) ...{
    'taskType': row['taskType'],
    'ataChapterId': row['ataChapterId'],
    for (final key in workResourceKinds.keys)
      key: workRows(row[key]).map(normalizedResource).toList(),
  } else
    'serviceId': row['serviceId'],
  'startUtc': row['startUtc'],
  'endUtc': row['endUtc'],
  'customerReferenceNumber': workText(row['customerReferenceNumber'])
      ?.toUpperCase(),
  'notes': workText(row['notes']),
  'performers': [
    for (final person in workRows(row['performers']))
      {
        'id': person['id'],
        'staffMemberId': person['staffMemberId'],
        'startUtc': person['startUtc'],
        'endUtc': person['endUtc'],
        if (task) 'notes': workText(person['notes']),
      },
  ],
  if (preserveAttachments || workFlag(row, '_attachmentsEdited'))
    'attachments': [
      for (final media in workRows(row['attachments']))
        {
          'id': media['id'],
          'kind': media['kind'],
          'fileName': media['fileName'],
          'contentType': media['contentType'],
          if (media['content'] != null) 'content': media['content'],
        },
    ],
};

/// Returns just the records with wire-visible changes and exact deletions.
List<WorkJson> workRecordChanges(
  List<WorkJson> before,
  List<WorkJson> after, {
  required bool task,
  bool all = false,
}) {
  final old = {for (final row in before) row['id']: row};
  final updates = <WorkJson>[];
  for (final row in after) {
    final previous = old.remove(row['id']);
    if (workTime(row['startUtc']) == null) continue;
    final input = workRecordInput(row, task: task, preserveAttachments: all);
    if (all ||
        previous == null ||
        jsonEncode(input) !=
            jsonEncode(workRecordInput(previous, task: task))) {
      updates.add({'recordId': row['id'], 'input': input});
    }
  }
  if (!all) {
    for (final row in old.values) {
      updates.add({'recordId': row['id'], 'input': null});
    }
  }
  return updates;
}
