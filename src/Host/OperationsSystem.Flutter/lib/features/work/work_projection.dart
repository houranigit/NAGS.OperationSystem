import '../../data/operations_queue.dart';
import 'work_rules.dart';

const returnWaitingForEarlierWork = 'Waiting for earlier work to sync';
const savedWorkNeedsReview = 'Needs review';
const savedWorkSyncFailed = 'Could not sync';

typedef FlightWorkProjection = ({
  WorkJson flight,
  QueuedOperation? entry,
  List<QueuedOperation> visibleEntries,
  WorkJson? returnTimeline,
  String? waitsForOperationId,
});

/// A display projection. Authorization and subsequent requests must use the
/// original server detail and the queue's own transaction guards.
Future<FlightWorkProjection> flightWorkProjection(
  WorkJson flight,
  OperationsQueue queue, {
  List<QueuedOperation>? entries,
}) async {
  try {
    final saved = (entries ?? await queue.entries()).where(
      (entry) => _sameWorkId(entry.flightId, flight['id']),
    );
    final visible = <QueuedOperation>[];
    var projected = flight;
    WorkJson? timeline = flight;
    String? previous;
    for (final operation in saved) {
      if (!_visibleWorkScope(operation, flight)) {
        timeline = null;
        continue;
      }
      visible.add(operation);
      final body = asWorkJson(await switch (operation) {
        QueuedOperation(hasAdHocWork: true) => queue.adHocWorkBodyFor(
          operation.id,
        ),
        QueuedOperation(cancellationReversionRequested: true) =>
          queue.cancellationBodyFor(operation.id),
        _ => queue.bodyFor(operation.id),
      });
      projected = applyFlightWorkProjection(projected, operation, body);
      if (timeline != null) {
        timeline = _projectReturnDependency(
          timeline,
          operation,
          body,
          previous,
        );
      }
      previous = operation.id;
    }
    final primary =
        visible
            .where((entry) => entry.state != QueuedOperationState.pending)
            .firstOrNull ??
        visible.firstOrNull;
    if (primary != null) {
      projected['localWorkStatus'] =
          primary.state != QueuedOperationState.pending
          ? queuedWorkStatus(primary)
          : queuedWorkStatus(visible.last);
    }
    return (
      flight: projected,
      entry: primary,
      visibleEntries: visible,
      returnTimeline: timeline,
      waitsForOperationId: timeline == null ? null : previous,
    );
  } on Exception {
    return (
      flight: flight,
      entry: null,
      visibleEntries: const <QueuedOperation>[],
      returnTimeline: null,
      waitsForOperationId: null,
    );
  }
}

bool _sameWorkId(Object? first, Object? second) {
  final id = workText(first)?.toLowerCase();
  return id != null && id == workText(second)?.toLowerCase();
}

WorkJson? _workScope(QueuedOperation entry) =>
    entry.returnToRampReviewBase ??
    entry.recordReviewBase ??
    entry.actualsReviewBase;

bool _visibleWorkScope(QueuedOperation entry, WorkJson flight) {
  final scope = _workScope(entry);
  final creation = entry.returnToRampCreation;
  final station =
      creation?.stationId ?? scope?['stationId'] ?? entry.expectedStationId;
  final staff =
      creation?.staffMemberId ??
      scope?['staffMemberId'] ??
      entry.cancellationStaffMemberId;
  return (station == null || _sameWorkId(station, flight['stationId'])) &&
      (staff == null || _sameWorkId(staff, flight['currentStaffMemberId']));
}

WorkJson? _projectReturnDependency(
  WorkJson flight,
  QueuedOperation entry,
  WorkJson? body,
  String? previous,
) {
  final scope = _workScope(entry);
  final creation = entry.returnToRampCreation;
  final version = entry.ifMatch?.replaceAll('"', '');
  if (body == null ||
      entry.state != QueuedOperationState.pending ||
      version == null ||
      version != flight['rowVersion'] ||
      entry.waitsForOperationId != previous ||
      !_sameWorkId(
        creation?.stationId ?? scope?['stationId'],
        flight['stationId'],
      ) ||
      !_sameWorkId(
        creation?.staffMemberId ?? scope?['staffMemberId'],
        flight['currentStaffMemberId'],
      )) {
    return null;
  }
  if (entry.returnToRampOccurrenceId case final id?) {
    final last = flight['lastReturnToRampSequence'];
    final existing = flight['returnToRamps'];
    if (last is! int ||
        existing is! List ||
        existing.any((row) => asWorkJson(row)?['sequence'] is! int) ||
        (last > 0 &&
            !workRows(existing).any((row) => row['sequence'] == last))) {
      return null;
    }
    final departure = asWorkJson(body['departure']);
    if (workTime(departure?['departedAtUtc']) == null) return null;
    final projected = applyFlightWorkProjection(flight, entry, body);
    return workRows(projected['returnToRamps']).any(
          (row) =>
              _sameWorkId(id, row['id']) &&
              row['isOpen'] == false &&
              row['departedAtUtc'] == departure?['departedAtUtc'],
        )
        ? projected
        : null;
  }
  if (entry.hasAdHocWork ||
      entry.hasAdHocAmendment ||
      entry.adHocPlanningPublished ||
      entry.method != 'PUT' ||
      entry.path !=
          '/api/v1/operations/flights/${entry.flightId}/operations-batch') {
    return null;
  }
  if (body['departure'] case final Object rawDeparture) {
    final departure = asWorkJson(rawDeparture);
    if (workTime(departure?['atd']) == null) return null;
    final target = departure?['targetSubmissionId'];
    final recorded = flight['departureSubmissions'];
    if (recorded is! List ||
        recorded.any(
          (report) => workTime(asWorkJson(report)?['atd']) == null,
        )) {
      return null;
    }
    final reports = workRows(recorded);
    if (target == null
        ? !reports.any((report) => ownWorkReport(flight, report)) &&
              reports.length != 1
        : !reports.any((report) => _sameWorkId(report['id'], target))) {
      return null;
    }
    final original = target == null
        ? reports
                  .where((report) => ownWorkReport(flight, report))
                  .firstOrNull ??
              reports.single
        : reports.firstWhere((report) => _sameWorkId(report['id'], target));
    return {
      ...flight,
      'departureSubmissions': [
        for (final report in reports)
          identical(report, original) ? {...report, ...departure!} : report,
      ],
    };
  }
  return flight;
}

String queuedWorkStatus(QueuedOperation entry) => switch (entry.state) {
  QueuedOperationState.review => savedWorkNeedsReview,
  QueuedOperationState.failed => savedWorkSyncFailed,
  QueuedOperationState.pending when entry.waitsForOperationId != null =>
    returnWaitingForEarlierWork,
  QueuedOperationState.pending when entry.cancellationReversionRequested =>
    'Reversion pending',
  QueuedOperationState.pending when entry.adHocAmendmentPending =>
    entry.hasAdHocWork
        ? 'First work will sync after the planning amendment.'
        : 'Planning amendment is waiting to sync.',
  QueuedOperationState.pending => 'Saved on this device',
};

WorkJson applyFlightWorkProjection(
  WorkJson flight,
  QueuedOperation entry,
  WorkJson? body,
) {
  final result = <String, dynamic>{
    ...flight,
    'localWorkStatus': queuedWorkStatus(entry),
  };
  if (body != null &&
      (entry.hasAdHocWork || entry.path.endsWith('/operations-batch'))) {
    for (final (type, key) in [
      ('arrival', 'arrivalSubmissions'),
      ('departure', 'departureSubmissions'),
    ]) {
      final proposal = asWorkJson(body[type]);
      if (proposal == null) continue;
      final reports = workRows(flight[key]);
      final target = proposal['targetSubmissionId'];
      final existing = target == null
          ? reports.where((item) => ownWorkReport(flight, item)).firstOrNull
          : reports
                .where((item) => _sameWorkId(item['id'], target))
                .firstOrNull;
      final desired = {
        ...?existing,
        ...proposal,
        'localWorkStatus': result['localWorkStatus'],
        'submittedByEmployee':
            existing?['submittedByEmployee'] ??
            {'staffMemberId': flight['currentStaffMemberId']},
      };
      result[key] = [desired, ...reports.where((report) => report != existing)];
      result[type == 'arrival'
              ? 'hasArrivalSubmission'
              : 'hasDepartureSubmission'] =
          true;
    }
    for (final (name, key) in [
      ('services', 'serviceChanges'),
      ('tasks', 'taskChanges'),
    ]) {
      final rows = {
        for (final item in workRows(flight[name])) item['id']: item,
      };
      for (final change in workRows(body[key])) {
        final id = change['recordId'];
        final desired = asWorkJson(change['input']);
        if (desired == null) {
          rows.remove(id);
        } else {
          final existing = rows[id];
          rows[id] = {
            ...?existing,
            ...desired,
            'id': id,
            'localWorkStatus': result['localWorkStatus'],
          };
        }
      }
      result[name] = rows.values.toList();
    }
    for (final key in workResourceKinds.keys) {
      if (body.containsKey(key)) result[key] = body[key];
    }
  } else if ((entry.isCancellationSave ||
          entry.cancellationReversionRequested) &&
      body != null) {
    final own = ownCancellationReport(flight);
    result['hasCancellationSubmission'] = true;
    result['lastLocalCancellationAtUtc'] =
        entry.cancellationReversionRequested && own != null
        ? own['canceledAtUtc']
        : body['canceledAtUtc'];
    if (!entry.cancellationReversionRequested || own == null) {
      result['cancellationSubmissions'] = [
        {
          ...?own,
          ...body,
          'submittedByEmployee': {
            'staffMemberId': flight['currentStaffMemberId'],
          },
          'localWorkStatus': result['localWorkStatus'],
        },
        ...workRows(flight['cancellationSubmissions'])
            .where((item) => !ownWorkReport(flight, item)),
      ];
    }
  } else if (entry.returnToRampOccurrenceId case final id? when body != null) {
    final occurrences = workRows(flight['returnToRamps']);
    final existing = occurrences
        .where((item) => _sameWorkId(item['id'], id))
        .firstOrNull;
    final arrival = asWorkJson(body['arrival']);
    final departure = asWorkJson(body['departure']);
    final last = _returnSequence(flight['lastReturnToRampSequence']);
    final sequence = existing == null
        ? (entry.returnToRampCreation?.lastSequence ?? last) + 1
        : _returnSequence(existing['sequence']);
    if (existing == null && sequence > last) {
      result['lastReturnToRampSequence'] = sequence;
    }
    final local = {
      ...?existing,
      'id': id,
      'sequence': sequence,
      'arrivedAtUtc': arrival?['arrivedAtUtc'],
      'arrivalRemarks': arrival?['remarks'],
      'departedAtUtc': departure?['departedAtUtc'],
      'departureRemarks': departure?['remarks'],
      if (departure?['signatureContent'] case final String content)
        'signatureContent': content,
      'isOpen': departure == null,
      'localWorkStatus': result['localWorkStatus'],
      for (final kind in ['services', 'tasks'])
        kind: [
          for (final item in workRows(body[kind]))
            {
              ...?workRows(existing?[kind])
                  .where((row) => row['id'] == item['recordId'])
                  .firstOrNull,
              ...?asWorkJson(item['input']),
              'id': item['recordId'],
            },
        ],
    };
    if (existing != null || sequence > last) {
      result['returnToRamps'] =
          [...occurrences.where((item) => item != existing), local]..sort(
            (a, b) =>
                _returnSequence(a['sequence'])
                    .compareTo(_returnSequence(b['sequence'])),
          );
    }
  }
  final latestRtr = workRows(result['returnToRamps']).lastOrNull;
  final work = latestRtr ?? result;
  final recorded = [...workRows(work['services']), ...workRows(work['tasks'])];
  result['activeWorkCount'] = recorded
      .where((item) => item['endUtc'] == null)
      .length;
  result['completedWorkCount'] = recorded
      .where((item) => item['endUtc'] != null)
      .length;
  result['hasOpenReturnToRamp'] = workRows(result['returnToRamps'])
      .any((item) => item['isOpen'] == true);
  result['latestReturnToRampSequence'] = latestRtr?['sequence'];
  return result;
}

int _returnSequence(Object? value) => value is int ? value : 0;
