import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../data/catalogs.dart';
import '../../data/operations_api.dart';
import '../../data/session.dart' show OperationsException;
import '../../data/operations_queue.dart';
import '../flights/flight_card.dart'
    show AdHocCreationAttribution, FlightApprovalNote;
import '../flights/flight_labels.dart';
import '../flights/flight_media.dart';
import '../flights/flights_repository.dart';
import 'work_fields.dart';
import 'work_media.dart';
import 'work_projection.dart';
import 'work_record_editor.dart';
import 'work_record_review.dart';
import 'work_rules.dart';

export 'work_projection.dart' show flightWorkProjection;

const _flightsPath = '/api/v1/operations/flights';
const _actualReportKeys = {
  'arrival': 'arrivalSubmissions',
  'departure': 'departureSubmissions',
};
const _workRecordKeys = {'serviceChanges': 'services', 'taskChanges': 'tasks'};

WorkJson? flightOwnCancellation(WorkJson flight) =>
    ownCancellationReport(flight);

bool flightCanOpenWork(
  WorkJson flight,
  OperationsQueue queue, {
  QueuedOperation? pending,
}) =>
    pending?.hasAdHocAmendment != true &&
    workLocation(flight) != null &&
    validWorkVersion(flight['rowVersion']) &&
    (!hasOwnCancellation(flight) &&
        (!flightLocked(flight) &&
                const [
                  'canSaveArrival',
                  'canSaveDeparture',
                  'canSaveServices',
                  'canSaveTasks',
                  'canSaveFlightResources',
                  'canEditFlightDetails',
                ].any((key) => workFlag(flight, key)) ||
            mayAddRtr(flight) ||
            workRows(flight['returnToRamps'])
                .any((entry) => mayEditRtr(flight, entry)) ||
            pending != null &&
                _pendingReturnTarget(flight, pending, queue.api.subject) !=
                    null));

bool flightCanCancel(WorkJson flight, OperationsQueue queue) =>
    !flightLocked(flight) &&
    !hasOwnActuals(flight) &&
    workLocation(flight) != null &&
    validWorkVersion(flight['rowVersion']) &&
    (flightOwnCancellation(flight) != null ||
        workFlag(flight, 'canSaveCancellation')) &&
    workText(flight['currentStaffMemberId']) != null;

Future<void> showFlightWork(
  BuildContext context, {
  required OperationsApi api,
  required OperationsQueue queue,
  required WorkJson flight,
  FlightsRepository? flights,
}) async {
  try {
    final entries = await queue.entries();
    final projection = await flightWorkProjection(
      flight,
      queue,
      entries: entries,
    );
    final pending =
        projection.visibleEntries
            .where((entry) => entry.returnToRampOccurrenceId == null)
            .firstOrNull ??
        projection.entry;
    if (!context.mounted) return;
    if (entries.any(
      (entry) =>
          _sameAdHocId(entry.flightId, flight['id']) &&
          !projection.visibleEntries.any((visible) => visible.id == entry.id),
    )) {
      _workSnack(
        context,
        'Saved work could not be verified. Check Sync Hub before editing this flight.',
      );
      return;
    }
    final savedReturns = projection.visibleEntries
        .where((entry) => entry.returnToRampOccurrenceId != null)
        .toList();
    if (!flightCanOpenWork(flight, queue) &&
        !savedReturns.any(
          (entry) => flightCanOpenWork(flight, queue, pending: entry),
        )) {
      return;
    }
    if (pending?.hasCancellationChange == true) {
      _workSnack(
        context,
        'Resolve your saved cancellation before opening work.',
      );
      return;
    }
    if (pending?.hasAdHocAmendment == true) {
      _workSnack(
        context,
        'Open the saved AdHoc details to check the planning and first work.',
      );
      return;
    }
    final snapshot = pending != null && _canEditSavedBatch(flight, pending)
        ? await queue.pendingBatchFor(pending.id)
        : null;
    final editableBatch =
        snapshot != null && _canEditSavedBatch(flight, snapshot.entry)
        ? snapshot
        : null;
    final draft = asWorkJson(
      editableBatch != null
          ? editableBatch.draft
          : await queue.savedDraft(_draftKey(flight, null)),
    );
    if (!context.mounted) return;
    if (pending == null &&
        savedReturns.isEmpty &&
        _canEditExistingAdHocPlanning(flight, api)) {
      await openWorkPage<void>(
        context,
        _AdHocPage(
          api: api,
          queue: queue,
          flight: flight,
          retainedDraft: draft,
          flights: flights,
        ),
      );
      return;
    }
    final retained =
        editableBatch?.desired ??
        (pending != null && pending.path.endsWith('/operations-batch')
            ? asWorkJson(await queue.bodyFor(pending.id))
            : null);
    final savedTitles = editableBatch == null
        ? null
        : await _cachedAdHocTitles(api, retained, planning: false);
    if (!context.mounted) return;
    await openWorkPage<void>(
      context,
      _FlightWorkPage(
        api: api,
        queue: queue,
        flight: flight,
        draft: draft,
        pending: pending,
        pendingBatch: editableBatch?.entry,
        savedWorkTitles: savedTitles,
        retained: retained,
        returnTimeline: projection.returnTimeline,
        displayedReturns: workRows(projection.flight['returnToRamps']),
        savedReturns: savedReturns,
        returnPredecessorId: projection.waitsForOperationId,
        flights: flights,
      ),
    );
  } on Exception {
    if (context.mounted) {
      _workSnack(context, 'Could not open saved work. Try again.');
    }
  }
}

bool _canEditSavedBatch(WorkJson flight, QueuedOperation entry) {
  if (!entry.canEditPendingBatch ||
      flightLocked(flight) ||
      hasOwnCancellation(flight) ||
      !_sameAdHocId(flight['id'], entry.flightId) ||
      (entry.expectedStationId != null &&
          !_sameAdHocId(entry.expectedStationId, flight['stationId']))) {
    return false;
  }
  final bases = [
    entry.actualsReviewBase,
    entry.recordReviewBase,
  ].whereType<WorkJson>();
  return bases.isNotEmpty &&
      bases.every((base) => _matchesActualsReviewScope(flight, base));
}

bool flightCanReviewWork(QueuedOperation entry) =>
    entry.flightId != null &&
    entry.state != QueuedOperationState.pending &&
    (entry.path.endsWith('/operations-batch') ||
        entry.path.contains('/cancellation') ||
        entry.path.contains('/returns-to-ramp/') ||
        entry.path.contains('/mobile/adhoc/'));

Future<void> reviewFlightWork(
  BuildContext context, {
  required OperationsApi api,
  required OperationsQueue queue,
  required QueuedOperation entry,
  FlightsRepository? flights,
}) async {
  if (!flightCanReviewWork(entry)) return;
  try {
    if (entry.hasAdHocAmendment && entry.hasAdHocWork) {
      await _reviewCombinedAdHoc(context, queue, entry.id);
      return;
    }
    final retained = asWorkJson(await queue.bodyFor(entry.id));
    if (!context.mounted) return;
    if (entry.path.endsWith('/mobile/adhoc/${entry.flightId}')) {
      if (entry.hasAdHocAmendment) {
        _workSnack(
          context,
          'The original registration could not be confirmed. Check Sync Hub before making another change.',
        );
        return;
      }
      final station = asWorkJson(await api.read(adHocContextPath));
      final firstWork = entry.hasAdHocWork
          ? asWorkJson(await queue.adHocWorkBodyFor(entry.id))
          : null;
      if (!context.mounted) return;
      if (station == null ||
          retained == null ||
          (entry.hasAdHocWork && firstWork == null) ||
          workText(station['stationId'])?.toLowerCase() !=
              entry.expectedStationId?.toLowerCase() ||
          !workFlag(station, 'canCreate')) {
        _workSnack(
          context,
          'Review this creation with the original station assignment.',
        );
        return;
      }
      await openWorkPage<void>(
        context,
        _AdHocPage(
          api: api,
          queue: queue,
          reviewed: entry,
          retained: retained,
          stationContext: station,
          firstWork: firstWork,
        ),
      );
      return;
    }
    final ordinaryBatch =
        entry.method == 'PUT' &&
        entry.path == '$_flightsPath/${entry.flightId}/operations-batch' &&
        !entry.adHocPlanningPublished &&
        !entry.hasAdHocAmendment;
    final emptyResourceSubmission =
        retained != null &&
        retained.keys.every(
          (key) => workResourceKinds.containsKey(key) && retained[key] == null,
        );
    final operationsReviewRepository =
        ordinaryBatch &&
            retained != null &&
            (_actualReportKeys.keys.any((kind) => retained[kind] is WorkJson) ||
                _workRecordKeys.keys.any(retained.containsKey) ||
                workResourceKinds.keys.any((key) => retained[key] != null))
        ? flights
        : null;
    final returnReview = entry.path.contains('/returns-to-ramp/');
    final returnId = entry.returnToRampOccurrenceId;
    if (returnReview && (returnId == null || !_hasSavedReturnShape(retained))) {
      _workSnack(
        context,
        'The saved return could not be verified. Its input remains in Sync Hub.',
      );
      return;
    }
    final WorkJson? details;
    final FlightRead? reviewedSnapshot;
    if (operationsReviewRepository != null) {
      reviewedSnapshot = await _readOperationsReview(
        context,
        operationsReviewRepository,
        queue,
        entry,
        retained!,
      );
      if (reviewedSnapshot == null) return;
      details = reviewedSnapshot.data;
    } else if (flights != null && returnReview) {
      reviewedSnapshot = await _readReturnReview(
        context,
        flights,
        queue,
        entry,
      );
      if (reviewedSnapshot == null) return;
      details = reviewedSnapshot.data;
    } else if (flights != null && ordinaryBatch && emptyResourceSubmission) {
      reviewedSnapshot = null;
      details = (await flights.detail(entry.flightId!)).data;
    } else {
      reviewedSnapshot = null;
      details = asWorkJson(
        await api.request('GET', '$_flightsPath/mobile/${entry.flightId}'),
      );
    }
    if (!context.mounted) return;
    if (details == null ||
        !validWorkVersion(details['rowVersion']) ||
        workLocation(details) == null ||
        (entry.adHocPlanningPublished &&
            (!_sameAdHocId(entry.expectedStationId, details['stationId']) ||
                !_sameAdHocId(entry.flightId, details['id'])))) {
      _workSnack(
        context,
        'The saved flight is unavailable. Its local input is still in Sync Hub.',
      );
      return;
    }
    if (entry.cancellationReversionRequested) {
      if (details['cancellationSubmissions'] is! List) {
        _workSnack(
          context,
          'The current cancellation reports could not be verified.',
        );
        return;
      }
      final own = flightOwnCancellation(details);
      final target =
          entry.cancellationReversionTargetId ??
          entry.expectedCancellationSubmissionId;
      if (own != null &&
          target != null &&
          workText(own['id'])?.toLowerCase() != target.toLowerCase()) {
        _workSnack(
          context,
          'The recorded cancellation no longer matches this reversion.',
        );
        return;
      }
      final canceledAt = workTime(own?['canceledAtUtc']);
      final location = workLocation(details);
      final local = canceledAt == null || location == null
          ? null
          : tz.TZDateTime.from(canceledAt, location);
      final format = MaterialLocalizations.of(context);
      final type = workText(own?['cancellationType']);
      final report = [
        if (local != null)
          '${format.formatMediumDate(local)} ${format.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: true)}',
        if (type != null) workLabel(context, type),
        ?workText(own?['remarks']),
      ].join(' · ');
      final message = workLabel(
        context,
        'Review the recorded cancellation before removing it.',
      );
      if (!await confirmWorkAction(
        context,
        own == null
            ? 'Clear the saved reversion?'
            : 'Revert the recorded cancellation?',
        own == null
            ? 'Your cancellation is no longer recorded on the flight.'
            : '$message\n$report',
        action: own == null ? 'Clear saved reversion' : 'Save reversion',
        destructive: true,
      )) {
        return;
      }
      await queue.saveReviewedCancellationReversion(entry.id, details);
      if (context.mounted) {
        _workSnack(
          context,
          own == null
              ? 'Saved reversion cleared.'
              : 'Reviewed reversion saved on this device.',
        );
      }
      return;
    } else if (entry.hasCancellationChange) {
      if (!flightCanCancel(details, queue)) {
        _workSnack(
          context,
          'Your current flight permissions do not allow a cancellation change.',
        );
        return;
      }
      if (entry.method == 'DELETE') {
        final own = flightOwnCancellation(details);
        if (own == null || own['id'] != entry.path.split('/').last) {
          _workSnack(
            context,
            'The previously targeted cancellation is no longer recorded.',
          );
          return;
        }
        if (!await confirmWorkAction(
          context,
          'Revert the recorded cancellation?',
          'The exact cancellation assigned to you will be removed on synchronization.',
          action: 'Save reversion',
          destructive: true,
        )) {
          return;
        }
        await queue.enqueue(
          id: newWorkId(),
          label: entry.label,
          method: entry.method,
          path: entry.path,
          flightId: entry.flightId,
          ifMatch: workText(details['rowVersion']),
          replacesReviewedId: entry.id,
        );
        if (context.mounted) {
          _workSnack(context, 'Reviewed reversion saved on this device.');
        }
      } else if (retained != null) {
        await openWorkPage<void>(
          context,
          _CancellationPage(
            flight: details,
            queue: queue,
            reviewed: entry,
            retained: retained,
          ),
        );
      }
      return;
    }
    if (returnReview) {
      final originalCreation = entry.returnToRampCreation;
      final recoverCreation = _canRecoverReturnCreation(details, entry);
      if (originalCreation != null && !recoverCreation) {
        _workSnack(
          context,
          'This new return could not be verified for submission. Its input remains in Sync Hub.',
        );
        return;
      }
      final occurrence = recoverCreation
          ? {'id': returnId}
          : _recordedReturnForReview(details, entry);
      final base = entry.returnToRampReviewBase;
      if (occurrence == null ||
          (base != null &&
              !_matchesReturnReviewScope(details, occurrence, base))) {
        _workSnack(
          context,
          'The recorded return could not be verified. Your saved input remains in Sync Hub.',
        );
        return;
      }
      if (!recoverCreation && !_canReviewRecordedReturn(details, occurrence)) {
        _workSnack(
          context,
          'Your current flight status does not allow this return-to-ramp change.',
        );
        return;
      }
      final draft = asWorkJson(
        await queue.savedDraft(_draftKey(details, occurrence)),
      );
      if (!context.mounted) return;
      final merge = recoverCreation || base == null
          ? null
          : _mergeReviewedReturn(queue, details, occurrence, retained!, base);
      await openWorkPage<void>(
        context,
        _FlightWorkPage(
          api: api,
          queue: queue,
          flight: details,
          occurrence: occurrence,
          draft: draft,
          isNewOccurrence: recoverCreation,
          retained: recoverCreation ? retained : merge?.proposal,
          savedReturnReview: retained,
          returnConflict: merge?.conflict,
          returnAlreadyCurrent:
              merge != null && merge.proposal == null && merge.conflict == null,
          reviewed: entry,
          flights: flights,
          reviewFromCache: reviewedSnapshot?.fromCache == true,
        ),
      );
      return;
    }
    if (entry.path.endsWith('/details') && retained != null) {
      if (entry.adHocAmendmentMaterialized &&
          (!_sameAdHocId(details['id'], entry.flightId) ||
              !_sameAdHocId(details['stationId'], entry.expectedStationId) ||
              !_sameAdHocId(details['createdByUserId'], api.subject) ||
              !workFlag(details, 'isAdHocFlight') ||
              details['isFlight'] != (retained['isFlight'] ?? true))) {
        _workSnack(
          context,
          'The original flight can no longer be verified for this planning amendment.',
        );
        return;
      }
      if (!workFlag(details, 'canEditFlightDetails')) {
        _workSnack(context, 'These planning details are now read-only.');
        return;
      }
      await openWorkPage<void>(
        context,
        _AdHocPage(
          api: api,
          queue: queue,
          flight: details,
          reviewed: entry,
          retained: retained,
        ),
      );
      return;
    }
    if (retained == null ||
        !flightCanOpenWork(details, queue) ||
        flightLocked(details) ||
        hasOwnCancellation(details)) {
      _workSnack(
        context,
        'The saved change cannot be edited with your current flight access.',
      );
      return;
    }
    final proposedWork = Map<String, dynamic>.of(retained);
    final legacyActuals = <String, WorkJson>{};
    final actualsBase = entry.actualsReviewBase;
    for (final MapEntry(key: kind, value: reports)
        in _actualReportKeys.entries) {
      final proposal = asWorkJson(retained[kind]);
      if (proposal == null) continue;
      if (!_sameAdHocId(details['id'], entry.flightId) ||
          (actualsBase != null &&
              !_matchesActualsReviewScope(details, actualsBase)) ||
          !_canReviewActualTarget(details, kind, proposal)) {
        _workSnack(
          context,
          'The recorded report changed. Your saved input remains available in Sync Hub.',
        );
        return;
      }
      if (actualsBase?.containsKey(kind) != true) {
        legacyActuals[kind] = proposal;
        proposedWork.remove(kind);
        continue;
      }
      proposedWork[kind] = queue.mergeReviewedActual(
        kind,
        base: asWorkJson(actualsBase?[kind]),
        saved: proposal,
        recorded: _actualInput(
          preferredReport(details, reports),
          kind == 'arrival',
          false,
        ),
      );
    }
    final recordReviews = ordinaryBatch
        ? _reviewWorkRecords(entry, retained, details)
        : const <_WorkRecordReview>[];
    if (recordReviews == null) {
      _workSnack(
        context,
        'The recorded work could not be verified. Your saved input remains available in Sync Hub.',
      );
      return;
    }
    if (ordinaryBatch) {
      for (final key in _workRecordKeys.keys) {
        final changes = [
          for (final item in recordReviews)
            if (item.key == key && item.notice == null) ?item.proposed,
        ];
        if (changes.isEmpty) {
          proposedWork.remove(key);
        } else {
          proposedWork[key] = changes;
        }
      }
    }
    final resourceReviews = <String, List<WorkJson>>{};
    final reviewEmptyWork =
        ordinaryBatch &&
        details['isFlight'] == false &&
        emptyResourceSubmission;
    if (ordinaryBatch) {
      for (final key in workResourceKinds.keys) {
        proposedWork.remove(key);
        if (retained[key] == null) continue;
        final saved = _directResourceRows(retained[key]);
        if (details['isFlight'] != false ||
            saved == null ||
            _directResourceRows(details[key]) == null) {
          _workSnack(
            context,
            'The resource lists could not be verified. Your saved input remains available in Sync Hub.',
          );
          return;
        }
        resourceReviews[key] = saved;
      }
    }
    if ((resourceReviews.isNotEmpty || reviewEmptyWork) &&
        (workText(details['stationId']) == null ||
            workText(details['currentStaffMemberId']) == null ||
            (entry.expectedStationId != null &&
                !_sameAdHocId(
                  details['stationId'],
                  entry.expectedStationId,
                )))) {
      _workSnack(
        context,
        'The saved flight is unavailable. Its local input is still in Sync Hub.',
      );
      return;
    }
    final draft = asWorkJson(await queue.savedDraft(_draftKey(details, null)));
    final resourceTitles = await _cachedWorkTitles(api, [
      for (final key in resourceReviews.keys) workResourceCatalogs[key]!,
    ]);
    if (!context.mounted) return;
    await openWorkPage<void>(
      context,
      _FlightWorkPage(
        api: api,
        queue: queue,
        flight: details,
        draft: draft,
        reviewed: entry,
        retained: proposedWork,
        legacyActuals: legacyActuals,
        recordReviews: recordReviews,
        resourceReviews: resourceReviews,
        reviewEmptyWork: reviewEmptyWork,
        resourceTitles: resourceTitles,
        flights: flights,
        reviewFromCache: reviewedSnapshot?.fromCache == true,
      ),
    );
  } on OperationsException catch (error) {
    if (context.mounted && entry.cancellationReversionRequested) {
      _workSnack(context, error.message);
    } else if (context.mounted) {
      _workSnack(
        context,
        'Connect to refresh this flight before reviewing the saved change.',
      );
    }
  } on Exception {
    if (context.mounted) {
      _workSnack(
        context,
        'Connect to refresh this flight before reviewing the saved change.',
      );
    }
  }
}

class _WorkRecordReview {
  const _WorkRecordReview({
    required this.key,
    required this.saved,
    required this.recorded,
    required this.proposed,
    this.notice,
  });

  final String key;
  final WorkJson saved;
  final WorkJson? recorded;
  final WorkJson? proposed;
  final String? notice;

  bool get task => key == 'taskChanges';
  Object? get id => saved['recordId'];
}

Map<String, WorkJson>? _recordedWorkIndex(
  Object? source, {
  String idKey = 'id',
}) {
  if (source is! List) return null;
  final records = <String, WorkJson>{};
  for (final row in source) {
    if (row is! WorkJson) return null;
    final id = workText(row[idKey])?.toLowerCase();
    if (id == null || records.containsKey(id)) return null;
    records[id] = row;
  }
  return records;
}

bool _hasSavedReturnShape(WorkJson? input) {
  if (input == null ||
      workTime(asWorkJson(input['arrival'])?['arrivedAtUtc']) == null ||
      (input['departure'] != null &&
          workTime(asWorkJson(input['departure'])?['departedAtUtc']) == null)) {
    return false;
  }
  for (final key in ['services', 'tasks']) {
    final changes = input[key];
    if (changes is! List) return false;
    final ids = <String>{};
    for (final change in changes) {
      final row = asWorkJson(change);
      final id = workText(row?['recordId'])?.toLowerCase();
      if (id == null || !ids.add(id) || asWorkJson(row?['input']) == null) {
        return false;
      }
    }
  }
  return true;
}

bool _canRecoverReturnCreation(WorkJson flight, QueuedOperation entry) {
  final original = entry.returnToRampCreation;
  final id = entry.returnToRampOccurrenceId;
  if (original == null ||
      id == null ||
      entry.state != QueuedOperationState.review ||
      entry.waitsForOperationId != null ||
      !(entry.attempted || entry.requiresReturnTimelineCheck)) {
    return false;
  }
  final current = ReturnToRampCreation.fromDetail(flight, id);
  return current != null && original.matchesScope(current);
}

bool _matchesReturnReviewScope(
  WorkJson flight,
  WorkJson occurrence,
  WorkJson base,
) {
  final saved = asWorkJson(base['occurrence']);
  return saved != null &&
      validWorkVersion(base['rowVersion']) &&
      _matchesActualsReviewScope(flight, base) &&
      _sameAdHocId(occurrence['id'], saved['id']) &&
      occurrence['sequence'] == saved['sequence'];
}

typedef _ReturnReviewConflict = ({
  WorkRecordReviewProblem problem,
  WorkJson? saved,
  WorkJson? recorded,
  bool canKeepRecorded,
});

({WorkJson? proposal, _ReturnReviewConflict? conflict}) _mergeReviewedReturn(
  OperationsQueue queue,
  WorkJson flight,
  WorkJson occurrence,
  WorkJson retained,
  WorkJson base,
) {
  final id = occurrence['id'] as String;
  final recorded = asWorkJson(
    queue.captureReturnToRampReviewBase(flight, id)?['occurrence'],
  );
  final original = asWorkJson(base['occurrence']);
  if (recorded == null || original == null) {
    return (
      proposal: null,
      conflict: (
        problem: WorkRecordReviewProblem.invalidInput,
        saved: null,
        recorded: null,
        canKeepRecorded: false,
      ),
    );
  }

  final merged = mergeReturnToRampReview(
    occurrenceId: id,
    base: original,
    saved: retained,
    recorded: recorded,
  );
  final problem = merged.problem;
  if (problem == null) return (proposal: merged.body, conflict: null);

  final canResolve =
      problem == WorkRecordReviewProblem.concurrentEdit ||
      problem == WorkRecordReviewProblem.changedDeletion;
  final keep = canResolve || problem == WorkRecordReviewProblem.missingTarget
      ? mergeReturnToRampReview(
          occurrenceId: id,
          base: original,
          saved: retained,
          recorded: recorded,
          preferRecorded: true,
        )
      : null;
  final use = canResolve
      ? mergeReturnToRampReview(
          occurrenceId: id,
          base: original,
          saved: retained,
          recorded: recorded,
          preferSaved: true,
          allowChangedDeletion: true,
        )
      : null;
  return (
    proposal: null,
    conflict: (
      problem: problem,
      recorded: keep?.body,
      canKeepRecorded: keep != null && keep.problem == null,
      saved: use?.body,
    ),
  );
}

WorkJson? _recordedReturnForReview(WorkJson flight, QueuedOperation entry) {
  final id = entry.returnToRampOccurrenceId;
  final station = workText(flight['stationId']);
  final returns = _recordedWorkIndex(flight['returnToRamps']);
  if (id == null ||
      flight['isFlight'] != true ||
      !_sameAdHocId(flight['id'], entry.flightId) ||
      station == null ||
      (entry.expectedStationId != null &&
          !_sameAdHocId(station, entry.expectedStationId)) ||
      workText(flight['currentStaffMemberId']) == null ||
      returns == null ||
      !_validReturnTimes(returns.values)) {
    return null;
  }
  final occurrence = returns[id.toLowerCase()];
  if (occurrence == null) return null;
  for (final key in ['services', 'tasks']) {
    final records = _recordedWorkIndex(occurrence[key]);
    if (records == null ||
        !records.values.every(
          (row) => _completeReturnWork(row, task: key == 'tasks'),
        )) {
      return null;
    }
  }
  return occurrence;
}

bool _validReturnTimes(Iterable<WorkJson> rows) {
  final sequences = <int>{};
  return rows.every((row) {
    final sequence = row['sequence'];
    final departed = row['departedAtUtc'];
    return sequence is int &&
        sequence > 0 &&
        sequences.add(sequence) &&
        workTime(row['arrivedAtUtc']) != null &&
        row['isOpen'] == (departed == null) &&
        (departed == null || workTime(departed) != null);
  });
}

bool _completeReturnWork(WorkJson row, {required bool task}) {
  final performers = _recordedWorkIndex(row['performers']);
  final attachments = _recordedWorkIndex(row['attachments']);
  if (workTime(row['startUtc']) == null ||
      (row['endUtc'] != null && workTime(row['endUtc']) == null) ||
      (task ? row['taskType'] is! int : workText(row['serviceId']) == null) ||
      performers == null ||
      performers.isEmpty ||
      !performers.values.every(
        (item) =>
            workText(item['staffMemberId']) != null &&
            workTime(item['startUtc']) != null,
      ) ||
      attachments == null ||
      !attachments.values.every(
        (item) =>
            item['kind'] is int &&
            workText(item['fileName']) != null &&
            workText(item['contentType']) != null,
      )) {
    return false;
  }
  return !task ||
      workResourceKinds.keys.every(
        (key) => _directResourceRows(row[key]) != null,
      );
}

List<WorkJson>? _directResourceRows(Object? source) {
  if (source is! List) return null;
  final ids = <String>{};
  final resources = <String>{};
  final rows = <WorkJson>[];
  for (final item in source) {
    final row = asWorkJson(item);
    final id = workText(row?['id'])?.toLowerCase();
    final resource = workText(row?['resourceId'])?.toLowerCase();
    if (row == null ||
        id == null ||
        !ids.add(id) ||
        resource == null ||
        !resources.add(resource)) {
      return null;
    }
    rows.add(row);
  }
  return rows;
}

bool _sameDirectResourceRows(List<WorkJson> shown, List<WorkJson> current) {
  if (shown.length != current.length) return false;
  final inputs = {
    for (final row in shown) row['id']: jsonEncode(normalizedResource(row)),
  };
  return current.every(
    (row) => inputs[row['id']] == jsonEncode(normalizedResource(row)),
  );
}

bool _canReviewDirectResources(WorkJson flight) =>
    flight['isFlight'] == false &&
    workFlag(flight, 'canSaveFlightResources') &&
    !flightLocked(flight) &&
    !workFlag(flight, 'hasCancellationSubmission') &&
    workRows(flight['cancellationSubmissions']).isEmpty;

bool _canReviewRecordedReturn(WorkJson flight, WorkJson occurrence) =>
    mayEditRtr(flight, occurrence) &&
    workRows(flight['cancellationSubmissions']).isEmpty &&
    (!flightLocked(flight) || flight['approvedReturnToRampSequence'] is int);

/// A pending editor takes authority and original values from the recorded
/// flight and the saved basis. Projected work supplies only the timeline.
WorkJson? _pendingReturnTarget(
  WorkJson flight,
  QueuedOperation entry,
  String? subject,
) {
  final id = entry.returnToRampOccurrenceId;
  final occurrences = _recordedWorkIndex(flight['returnToRamps']);
  if (id == null ||
      !entry.canEditPendingReturn ||
      !_sameAdHocId(flight['id'], entry.flightId) ||
      (entry.expectedStationId != null &&
          !_sameAdHocId(entry.expectedStationId, flight['stationId'])) ||
      flight['isFlight'] != true ||
      flight['canSaveReturnsToRamp'] != true ||
      flight['hasCancellationSubmission'] != false ||
      flight['cancellationSubmissions'] is! List ||
      (flight['cancellationSubmissions'] as List).isNotEmpty ||
      occurrences == null ||
      !_validReturnTimes(occurrences.values) ||
      workRows(flight['departureSubmissions']).isEmpty) {
    return null;
  }

  final latest = occurrences[id.toLowerCase()];
  if (entry.returnToRampCreation case final created?) {
    final sequence = created.lastSequence + 1;
    if (!_sameAdHocId(created.flightId, flight['id']) ||
        !_sameAdHocId(created.occurrenceId, id) ||
        !_sameAdHocId(created.stationId, flight['stationId']) ||
        !_sameAdHocId(created.staffMemberId, flight['currentStaffMemberId']) ||
        (flightLocked(flight) &&
            (flight['approvedReturnToRampSequence'] is! int ||
                sequence <= (flight['approvedReturnToRampSequence'] as int))) ||
        (latest != null &&
            (latest['sequence'] != sequence ||
                !_sameAdHocId(latest['createdByUserId'], subject) ||
                !_canReviewRecordedReturn(flight, latest)))) {
      return null;
    }
    return {'id': id, 'sequence': sequence};
  }

  final base = entry.returnToRampReviewBase;
  final original = asWorkJson(base?['occurrence']);
  final current = _recordedReturnForReview(flight, entry);
  if (base == null ||
      original == null ||
      current == null ||
      !_matchesReturnReviewScope(flight, current, base) ||
      !_canReviewRecordedReturn(flight, current)) {
    return null;
  }
  return {
    ...current,
    ...original,
    for (final key in ['services', 'tasks'])
      key: [
        for (final row in workRows(original[key]))
          {
            ...?workRows(current[key])
                .where((live) => _sameAdHocId(live['id'], row['id']))
                .firstOrNull,
            ...row,
          },
      ],
  };
}

List<_WorkRecordReview>? _reviewWorkRecords(
  QueuedOperation entry,
  WorkJson retained,
  WorkJson details,
) {
  final reviews = <_WorkRecordReview>[];
  final basis = entry.recordReviewBase;
  if (!_sameAdHocId(details['id'], entry.flightId) ||
      (basis != null && !_matchesActualsReviewScope(details, basis))) {
    return null;
  }
  for (final MapEntry(key: key, value: collection) in _workRecordKeys.entries) {
    if (!retained.containsKey(key)) continue;
    final saved = retained[key];
    final recorded = _recordedWorkIndex(details[collection]);
    if (saved is! List ||
        saved.any((row) => row is! WorkJson) ||
        recorded == null) {
      return null;
    }
    final ids = <String>{};
    final kindBasis = asWorkJson(basis?[key]);
    for (final change in saved.cast<WorkJson>()) {
      final id = workText(change['recordId'])?.toLowerCase();
      if (id == null || !ids.add(id) || !change.containsKey('input')) {
        return null;
      }
      final baseKey = kindBasis?.keys
          .where((value) => _sameAdHocId(value, id))
          .firstOrNull;
      reviews.add(
        _prepareWorkRecordReview(
          flight: details,
          key: key,
          saved: change,
          recorded: recorded[id],
          base: asWorkJson(kindBasis?[baseKey]),
          legacy: baseKey == null,
        ),
      );
    }
  }
  return reviews;
}

_WorkRecordReview _prepareWorkRecordReview({
  required WorkJson flight,
  required String key,
  required WorkJson saved,
  required WorkJson? recorded,
  required WorkJson? base,
  required bool legacy,
}) {
  final task = key == 'taskChanges';
  final merge = mergeWorkRecordReview(
    task: task,
    change: saved,
    base: base,
    recorded: recorded,
    legacy: legacy,
  );
  var problem = merge.problem;
  var proposed = merge.change;
  if (problem == WorkRecordReviewProblem.concurrentEdit ||
      problem == WorkRecordReviewProblem.changedDeletion) {
    var selected = mergeWorkRecordReview(
      task: task,
      change: saved,
      base: base,
      recorded: recorded,
      legacy: legacy,
      preferSaved: true,
    );
    if (selected.problem == WorkRecordReviewProblem.changedDeletion) {
      problem = WorkRecordReviewProblem.changedDeletion;
      selected = mergeWorkRecordReview(
        task: task,
        change: saved,
        base: base,
        recorded: recorded,
        legacy: legacy,
        preferSaved: true,
        allowChangedDeletion: true,
      );
    }
    proposed = selected.problem == null ? selected.change : null;
  }
  var notice = switch (problem) {
    WorkRecordReviewProblem.concurrentEdit => 'Another employee changed the same work fields. Compare recorded and saved values.',
    WorkRecordReviewProblem.changedDeletion => 'The recorded work changed after this removal was saved. Check what would be removed.',
    WorkRecordReviewProblem.missingTarget => 'This work is no longer recorded. Keep the recorded flight to release the other changes.',
    WorkRecordReviewProblem.identityConflict =>
      'The saved work cannot be matched to the recorded work.',
    WorkRecordReviewProblem.unavailableAttachment =>
      'A saved attachment is no longer available on this work item.',
    WorkRecordReviewProblem.invalidInput =>
      'The saved work could not be read for comparison.',
    null when legacy && proposed != null => 'This older save has no original work for comparison. Choose which values to keep.',
    null => null,
  };
  if (proposed != null &&
      !_canReviewWorkRecord(flight, key, proposed, recorded)) {
    proposed = null;
    notice = 'Your current permissions do not allow this saved change.';
  }
  return _WorkRecordReview(
    key: key,
    saved: saved,
    recorded: recorded,
    proposed: proposed,
    notice: notice,
  );
}

bool _canReviewWorkRecord(
  WorkJson flight,
  String key,
  WorkJson change,
  WorkJson? recorded,
) {
  final task = key == 'taskChanges';
  final input = asWorkJson(change['input']);
  if (input == null) return recorded != null && workFlag(recorded, 'canDelete');
  if (!workFlag(flight, task ? 'canSaveTasks' : 'canSaveServices')) {
    return false;
  }
  if (recorded == null) {
    return flight[task ? 'canAddTasks' : 'canAddServices'] != false;
  }
  if (workFlag(recorded, 'canEdit') && !workFlag(recorded, 'canCloseOnly')) {
    return task
        ? input['taskType'] == recorded['taskType'] ||
              workFlag(recorded, 'canChangeType')
        : _sameAdHocId(input['serviceId'], recorded['serviceId']) ||
              workFlag(recorded, 'canChangeService');
  }
  final closeOnly = workFlag(recorded, 'canCloseOnly');
  return (closeOnly || workFlag(recorded, 'canSetEnd')) &&
      isWorkRecordCompletion(
        task: task,
        recorded: recorded,
        input: input,
        closeOnly: closeOnly,
      );
}

bool _matchesActualsReviewScope(WorkJson flight, WorkJson base) =>
    _sameAdHocId(flight['id'], base['flightId']) &&
    _sameAdHocId(flight['stationId'], base['stationId']) &&
    _sameAdHocId(flight['currentStaffMemberId'], base['staffMemberId']);

bool _matchesActualTarget(WorkJson flight, String kind, WorkJson proposed) {
  final reportKey = _actualReportKeys[kind]!;
  final rows = flight[reportKey];
  final report = preferredReport(flight, reportKey);
  final target = proposed['targetSubmissionId'];
  return rows is List &&
      rows.every((row) => row is WorkJson) &&
      (target == null ? report == null : _sameAdHocId(target, report?['id']));
}

bool _canReviewActualTarget(WorkJson flight, String kind, WorkJson proposed) =>
    _matchesActualTarget(flight, kind, proposed) &&
    mayEditActual(
      flight,
      preferredReport(flight, _actualReportKeys[kind]!),
      arrival: kind == 'arrival',
    );

String _summarizeActual(
  BuildContext context,
  tz.Location station,
  String timeKey,
  WorkJson? report, {
  String? aircraftName,
  bool hasSavedSignature = false,
}) {
  if (report == null) return workLabel(context, 'No report');
  return [
    ?formatWorkTime(context, station, report[timeKey]),
    ?aircraftName,
    ?workText(report['aircraftTailNumber']),
    ?workText(report['customerWorkReferenceNumber']),
    ?workText(report['remarks']),
    if (hasSavedSignature) workLabel(context, 'Saved customer signature'),
  ].join(' · ');
}

Future<FlightRead?> _readOperationsReview(
  BuildContext context,
  FlightsRepository flights,
  OperationsQueue queue,
  QueuedOperation entry,
  WorkJson retained,
) async {
  final id = entry.flightId!;
  try {
    return await flights.detail(id);
  } catch (error) {
    if (!isFlightTransient(error)) rethrow;
    final actualsBase = entry.actualsReviewBase;
    final recordsBase = entry.recordReviewBase;
    final bases = [?actualsBase, ?recordsBase];
    if (bases.isEmpty) rethrow;
    final download = await flights.cachedDetail(id);
    if (download == null || !download.fromCache) rethrow;
    final data = download.data;
    if (!_sameAdHocId(data['id'], id) ||
        bases.any(
          (base) =>
              !validWorkVersion(base['rowVersion']) ||
              !_matchesActualsReviewScope(data, base),
        ) ||
        (entry.expectedStationId != null &&
            !_sameAdHocId(data['stationId'], entry.expectedStationId)) ||
        workLocation(data) == null ||
        !validWorkVersion(data['rowVersion'])) {
      rethrow;
    }

    final reports = <String, ({WorkJson? downloaded, WorkJson saved})>{};
    for (final MapEntry(key: kind, value: key) in _actualReportKeys.entries) {
      if (!retained.containsKey(kind)) continue;
      final saved = asWorkJson(retained[kind]);
      final original = asWorkJson(actualsBase?[kind]);
      final target = saved?['targetSubmissionId'];
      if (saved == null ||
          actualsBase?.containsKey(kind) != true ||
          (target == null
              ? (actualsBase?[kind] != null)
              : !_sameAdHocId(target, original?['targetSubmissionId'])) ||
          !_matchesActualTarget(data, kind, saved)) {
        rethrow;
      }
      reports[kind] = (downloaded: preferredReport(data, key), saved: saved);
    }
    final canEdit =
        flightCanOpenWork(data, queue) &&
        !flightLocked(data) &&
        !hasOwnCancellation(data) &&
        reports.entries.every(
          (report) =>
              _canReviewActualTarget(data, report.key, report.value.saved),
        ) &&
        _reviewWorkRecords(entry, retained, data) != null &&
        workResourceKinds.keys.every(
          (key) =>
              retained[key] == null ||
              (data['isFlight'] == false &&
                  _directResourceRows(retained[key]) != null &&
                  _directResourceRows(data[key]) != null),
        );
    if (!context.mounted) return null;
    return _openDownloadedWorkComparison(
      context,
      flights,
      queue,
      entry,
      download,
      reports: reports,
      otherWorkSaved: retained.keys.any((key) => !reports.containsKey(key)),
      canEdit: canEdit,
    );
  }
}

Future<FlightRead?> _readReturnReview(
  BuildContext context,
  FlightsRepository flights,
  OperationsQueue queue,
  QueuedOperation entry,
) async {
  final id = entry.flightId!;
  try {
    return await flights.detail(id);
  } catch (error) {
    if (!isFlightTransient(error)) rethrow;
    final download = await flights.cachedDetail(id);
    if (download == null ||
        !download.fromCache ||
        workLocation(download.data) == null ||
        !validWorkVersion(download.data['rowVersion'])) {
      rethrow;
    }
    final flight = download.data;
    final base = entry.returnToRampReviewBase;
    final occurrence = _recordedReturnForReview(flight, entry);
    if (!_canRecoverReturnCreation(flight, entry) &&
        (base == null ||
            occurrence == null ||
            !_matchesReturnReviewScope(flight, occurrence, base) ||
            !_canReviewRecordedReturn(flight, occurrence))) {
      rethrow;
    }
    if (!context.mounted) return null;
    final savedReturn = entry.requiresReturnTimelineCheck
        ? asWorkJson(await queue.bodyFor(entry.id))
        : null;
    if (!context.mounted) return null;
    return _openDownloadedWorkComparison(
      context,
      flights,
      queue,
      entry,
      download,
      canEdit: !entry.requiresReturnTimelineCheck,
      savedReturn: savedReturn,
    );
  }
}

Future<FlightRead?> _openDownloadedWorkComparison(
  BuildContext context,
  FlightsRepository flights,
  OperationsQueue queue,
  QueuedOperation entry,
  FlightRead download, {
  required bool canEdit,
  Map<String, ({WorkJson? downloaded, WorkJson saved})> reports = const {},
  bool otherWorkSaved = false,
  WorkJson? savedReturn,
}) async {
  final flight = download.data;
  Future<void> requireDownloadedReview() async {
    if (!await _hasSavedWorkReview(queue, entry) ||
        !flights.api.isActive ||
        !flights.canReadCachedDetail(flight)) {
      throw const OperationsException('This flight is no longer available.');
    }
  }

  await requireDownloadedReview();
  if (!context.mounted) return null;
  return openWorkPage<FlightRead>(
    context,
    _OfflineWorkReviewPage(
      flights: flights,
      flight: flight,
      reports: reports,
      otherWorkSaved: otherWorkSaved,
      savedReturn: savedReturn,
      editDownloaded: canEdit
          ? () async {
              await requireDownloadedReview();
              return download;
            }
          : null,
      refresh: () async {
        final fresh = await flights.detail(entry.flightId!);
        if (!await _hasSavedWorkReview(queue, entry)) {
          throw const OperationsException(
            'This saved change is no longer available.',
          );
        }
        return fresh;
      },
    ),
  );
}

Future<bool> _hasSavedWorkReview(
  OperationsQueue queue,
  QueuedOperation entry,
) async => (await queue.entries()).any(
  (current) =>
      current.id == entry.id &&
      current.method == entry.method &&
      current.path == entry.path &&
      flightCanReviewWork(current),
);

class _OfflineWorkReviewPage extends StatefulWidget {
  const _OfflineWorkReviewPage({
    required this.flights,
    required this.flight,
    required this.reports,
    required this.otherWorkSaved,
    required this.savedReturn,
    required this.editDownloaded,
    required this.refresh,
  });

  final FlightsRepository flights;
  final WorkJson flight;
  final Map<String, ({WorkJson? downloaded, WorkJson saved})> reports;
  final bool otherWorkSaved;
  final WorkJson? savedReturn;
  final Future<FlightRead> Function()? editDownloaded;
  final Future<FlightRead> Function() refresh;

  @override
  State<_OfflineWorkReviewPage> createState() => _OfflineWorkReviewPageState();
}

class _OfflineWorkReviewPageState extends State<_OfflineWorkReviewPage> {
  late final AppLifecycleListener _lifecycle;
  bool _checking = false;
  bool _unavailable = false;
  String? _error;

  bool get _canRead =>
      widget.flights.api.isActive &&
      widget.flights.canReadCachedDetail(widget.flight);

  @override
  void initState() {
    super.initState();
    widget.flights.cacheRevision.addListener(_scopeChanged);
    _lifecycle = AppLifecycleListener(onResume: _scopeChanged);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.flights.cacheRevision.removeListener(_scopeChanged);
    super.dispose();
  }

  void _scopeChanged() {
    if (!_unavailable && !_canRead) setState(() => _unavailable = true);
  }

  Future<void> _open(Future<FlightRead> Function() load) async {
    if (_checking || _unavailable) return;
    _scopeChanged();
    if (_unavailable) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final detail = await load();
      if (!mounted) return;
      if (_unavailable) {
        setState(() => _checking = false);
      } else {
        Navigator.pop(context, detail);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        if (isFlightTransient(error) && _canRead) {
          _error = 'Could not refresh this flight. Try again when connected.';
        } else {
          _unavailable = true;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canRead = !_unavailable && _canRead;
    return WorkFormScaffold(
      title: 'Offline comparison',
      submitLabel: 'Refresh',
      busy: _checking,
      busyLabel: 'Refreshing flight',
      onSubmit: canRead ? () => _open(widget.refresh) : null,
      body: WorkFormBody(
        error: canRead ? _error : 'This flight is no longer available.',
        children: [
          if (canRead) ...[
            WorkFlightOverview(
              flight: widget.flight,
              station: workLocation(widget.flight)!,
            ),
            if (widget.editDownloaded case final edit?) ...[
              const WorkNotice(
                'You can review the last downloaded flight or refresh for the current version.',
              ),
              WorkActionRow(
                'Review downloaded work',
                icon: Icons.edit_outlined,
                onTap: _checking ? null : () => _open(edit),
              ),
            ] else ...[
              const WorkNotice(
                'Connect and refresh to review the recorded flight.',
              ),
              if (widget.otherWorkSaved)
                const WorkNotice(
                  'Refresh to review the other work saved with these reports.',
                ),
            ],
            for (final MapEntry(key: kind, value: report)
                in widget.reports.entries)
              WorkSection(
                kind == 'arrival' ? 'Arrival' : 'Departure',
                children: [
                  _comparisonRow(
                    'Last downloaded values',
                    kind,
                    report.downloaded,
                    report.downloaded,
                  ),
                  _comparisonRow(
                    'Saved on this device',
                    kind,
                    report.saved,
                    report.downloaded,
                  ),
                ],
              ),
            if (widget.savedReturn case final saved?)
              _savedReturnComparison(saved),
          ],
        ],
      ),
    );
  }

  Widget _savedReturnComparison(WorkJson saved) {
    final station = workLocation(widget.flight)!;
    return WorkSection(
      'Saved return',
      children: [
        for (final (kind, timeKey, caption) in [
          ('arrival', 'arrivedAtUtc', 'Arrival'),
          ('departure', 'departedAtUtc', 'Departure'),
        ])
          ListTile(
            title: Text(workLabel(context, caption)),
            subtitle: Text(
              _summarizeActual(
                context,
                station,
                timeKey,
                asWorkJson(saved[kind]),
                hasSavedSignature:
                    asWorkJson(saved[kind])?['signatureContent'] != null,
              ),
            ),
          ),
        for (final (kind, caption) in [
          ('services', 'Services'),
          ('tasks', 'Tasks'),
        ])
          if (workRows(saved[kind]) case final rows when rows.isNotEmpty)
            ListTile(
              title: Text(workLabel(context, caption)),
              trailing: Text(
                MaterialLocalizations.of(context).formatDecimal(rows.length),
              ),
            ),
      ],
    );
  }

  Widget _comparisonRow(
    String label,
    String kind,
    WorkJson? values,
    WorkJson? downloaded,
  ) {
    final aircraft = values?['aircraftTypeId'];
    return ListTile(
      title: Text(workLabel(context, label)),
      subtitle: Text(
        _summarizeActual(
          context,
          workLocation(widget.flight)!,
          kind == 'arrival' ? 'ata' : 'atd',
          values,
          aircraftName: aircraft == null
              ? null
              : _sameAdHocId(aircraft, downloaded?['aircraftTypeId'])
              ? workText(downloaded?['aircraftTypeModel'])
              : workLabel(context, 'Aircraft type unavailable'),
          hasSavedSignature: values?['signatureContent'] != null,
        ),
      ),
    );
  }
}

Future<void> _reviewCombinedAdHoc(
  BuildContext context,
  OperationsQueue queue,
  String id,
) async {
  final saved = await queue.pendingAdHocFor(id, forEditing: false);
  if (!context.mounted) return;
  final work = saved?.work;
  if (saved == null || work == null || !flightCanReviewWork(saved.entry)) {
    _workSnack(context, 'This work has changed. Reopen it from Flights.');
    return;
  }
  final station = asWorkJson(await queue.api.read(adHocContextPath));
  final zone = station == null ? null : workLocation(station);
  final registration = await queue.adHocAcknowledgmentFor(id);
  if (!context.mounted) return;
  if (!queue.api.isActive ||
      zone == null ||
      !_sameAdHocId(saved.entry.expectedStationId, station?['stationId']) ||
      workText(station?['currentStaffMemberId']) == null ||
      (registration != null &&
          !_sameAdHocId(
            registration['currentStaffMemberId'],
            station?['currentStaffMemberId'],
          ))) {
    _workSnack(
      context,
      'The saved flight is unavailable. Its local input is still in Sync Hub.',
    );
    return;
  }
  final titles = await _cachedAdHocTitles(queue.api, work);
  AdHocPlanningReview? review;
  if (saved.entry.isGroupedAdHocPlanningReview) {
    try {
      review = await queue.readAdHocPlanningReview(
        id,
        expectedRevision: saved.entry.adHocRevision,
      );
    } on OperationsException {
      // The authorized saved group can still be read if live review fails.
    }
  }
  if (!context.mounted) return;
  final current = review;
  final comparison = current?.comparison;
  final choices = <AdHocPlanningField, bool>{};
  var saving = false;
  var canKeep = current?.canKeepSavedPlanning == true;
  String? failure;
  final actuals = {
    for (final (key, label) in const [
      ('arrival', 'Arrival'),
      ('departure', 'Departure'),
    ])
      label: ?asWorkJson(work[key]),
  };
  final records = {
    for (final (key, label) in const [
      ('serviceChanges', 'Services'),
      ('taskChanges', 'Tasks'),
    ])
      if (workRows(work[key]) case final rows when rows.isNotEmpty) label: rows,
  };
  final resources = {
    for (final kind in workResourceKinds.keys)
      if (workRows(work[kind]) case final rows when rows.isNotEmpty) kind: rows,
  };
  final resumed = await openWorkPage<bool>(
    context,
    StatefulBuilder(
      builder: (pageContext, setPageState) {
        final selected = comparison?.resolve(choices);
        final validation = selected == null
            ? null
            : comparison?.validate(selected);
        final issue = failure ?? validation ?? saved.entry.error;
        final canConfirm =
            canKeep &&
            (comparison == null || selected != null && validation == null);
        final recordedPlanning = current?.detail;
        return Scaffold(
          appBar: AppBar(
            title: Text(workLabel(pageContext, 'Review saved AdHoc')),
          ),
          body: WorkFormBody(
            error: issue == null ? null : flightLabel(pageContext, issue),
            children: [
              if (recordedPlanning case final attributed?)
                AdHocCreationAttribution(
                  flight: attributed,
                  padding: const EdgeInsets.only(bottom: 16),
                ),
              if (comparison == null) ...[
                if (recordedPlanning != null)
                  _adHocReviewPlanningSection(
                    pageContext,
                    'Recorded planning',
                    recordedPlanning,
                    zone,
                    titles,
                  ),
                _adHocReviewPlanningSection(
                  pageContext,
                  'Saved planning',
                  saved.planning,
                  zone,
                  titles,
                ),
              ] else
                _adHocReviewComparison(
                  pageContext,
                  comparison: comparison,
                  zone: zone,
                  customerTitles: titles['customers'] ?? const {},
                  recorded: current!.detail,
                  choices: choices,
                  onChoice: saving || !canKeep
                      ? null
                      : (field, useSaved) =>
                            setPageState(() => choices[field] = useSaved),
                ),
              WorkSection(
                'Saved work',
                children: [
                  for (final MapEntry(key: kind, value: report)
                      in actuals.entries)
                    ListTile(
                      title: Text(workLabel(pageContext, kind)),
                      subtitle: Text(
                        _summarizeActual(
                          pageContext,
                          zone,
                          kind == 'Arrival' ? 'ata' : 'atd',
                          report,
                          aircraftName:
                              workText(report['aircraftTypeModel']) ??
                              switch (workText(report['aircraftTypeId'])) {
                                final String aircraft =>
                                  titles['aircraft-types']?[aircraft
                                          .toLowerCase()] ??
                                      workLabel(
                                        pageContext,
                                        'Aircraft type unavailable',
                                      ),
                                null => null,
                              },
                          hasSavedSignature:
                              kind == 'Departure' &&
                              report['signatureContent'] != null,
                        ),
                      ),
                    ),
                  for (final MapEntry(key: kind, value: rows)
                      in records.entries)
                    ListTile(
                      title: Text(workLabel(pageContext, kind)),
                      trailing: Text(
                        MaterialLocalizations.of(pageContext)
                            .formatDecimal(rows.length),
                      ),
                      subtitle: Text(
                        [
                          for (final row in rows)
                            if (asWorkJson(row['input']) case final input?)
                              [
                                if (kind == 'Tasks')
                                  workLabel(
                                    pageContext,
                                    input['taskType'] == 1
                                        ? 'Minor task'
                                        : 'Major task',
                                  )
                                else
                                  workText(input['serviceName']) ??
                                      titles['services']?[workText(
                                        input['serviceId'],
                                      )?.toLowerCase()] ??
                                      workLabel(pageContext, 'Service'),
                                ?workText(input['customerReferenceNumber']),
                                if (formatWorkTime(
                                      pageContext,
                                      zone,
                                      input['startUtc'],
                                    )
                                    case final start?)
                                  switch (formatWorkTime(
                                    pageContext,
                                    zone,
                                    input['endUtc'],
                                  )) {
                                    final String end => '$start – $end',
                                    null => start,
                                  },
                              ].join(' · ')
                            else
                              workLabel(pageContext, 'Remove work'),
                        ].join('\n'),
                      ),
                    ),
                  for (final MapEntry(key: kind, value: rows)
                      in resources.entries)
                    _adHocReviewResources(
                      pageContext,
                      kind,
                      rows,
                      zone,
                      titles,
                    ),
                  if (actuals.isEmpty && records.isEmpty && resources.isEmpty)
                    ListTile(title: Text(workLabel(pageContext, 'Work order'))),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      workLabel(
                        pageContext,
                        !canKeep
                            ? 'The planning and first work are still saved on this device.'
                            : current?.alreadyCurrent == true
                            ? 'The recorded planning matches. The first work will sync after a final check.'
                            : comparison != null
                            ? 'The confirmed planning will sync before the first work.'
                            : 'The saved planning will sync before the first work.',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          bottomNavigationBar: current?.canKeepSavedPlanning == true
              ? SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: FilledButton(
                      onPressed: saving || !canConfirm
                          ? null
                          : () async {
                              setPageState(() => saving = true);
                              try {
                                await queue.resumeReviewedAdHocAmendment(
                                  id,
                                  expectedRevision: saved.entry.adHocRevision,
                                  expectedRowVersion:
                                      current!.detail['rowVersion'] as String,
                                  planningChoices: comparison == null
                                      ? null
                                      : Map.of(choices),
                                );
                                if (pageContext.mounted) {
                                  Navigator.pop(pageContext, true);
                                }
                              } on Exception catch (error) {
                                if (!pageContext.mounted) return;
                                setPageState(() {
                                  saving = false;
                                  canKeep = false;
                                  failure = error is OperationsException
                                      ? error.message
                                      : 'Could not resume the saved planning. Both saved parts remain on this device.';
                                });
                              }
                            },
                      child: Text(
                        workLabel(
                          pageContext,
                          saving
                              ? 'Checking current planning'
                              : comparison != null
                              ? 'Confirm planning and first work'
                              : 'Keep saved planning',
                        ),
                      ),
                    ),
                  ),
                )
              : null,
        );
      },
    ),
  );
  if (resumed == true && context.mounted) {
    _workSnack(context, 'Saved planning and first work are waiting to sync.');
  }
}

Widget _adHocReviewComparison(
  BuildContext context, {
  required AdHocPlanningComparison comparison,
  required tz.Location zone,
  required Map<String, String> customerTitles,
  required WorkJson recorded,
  required Map<AdHocPlanningField, bool> choices,
  required void Function(AdHocPlanningField, bool)? onChoice,
}) {
  final changed = comparison.fields.entries.where(
    (item) => !AdHocPlanningComparison.sameValue(
      item.key,
      item.value.saved,
      item.value.recorded,
    ),
  );
  final labels = Map.of(customerTitles);
  final currentCustomer = workText(recorded['customerId'])?.toLowerCase();
  if (workText(recorded['customerName']) case final name?
      when currentCustomer != null) {
    labels[currentCustomer] = name;
  }
  return WorkSection(
    'Compare planning',
    children: [
      if (comparison.scheduleNeedsChoices)
        const WorkNotice(
          'Choose schedule times so STD is at or after STA.',
          error: true,
        ),
      if (changed.isEmpty)
        ListTile(
          title: Text(workLabel(context, 'The recorded planning matches.')),
        ),
      for (final item in changed)
        _adHocReviewField(
          context,
          field: item.key,
          values: item.value,
          customerTitles: labels,
          zone: zone,
          choice: choices[item.key],
          onChoice: onChoice,
        ),
    ],
  );
}

Widget _adHocReviewField(
  BuildContext context, {
  required AdHocPlanningField field,
  required AdHocPlanningValues values,
  required Map<String, String> customerTitles,
  required tz.Location zone,
  required bool? choice,
  required void Function(AdHocPlanningField, bool)? onChoice,
}) {
  final title = workLabel(context, switch (field) {
    AdHocPlanningField.customerId => 'Customer',
    AdHocPlanningField.flightNumber => 'Flight number',
    AdHocPlanningField.scheduledArrivalUtc => 'Scheduled arrival',
    AdHocPlanningField.scheduledDepartureUtc => 'Scheduled departure',
  });
  final schedule =
      field == AdHocPlanningField.scheduledArrivalUtc ||
      field == AdHocPlanningField.scheduledDepartureUtc;
  String describe(String? value) => switch (field) {
    AdHocPlanningField.customerId =>
      customerTitles[value?.toLowerCase()] ??
          value ??
          workLabel(context, 'Unavailable'),
    AdHocPlanningField.flightNumber =>
      workText(value) ?? workLabel(context, 'Not recorded'),
    _ =>
      formatWorkTime(context, zone, value) ?? workLabel(context, 'No schedule'),
  };
  String source(bool saved) =>
      workLabel(context, saved ? 'Saved here' : 'Recorded');
  final saved = describe(values.saved);
  final recorded = describe(values.recorded);
  String option(bool savedOption) {
    final label = savedOption ? saved : recorded;
    return schedule && saved == recorded
        ? '$label · ${savedOption ? values.saved : values.recorded}'
        : label;
  }

  if (values.useSaved case final useSaved?) {
    return ListTile(
      title: Text(title),
      subtitle: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            '${workLabel(context, 'Selected')} · ${source(useSaved)} · ${option(useSaved)}',
          ),
          Text('${source(!useSaved)} · ${option(!useSaved)}'),
        ],
      ),
    );
  }
  return RadioGroup<bool>(
    key: ValueKey(field),
    groupValue: choice,
    onChanged: (useSaved) {
      if (useSaved != null) onChoice?.call(field, useSaved);
    },
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 4),
          child: Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleSmall),
          ),
        ),
        for (final useSaved in [false, true])
          RadioListTile<bool>.adaptive(
            enabled: onChoice != null,
            value: useSaved,
            title: Text(source(useSaved)),
            subtitle: Text(option(useSaved)),
          ),
      ],
    ),
  );
}

Widget _adHocReviewResources(
  BuildContext context,
  String kind,
  List<WorkJson> resources,
  tz.Location zone,
  Map<String, Map<String, String>> titles, {
  String? heading,
  bool showRemarks = false,
}) {
  final theme = Theme.of(context);
  final catalog = titles[workResourceCatalogs[kind]];
  final secondary = theme.textTheme.bodyMedium?.copyWith(
    color: theme.colorScheme.onSurfaceVariant,
  );
  return Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Semantics(
          header: true,
          child: Text(
            workLabel(context, heading ?? workResourceKinds[kind]!),
            style: theme.textTheme.titleSmall,
          ),
        ),
        if (resources.isEmpty)
          Text(workLabel(context, 'No resources recorded'), style: secondary),
        for (final row in resources)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                workText(row['name']) ??
                    catalog?[workText(row['resourceId'])?.toLowerCase()] ??
                    workLabel(context, 'Recorded resource'),
              ),
              if (workText(row['quantity']?.toString()) case final quantity?)
                Text(
                  '${workLabel(context, 'Quantity')} · $quantity',
                  style: secondary,
                )
              else
                for (final (key, label) in const [
                  ('startUtc', 'Start'),
                  ('endUtc', 'End'),
                ])
                  if (formatWorkTime(context, zone, row[key]) case final time?)
                    Text(
                      '${workLabel(context, label)} · $time',
                      style: secondary,
                    ),
              if (showRemarks && workText(row['notes']) != null)
                Text(
                  '${workLabel(context, 'Remarks')} · ${workText(row['notes'])}',
                  style: secondary,
                ),
            ],
          ),
      ],
    ),
  );
}

Widget _adHocReviewPlanningSection(
  BuildContext context,
  String title,
  WorkJson planning,
  tz.Location zone,
  Map<String, Map<String, String>> titles,
) {
  final customer = workText(planning['customerId']);
  return WorkSection(
    title,
    children: [
      ListTile(
        title: Text(workLabel(context, 'Customer')),
        subtitle: Text(
          workText(planning['customerName']) ??
              titles['customers']?[customer?.toLowerCase()] ??
              customer ??
              workLabel(context, 'Unavailable'),
        ),
      ),
      if (workText(planning['flightNumber']) case final number?)
        ListTile(
          title: Text(workLabel(context, 'Flight number')),
          subtitle: Text(number),
        ),
      for (final (key, label) in const [
        ('scheduledArrivalUtc', 'Scheduled arrival'),
        ('scheduledDepartureUtc', 'Scheduled departure'),
      ])
        if (formatWorkTime(context, zone, planning[key]) case final time?)
          ListTile(
            title: Text(workLabel(context, label)),
            subtitle: Text(time),
          ),
    ],
  );
}

Future<void> showFlightCancellation(
  BuildContext context, {
  required OperationsApi api,
  required OperationsQueue queue,
  required WorkJson flight,
}) async {
  if (!flightCanCancel(flight, queue)) return;
  final own = flightOwnCancellation(flight);
  try {
    final pending = (await queue.entries())
        .where((item) => item.flightId == flight['id'])
        .firstOrNull;
    if (!context.mounted) return;
    if (pending != null) {
      if (pending.hasCancellationChange) {
        if (flightCanReviewWork(pending)) {
          await reviewFlightWork(
            context,
            api: api,
            queue: queue,
            entry: pending,
          );
          return;
        }
        if (pending.cancellationReversionRequested ||
            pending.cancellationReversionTargetId != null) {
          _workSnack(
            context,
            'Reversion is saved on this device and will finish when it synchronizes.',
          );
          return;
        }
        if (pending.isCancellationSave && pending.attempted) {
          if (!await confirmWorkAction(
            context,
            'Revert cancellation?',
            'The app will confirm your saved cancellation before removing that exact report.',
            action: 'Save reversion',
            destructive: true,
          )) {
            return;
          }
          await queue.requestCancellationReversion(
            pending.id,
            staffMemberId: workText(flight['currentStaffMemberId'])!,
            recordedSubmissionId: workText(own?['id']),
            label: '${_flightName(flight)} · Revert cancellation',
          );
          if (context.mounted) {
            _workSnack(context, 'Reversion saved on this device.');
          }
          return;
        }
        if (pending.isCancellationSave &&
            !pending.attempted &&
            await confirmWorkAction(
              context,
              'Remove the unsent cancellation?',
              'This cancellation report is still saved on this device.',
              action: 'Remove cancellation',
              destructive: true,
            )) {
          await queue.discard(pending.id);
          if (context.mounted) {
            _workSnack(context, 'Unsent cancellation removed.');
          }
          return;
        }
      }
      if (!context.mounted) return;
      _workSnack(
        context,
        'This flight has a saved change waiting in Sync Hub.',
      );
      return;
    }
    if (own != null) {
      if (!await confirmWorkAction(
        context,
        'Revert cancellation?',
        'Your saved cancellation report will be removed when this change syncs.',
        action: 'Revert',
        destructive: true,
      )) {
        return;
      }
      final flightId = flight['id'] as String;
      await queue.enqueue(
        id: newWorkId(),
        flightId: flightId,
        label: '${_flightName(flight)} · Revert cancellation',
        method: 'DELETE',
        path: '$_flightsPath/$flightId/cancellation/${own['id']}',
        ifMatch: '"${flight['rowVersion']}"',
      );
      if (context.mounted) {
        _workSnack(context, 'Reversion saved on this device.');
      }
    } else {
      await openWorkPage<void>(
        context,
        _CancellationPage(flight: flight, queue: queue),
      );
    }
  } on OperationsException catch (error) {
    if (context.mounted) _workSnack(context, error.message);
  } on Exception {
    if (context.mounted) {
      _workSnack(context, 'Could not save the cancellation change.');
    }
  }
}

Future<void> showAdHocWork(
  BuildContext context, {
  required OperationsApi api,
  required OperationsQueue queue,
  WorkJson? flight,
}) async {
  if (flight != null) {
    if (_canEditExistingAdHocPlanning(flight, api)) {
      await showFlightWork(context, api: api, queue: queue, flight: flight);
    }
    return;
  }
  await openWorkPage<void>(context, _AdHocPage(api: api, queue: queue));
}

bool _canEditExistingAdHocPlanning(WorkJson flight, OperationsApi api) =>
    api.isActive &&
    workFlag(flight, 'isAdHocFlight') &&
    workFlag(flight, 'canEditFlightDetails') &&
    _sameAdHocId(flight['createdByUserId'], api.subject) &&
    workText(flight['customerId']) != null &&
    workText(flight['currentStaffMemberId']) != null &&
    workText(flight['stationId']) != null &&
    validWorkVersion(flight['rowVersion']) &&
    workLocation(flight) != null &&
    !flightLocked(flight) &&
    !workFlag(flight, 'hasCancellationSubmission') &&
    !hasOwnCancellation(flight);

bool canOpenPendingAdHocWork(QueuedOperation entry, WorkJson flight) =>
    (entry.canEditAdHocPlanning || entry.canEditAdHocWork) &&
    _sameAdHocId(entry.flightId, flight['id']) &&
    _sameAdHocId(entry.expectedStationId, flight['stationId']) &&
    workText(flight['currentStaffMemberId']) != null &&
    (entry.canEditAdHocPlanning ||
        entry.hasAdHocWork ||
        _canStartAdHocWork(flight, nonFlight: flight['isFlight'] == false));

Future<void> showPendingAdHocWork(
  BuildContext context, {
  required OperationsApi api,
  required OperationsQueue queue,
  required QueuedOperation entry,
  required WorkJson flight,
}) async {
  if (!canOpenPendingAdHocWork(entry, flight)) return;
  try {
    final saved = await queue.pendingAdHocFor(entry.id);
    if (!context.mounted) return;
    if (saved == null ||
        !canOpenPendingAdHocWork(saved.entry, flight) ||
        ((saved.entry.adHocPlanningPublished ||
                saved.entry.adHocAmendmentMaterialized) &&
            saved.acknowledgment == null)) {
      _workSnack(context, 'This work has changed. Reopen it from Flights.');
      return;
    }
    final savedTitles = await _cachedAdHocTitles(api, saved.work);
    final customerId = workText(saved.planning['customerId']);
    final cachedCustomer = savedTitles['customers']?[customerId?.toLowerCase()];
    if (!context.mounted) return;
    await openWorkPage<void>(
      context,
      _AdHocPage(
        api: api,
        queue: queue,
        pendingCreation: saved.entry,
        retained: saved.planning,
        firstWork: saved.work,
        retainedDraft: asWorkJson(saved.draft),
        registration: saved.acknowledgment,
        pendingFlight: flight,
        savedTitles: savedTitles,
        pendingCustomerName: _sameAdHocId(customerId, flight['customerId'])
            ? workText(flight['customerName']) ?? cachedCustomer
            : cachedCustomer,
      ),
    );
  } on Exception {
    if (context.mounted) {
      _workSnack(context, 'Could not open saved work. Try again.');
    }
  }
}

Future<Map<String, Map<String, String>>> _cachedAdHocTitles(
  OperationsApi api,
  WorkJson? saved, {
  bool planning = true,
}) async {
  final work = saved ?? const <String, dynamic>{};
  final tasks = workRows(work['taskChanges'])
      .map((change) => asWorkJson(change['input']))
      .whereType<WorkJson>();
  final catalogs = [
    if (planning) 'customers',
    if (asWorkJson(work['arrival'])?['aircraftTypeId'] != null)
      'aircraft-types',
    if (workRows(work['serviceChanges']).isNotEmpty) 'services',
    for (final MapEntry(key: key, value: catalog)
        in workResourceCatalogs.entries)
      if (workRows(work[key]).isNotEmpty ||
          tasks.any((task) => workRows(task[key]).isNotEmpty))
        catalog,
  ];
  return _cachedWorkTitles(api, catalogs);
}

Future<Map<String, Map<String, String>>> _cachedWorkTitles(
  OperationsApi api,
  Iterable<String> catalogs,
) async {
  final titles = await Future.wait([
    for (final catalog in catalogs)
      () async {
        try {
          final shared = SharedCatalog.values.firstWhere(
            (item) => item.key == catalog,
          );
          final options = await Catalogs.availableOptions(api, shared);
          return MapEntry(catalog, {
            for (final item in options)
              if (workText(item['id']) case final id?)
                id.toLowerCase(): WorkOptionRow.titleFor(catalog, item),
          });
        } on Exception {
          return MapEntry(catalog, const <String, String>{});
        }
      }(),
  ]);
  return Map.fromEntries(titles);
}

bool _sameAdHocId(Object? first, Object? second) {
  final id = workText(first)?.toLowerCase();
  return id != null && id == workText(second)?.toLowerCase();
}

Future<Uint8List?> recordedFlightSignature(
  FlightsRepository repository,
  WorkJson openedFlight,
  WorkJson report, {
  required bool ramp,
}) async {
  final media = flightSignature(report, ramp: ramp);
  final flightId = workText(openedFlight['id']);
  final reportId = workText(report['id']);
  if (media == null ||
      media.localContent != null ||
      flightId == null ||
      reportId == null) {
    return null;
  }

  Future<WorkJson?> authorizedFlight() async {
    final current = (await repository.cachedDetail(flightId))?.data;
    if (current == null ||
        !_sameAdHocId(current['id'], flightId) ||
        !_sameAdHocId(current['stationId'], openedFlight['stationId']) ||
        !_sameAdHocId(
          current['currentStaffMemberId'],
          openedFlight['currentStaffMemberId'],
        )) {
      return null;
    }
    final records = current[ramp ? 'returnToRamps' : 'departureSubmissions'];
    final selected = workRows(records)
        .where((entry) => _sameAdHocId(entry['id'], reportId))
        .singleOrNull;
    final recorded = selected == null
        ? null
        : flightSignature(selected, ramp: ramp);
    if (recorded == null ||
        recorded.localContent != null ||
        recorded.route != media.route ||
        recorded.version != media.version ||
        recorded.requestVersion != media.requestVersion) {
      return null;
    }
    return current;
  }

  final target = await authorizedFlight();
  final scope = repository.stationGeneration;
  if (target == null || scope == null) return null;
  Uint8List? bytes;
  try {
    bytes = (await repository.fetchMedia(target, media)).bytes;
  } on OperationsException catch (failure) {
    if (!isFlightTransient(failure)) rethrow;
    if (media.version != media.requestVersion ||
        await authorizedFlight() == null ||
        repository.stationGeneration != scope) {
      return null;
    }
    bytes = await readTimestampWorkMediaCache(repository.api, flightId, media);
  }
  final current = await authorizedFlight();
  return current != null && repository.stationGeneration == scope
      ? bytes
      : null;
}

String _adHocEditorTitle(QueuedOperation? pending) => switch (pending) {
  null => 'New AdHoc',
  QueuedOperation(hasAdHocWork: true) => 'Edit saved work',
  QueuedOperation(canEditAdHocPlanning: true) => 'Edit saved details',
  _ => 'First work',
};

bool _canStartAdHocWork(WorkJson grants, {required bool nonFlight}) =>
    workText(grants['currentStaffMemberId']) != null &&
    (nonFlight
        ? workFlag(grants, 'canSaveFlightResources') ||
              workFlag(grants, 'canSaveTasks') ||
              _canAddAdHocService(grants)
        : workFlag(grants, 'canSaveArrival'));

bool _canAddAdHocService(WorkJson grants) =>
    workFlag(grants, 'canSaveServices') &&
    grants['allowedServiceIds'] is List &&
    (grants['allowedServiceIds'] as List).whereType<String>().isNotEmpty;

bool _canSaveAdHocInput(WorkJson flight, WorkJson work) {
  if (work.containsKey('arrival') && !workFlag(flight, 'canSaveArrival') ||
      work.containsKey('departure') && !workFlag(flight, 'canSaveDeparture') ||
      work.containsKey('taskChanges') && !workFlag(flight, 'canSaveTasks') ||
      workResourceKinds.keys.any(work.containsKey) &&
          !workFlag(flight, 'canSaveFlightResources')) {
    return false;
  }
  final services = workRows(work['serviceChanges']);
  if (services.isEmpty) return true;
  if (!_canAddAdHocService(flight)) return false;
  final allowed = flight['allowedServiceIds'] as List;
  return services.every(
    (service) => allowed.contains(asWorkJson(service['input'])?['serviceId']),
  );
}

void _workSnack(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(workLabel(context, message))));

String _flightName(WorkJson flight) =>
    workText(flight['flightNumber']) ??
    workText(flight['customerName']) ??
    'Work order';

String _draftKey(WorkJson flight, WorkJson? occurrence) =>
    'work-form:${flight['stationId']}:${flight['id']}:${occurrence?['id'] ?? 'normal'}';

WorkJson? _actualInput(WorkJson? report, bool arrival, bool occurrence) {
  if (report == null) return null;
  if (occurrence) {
    return arrival
        ? {
            'arrivedAtUtc': report['arrivedAtUtc'],
            'remarks': report['arrivalRemarks'],
          }
        : {
            'departedAtUtc': report['departedAtUtc'],
            'remarks': report['departureRemarks'],
          };
  }
  return arrival
      ? {
          'ata': report['ata'],
          'aircraftTypeId': report['aircraftTypeId'],
          'aircraftTailNumber': report['aircraftTailNumber'],
          'customerWorkReferenceNumber': report['customerWorkReferenceNumber'],
          'remarks': report['remarks'],
          'targetSubmissionId': report['id'],
        }
      : {
          'atd': report['atd'],
          'remarks': report['remarks'],
          'targetSubmissionId': report['id'],
        };
}

class _FlightWorkPage extends StatefulWidget {
  const _FlightWorkPage({
    required this.api,
    required this.queue,
    required this.flight,
    this.occurrence,
    this.isNewOccurrence = false,
    this.returnTimeline,
    this.displayedReturns,
    this.savedReturns = const [],
    this.pendingReturn,
    this.returnPredecessorId,
    this.draft,
    this.pending,
    this.pendingBatch,
    this.savedWorkTitles,
    this.reviewed,
    this.retained,
    this.savedReturnReview,
    this.returnConflict,
    this.returnAlreadyCurrent = false,
    this.legacyActuals = const {},
    this.recordReviews = const [],
    this.resourceReviews = const {},
    this.reviewEmptyWork = false,
    this.resourceTitles = const {},
    this.flights,
    this.reviewFromCache = false,
    this.creation,
  });

  final OperationsApi api;
  final OperationsQueue queue;
  final WorkJson flight;
  final WorkJson? occurrence;
  final bool isNewOccurrence;
  final WorkJson? returnTimeline;
  final List<WorkJson>? displayedReturns;
  final List<QueuedOperation> savedReturns;
  final QueuedOperation? pendingReturn;
  final String? returnPredecessorId;
  final WorkJson? draft;
  final QueuedOperation? pending;
  final QueuedOperation? pendingBatch;
  final Map<String, Map<String, String>>? savedWorkTitles;
  final QueuedOperation? reviewed;
  final WorkJson? retained;
  final WorkJson? savedReturnReview;
  final _ReturnReviewConflict? returnConflict;
  final bool returnAlreadyCurrent;
  final Map<String, WorkJson> legacyActuals;
  final List<_WorkRecordReview> recordReviews;
  final Map<String, List<WorkJson>> resourceReviews;
  final bool reviewEmptyWork;
  final Map<String, Map<String, String>> resourceTitles;
  final FlightsRepository? flights;
  final bool reviewFromCache;
  final _AdHocCreation? creation;

  @override
  State<_FlightWorkPage> createState() => _FlightWorkPageState();
}

class _AdHocCreation {
  const _AdHocCreation({
    required this.planning,
    required this.planningFields,
    required this.validatePlanning,
    required this.planningDirty,
    this.planningBaseline,
    this.recordedDetail,
    this.pending,
    this.scopeProblem,
    this.retryScope,
    this.savedTitles = const {},
  });

  final WorkJson planning;
  final Widget Function(bool typeLocked, bool enabled) planningFields;
  final String? Function() validatePlanning;
  final bool planningDirty;
  final WorkJson? planningBaseline;
  final WorkJson? recordedDetail;
  final QueuedOperation? pending;
  final String? scopeProblem;
  final VoidCallback? retryScope;
  final Map<String, Map<String, String>> savedTitles;
}

class _FlightWorkPageState extends State<_FlightWorkPage> {
  WorkJson get flight => widget.flight;
  WorkJson? get occurrence => widget.occurrence;
  WorkJson get returnTimeline => widget.returnTimeline ?? flight;
  bool get rtr => occurrence != null;
  bool get nonFlight => flight['isFlight'] == false;
  late final _unsavedReturnId = newWorkId();
  late final _newReturnCreation =
      widget.isNewOccurrence && widget.pendingReturn == null
      ? ReturnToRampCreation.fromDetail(
          returnTimeline,
          occurrence!['id'] as String,
        )
      : null;

  late final tz.Location station = workLocation(flight)!;
  late final WorkCatalogs catalogs = WorkCatalogs(
    widget.api,
    workText(flight['stationId']),
  );

  late final WorkJson? recordedArrival = rtr
      ? (widget.isNewOccurrence ? null : occurrence)
      : _reportForBatch('arrival');
  late final WorkJson? recordedDeparture = rtr
      ? (occurrence?['departedAtUtc'] == null ? null : occurrence)
      : _reportForBatch('departure');
  late final WorkJson? originalArrival = _actualInput(
    recordedArrival,
    true,
    rtr,
  );
  late final WorkJson? originalDeparture = _actualInput(
    recordedDeparture,
    false,
    rtr,
  );

  late WorkJson? arrival = originalArrival == null
      ? null
      : Map.of(originalArrival!);
  late WorkJson? departure = originalDeparture == null
      ? null
      : Map.of(originalDeparture!);
  late final _unresolvedActuals = Map<String, WorkJson>.of(
    widget.legacyActuals,
  );
  late final _unresolvedRecordReviews = widget.recordReviews
      .where((review) => review.notice != null)
      .toSet();
  late final _unresolvedResources = widget.resourceReviews.keys.toSet();
  final _editingReviewedResources = <String>{};
  bool get _reviewingActuals =>
      !rtr &&
      widget.reviewed != null &&
      (widget.legacyActuals.isNotEmpty ||
          _actualReportKeys.keys.any(
            (kind) => widget.retained?.containsKey(kind) == true,
          ));
  late String? aircraftName = workText(recordedArrival?['aircraftTypeModel']);
  late final rowsBefore = {
    'services': workRows((occurrence ?? flight)['services']),
    'tasks': workRows((occurrence ?? flight)['tasks']),
  };
  late final resourcesBefore = {
    for (final kind in workResourceKinds.keys) kind: workRows(flight[kind]),
  };
  late final rows = <String, List<WorkJson>>{
    for (final key in ['services', 'tasks'])
      key: [
        for (final item in rowsBefore[key]!) {...item, '_recorded': true},
        ...workRows(widget.draft?[key]),
      ],
  };
  late final resources = {
    for (final kind in workResourceKinds.keys)
      kind: [...resourcesBefore[kind]!],
  };
  late final hiddenPlanned = (widget.draft?['hiddenPlanned'] as List? ?? [])
      .whereType<String>()
      .toSet();

  late final Map<String, WorkJson?> _openedBatchActuals;
  late final Map<String, List<WorkJson>> _openedBatchRows;
  late final Map<String, List<WorkJson>> _openedBatchResources;

  bool saving = false;
  bool _confirmingSave = false;
  bool dirty = false;
  bool submitEmptyWorkOrder = false;
  bool editingArrival = false;
  bool editingDeparture = false;
  Map<String, String> _arrivalErrors = const {};
  final _arrivalFieldKeys = {
    'ata': GlobalKey(),
    'aircraftTypeId': GlobalKey(),
    'aircraftTailNumber': GlobalKey(),
    'remarks': GlobalKey(),
  };
  final _workRowKeys = Map<WorkJson, GlobalKey>.identity();
  int _nextActiveWork = 0;
  int _nextCompletedWork = 0;
  int _workJump = 0;
  WorkJson? _highlightedWork;
  Timer? _workHighlightTimer;
  bool loadingSignature = false;
  late bool _returnConflictResolved = widget.returnConflict == null;
  late bool _returnAlreadyCurrent = widget.returnAlreadyCurrent;
  bool _flightViewRevoked = false;
  late final _planningStationGeneration = widget.flights?.stationGeneration;
  bool _cachedReviewUnavailable = false;
  AppLifecycleListener? _cachedReviewLifecycle;
  String? error;
  Uint8List? signature;
  Uint8List? pickedSignature;
  late final Uint8List? _savedReturnSignature = _decodeSavedReturnSignature();
  String? signedAt;

  String get arrivalKey => rtr ? 'arrivedAtUtc' : 'ata';
  String get departureKey => rtr ? 'departedAtUtc' : 'atd';
  DateTime? get arrivalTime => workTime(arrival?[arrivalKey]);
  DateTime? get departureTime => workTime(departure?[departureKey]);
  bool get arrived =>
      nonFlight ||
      arrivalTime != null &&
          (rtr ||
              workText(arrival?['aircraftTypeId']) != null &&
                  workText(arrival?['aircraftTailNumber']) != null);

  bool get _readyForWork =>
      arrived &&
      (widget.creation == null ||
          nonFlight ||
          flight['customerId'] != unknownCustomerId ||
          workText(arrival?['remarks']) != null);
  bool get _hasUnsavedChanges =>
      dirty || widget.creation?.planningDirty == true;
  bool get _hasEnteredWork =>
      arrival != null ||
      departure != null ||
      rows.values.any((items) => items.isNotEmpty) ||
      resources.values.any((items) => items.isNotEmpty);
  bool get editable =>
      !_flightViewUnavailable &&
      (widget.pending == null || widget.pendingBatch != null) &&
      _returnConflictResolved &&
      widget.creation?.scopeProblem == null &&
      (rtr || !flightLocked(flight));
  bool get _flightViewUnavailable {
    final flights = widget.flights;
    final baseline = widget.creation?.planningBaseline;
    return _flightViewRevoked ||
        flights?.isFlightViewDenied == true ||
        baseline != null &&
            (!widget.api.isActive ||
                flights != null &&
                    (flights.stationGeneration != _planningStationGeneration ||
                        !flights.canReadCachedDetail(baseline)));
  }

  bool get _cachedReviewAvailable =>
      !_cachedReviewUnavailable &&
      widget.api.isActive &&
      widget.flights!.canReadCachedDetail(flight);
  bool get _allowsEmptySubmission =>
      nonFlight &&
      editable &&
      workFlag(flight, 'canSaveFlightResources') &&
      !workFlag(flight, 'hasCancellationSubmission') &&
      flight['nonFlightWorkOrderSubmittedAtUtc'] == null;
  bool get canSubmitEmpty =>
      _allowsEmptySubmission &&
      (widget.creation == null || submitEmptyWorkOrder);
  bool get canArrival =>
      editable &&
      !_unresolvedActuals.containsKey('arrival') &&
      _pendingReportTargetAvailable('arrival', recordedArrival) &&
      (rtr || mayEditActual(flight, recordedArrival, arrival: true));
  bool get canDeparture =>
      editable &&
      !_unresolvedActuals.containsKey('departure') &&
      _pendingReportTargetAvailable('departure', recordedDeparture) &&
      (rtr || mayEditActual(flight, recordedDeparture, arrival: false));
  bool get canAddService =>
      editable &&
      (rtr ||
          workFlag(flight, 'canSaveServices') &&
              (widget.creation == null || _canAddAdHocService(flight)) &&
              flight['canAddServices'] != false);
  bool get canAddTask =>
      editable &&
      (rtr ||
          workFlag(flight, 'canSaveTasks') && flight['canAddTasks'] != false);

  bool _mayEditPendingBatchRow(bool task, WorkJson row) =>
      widget.pendingBatch == null ||
      workFlag(row, '_recorded') ||
      (task ? canAddTask : canAddService);

  @override
  void initState() {
    super.initState();
    widget.flights?.cacheRevision.addListener(_flightAccessChanged);
    if (_flightViewUnavailable) {
      _flightViewRevoked = true;
      return;
    }
    if (widget.reviewFromCache) {
      _cachedReviewLifecycle = AppLifecycleListener(
        onResume: _flightAccessChanged,
      );
    }
    if (!rtr && canAddService) {
      final retained = rows['services']!.map((row) => row['serviceId']).toSet();
      final allowed = flight['allowedServiceIds'];
      for (final service in workRows(flight['plannedServices'])) {
        final id = workText(service['serviceId']);
        if (id == null ||
            service['isAircraftPerLanding'] == true ||
            retained.contains(id) ||
            hiddenPlanned.contains(id) ||
            allowed is List && !allowed.contains(id)) {
          continue;
        }
        rows['services']!.add(
          _newRecord(
            false,
            serviceId: id,
            serviceName: workText(service['name']),
          ),
        );
        retained.add(id);
      }
    }
    if (widget.retained case final retained?) {
      if (rtr &&
          (widget.pendingReturn != null ||
              widget.savedReturnReview != null && !widget.isNewOccurrence)) {
        _restoreReviewedReturn(retained);
      } else {
        _restoreProposedWork(retained);
      }
    }
    if (widget.pendingBatch != null) {
      _openedBatchActuals = {
        for (final kind in _actualReportKeys.keys) kind: _wireActual(kind),
      };
      _openedBatchRows = {
        for (final key in ['services', 'tasks']) key: List.of(rows[key]!),
      };
      _openedBatchResources = {
        for (final key in workResourceKinds.keys)
          key: resources[key]!.map(normalizedResource).toList(),
      };
    }
    _loadRecordedSignature();
  }

  WorkJson? _reportForBatch(String kind) {
    final key = _actualReportKeys[kind]!;
    final input = widget.pendingBatch == null
        ? null
        : asWorkJson(widget.retained?[kind]);
    if (input == null) return preferredReport(flight, key);
    final target = input['targetSubmissionId'];
    if (target != null) {
      return workRows(flight[key])
          .where((row) => _sameAdHocId(row['id'], target))
          .firstOrNull;
    }
    final base = widget.pendingBatch!.actualsReviewBase;
    if (base?.containsKey(kind) == true && base?[kind] == null) return null;
    return preferredReport(flight, key);
  }

  bool _pendingReportTargetAvailable(String kind, WorkJson? recorded) =>
      widget.pendingBatch == null ||
      asWorkJson(widget.retained?[kind])?['targetSubmissionId'] == null ||
      recorded != null;

  bool _canRemovePendingActual(String kind) =>
      widget.pendingBatch?.attempted != true || widget.retained?[kind] == null;

  @override
  void dispose() {
    widget.flights?.cacheRevision.removeListener(_flightAccessChanged);
    _cachedReviewLifecycle?.dispose();
    _workHighlightTimer?.cancel();
    super.dispose();
  }

  void _flightAccessChanged() {
    if (_flightViewRevoked) return;
    if (_flightViewUnavailable) {
      final editorRoute = ModalRoute.of(context);
      setState(() => _flightViewRevoked = true);
      if (editorRoute != null && !editorRoute.isCurrent) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && editorRoute.isActive) {
            editorRoute.navigator?.popUntil((route) => route == editorRoute);
          }
        });
      }
    } else if (widget.reviewFromCache &&
        !_cachedReviewUnavailable &&
        !_cachedReviewAvailable) {
      setState(() => _cachedReviewUnavailable = true);
    }
  }

  void _restoreReviewedReturn(WorkJson proposal) {
    for (final key in ['services', 'tasks']) {
      final kept = workRows(proposal[key])
          .map((change) => workText(change['recordId'])?.toLowerCase())
          .toSet();
      rows[key]!.removeWhere(
        (row) =>
            workFlag(row, '_recorded') &&
            !kept.contains(workText(row['id'])?.toLowerCase()),
      );
    }
    if (proposal['departure'] == null) {
      departure = null;
      pickedSignature = null;
      signedAt = null;
      editingDeparture = false;
    }
    _restoreProposedWork(proposal);
  }

  void _restoreProposedWork(WorkJson retained) {
    for (final kind in _actualReportKeys.keys) {
      if (asWorkJson(retained[kind]) case final input?) {
        _restoreProposedActual(kind, input);
      }
    }
    _restoreProposedWorkRows(retained);
  }

  void _restoreProposedActual(String kind, WorkJson input) {
    if (kind == 'arrival') {
      arrival = {
        if (widget.pendingBatch == null) ...?originalArrival,
        ...input,
      };
      editingArrival = true;
      if (arrival?['aircraftTypeId'] != recordedArrival?['aircraftTypeId']) {
        aircraftName = _savedTitle('aircraft-types', input['aircraftTypeId']);
      }
    } else {
      departure =
          {if (widget.pendingBatch == null) ...?originalDeparture, ...input}
            ..remove('signatureContent')
            ..remove('signatureSignedAtUtc')
            ..remove('signatureFileName')
            ..remove('signatureContentType');
      editingDeparture = true;
      final png = workText(input['signatureContent']);
      if (png != null) {
        pickedSignature = base64Decode(png);
        signedAt = workText(input['signatureSignedAtUtc']);
      }
    }
  }

  void _restoreProposedWorkRows(WorkJson retained) {
    for (final key in ['services', 'tasks']) {
      for (final change in workRows(
        retained[rtr
            ? key
            : key == 'tasks'
            ? 'taskChanges'
            : 'serviceChanges'],
      )) {
        final id = change['recordId'];
        final match = rows[key]!.indexWhere(
          (row) => _sameAdHocId(row['id'], id),
        );
        final input = asWorkJson(change['input']);
        if (input == null) {
          if (match >= 0) rows[key]!.removeAt(match);
          continue;
        }
        final previous = match >= 0 ? rows[key]![match] : <String, dynamic>{};
        final savedBaseRows = asWorkJson(
          widget.pendingBatch?.recordReviewBase?[key == 'tasks'
              ? 'taskChanges'
              : 'serviceChanges'],
        );
        final savedBase = savedBaseRows?.entries
            .where((row) => _sameAdHocId(row.key, id))
            .firstOrNull
            ?.value;
        final proposal = {
          ...previous,
          ...(widget.pendingBatch == null
              ? input
              : workRecordInput(
                  input,
                  task: key == 'tasks',
                  preserveAttachments: input['attachments'] is List,
                )),
          'id': id,
          if (savedBase != null) '_recorded': true,
          if (input.containsKey('attachments')) '_attachmentsEdited': true,
        };
        if ((widget.recordReviews.isNotEmpty ||
                widget.savedReturnReview != null ||
                widget.pendingReturn != null ||
                widget.pendingBatch != null) &&
            match >= 0) {
          _retainRecordedWorkLabels(previous, proposal, task: key == 'tasks');
        }
        if (widget.creation != null || widget.pendingBatch != null) {
          if (key == 'services') {
            proposal['serviceName'] ??= _savedTitle(
              'services',
              input['serviceId'],
            );
          } else {
            for (final resource in workResourceKinds.keys) {
              if (proposal.containsKey(resource)) {
                proposal[resource] = _restoreResourceTitles(
                  resource,
                  proposal[resource],
                );
              }
            }
          }
        }
        if (match >= 0) {
          rows[key]![match] = proposal;
        } else {
          rows[key]!.add(proposal);
        }
      }
    }
    for (final key in workResourceKinds.keys) {
      if (retained.containsKey(key)) {
        resources[key] = widget.creation == null && widget.pendingBatch == null
            ? workRows(retained[key])
            : _restoreResourceTitles(key, retained[key]);
      }
    }
    if (widget.creation?.pending?.hasAdHocWork == true && nonFlight) {
      submitEmptyWorkOrder = retained.isEmpty;
    }
    dirty = widget.reviewed != null;
  }

  void _retainRecordedWorkLabels(
    WorkJson recorded,
    WorkJson proposed, {
    required bool task,
  }) {
    if (!task && !_sameAdHocId(recorded['serviceId'], proposed['serviceId'])) {
      proposed.remove('serviceName');
    }
    for (final (collection, identity) in [
      ('performers', 'staffMemberId'),
      ('attachments', 'id'),
      if (task)
        for (final key in workResourceKinds.keys) (key, 'resourceId'),
    ]) {
      if (proposed[collection] is! List) continue;
      final previous = workRows(recorded[collection]);
      proposed[collection] = [
        for (final row in workRows(proposed[collection]))
          {
            ...?previous
                .where(
                  (item) =>
                      _sameAdHocId(item['id'], row['id']) &&
                      _sameAdHocId(item[identity], row[identity]),
                )
                .firstOrNull,
            ...row,
          },
      ];
    }
  }

  String? _savedTitle(String catalog, Object? id) =>
      (widget.savedWorkTitles ??
      widget.creation?.savedTitles)?[catalog]?[workText(id)?.toLowerCase()];

  List<WorkJson> _restoreResourceTitles(String key, Object? value) => [
    for (final row in workRows(value))
      {
        ...row,
        'name':
            row['name'] ??
            _savedTitle(workResourceCatalogs[key]!, row['resourceId']),
      },
  ];

  Widget _reviewSection() {
    final retained = widget.retained!;
    final recordedLabel = widget.reviewFromCache
        ? 'Last downloaded values'
        : 'Recorded';
    final list = <Widget>[
      if (widget.reviewed?.error case final message?)
        ListTile(title: Text(message)),
      for (final (title, key, timeKey, live) in [
        ('Arrival', 'arrival', arrivalKey, recordedArrival),
        ('Departure', 'departure', departureKey, recordedDeparture),
      ])
        if (widget.legacyActuals[key] ?? asWorkJson(retained[key])
            case final proposed?) ...[
          ListTile(
            title: Text(workLabel(context, title)),
            subtitle: Text(
              [
                '${workLabel(context, recordedLabel)} · ${_actualReviewSummary(key, timeKey, live)}',
                '${workLabel(context, _unresolvedActuals.containsKey(key) ? 'Saved here' : 'Proposed')} · ${_actualReviewSummary(key, timeKey, _unresolvedActuals.containsKey(key)
                    ? proposed
                    : key == 'arrival'
                    ? arrival
                    : departure)}',
              ].join('\n'),
            ),
          ),
          if (_unresolvedActuals.containsKey(key)) ...[
            ListTile(
              title: Text(
                workLabel(
                  context,
                  'This saved report has no recorded version for comparison. Choose which values to use before saving.',
                ),
              ),
            ),
            WorkActionRow(
              key == 'arrival' ? 'Use saved arrival' : 'Use saved departure',
              onTap: saving
                  ? null
                  : () => _resolveLegacyActual(key, useSaved: true),
            ),
            WorkActionRow(
              key == 'arrival'
                  ? 'Keep recorded arrival'
                  : 'Keep recorded departure',
              onTap: saving
                  ? null
                  : () => _resolveLegacyActual(key, useSaved: false),
            ),
          ],
        ],
      for (final review in widget.recordReviews) _workRecordComparison(review),
      if (widget.resourceReviews.isNotEmpty)
        const WorkNotice('Review the recorded and saved resource lists below.'),
      if (widget.reviewEmptyWork)
        WorkNotice(
          flight['nonFlightWorkOrderSubmittedAtUtc'] == null
              ? 'This save submits the work order without adding entries.'
              : 'This work order was already submitted.',
        ),
      for (final (label, key) in [
        ('Services', rtr ? 'services' : 'serviceChanges'),
        ('Tasks', rtr ? 'tasks' : 'taskChanges'),
      ])
        if (widget.recordReviews.isEmpty && workRows(retained[key]).isNotEmpty)
          ListTile(
            title: Text(label),
            subtitle: Text(
              '${workRows(retained[key]).length} saved changes. Check the proposed values in the form.',
            ),
          ),
      for (final key in workResourceKinds.keys)
        if (retained.containsKey(key))
          ListTile(
            title: Text(workResourceKinds[key]!),
            subtitle: const Text(
              'Check the proposed resource list in the form.',
            ),
          ),
    ];
    return WorkSection('Compare saved changes', children: list);
  }

  Widget _returnReviewSection() {
    final saved = widget.savedReturnReview!;
    final recovering = widget.isNewOccurrence;
    return WorkSection(
      recovering
          ? 'Review saved new return to ramp'
          : 'Compare saved return to ramp',
      children: [
        if (widget.reviewed case QueuedOperation(
          state: QueuedOperationState.failed,
          error: final message?,
        ))
          WorkNotice(message),
        if (recovering && !widget.reviewFromCache)
          const WorkNotice(
            'Review this saved return before submitting it for the flight.',
          ),
        if (!recovering) ...[
          if (!widget.reviewFromCache &&
              widget.returnConflict == null &&
              !_returnAlreadyCurrent)
            const WorkNotice('Apply your changes to the current return below.'),
          _returnReviewValues(saved: saved, recorded: true),
        ],
        _returnReviewValues(saved: saved, recorded: false),
        if (widget.returnConflict case final conflict?
            when !_returnConflictResolved) ...[
          WorkNotice(switch (conflict.problem) {
            WorkRecordReviewProblem.concurrentEdit => 'Some saved and recorded fields changed. Choose which values to keep where they overlap.',
            WorkRecordReviewProblem.changedDeletion => 'The recorded work changed after this removal was saved. Check what would be removed.',
            _ => 'Some saved changes could not be matched to this return.',
          }),
          if (conflict.saved case final proposal?)
            WorkActionRow(
              conflict.problem == WorkRecordReviewProblem.changedDeletion
                  ? 'Apply saved removal'
                  : 'Use saved values for conflicts',
              icon: Icons.check_outlined,
              onTap: () => _chooseReturnReview(proposal),
            ),
          WorkActionRow(
            conflict.canKeepRecorded
                ? 'Keep recorded values for conflicts'
                : 'Edit recorded return',
            icon: conflict.canKeepRecorded
                ? Icons.history_outlined
                : Icons.edit_outlined,
            onTap: () => _chooseReturnReview(
              conflict.recorded,
              keepRecorded: conflict.canKeepRecorded,
            ),
          ),
        ],
        if (_returnAlreadyCurrent)
          const WorkNotice(
            'The recorded return already includes these changes. You can discard the saved copy in Sync Hub.',
          ),
      ],
    );
  }

  void _chooseReturnReview(WorkJson? proposal, {bool keepRecorded = false}) {
    setState(() {
      _returnConflictResolved = true;
      if (proposal != null) _restoreReviewedReturn(proposal);
      _returnAlreadyCurrent = keepRecorded && proposal == null;
      error = null;
    });
  }

  Widget _returnReviewValues({
    required WorkJson saved,
    required bool recorded,
  }) {
    final arrive = recorded ? originalArrival : asWorkJson(saved['arrival']);
    final depart = recorded
        ? originalDeparture
        : asWorkJson(saved['departure']);
    final preview = recorded ? signature : _savedReturnSignature;
    final previewLabel = recorded
        ? 'View recorded signature'
        : 'View saved signature';
    final next = [
      '${workLabel(context, 'Arrival')} · '
          '${formatWorkTime(context, station, arrive?['arrivedAtUtc']) ?? workLabel(context, 'No report')}',
      if (workText(arrive?['remarks']) case final remarks?)
        '${workLabel(context, 'Arrival remarks')} · $remarks',
      if (depart == null)
        workLabel(context, 'No departure recorded')
      else ...[
        '${workLabel(context, 'Departure')} · '
            '${formatWorkTime(context, station, depart['departedAtUtc']) ?? workLabel(context, 'No report')}',
        if (workText(depart['remarks']) case final remarks?)
          '${workLabel(context, 'Departure remarks')} · $remarks',
        if (recorded
            ? occurrence!['hasSignature'] == true
            : depart['signatureContent'] != null)
          workLabel(context, 'Saved customer signature'),
        if (!recorded && depart['removeSignature'] == true)
          workLabel(context, 'Saved signature removal'),
      ],
    ];
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          Text(
            workLabel(
              context,
              recorded
                  ? (widget.reviewFromCache
                        ? 'Last downloaded return'
                        : 'Recorded return')
                  : 'Saved return',
            ),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final line in next) Text(line),
          if (preview != null)
            WorkActionRow(
              previewLabel,
              icon: Icons.draw_outlined,
              onTap: () => _viewSignature(preview, previewLabel),
            ),
          for (final key in ['services', 'tasks'])
            ..._returnReviewWorkValues(key, saved, recorded: recorded),
        ],
      ),
    );
  }

  Uint8List? _decodeSavedReturnSignature() {
    final encoded = workText(
      asWorkJson(widget.savedReturnReview?['departure'])?['signatureContent'],
    );
    if (encoded == null || inlineMediaBytes(encoded) > 2 * 1024 * 1024) {
      return null;
    }
    try {
      return base64Decode(encoded);
    } on FormatException {
      return null;
    }
  }

  List<Widget> _returnReviewWorkValues(
    String key,
    WorkJson saved, {
    required bool recorded,
  }) {
    final current = _recordedWorkIndex(occurrence![key]) ?? const {};
    return [
      for (final change
          in recorded
              ? current.values.map(
                  (row) => {'recordId': row['id'], 'input': row},
                )
              : workRows(saved[key]))
        if (asWorkJson(change['input']) case final value?)
          Text(
            [
              if (key == 'tasks')
                workLabel(
                  context,
                  value['taskType'] == 1 ? 'Minor task' : 'Major task',
                )
              else
                workText(
                      current[workText(change['recordId'])
                          ?.toLowerCase()]?['serviceName'],
                    ) ??
                    workLabel(context, 'Service'),
              _workRecordReviewSummary(
                value,
                _WorkRecordReview(
                  key: key == 'tasks' ? 'taskChanges' : 'serviceChanges',
                  saved: change,
                  recorded:
                      current[workText(change['recordId'])?.toLowerCase()],
                  proposed: null,
                ),
              ),
            ].where((value) => value.isNotEmpty).join('\n'),
          ),
    ];
  }

  Widget _directResourceComparison(String key) {
    final shown = resourcesBefore[key]!;
    final names = {
      for (final row in shown)
        workText(row['resourceId'])!.toLowerCase(): ?workText(row['name']),
    };
    final saved = [
      for (final row in widget.resourceReviews[key]!)
        {
          ...row,
          'name':
              names[workText(row['resourceId'])!.toLowerCase()] ?? row['name'],
        },
    ];
    final editing = _editingReviewedResources.contains(key);
    final needsChoice = _unresolvedResources.contains(key);
    return WorkSection(
      switch (key) {
        'tools' => 'Compare tools',
        'materials' => 'Compare materials',
        _ => 'Compare general support',
      },
      children: [
        _adHocReviewResources(
          context,
          key,
          shown,
          station,
          widget.resourceTitles,
          heading: widget.reviewFromCache
              ? 'Last downloaded resources'
              : 'Recorded resources',
          showRemarks: true,
        ),
        _adHocReviewResources(
          context,
          key,
          saved,
          station,
          widget.resourceTitles,
          heading: 'Saved resources',
          showRemarks: true,
        ),
        if (!editing)
          WorkActionRow(
            'Edit recorded list',
            icon: Icons.edit_outlined,
            reason: _canReviewDirectResources(flight)
                ? null
                : 'Your current permissions do not allow this saved change.',
            onTap: saving || !_canReviewDirectResources(flight)
                ? null
                : () => _chooseResourceList(key, edit: true),
          ),
        if (needsChoice || editing)
          WorkActionRow(
            'Keep recorded list',
            icon: Icons.history_outlined,
            onTap: saving ? null : () => _chooseResourceList(key, edit: false),
          ),
        if (editing)
          const WorkNotice('Apply your changes to the recorded list below.')
        else if (!needsChoice)
          const WorkNotice('The recorded list will be kept.'),
      ],
    );
  }

  void _chooseResourceList(String key, {required bool edit}) {
    _mark(() {
      _unresolvedResources.remove(key);
      if (edit) {
        _editingReviewedResources.add(key);
      } else {
        _editingReviewedResources.remove(key);
        resources[key] = [...resourcesBefore[key]!];
      }
    });
  }

  Widget _workRecordComparison(_WorkRecordReview review) {
    final needsChoice = _unresolvedRecordReviews.contains(review);
    final proposed = rows[_workRecordKeys[review.key]]!
        .where((row) => _sameAdHocId(row['id'], review.id))
        .firstOrNull;
    final saved = asWorkJson(review.saved['input']);
    final title = review.task
        ? ((saved ?? review.recorded)?['taskType'] == 1
              ? 'Minor task'
              : 'Major task')
        : workText(review.recorded?['serviceName']) ?? 'Service';
    final state = needsChoice ? 'Saved on this device' : 'Proposed';
    final next = needsChoice ? saved : proposed;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(13, 13, 13, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 9,
        children: [
          Text(
            workLabel(context, title),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          _workRecordReviewValues(
            widget.reviewFromCache ? 'Last downloaded values' : 'Recorded',
            review.recorded,
            review,
            recorded: true,
          ),
          _workRecordReviewValues(state, next, review),
          if (needsChoice) ...[
            WorkNotice(review.notice!),
            if (review.proposed != null)
              WorkActionRow(
                review.proposed!['input'] == null
                    ? 'Apply saved removal'
                    : 'Use saved work',
                icon: Icons.check_outlined,
                onTap: saving
                    ? null
                    : () => _chooseWorkRecord(review, useSaved: true),
              ),
            WorkActionRow(
              'Keep recorded work',
              icon: Icons.history_outlined,
              onTap: saving
                  ? null
                  : () => _chooseWorkRecord(review, useSaved: false),
            ),
          ],
        ],
      ),
    );
  }

  Widget _workRecordReviewValues(
    String label,
    WorkJson? value,
    _WorkRecordReview review, {
    bool recorded = false,
  }) {
    final theme = Theme.of(context);
    final summary = value == null
        ? workLabel(
            context,
            recorded || review.recorded == null
                ? 'No work recorded'
                : 'Remove work',
          )
        : _workRecordReviewSummary(value, review);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 3,
      children: [
        Text(workLabel(context, label), style: theme.textTheme.titleSmall),
        Text(summary, style: theme.textTheme.bodyMedium),
        if (recorded && value != null)
          for (final (label, author, timestamp) in [
            ('Recorded by {name}', 'createdByDisplayName', 'createdAtUtc'),
            ('Updated by {name}', 'updatedByDisplayName', 'updatedAtUtc'),
          ])
            if (workText(value[author]) case final name?)
              Text(
                [
                  workLabel(context, label).replaceFirst('{name}', name),
                  ?formatWorkTime(context, station, value[timestamp]),
                ].join(' · '),
                style: theme.textTheme.bodySmall,
              ),
      ],
    );
  }

  String _workRecordReviewSummary(WorkJson value, _WorkRecordReview review) {
    final details = Map<String, dynamic>.of(value);
    if (review.recorded case final recorded?) {
      _retainRecordedWorkLabels(recorded, details, task: review.task);
    }
    final start = formatWorkTime(context, station, details['startUtc']);
    final end = formatWorkTime(context, station, details['endUtc']);
    final savedType = asWorkJson(review.saved['input'])?['taskType'];
    final recordedType = review.recorded?['taskType'];
    return [
      if (start != null) end == null ? start : '$start – $end',
      if (review.task &&
          savedType != null &&
          recordedType != null &&
          recordedType != savedType)
        workLabel(
          context,
          details['taskType'] == 1 ? 'Minor task' : 'Major task',
        ),
      if (workText(details['customerReferenceNumber']) case final reference?)
        '${workLabel(context, 'Customer reference')} · $reference',
      if (workText(details['notes']) case final remarks?)
        '${workLabel(context, 'Remarks')} · $remarks',
      for (final item in workRows(details['performers']))
        '${workText(item['fullName']) ?? workLabel(context, 'Employee')} · '
            '${formatWorkTime(context, station, item['endUtc']) ?? workLabel(context, 'Active')}',
      if (review.task)
        for (final key in workResourceKinds.keys)
          for (final item in workRows(details[key]))
            '${workText(item['name']) ?? workLabel(context, 'Recorded resource')} · '
                '${item['quantity'] ?? formatWorkTime(context, station, item['endUtc']) ?? workLabel(context, 'Active')}',
      for (final attachment in workRows(details['attachments']))
        ?workText(attachment['fileName']),
    ].join('\n');
  }

  void _chooseWorkRecord(_WorkRecordReview review, {required bool useSaved}) {
    if (saving || !_unresolvedRecordReviews.contains(review)) return;
    _mark(() {
      if (useSaved) {
        final change = review.proposed;
        if (change == null) return;
        _restoreProposedWorkRows({
          review.key: [change],
        });
      }
      _unresolvedRecordReviews.remove(review);
    });
  }

  String _actualReviewSummary(String kind, String timeKey, WorkJson? report) {
    return _summarizeActual(
      context,
      station,
      timeKey,
      report,
      aircraftName: kind == 'arrival' && report != null
          ? _reviewAircraftName(report)
          : null,
      hasSavedSignature:
          kind == 'departure' &&
          (report?['signatureContent'] != null ||
              identical(report, departure) && pickedSignature != null),
    );
  }

  String? _reviewAircraftName(WorkJson report) {
    final name = workText(report['aircraftTypeModel']);
    final id = workText(report['aircraftTypeId']);
    if (name != null || id == null) return name;

    final recordedName = _sameAdHocId(id, recordedArrival?['aircraftTypeId'])
        ? workText(recordedArrival?['aircraftTypeModel'])
        : null;
    final proposedName = _sameAdHocId(id, arrival?['aircraftTypeId'])
        ? aircraftName
        : null;
    return recordedName ??
        proposedName ??
        workLabel(context, 'Recorded selection');
  }

  WorkJson? _actualsBaseForSave(WorkJson body) {
    final station = workText(flight['stationId']);
    final staff = workText(flight['currentStaffMemberId']);
    final version = workText(flight['rowVersion']);
    if (rtr || station == null || staff == null || !validWorkVersion(version)) {
      return null;
    }
    final reports = <String, dynamic>{
      for (final MapEntry(key: kind, value: reportKey)
          in _actualReportKeys.entries)
        if (body[kind] is WorkJson &&
            flight[reportKey] is List &&
            (flight[reportKey] as List).every((row) => row is WorkJson))
          kind: kind == 'arrival' || originalDeparture == null
              ? kind == 'arrival'
                    ? originalArrival
                    : null
              : {
                  ...originalDeparture!,
                  'signatureVersion': ?workText(
                    recordedDeparture?['signatureVersion'],
                  ),
                },
    };
    return reports.isEmpty
        ? null
        : {
            'flightId': flight['id'],
            'stationId': station,
            'staffMemberId': staff,
            'rowVersion': version,
            ...reports,
          };
  }

  bool _reviewingDirectResources(WorkJson body) =>
      widget.reviewed != null &&
      !rtr &&
      widget.reviewed?.adHocPlanningPublished != true &&
      !widget.reviewed!.hasAdHocAmendment &&
      (widget.resourceReviews.isNotEmpty ||
          widget.reviewEmptyWork ||
          workResourceKinds.keys.any(body.containsKey));

  Future<void> _verifyReviewedChanges(WorkJson body) async {
    if (widget.savedReturnReview != null) {
      await _verifyReviewedReturn(body);
      return;
    }
    final resources = _reviewingDirectResources(body);
    final work =
        widget.reviewed != null &&
        !rtr &&
        (resources ||
            widget.recordReviews.isNotEmpty ||
            _workRecordKeys.keys.any(body.containsKey));
    final actuals =
        _reviewingActuals ||
        (widget.reviewFromCache &&
            _actualReportKeys.keys.any(body.containsKey));
    if (!actuals && !work) return;
    final proposed = <String, dynamic>{
      ...?widget.retained,
      ...widget.legacyActuals,
    };
    final reviewRepository = widget.flights;
    final latest = widget.reviewFromCache
        ? (await reviewRepository!.cachedDetail(flight['id'] as String))?.data
        : reviewRepository == null
        ? asWorkJson(
            await widget.api.read('$_flightsPath/mobile/${flight['id']}'),
          )
        : (await reviewRepository.detail(flight['id'] as String)).data;
    if ((widget.reviewFromCache && !_cachedReviewAvailable) ||
        latest == null ||
        !_sameAdHocId(latest['id'], flight['id']) ||
        !_sameAdHocId(latest['stationId'], flight['stationId']) ||
        !_sameAdHocId(
          latest['currentStaffMemberId'],
          flight['currentStaffMemberId'],
        ) ||
        latest['rowVersion'] != flight['rowVersion'] ||
        (actuals &&
            _actualReportKeys.keys.any((kind) {
              final input =
                  asWorkJson(proposed[kind]) ?? asWorkJson(body[kind]);
              return input != null &&
                  !_canReviewActualTarget(latest, kind, input);
            }))) {
      throw OperationsException(
        widget.reviewFromCache
            ? 'The downloaded flight changed. Reopen this review before saving.'
            : work
            ? 'The recorded work changed. Reopen this review before saving.'
            : 'The recorded actuals changed. Reopen this review before saving.',
      );
    }
    if (!work) return;
    if (flightLocked(latest) ||
        hasOwnCancellation(latest) ||
        (workResourceKinds.keys.any(body.containsKey) &&
            !_canReviewDirectResources(latest)) ||
        (widget.reviewEmptyWork &&
            body.isEmpty &&
            (!_canReviewDirectResources(latest) ||
                latest['nonFlightWorkOrderSubmittedAtUtc'] != null))) {
      throw const OperationsException(
        'Your current permissions do not allow this saved change.',
      );
    }
    if (resources) {
      for (final key in workResourceKinds.keys) {
        if (!widget.resourceReviews.containsKey(key) &&
            !body.containsKey(key)) {
          continue;
        }
        final current = _directResourceRows(latest[key]);
        final shown = _directResourceRows(flight[key]);
        if (current == null ||
            shown == null ||
            !_sameDirectResourceRows(shown, current)) {
          throw const OperationsException(
            'The recorded work changed. Reopen this review before saving.',
          );
        }
      }
    }
    for (final MapEntry(key: key, value: collection)
        in _workRecordKeys.entries) {
      if (!body.containsKey(key)) continue;
      final current = _recordedWorkIndex(latest[collection]);
      final previouslyShown = _recordedWorkIndex(flight[collection]);
      if (current == null || previouslyShown == null) {
        throw const OperationsException(
          'The recorded work changed. Reopen this review before saving.',
        );
      }
      for (final change in workRows(body[key])) {
        final id = workText(change['recordId'])?.toLowerCase();
        if (id == null ||
            current.containsKey(id) != previouslyShown.containsKey(id) ||
            !_canReviewWorkRecord(latest, key, change, current[id])) {
          throw const OperationsException(
            'Your current permissions do not allow this saved change.',
          );
        }
      }
    }
  }

  Future<void> _verifyReviewedReturn(WorkJson body) async {
    final entry = widget.reviewed!;
    final repository = widget.flights;
    final latest = widget.reviewFromCache
        ? (await repository!.cachedDetail(entry.flightId!))?.data
        : repository == null
        ? asWorkJson(
            await widget.api.read('$_flightsPath/mobile/${entry.flightId}'),
          )
        : (await repository.detail(entry.flightId!)).data;
    if (widget.reviewFromCache &&
        (!_cachedReviewAvailable ||
            latest == null ||
            latest['rowVersion'] != flight['rowVersion'])) {
      throw const OperationsException(
        'The downloaded flight changed. Reopen this review before saving.',
      );
    }
    if (widget.isNewOccurrence) {
      final shown = _newReturnCreation;
      final current = latest == null
          ? null
          : ReturnToRampCreation.fromDetail(
              latest,
              entry.returnToRampOccurrenceId!,
            );
      if (shown == null ||
          current == null ||
          shown.rowVersion != current.rowVersion ||
          !shown.matchesScope(current) ||
          !shown.sameTimeline(current)) {
        throw const OperationsException(
          'The return-to-ramp timeline or access changed. Reopen this review before saving.',
        );
      }
      final services = workRows(body['services']);
      final allowed = latest!['allowedServiceIds'];
      if (services.isNotEmpty &&
          (allowed is! List ||
              services.any(
                (change) => !allowed.any(
                  (id) => _sameAdHocId(
                    id,
                    asWorkJson(change['input'])?['serviceId'],
                  ),
                ),
              ))) {
        throw const OperationsException(
          'A saved service is no longer allowed for this return to ramp.',
        );
      }
      return;
    }
    final target = latest == null
        ? null
        : _recordedReturnForReview(latest, entry);
    if (latest == null ||
        target == null ||
        !_sameAdHocId(latest['stationId'], flight['stationId']) ||
        !_sameAdHocId(
          latest['currentStaffMemberId'],
          flight['currentStaffMemberId'],
        ) ||
        latest['rowVersion'] != flight['rowVersion'] ||
        target['sequence'] != occurrence!['sequence'] ||
        target['isOpen'] != occurrence!['isOpen']) {
      throw const OperationsException(
        'The recorded return changed. Reopen this review before saving.',
      );
    }
    if (!_canReviewRecordedReturn(latest, target)) {
      throw const OperationsException(
        'Your current flight status does not allow this return-to-ramp change.',
      );
    }
  }

  bool _awaitsWorkRecordChoice(bool task, WorkJson item) =>
      _unresolvedRecordReviews.any(
        (review) => review.task == task && _sameAdHocId(review.id, item['id']),
      );

  void _resolveLegacyActual(String kind, {required bool useSaved}) {
    final input = _unresolvedActuals[kind];
    if (input == null || saving) return;
    _mark(() {
      _unresolvedActuals.remove(kind);
      if (useSaved) {
        _restoreProposedActual(
          kind,
          widget.queue.mergeReviewedActual(
            kind,
            base: null,
            saved: input,
            recorded: kind == 'arrival' ? originalArrival : originalDeparture,
          ),
        );
      }
    });
  }

  Future<void> _loadRecordedSignature() async {
    if (_flightViewUnavailable) return;
    final report = recordedDeparture;
    if (report == null || report['hasSignature'] != true) return;
    loadingSignature = true;
    try {
      final repository = widget.flights;
      final bytes = repository == null
          ? await _requestLegacySignature(report)
          : await recordedFlightSignature(
              repository,
              flight,
              report,
              ramp: rtr,
            );
      if (mounted && !_flightViewUnavailable && widget.api.isActive) {
        setState(() => signature = bytes);
      }
    } on Exception {
      // The recorded signature remains preserved if its optional preview fails.
    } finally {
      if (mounted) setState(() => loadingSignature = false);
    }
  }

  Future<Uint8List?> _requestLegacySignature(WorkJson report) async {
    final media = flightSignature(report, ramp: rtr);
    final flightId = workText(flight['id']);
    if (flightId == null || media == null || media.requestVersion == null) {
      return null;
    }
    final response = await widget.api.send(
      'GET',
      '$flightsPath/$flightId/${media.route}',
      query: {media.versionParameter: media.requestVersion!},
    );
    final type = response.headers['content-type']?.split(';').first.trim();
    final bytes = response.bodyBytes;
    return type == media.contentType &&
            bytes.isNotEmpty &&
            bytes.length <= media.limit
        ? bytes
        : null;
  }

  WorkJson _newRecord(bool task, {String? serviceId, String? serviceName}) => {
    'id': newWorkId(),
    if (task) 'taskType': 0,
    'serviceId': ?serviceId,
    'serviceName': ?serviceName,
    'performers': [
      {'id': newWorkId(), 'staffMemberId': flight['currentStaffMemberId']},
    ],
  };

  void _mark(VoidCallback change) {
    if (_flightViewUnavailable) return;
    setState(() {
      change();
      if (_arrivalErrors.isNotEmpty) {
        _arrivalErrors = _arrivalProblems(
          submitting: _arrivalErrors.containsKey('remarks'),
        );
      }
      dirty = true;
      _returnAlreadyCurrent = false;
      error = null;
    });
  }

  Future<void> _viewSignature(Uint8List bytes, String title) async {
    if (_flightViewUnavailable) return;
    await showWorkImage(context, bytes, title: workLabel(context, title));
  }

  Future<void> _takeSignature() async {
    if (_flightViewUnavailable) return;
    final bytes = await captureWorkSignature(
      context,
      original: departure?['removeSignature'] == true
          ? null
          : pickedSignature ?? signature,
    );
    if (bytes == null || !mounted) return;
    _mark(() {
      pickedSignature = bytes;
      signedAt = DateTime.now().toUtc().toIso8601String();
      departure?.remove('removeSignature');
    });
  }

  Future<void> _editRecord(bool task, WorkJson? item) async {
    if (_flightViewUnavailable) return;
    final key = task ? 'tasks' : 'services';
    final record = item ?? _newRecord(task);
    final repository = widget.flights;
    final recordId = workText(record['id']);
    final edited = await openWorkPage<WorkJson>(
      context,
      WorkRecordEditor(
        record: record,
        recordedBase: item == null
            ? null
            : rowsBefore[key]!
                  .where((recorded) => recorded['id'] == item['id'])
                  .firstOrNull,
        loadRecordedAttachment: repository == null || recordId == null
            ? null
            : (attachment) async => _flightViewUnavailable
                  ? null
                  : recordedWorkAttachment(
                      repository,
                      flight,
                      task: task,
                      recordId: recordId,
                      occurrenceId: workText(occurrence?['id']),
                      attachment: attachment,
                    ),
        flight: flight,
        catalogs: catalogs,
        station: station,
        task: task,
        arrival: arrivalTime,
        departure: departureTime,
      ),
    );
    if (!mounted || edited == null) return;
    _mark(
      () => rows[key] = item == null
          ? [...rows[key]!, edited]
          : rows[key]!.map((value) => value == item ? edited : value).toList(),
    );
  }

  Future<void> _removeRecord(bool task, WorkJson item) async {
    if (_flightViewUnavailable) return;
    if (workFlag(item, '_recorded') &&
        !await confirmWorkAction(
          context,
          'Remove recorded ${task ? 'task' : 'service'}?',
          'The removal will be saved with the rest of this work order.',
          action: 'Remove',
          destructive: true,
          useRootNavigator: false,
        )) {
      return;
    }
    if (!mounted) return;
    _mark(() {
      rows[task ? 'tasks' : 'services']!.remove(item);
      final id = workText(item['serviceId']);
      if (!task && id != null) hiddenPlanned.add(id);
    });
  }

  Future<void> _editRtr(
    WorkJson? item, {
    QueuedOperation? pendingReturn,
  }) async {
    if (_flightViewUnavailable) return;
    if (dirty) {
      _workSnack(
        context,
        'Save or close these edits before opening a return to ramp.',
      );
      return;
    }
    if (pendingReturn != null) {
      await _editPendingReturn(pendingReturn, item);
      return;
    }
    final entry = item ?? {'id': _unsavedReturnId};
    WorkJson? timeline;
    String? predecessor;
    if (item == null) {
      final latest = await flightWorkProjection(flight, widget.queue);
      if (!mounted || _flightViewUnavailable) return;
      timeline = latest.returnTimeline;
      predecessor = latest.waitsForOperationId;
      if (timeline == null ||
          predecessor != widget.returnPredecessorId ||
          !_mayAddReturn(timeline, predecessor)) {
        _workSnack(
          context,
          'Saved work changed. Reopen the flight before adding a return to ramp.',
        );
        return;
      }
    }
    final draft = asWorkJson(
      await widget.queue.savedDraft(_draftKey(flight, entry)),
    );
    if (!mounted || _flightViewUnavailable) return;
    await openWorkPage<void>(
      context,
      _FlightWorkPage(
        api: widget.api,
        queue: widget.queue,
        flight: flight,
        occurrence: entry,
        isNewOccurrence: item == null,
        returnTimeline: timeline,
        returnPredecessorId: predecessor,
        draft: draft,
        flights: widget.flights,
      ),
    );
    if (!mounted || _flightViewUnavailable) return;
    Navigator.pop(context);
  }

  Future<void> _editPendingReturn(
    QueuedOperation selected,
    WorkJson? item,
  ) async {
    try {
      final saved = await widget.queue.pendingReturnFor(selected.id);
      if (!mounted || _flightViewUnavailable) return;
      if (saved == null ||
          !_sameAdHocId(saved.entry.returnToRampOccurrenceId, item?['id']) ||
          !_hasSavedReturnShape(saved.desired)) {
        throw const OperationsException(
          'The saved return changed. Reopen the flight before editing it.',
        );
      }
      final target = _pendingReturnTarget(
        flight,
        saved.entry,
        widget.api.subject,
      );
      final timeline = target == null
          ? null
          : await _readPendingReturnTimeline(saved.entry);
      if (!mounted || _flightViewUnavailable) return;
      if (target == null || timeline == null) {
        throw const OperationsException(
          'The saved return changed. Reopen the flight before editing it.',
        );
      }
      await openWorkPage<void>(
        context,
        _FlightWorkPage(
          api: widget.api,
          queue: widget.queue,
          flight: flight,
          occurrence: target,
          isNewOccurrence: saved.entry.returnToRampCreation != null,
          returnTimeline: timeline,
          pendingReturn: saved.entry,
          draft: asWorkJson(saved.draft),
          retained: saved.desired,
          flights: widget.flights,
        ),
      );
      if (mounted && !_flightViewUnavailable) Navigator.pop(context);
    } on Exception catch (failure) {
      if (mounted && !_flightViewUnavailable) {
        _workSnack(
          context,
          failure is OperationsException
              ? failure.message
              : 'Could not open saved work. Try again.',
        );
      }
    }
  }

  Future<WorkJson?> _readPendingReturnTimeline(QueuedOperation opened) async {
    final pending = (await widget.queue.entries())
        .where(
          (entry) =>
              entry.state == QueuedOperationState.pending &&
              _sameAdHocId(entry.flightId, flight['id']),
        )
        .toList();
    final current = pending.where((entry) => entry.id == opened.id).firstOrNull;
    if (current == null ||
        current.returnRevision != opened.returnRevision ||
        _pendingReturnTarget(flight, current, widget.api.subject) == null) {
      return null;
    }
    final projection = await flightWorkProjection(
      flight,
      widget.queue,
      entries: pending,
    );
    final merged = _recordedWorkIndex(projection.flight['returnToRamps']);
    if (projection.visibleEntries.length != pending.length ||
        merged == null ||
        !_validReturnTimes(merged.values) ||
        pending
            .where((entry) => entry.returnToRampOccurrenceId != null)
            .any(
              (entry) =>
                  merged[entry.returnToRampOccurrenceId!.toLowerCase()] == null,
            )) {
      return null;
    }
    return projection.flight;
  }

  bool _mayAddReturn(WorkJson timeline, String? predecessor) =>
      workRows(flight['departureSubmissions']).isNotEmpty &&
      mayAddRtr(timeline) &&
      widget.reviewed == null &&
      (predecessor == null
          ? widget.pending == null
          : ReturnToRampCreation.fromDetail(timeline, _unsavedReturnId) !=
                null);

  Map<String, String> _arrivalProblems({required bool submitting}) {
    if (rtr || nonFlight || arrival == null) return const {};
    return {
      if (arrivalTime == null) 'ata': 'Choose the actual arrival time.',
      if (workText(arrival?['aircraftTypeId']) == null)
        'aircraftTypeId': 'Select an aircraft type.',
      if (workText(arrival?['aircraftTailNumber']) == null)
        'aircraftTailNumber': 'Enter the aircraft tail number.',
      if (submitting &&
          flightIsAdHoc(flight) &&
          flight['customerId'] == unknownCustomerId &&
          workText(arrival?['remarks']) == null)
        'remarks': 'Enter Arrival Remarks for the Unknown customer.',
    };
  }

  void _showArrivalProblems(Map<String, String> problems) {
    setState(() {
      _arrivalErrors = problems;
      error = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_arrivalErrors, problems)) return;
      final field = _arrivalFieldKeys[problems.keys.first]?.currentContext;
      if (field != null) {
        unawaited(
          Scrollable.ensureVisible(
            field,
            alignment: .18,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          ),
        );
      }
    });
  }

  String? _validate(
    WorkJson body,
    List<WorkJson> services,
    List<WorkJson> tasks,
  ) {
    if (rtr && arrivalTime == null) return 'Choose the return-to-ramp arrival.';
    if (departure != null && (departureTime == null || !arrived)) {
      return 'Record valid arrival details and choose the actual departure time.';
    }
    if (arrivalTime case final start?) {
      if (departureTime?.isBefore(start) ?? false) {
        return 'Departure cannot be before arrival.';
      }
    }
    if (!arrived &&
        (services.any((item) => workTime(item['startUtc']) != null) ||
            tasks.any((item) => workTime(item['startUtc']) != null))) {
      return 'Record arrival before starting services or tasks.';
    }

    final changedServiceIds =
        workRows(body[rtr ? 'services' : 'serviceChanges'])
            .where((item) => item['input'] != null)
            .map((item) => item['recordId'])
            .toSet();
    final changedTaskIds = workRows(body[rtr ? 'tasks' : 'taskChanges'])
        .where((item) => item['input'] != null)
        .map((item) => item['recordId'])
        .toSet();
    final validateAll = body['arrival'] != null || body['departure'] != null;
    for (final (items, changed, task) in [
      (services, changedServiceIds, false),
      (tasks, changedTaskIds, true),
    ]) {
      for (final row in items) {
        if (workTime(row['startUtc']) == null ||
            !validateAll && !changed.contains(row['id'])) {
          continue;
        }
        final issue = validateWorkRecord(
          row,
          task: task,
          arrival: arrivalTime,
          departure: departureTime,
        );
        if (issue != null) {
          return '${task ? 'Task' : workText(row['serviceName']) ?? 'Service'}: $issue';
        }
      }
    }
    for (var i = 0; i < services.length; i++) {
      final first = services[i];
      final from = workTime(first['startUtc']);
      if (from == null) continue;
      for (final other in services.skip(i + 1)) {
        final otherFrom = workTime(other['startUtc']);
        if (otherFrom != null &&
            first['serviceId'] == other['serviceId'] &&
            (changedServiceIds.contains(first['id']) ||
                changedServiceIds.contains(other['id'])) &&
            workPeriodsOverlap(
              from,
              workTime(first['endUtc']),
              otherFrom,
              workTime(other['endUtc']),
            )) {
          return 'Occurrences of the same service cannot overlap.';
        }
      }
    }

    if (body['departure'] != null) {
      final started = services.where(
        (item) => workTime(item['startUtc']) != null,
      );
      if (rtr) {
        if (![...started, ...tasks].any(
          (row) =>
              workTime(row['startUtc']) != null &&
              workTime(row['endUtc']) != null,
        )) {
          return 'Finish at least one service or task before departure from this return to ramp.';
        }
      } else {
        for (final planned in workRows(flight['plannedServices'])) {
          if (planned['isAircraftPerLanding'] != true &&
              !started.any(
                (item) => item['serviceId'] == planned['serviceId'],
              )) {
            return 'Record ${planned['name'] ?? 'each planned service'} before departure.';
          }
        }
      }
    }

    if (rtr && widget.pendingReturn == null) {
      if (_returnTimelineIssue(returnTimeline) case final issue?) return issue;
    }

    for (final key in workResourceKinds.keys) {
      if (body.containsKey(key)) {
        final issue = validateWorkResources(resources[key]!);
        if (issue != null) return '${workResourceKinds[key]}: $issue';
      }
    }
    return null;
  }

  String? _returnTimelineIssue(WorkJson timeline) {
    final relevant = workRows(timeline['returnToRamps']);
    final sequence = occurrence?['sequence'] as int? ?? 2147483647;
    final start = arrivalTime!;
    final pending = widget.pendingReturn != null;
    final past = relevant.where(
      (row) => (row['sequence'] as int? ?? 0) < sequence,
    );
    final creation = _newReturnCreation;
    if (creation != null) {
      if (!creation.allowsArrival(arrival?[arrivalKey])) {
        return creation.lastSequence > 0
            ? 'Arrival must follow all earlier returns to ramp.'
            : 'Arrival must follow the flight’s departure.';
      }
    } else if (pending ||
        widget.isNewOccurrence ||
        workTime(recordedArrival?['arrivedAtUtc']) != start) {
      if (past.any((entry) {
        final time = workTime(entry['departedAtUtc']);
        return time == null || !start.isAfter(time);
      })) {
        return 'Arrival must follow all earlier returns to ramp.';
      }
      if (past.isEmpty) {
        final departures = pending
            ? workRows(timeline['departureSubmissions'])
            : [?preferredReport(timeline, 'departureSubmissions')];
        if (departures.isEmpty ||
            departures.any((report) {
              final boundary = workTime(report['atd']);
              return boundary == null || !start.isAfter(boundary);
            })) {
          return 'Arrival must follow the flight’s departure.';
        }
      }
    }
    if (pending ||
        widget.isNewOccurrence ||
        workTime(recordedDeparture?['departedAtUtc']) != departureTime) {
      final upcoming = [
        ...relevant,
        if (pending) ...workRows(flight['returnToRamps']),
      ].where((row) => (row['sequence'] as int? ?? 0) > sequence);
      for (final item in upcoming) {
        final later = workTime(item['arrivedAtUtc']);
        if (departureTime == null ||
            later != null && !departureTime!.isBefore(later)) {
          return 'Departure must precede the next return to ramp.';
        }
      }
    }
    return null;
  }

  WorkJson? _wireActual(String kind) {
    if (kind == 'arrival') {
      if (arrival == null) return null;
      return {
        ...arrival!,
        if (!rtr) ...{
          'aircraftTailNumber': workText(arrival!['aircraftTailNumber'])
              ?.toUpperCase(),
          'customerWorkReferenceNumber': workText(
            arrival!['customerWorkReferenceNumber'],
          )?.toUpperCase(),
        },
      };
    }
    if (departure == null) return null;
    return {
      ...departure!,
      if (pickedSignature != null) ...{
        'signatureContent': base64Encode(pickedSignature!),
        'signatureSignedAtUtc': signedAt,
        if (rtr) ...{
          'signatureFileName': 'signature.png',
          'signatureContentType': 'image/png',
        },
      },
    };
  }

  /// Overlay only edits made after this editor opened. The durable desired
  /// body retains untouched members, their stable IDs and their media.
  WorkJson _updatedBatchBody() {
    final retained = widget.retained!;
    final desired = {...retained};
    for (final kind in _actualReportKeys.keys) {
      final input = _wireActual(kind);
      if (jsonEncode(_openedBatchActuals[kind]) == jsonEncode(input)) continue;
      if (input == null) {
        desired.remove(kind);
      } else {
        desired[kind] = input;
      }
    }
    for (final MapEntry(key: kind, value: section) in _workRecordKeys.entries) {
      final changes = workRecordChanges(
        _openedBatchRows[section]!,
        rows[section]!,
        task: section == 'tasks',
      );
      if (changes.isEmpty) continue;
      final existing = _recordedWorkIndex(
        retained[kind] ?? [],
        idKey: 'recordId',
      )!;
      final base = asWorkJson(widget.pendingBatch!.recordReviewBase?[kind]);
      for (final change in changes) {
        final id = workText(change['recordId'])!.toLowerCase();
        final original = base?.entries
            .where((record) => _sameAdHocId(record.key, id))
            .firstOrNull;
        final recorded = original != null
            ? original.value != null
            : rowsBefore[section]!.any((row) => _sameAdHocId(row['id'], id));
        if (change['input'] == null && !recorded) {
          existing.remove(id);
        } else {
          existing[id] = change;
        }
      }
      if (existing.isEmpty) {
        desired.remove(kind);
      } else {
        desired[kind] = existing.values.toList();
      }
    }
    for (final key in workResourceKinds.keys) {
      if (!_sameDirectResourceRows(
        _openedBatchResources[key]!,
        resources[key]!,
      )) {
        desired[key] = resources[key]!.map(normalizedResource).toList();
      }
    }
    return desired;
  }

  ({WorkJson? actuals, WorkJson? records}) _pendingBatchBases(WorkJson body) {
    final pending = widget.pendingBatch!;
    final version = pending.ifMatch?.replaceAll('"', '');
    final unchangedVersion = version == flight['rowVersion'];
    final authority = pending.actualsReviewBase ?? pending.recordReviewBase!;
    final scope = {
      for (final key in [
        'flightId',
        'stationId',
        'staffMemberId',
        'rowVersion',
      ])
        key: authority[key],
    };
    final existing = widget.retained!;
    final observedActuals = unchangedVersion ? _actualsBaseForSave(body) : null;
    final actuals = <String, dynamic>{};
    for (final kind in _actualReportKeys.keys.where(body.containsKey)) {
      final base = existing.containsKey(kind)
          ? pending.actualsReviewBase
          : observedActuals;
      if (base?.containsKey(kind) == true) actuals[kind] = base![kind];
      if (!existing.containsKey(kind) && base?.containsKey(kind) != true) {
        _needBatchBase();
      }
    }
    final observedRecords = unchangedVersion
        ? widget.queue.captureRecordReviewBase(flight, body)
        : null;
    final records = <String, dynamic>{};
    for (final kind in _workRecordKeys.keys.where(body.containsKey)) {
      final previous = _recordedWorkIndex(
        existing[kind] ?? [],
        idKey: 'recordId',
      )!;
      final originals = <String, dynamic>{};
      for (final change in workRows(body[kind])) {
        final id = workText(change['recordId'])!;
        final retained = previous.containsKey(id.toLowerCase());
        final base = asWorkJson(
          (retained ? pending.recordReviewBase : observedRecords)?[kind],
        );
        final original = base?.entries
            .where((row) => _sameAdHocId(row.key, id))
            .firstOrNull;
        if (original != null) originals[id] = original.value;
        if (!retained && original == null) _needBatchBase();
      }
      if (originals.isNotEmpty) records[kind] = originals;
    }
    final resourceBases = {
      ...?asWorkJson(observedRecords?['batchResources']),
      ...?asWorkJson(pending.recordReviewBase?['batchResources']),
    };
    resourceBases.removeWhere((kind, _) => body[kind] is! List);
    if (resourceBases.isNotEmpty) records['batchResources'] = resourceBases;
    if (!unchangedVersion &&
        workResourceKinds.keys.any(
          (key) => body.containsKey(key) && !existing.containsKey(key),
        )) {
      _needBatchBase();
    }
    return (
      actuals: actuals.isEmpty ? null : {...scope, ...actuals},
      records: records.isNotEmpty || nonFlight ? {...scope, ...records} : null,
    );
  }

  Never _needBatchBase() => throw const OperationsException(
    'Sync the earlier save or review it before adding work.',
  );

  Future<void> _save() async {
    if (saving ||
        _confirmingSave ||
        !editable ||
        _unresolvedActuals.isNotEmpty ||
        _unresolvedRecordReviews.isNotEmpty ||
        _unresolvedResources.isNotEmpty) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final creation = widget.creation;
    if (creation?.validatePlanning() case final issue?) {
      setState(() => error = issue);
      return;
    }
    final pendingBatch = widget.pendingBatch != null;
    final body = pendingBatch ? _updatedBatchBody() : <String, dynamic>{};
    final services = rows['services']!;
    final tasks = rows['tasks']!;
    final arrivalChanged = pendingBatch
        ? body['arrival'] != (widget.retained?['arrival'])
        : jsonEncode(originalArrival) != jsonEncode(arrival);
    final departureChanged = pendingBatch
        ? body['departure'] != (widget.retained?['departure'])
        : jsonEncode(originalDeparture) != jsonEncode(departure) ||
              pickedSignature != null;
    if (!pendingBatch) {
      if (arrival != null && (rtr || arrivalChanged)) {
        body['arrival'] = _wireActual('arrival');
      }
      if (departure != null && (rtr || departureChanged)) {
        body['departure'] = _wireActual('departure');
      }
      for (final (section, batchKey, task) in [
        ('services', 'serviceChanges', false),
        ('tasks', 'taskChanges', true),
      ]) {
        final changes = workRecordChanges(
          rowsBefore[section]!,
          rows[section]!,
          task: task,
          all: rtr,
        );
        if (changes.isNotEmpty || rtr) body[rtr ? section : batchKey] = changes;
      }
      if (!rtr &&
          nonFlight &&
          (creation != null || workFlag(flight, 'canSaveFlightResources'))) {
        for (final key in workResourceKinds.keys) {
          final current = resources[key]!;
          final original = resourcesBefore[key]!;
          final changed = widget.resourceReviews.containsKey(key)
              ? _editingReviewedResources.contains(key) &&
                    !_sameDirectResourceRows(original, current)
              : jsonEncode(current) != jsonEncode(original);
          if (changed) {
            body[key] = resources[key]!.map(normalizedResource).toList();
          }
        }
      }
    }
    if (creation != null &&
        (!_canSaveAdHocInput(flight, body) ||
            submitEmptyWorkOrder && !_allowsEmptySubmission)) {
      setState(
        () => error = 'Your current permissions cannot save this first work.',
      );
      return;
    }
    final submitReviewedEmpty =
        widget.reviewEmptyWork &&
        body.isEmpty &&
        _allowsEmptySubmission &&
        _canReviewDirectResources(flight);
    if (widget.reviewed != null && body.isEmpty && !submitReviewedEmpty) {
      setState(
        () => error = 'The latest flight already has these values. You can discard this saved copy in Sync Hub.',
      );
      return;
    }
    final arrivalProblems = _arrivalProblems(
      submitting: body['arrival'] != null,
    );
    if (arrivalProblems.isNotEmpty) {
      _showArrivalProblems(arrivalProblems);
      return;
    }
    final issue = _validate(body, services, tasks);
    if (issue != null) {
      setState(() => error = issue);
      return;
    }
    var mediaSize = 0;
    for (final change in [
      ...workRows(body[rtr ? 'services' : 'serviceChanges']),
      ...workRows(body[rtr ? 'tasks' : 'taskChanges']),
    ]) {
      for (final media in workRows(
        asWorkJson(change['input'])?['attachments'],
      )) {
        final content = workText(media['content']);
        if (content != null) mediaSize += inlineMediaBytes(content);
      }
    }
    if (mediaSize + (pickedSignature?.length ?? 0) > 100 * 1024 * 1024) {
      setState(() => error = 'New media in this save exceeds 100 MB.');
      return;
    }

    final submitsWork = body.isNotEmpty || canSubmitEmpty;
    _confirmingSave = widget.reviewed != null;
    try {
      if (_confirmingSave && !useAppleWorkWidgets(context)) {
        // Settle the editor's focus before opening a new modal semantics barrier.
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || _flightViewUnavailable) return;
      }
      if (widget.reviewed != null &&
          !await confirmWorkAction(
            context,
            widget.reviewFromCache
                ? 'Save on this device?'
                : 'Save reviewed changes?',
            widget.reviewFromCache
                ? 'These changes use the last downloaded version. If the flight changed, Sync Hub will ask you to review them again.'
                : rtr && widget.isNewOccurrence
                ? 'Confirm this saved return after checking its arrival, departure and work.'
                : 'The proposed values in this form will replace the latest recorded values shown above. Confirm after checking the affected sections.',
            action: widget.reviewFromCache
                ? 'Save on this device'
                : 'Save reviewed changes',
            useRootNavigator: widget.flights == null,
            waitForDismissal: !useAppleWorkWidgets(context),
          )) {
        return;
      }
      if (!mounted || _flightViewUnavailable) return;
      _confirmingSave = false;
      setState(() {
        saving = true;
        error = null;
      });
      if (!rtr &&
          (arrivalChanged || departureChanged) &&
          workRows(flight['cancellationSubmissions'])
              .any((item) => !ownWorkReport(flight, item))) {
        final acknowledged = await confirmWorkAction(
          context,
          'A cancellation was recorded',
          'Another employee reported this flight canceled. Confirm that you want to save actuals for this flight.',
          action: 'Confirm',
          useRootNavigator: widget.flights == null,
        );
        if (!acknowledged || !mounted || _flightViewUnavailable) return;
        for (final key in ['arrival', 'departure']) {
          asWorkJson(body[key])?['acknowledgeConflictingSubmission'] = true;
        }
      }
      await _verifyReviewedChanges(body);
      if (!mounted || _flightViewUnavailable) return;
      final flightId = flight['id'] as String;
      final draft = {
        for (final key in ['services', 'tasks'])
          key: rows[key]!
              .where(
                (item) =>
                    !workFlag(item, '_recorded') && item['startUtc'] == null,
              )
              .toList(),
        'hiddenPlanned': hiddenPlanned.toList(),
      };
      final retainsLocalData = draft.values.any((items) => items.isNotEmpty);
      final draftUpdate = OperationDraftUpdate(
        _draftKey(flight, occurrence),
        retainsLocalData ? draft : null,
      );
      if (creation != null &&
          (creation.planningBaseline == null || creation.planningDirty)) {
        await _saveCreation(creation, draftUpdate, submitsWork ? body : null);
      } else if (widget.pendingBatch case final pending?) {
        final bases = _pendingBatchBases(body);
        await widget.queue.updatePendingBatch(
          pending.id,
          expectedRevision: pending.batchRevision,
          desired: body,
          draft: draftUpdate,
          actualsReviewBase: bases.actuals,
          recordReviewBase: bases.records,
        );
      } else if (widget.pendingReturn case final pending?) {
        final timeline = await _readPendingReturnTimeline(pending);
        if (!mounted || _flightViewUnavailable) return;
        if (timeline == null) {
          throw const OperationsException(
            'The saved return changed. Reopen the flight before editing it.',
          );
        }
        if (_returnTimelineIssue(timeline) case final issue?) {
          throw OperationsException(issue);
        }
        await widget.queue.updatePendingReturn(
          pending.id,
          expectedRevision: pending.returnRevision,
          desired: body,
          draft: draftUpdate,
        );
      } else if (submitsWork) {
        await widget.queue.enqueue(
          id: newWorkId(),
          flightId: flightId,
          label:
              '${_flightName(flight)} · ${rtr ? 'Return to ramp' : 'Operational work'}',
          method: 'PUT',
          path: rtr
              ? widget.reviewed?.path ??
                    '$_flightsPath/$flightId/returns-to-ramp/${occurrence!['id']}'
              : '$_flightsPath/$flightId/operations-batch',
          ifMatch: '"${flight['rowVersion']}"',
          body: body,
          replacesReviewedId: widget.reviewed?.id,
          batchIsFlight:
              !rtr &&
                  widget.reviewed?.hasAdHocWork != true &&
                  widget.reviewed?.adHocPlanningPublished != true &&
                  widget.reviewed?.hasAdHocAmendment != true
              ? !nonFlight
              : null,
          actualsReviewBase: _actualsBaseForSave(body),
          reviewedActuals:
              _reviewingActuals ||
              (!rtr &&
                  widget.reviewFromCache &&
                  _actualReportKeys.keys.any(body.containsKey)),
          recordReviewBase: rtr
              ? null
              : widget.queue.captureRecordReviewBase(flight, body),
          reviewedRecords:
              widget.reviewed != null &&
              !rtr &&
              widget.reviewed?.adHocPlanningPublished != true &&
              (_reviewingDirectResources(body) ||
                  widget.recordReviews.isNotEmpty ||
                  _workRecordKeys.keys.any(body.containsKey)),
          returnToRampCreation: _newReturnCreation,
          waitsForOperationId: widget.returnPredecessorId,
          returnToRampReviewBase: rtr && !widget.isNewOccurrence
              ? widget.queue.captureReturnToRampReviewBase(
                  flight,
                  occurrence!['id'] as String,
                )
              : null,
          draft: draftUpdate,
        );
      } else {
        await widget.queue.saveDraft(draftUpdate);
      }
      if (mounted && !_flightViewUnavailable) {
        _workSnack(context, switch ((creation, submitsWork)) {
          (
            _AdHocCreation(pending: QueuedOperation(hasAdHocWork: true)),
            false,
          ) =>
            'First work removed from the saved changes.',
          (_AdHocCreation(pending: null), false) ||
          (
            _AdHocCreation(planningDirty: true),
            false,
          ) => 'AdHoc details saved on this device.',
          _ => 'Work saved on this device.',
        });
        Navigator.pop(context);
      }
    } on Exception catch (failure) {
      if (mounted && !_flightViewUnavailable) {
        setState(
          () => error =
              (creation != null ||
                      widget.reviewed != null ||
                      widget.returnPredecessorId != null ||
                      widget.pendingReturn != null ||
                      widget.pendingBatch != null) &&
                  failure is OperationsException
              ? failure.message
              : 'Could not save these changes on this device. Your edits are still open.',
        );
      }
    } finally {
      _confirmingSave = false;
      if (mounted && saving) setState(() => saving = false);
    }
  }

  Future<void> _saveCreation(
    _AdHocCreation creation,
    OperationDraftUpdate draft,
    WorkJson? work,
  ) async {
    if (creation.pending case final pending?) {
      await widget.queue.updatePendingAdHoc(
        pending.id,
        expectedRevision: pending.adHocRevision,
        planning: creation.planningDirty ? creation.planning : null,
        adHocWork: work,
        draft: draft,
        label: creation.planningDirty
            ? '${_flightName(flight)} · ${pending.isExistingAdHocPlanning ? 'Planning details' : 'New AdHoc'}'
            : null,
        clearAdHocWork: pending.hasAdHocWork && work == null,
      );
      return;
    }
    final flightId = flight['id'] as String;
    final baseline = creation.planningBaseline;
    await widget.queue.enqueue(
      id: newWorkId(),
      flightId: flightId,
      label:
          '${_flightName(flight)} · ${baseline == null ? 'New AdHoc' : 'Planning details'}',
      method: 'PUT',
      path:
          '$_flightsPath/mobile/adhoc/$flightId${baseline == null ? '' : '/details'}',
      ifMatch: baseline?['rowVersion'] as String?,
      expectedStationId: flight['stationId'] as String,
      body: creation.planning,
      draft: draft,
      adHocWork: work,
      adHocPlanningBaseline: baseline,
    );
  }

  Future<void> _recordActual({required bool isArrival}) async {
    if (_flightViewUnavailable) return;
    final seed = isArrival
        ? flight['scheduledArrivalUtc']
        : flight['scheduledDepartureUtc'] ?? arrival?[arrivalKey];
    final picked = await pickWorkStationTime(
      context,
      station,
      null,
      workTime(seed),
    );
    if (picked == null || !mounted) return;
    _mark(() {
      if (isArrival) {
        arrival = {arrivalKey: picked};
        editingArrival = true;
      } else {
        departure = {departureKey: picked};
        editingDeparture = true;
      }
    });
  }

  Widget _arrivalSection() {
    if (arrival == null) {
      return WorkSection(
        'Arrival',
        children: [
          if (canArrival)
            WorkActionRow(
              'Record actual arrival',
              icon: Icons.flight_land_outlined,
              onTap: () => _recordActual(isArrival: true),
            )
          else
            ListTile(title: Text(workLabel(context, 'No arrival recorded'))),
        ],
      );
    }
    final editing = editingArrival && canArrival;
    return WorkSection(
      'Arrival',
      children: [
        WorkDateRow(
          key: _arrivalFieldKeys['ata'],
          label: 'Actual arrival',
          station: station,
          value: arrival?[arrivalKey],
          error: _arrivalErrors['ata'],
          seed: flight['scheduledArrivalUtc'],
          onChanged: editing
              ? (value) => _mark(() => arrival![arrivalKey] = value)
              : null,
        ),
        if (!rtr) ...[
          WorkOptionRow(
            key: _arrivalFieldKeys['aircraftTypeId'],
            label: 'Aircraft',
            catalog: 'aircraft-types',
            catalogs: catalogs,
            selected: arrival?['aircraftTypeId'],
            error: _arrivalErrors['aircraftTypeId'],
            currentName: aircraftName,
            recordedAircraft: switch (workText(
              recordedArrival?['aircraftTypeId'],
            )) {
              final id? => (
                id: id,
                model:
                    workText(recordedArrival?['aircraftTypeModel']) ??
                    workLabel(context, 'Aircraft type unavailable'),
              ),
              null => null,
            },
            onChanged: editing
                ? (option) => _mark(() {
                    arrival!['aircraftTypeId'] = option?['id'];
                    aircraftName = option == null
                        ? null
                        : WorkOptionRow.titleFor('aircraft-types', option);
                  })
                : null,
          ),
          WorkTextRow(
            key: _arrivalFieldKeys['aircraftTailNumber'],
            label: 'Tail number',
            value: arrival?['aircraftTailNumber'],
            error: _arrivalErrors['aircraftTailNumber'],
            uppercase: true,
            onChanged: editing
                ? (value) => _mark(() => arrival!['aircraftTailNumber'] = value)
                : null,
          ),
          WorkTextRow(
            label: 'Work package number',
            value: arrival?['customerWorkReferenceNumber'],
            uppercase: true,
            onChanged: editing
                ? (value) => _mark(
                    () => arrival!['customerWorkReferenceNumber'] = value,
                  )
                : null,
          ),
        ],
        if (editing || workText(arrival?['remarks']) != null)
          WorkTextRow(
            key: _arrivalFieldKeys['remarks'],
            label: 'Arrival remarks',
            value: arrival?['remarks'],
            error: _arrivalErrors['remarks'],
            maxLength: 2000,
            multiline: true,
            onChanged: editing
                ? (value) => _mark(() => arrival!['remarks'] = value)
                : null,
          ),
        if (recordedArrival != null && canArrival && !editing)
          ListTile(
            title: Text(workLabel(context, 'Update arrival details')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => setState(() => editingArrival = true),
          ),
        if (recordedArrival == null &&
            (canArrival || widget.creation != null && editable) &&
            _canRemovePendingActual('arrival') &&
            !rtr)
          ListTile(
            leading: const Icon(Icons.remove_circle_outline),
            textColor: Theme.of(context).colorScheme.error,
            iconColor: Theme.of(context).colorScheme.error,
            title: Text(
              workLabel(
                context,
                widget.creation?.pending?.hasAdHocWork == true
                    ? 'Remove unsent arrival'
                    : 'Remove unsaved arrival',
              ),
            ),
            onTap: () => _mark(() {
              arrival = null;
              editingArrival = false;
            }),
          ),
      ],
    );
  }

  Widget _departureSection() {
    if (departure == null) {
      return WorkSection(
        'Departure',
        children: [
          if (canDeparture)
            WorkActionRow(
              'Record actual departure',
              icon: Icons.flight_takeoff_outlined,
              reason: _readyForWork
                  ? null
                  : 'Record valid arrival details first',
              onTap: _readyForWork
                  ? () => _recordActual(isArrival: false)
                  : null,
            )
          else
            ListTile(title: Text(workLabel(context, 'No departure recorded'))),
        ],
      );
    }
    final editing = editingDeparture && canDeparture;
    final removingSignature = rtr && departure?['removeSignature'] == true;
    final bytes = removingSignature ? null : pickedSignature ?? signature;
    return WorkSection(
      'Departure',
      children: [
        WorkDateRow(
          label: 'Actual departure',
          station: station,
          value: departure?[departureKey],
          seed: flight['scheduledDepartureUtc'] ?? arrival?[arrivalKey],
          onChanged: editing
              ? (value) => _mark(() => departure![departureKey] = value)
              : null,
        ),
        if (editing ||
            bytes != null ||
            recordedDeparture?['hasSignature'] == true)
          ListTile(
            leading: const Icon(Icons.draw_outlined),
            title: Text(workLabel(context, 'Customer signature')),
            subtitle: Text(
              workLabel(
                context,
                removingSignature
                    ? 'Recorded signature will be removed'
                    : bytes != null
                    ? 'Signature recorded'
                    : loadingSignature
                    ? 'Loading saved signature'
                    : recordedDeparture?['hasSignature'] == true
                    ? 'Saved signature preview unavailable'
                    : 'Optional',
              ),
            ),
            trailing: bytes == null
                ? null
                : SizedBox(
                    width: 68,
                    height: 40,
                    child: Image.memory(
                      bytes,
                      semanticLabel: workLabel(
                        context,
                        'Customer signature preview',
                      ),
                    ),
                  ),
            onTap: editing && !loadingSignature
                ? _takeSignature
                : (bytes == null
                      ? null
                      : () => _viewSignature(bytes, 'Customer signature')),
          ),
        if (editing &&
            removingSignature &&
            recordedDeparture?['hasSignature'] == true)
          WorkActionRow(
            'Keep recorded signature',
            icon: Icons.history_outlined,
            onTap: () => _mark(() => departure!.remove('removeSignature')),
          ),
        if (editing && pickedSignature != null)
          ListTile(
            leading: const Icon(Icons.remove_circle_outline),
            textColor: Theme.of(context).colorScheme.error,
            iconColor: Theme.of(context).colorScheme.error,
            title: Text(workLabel(context, 'Remove new signature')),
            onTap: () => _mark(() {
              pickedSignature = null;
              signedAt = null;
            }),
          ),
        if (editing || workText(departure?['remarks']) != null)
          WorkTextRow(
            label: 'Departure remarks',
            value: departure?['remarks'],
            maxLength: 2000,
            multiline: true,
            onChanged: editing
                ? (value) => _mark(() => departure!['remarks'] = value)
                : null,
          ),
        if (!editing && canDeparture && recordedDeparture != null)
          ListTile(
            title: Text(workLabel(context, 'Update departure details')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => setState(() => editingDeparture = true),
          ),
        if ((canDeparture || widget.creation != null && editable) &&
            _canRemovePendingActual('departure') &&
            (recordedDeparture == null || widget.pendingReturn != null))
          ListTile(
            leading: const Icon(Icons.remove_circle_outline),
            textColor: Theme.of(context).colorScheme.error,
            iconColor: Theme.of(context).colorScheme.error,
            title: Text(
              workLabel(
                context,
                widget.pendingReturn != null
                    ? 'Remove return departure'
                    : widget.creation?.pending?.hasAdHocWork == true
                    ? 'Remove unsent departure'
                    : 'Remove unsaved departure',
              ),
            ),
            onTap: _removeDeparture,
          ),
      ],
    );
  }

  Future<void> _removeDeparture() async {
    if (_flightViewUnavailable) return;
    if (widget.pendingReturn != null &&
        recordedDeparture != null &&
        !await confirmWorkAction(
          context,
          'Remove return departure?',
          'Saving this change will reopen the return when it synchronizes.',
          action: 'Remove',
          destructive: true,
          useRootNavigator: false,
        )) {
      return;
    }
    if (!mounted) return;
    _mark(() {
      departure = null;
      pickedSignature = null;
      signedAt = null;
      editingDeparture = false;
    });
  }

  Future<void> _jumpToWork(List<WorkJson> matches, bool completed) async {
    final index = completed ? _nextCompletedWork++ : _nextActiveWork++;
    final entry = matches[index % matches.length];
    final target = _workRowKeys[entry]?.currentContext;
    if (target == null) return;
    final jump = ++_workJump;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    FocusManager.instance.primaryFocus?.unfocus();
    await Scrollable.ensureVisible(
      target,
      alignment: .12,
      duration: duration,
      curve: Curves.easeOutCubic,
    );
    if (!mounted || jump != _workJump) return;
    _workHighlightTimer?.cancel();
    setState(() => _highlightedWork = entry);
    _workHighlightTimer = Timer(const Duration(milliseconds: 1400), () {
      setState(() => _highlightedWork = null);
    });
  }

  Widget _workShortcut(List<WorkJson> matches, {required bool completed}) {
    final count = MaterialLocalizations.of(context)
        .formatDecimal(matches.length);
    return Tooltip(
      message: workLabel(
        context,
        completed ? 'Go to completed work' : 'Go to active work',
      ),
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          visualDensity: VisualDensity.standard,
        ),
        label: Text(
          workLabel(
            context,
            completed ? '{count} completed' : '{count} active',
          ).replaceFirst('{count}', count),
        ),
        iconAlignment: IconAlignment.end,
        icon: const Icon(Icons.arrow_downward_rounded, size: 16),
        onPressed: () => _jumpToWork(matches, completed),
      ),
    );
  }

  Widget _workSection(bool task) {
    final key = task ? 'tasks' : 'services';
    final name = task ? 'task' : 'service';
    final canAdd = (task ? canAddTask : canAddService) && _readyForWork;
    final items = rows[key]!;
    return WorkSection(
      task ? 'Tasks' : 'Services',
      children: [
        if (widget.pendingBatch != null &&
            workRows(widget.retained?[task ? 'taskChanges' : 'serviceChanges'])
                .any((row) => row['input'] == null))
          WorkNotice(
            task
                ? 'A task is saved for removal.'
                : 'A service is saved for removal.',
          ),
        for (final entry in items) _workRow(task, entry),
        if (task ? canAddTask : canAddService)
          WorkActionRow(
            'Add $name',
            reason: _readyForWork ? null : 'Record valid arrival details first',
            onTap: canAdd ? () => _editRecord(task, null) : null,
          )
        else if (items.isEmpty)
          ListTile(
            title: Text(
              workLabel(
                context,
                task ? 'No tasks recorded' : 'No services recorded',
              ),
            ),
          ),
      ],
    );
  }

  Widget _workRow(bool task, WorkJson entry) {
    final theme = Theme.of(context);
    final highlighted = identical(entry, _highlightedWork);
    return Material(
      key: _workRowKeys[entry],
      animationDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      color: highlighted
          ? theme.colorScheme.primaryContainer
          : Colors.transparent,
      child: Semantics(
        liveRegion: highlighted,
        child: ListTile(
          minTileHeight: 56,
          leading: Icon(
            task ? Icons.task_alt_outlined : Icons.handyman_outlined,
          ),
          title: Text(
            task
                ? workLabel(
                    context,
                    entry['taskType'] == 1 ? 'Minor task' : 'Major task',
                  )
                : workText(entry['serviceName']) ??
                      workLabel(context, 'Service'),
            style: theme.textTheme.titleSmall,
          ),
          subtitle: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: workLabel(context, switch ((
                    entry['startUtc'],
                    entry['endUtc'],
                  )) {
                    (null, _) => 'Not started',
                    (_, null) => 'Active',
                    (_, _) => 'Completed',
                  }),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (formatWorkTime(context, station, entry['startUtc'])
                    case final time?)
                  TextSpan(text: '\n$time'),
                if (formatWorkTime(context, station, entry['endUtc'])
                    case final time?)
                  TextSpan(text: '  –  $time'),
              ],
            ),
          ),
          onTap:
              editable &&
                  !_awaitsWorkRecordChoice(task, entry) &&
                  _mayEditPendingBatchRow(task, entry) &&
                  _readyForWork &&
                  (!workFlag(entry, '_recorded') ||
                      entry['canEdit'] == true ||
                      entry['canSetEnd'] == true ||
                      entry['canCloseOnly'] == true)
              ? () => _editRecord(task, entry)
              : null,
          trailing:
              editable &&
                  !_awaitsWorkRecordChoice(task, entry) &&
                  (!workFlag(entry, '_recorded') || entry['canDelete'] == true)
              ? IconButton(
                  onPressed: () => _removeRecord(task, entry),
                  icon: const Icon(Icons.remove_circle_outline),
                  color: theme.colorScheme.error,
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  tooltip: workLabel(
                    context,
                    task ? 'Remove task' : 'Remove service',
                  ),
                )
              : null,
        ),
      ),
    );
  }

  Widget _rtrSection() {
    final entries =
        widget.displayedReturns ?? workRows(flight['returnToRamps']);
    final timeline = widget.returnTimeline;
    return WorkSection(
      'Returns to ramp',
      children: [
        for (final entry in entries) _returnEntry(entry),
        if (timeline != null &&
            _mayAddReturn(timeline, widget.returnPredecessorId))
          WorkActionRow('Add return to ramp', onTap: () => _editRtr(null))
        else if (entries.isEmpty)
          ListTile(title: Text(workLabel(context, 'No returns recorded'))),
      ],
    );
  }

  Widget _returnEntry(WorkJson entry) {
    final pending = widget.savedReturns
        .where(
          (saved) => _sameAdHocId(saved.returnToRampOccurrenceId, entry['id']),
        )
        .firstOrNull;
    final canOpen = pending == null
        ? widget.pending == null && mayEditRtr(flight, entry)
        : _pendingReturnTarget(flight, pending, widget.api.subject) != null;
    return ListTile(
      minTileHeight: 56,
      leading: const Icon(Icons.assignment_return_outlined),
      title: Text('${workLabel(context, 'Return')} ${entry['sequence'] ?? ''}'),
      subtitle: Text(
        [
          workLabel(
            context,
            workTime(entry['departedAtUtc']) == null ? 'Open' : 'Closed',
          ),
          formatWorkTime(context, station, entry['arrivedAtUtc']) ??
              workLabel(context, 'Arrival unavailable'),
          ?formatWorkTime(context, station, entry['departedAtUtc']),
          if (pending?.attempted == true &&
              pending?.state == QueuedOperationState.pending)
            workLabel(context, 'Earlier save will retry before these edits')
          else if (workText(entry['localWorkStatus']) case final status?)
            workLabel(context, status),
        ].join(' · '),
      ),
      trailing: canOpen ? const Icon(Icons.chevron_right) : null,
      onTap: canOpen ? () => _editRtr(entry, pendingReturn: pending) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final creation = widget.creation;
    final title = widget.reviewFromCache
        ? 'Review downloaded work'
        : creation != null && creation.planningBaseline == null
        ? _adHocEditorTitle(creation.pending)
        : rtr
        ? 'Return to ramp'
        : nonFlight
        ? 'Work order'
        : 'Flight operations';
    if (_flightViewUnavailable ||
        widget.reviewFromCache && !_cachedReviewAvailable) {
      return WorkFormScaffold(
        title: title,
        onSubmit: null,
        body: const WorkFormBody(
          error: 'This flight is no longer available.',
          children: [],
        ),
      );
    }
    final activeWork = <WorkJson>[];
    final completedWork = <WorkJson>[];
    for (final entry in rows.values.expand((items) => items)) {
      if (workTime(entry['startUtc']) == null) continue;
      _workRowKeys.putIfAbsent(entry, GlobalKey.new);
      (workTime(entry['endUtc']) == null ? activeWork : completedWork).add(
        entry,
      );
    }
    final startedWork = {...activeWork, ...completedWork};
    _workRowKeys.removeWhere((entry, _) => !startedWork.contains(entry));
    final hasNonFlightEntries =
        nonFlight &&
        (resources.values.any((items) => items.isNotEmpty) ||
            rows.values.any(
              (items) => items.any((item) => item['startUtc'] != null),
            ));
    return PopScope<void>(
      canPop: !saving && !_hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || saving || _flightViewUnavailable || !_hasUnsavedChanges) {
          return;
        }
        final confirmed = await confirmWorkAction(
          context,
          'Discard unsaved edits?',
          'Edits made since opening this form will be removed.',
          action: 'Discard edits',
          destructive: true,
          useRootNavigator: widget.flights == null,
        );
        if (confirmed && context.mounted && !_flightViewUnavailable) {
          Navigator.pop(context);
        }
      },
      child: WorkFormScaffold(
        title: title,
        busy: saving,
        onSubmit:
            editable &&
                _unresolvedActuals.isEmpty &&
                _unresolvedRecordReviews.isEmpty &&
                _unresolvedResources.isEmpty &&
                (_hasUnsavedChanges ||
                    (creation == null &&
                        widget.pendingBatch == null &&
                        canSubmitEmpty) ||
                    creation != null &&
                        creation.planningBaseline == null &&
                        creation.pending == null)
            ? _save
            : null,
        body: WorkFormBody(
          keepFieldsMounted: creation == null && startedWork.isNotEmpty,
          error: creation?.scopeProblem ?? error,
          children: [
            if (creation == null) ...[
              WorkFlightOverview(
                flight: flight,
                station: station,
                returnSequence: switch (occurrence?['sequence']) {
                  final int sequence => sequence,
                  _ => null,
                },
                workActions: [
                  if (activeWork.isNotEmpty)
                    _workShortcut(activeWork, completed: false),
                  if (completedWork.isNotEmpty)
                    _workShortcut(completedWork, completed: true),
                ],
                localStatus: switch (widget.pendingReturn ?? widget.pending) {
                  null => null,
                  QueuedOperation(
                    state: QueuedOperationState.pending,
                    waitsForOperationId: final _?,
                  )
                      when widget.pendingReturn != null =>
                    returnWaitingForEarlierWork,
                  QueuedOperation(
                    state: QueuedOperationState.pending,
                    attempted: true,
                  )
                      when widget.pendingReturn != null ||
                          widget.pendingBatch != null =>
                    'Earlier save will retry before these edits',
                  QueuedOperation(state: QueuedOperationState.pending) =>
                    'Saved on this device · awaiting sync',
                  final QueuedOperation entry => queuedWorkStatus(entry),
                },
              ),
              if (!rtr) FlightApprovalNote(flight: flight),
              if (!rtr)
                AdHocCreationAttribution(
                  flight: flight,
                  padding: const EdgeInsets.only(bottom: 16),
                ),
              if (widget.reviewFromCache)
                const WorkNotice(
                  'Reviewing the last downloaded version. Your changes will be saved on this device.',
                ),
            ] else ...[
              if (creation.recordedDetail case final recorded?)
                AdHocCreationAttribution(
                  flight: recorded,
                  padding: const EdgeInsets.only(bottom: 16),
                ),
              if (creation.retryScope != null)
                WorkActionRow(
                  'Retry station check',
                  onTap: creation.retryScope,
                ),
              creation.planningFields(
                _hasEnteredWork || submitEmptyWorkOrder,
                editable && !saving,
              ),
            ],
            if (widget.savedReturnReview != null)
              _returnReviewSection()
            else if (widget.reviewed != null)
              _reviewSection(),
            if (widget.pending?.state == QueuedOperationState.review)
              const WorkNotice('Review the saved work in Sync Hub.'),
            if (!rtr && flightLocked(flight))
              const WorkNotice(
                'Approved work is locked. Eligible returns to ramp can still be edited.',
              ),
            if (!nonFlight) _arrivalSection(),
            _workSection(false),
            _workSection(true),
            if (!nonFlight) _departureSection(),
            if (!rtr && nonFlight)
              for (final key in workResourceKinds.keys) ...[
                if (widget.resourceReviews.containsKey(key))
                  _directResourceComparison(key),
                WorkResourcesSection(
                  kind: key,
                  catalogs: catalogs,
                  station: station,
                  rows: resources[key]!,
                  editable:
                      editable &&
                      (widget.resourceReviews.containsKey(key)
                          ? !saving &&
                                _editingReviewedResources.contains(key) &&
                                _canReviewDirectResources(flight)
                          : workFlag(flight, 'canSaveFlightResources')),
                  onChanged: (items) => _mark(() => resources[key] = items),
                ),
              ],
            if (creation != null &&
                !hasNonFlightEntries &&
                (_allowsEmptySubmission || submitEmptyWorkOrder))
              CheckboxListTile.adaptive(
                title: Text(
                  workLabel(context, 'Submit work order without entries'),
                ),
                value: submitEmptyWorkOrder,
                onChanged: saving || !editable
                    ? null
                    : (value) =>
                          _mark(() => submitEmptyWorkOrder = value ?? false),
              ),
            if (!widget.reviewFromCache &&
                creation == null &&
                !rtr &&
                !nonFlight)
              _rtrSection(),
          ],
        ),
      ),
    );
  }
}

class _CancellationPage extends StatefulWidget {
  const _CancellationPage({
    required this.flight,
    required this.queue,
    this.reviewed,
    this.retained,
  });
  final WorkJson flight;
  final OperationsQueue queue;
  final QueuedOperation? reviewed;
  final WorkJson? retained;

  @override
  State<_CancellationPage> createState() => _CancellationPageState();
}

class _CancellationPageState extends State<_CancellationPage> {
  late String? time = workText(widget.retained?['canceledAtUtc']);
  late String? remarks = workText(widget.retained?['remarks']);
  String? error;
  late bool planned = const [
    'Planned',
    1,
  ].contains(widget.retained?['cancellationType']);
  bool saving = false;

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (workTime(time) == null || planned && remarks == null) {
      setState(
        () => error = workTime(time) == null
            ? 'Choose the cancellation time.'
            : 'Enter remarks for a planned cancellation.',
      );
      return;
    }
    final flight = widget.flight;
    final conflict =
        workRows(flight['arrivalSubmissions']).isNotEmpty ||
        workRows(flight['departureSubmissions']).isNotEmpty;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      if (widget.reviewed != null &&
          !await confirmWorkAction(
            context,
            'Save reviewed cancellation?',
            'Confirm the cancellation time, type and remarks.',
            action: 'Save reviewed cancellation',
          )) {
        return;
      }
      if (!mounted) return;
      if (conflict &&
          !await confirmWorkAction(
            context,
            'Actuals were recorded',
            'Another employee reported arrival or departure. Confirm that you want to save this cancellation.',
            action: 'Confirm',
          )) {
        return;
      }
      final id = flight['id'] as String;
      await widget.queue.enqueue(
        id: newWorkId(),
        flightId: id,
        label: '${_flightName(flight)} · Cancellation',
        method: 'PUT',
        path: '$_flightsPath/$id/cancellation',
        ifMatch: '"${flight['rowVersion']}"',
        cancellationStaffMemberId: workText(flight['currentStaffMemberId']),
        expectedCancellationSubmissionId: workText(
          flightOwnCancellation(flight)?['id'],
        ),
        body: {
          'canceledAtUtc': time,
          'cancellationType': planned ? 'Planned' : 'Unplanned',
          'remarks': remarks,
          'acknowledgeConflictingSubmission': conflict,
        },
        replacesReviewedId: widget.reviewed?.id,
      );
      if (mounted) {
        _workSnack(context, 'Cancellation saved on this device.');
        Navigator.pop(context);
      }
    } on Exception {
      if (mounted) {
        setState(
          () => error = 'Could not save the cancellation on this device. Your edits are still open.',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => WorkFormScaffold(
    title: 'Flight cancellation',
    busy: saving,
    onSubmit: _save,
    body: WorkFormBody(
      error: error,
      children: [
        WorkFlightOverview(
          flight: widget.flight,
          station: workLocation(widget.flight)!,
        ),
        FlightApprovalNote(flight: widget.flight),
        if (widget.reviewed != null)
          WorkSection(
            'Recorded cancellation',
            children: [
              if (flightOwnCancellation(widget.flight) case final current?)
                ListTile(
                  title: Text(
                    formatWorkTime(
                          context,
                          workLocation(widget.flight)!,
                          current['canceledAtUtc'],
                        ) ??
                        'Time unavailable',
                  ),
                  subtitle: Text(
                    '${current['cancellationType'] ?? 'Unplanned'} · ${current['remarks'] ?? 'No remarks'}',
                  ),
                )
              else
                const ListTile(title: Text('No cancellation submitted by you')),
            ],
          ),
        WorkSection(
          'Cancellation details',
          children: [
            WorkDateRow(
              label: 'Cancellation time',
              station: workLocation(widget.flight)!,
              value: time,
              onChanged: saving
                  ? null
                  : (value) => setState(() => time = value),
            ),
            SwitchListTile.adaptive(
              title: Text(workLabel(context, 'Planned cancellation')),
              value: planned,
              onChanged: saving
                  ? null
                  : (value) => setState(() => planned = value),
            ),
            WorkTextRow(
              label: planned ? 'Remarks (include name and email)' : 'Remarks',
              value: remarks,
              maxLength: 2000,
              multiline: true,
              onChanged: saving ? null : (value) => remarks = value,
            ),
          ],
        ),
      ],
    ),
  );
}

class _AdHocPage extends StatefulWidget {
  const _AdHocPage({
    required this.api,
    required this.queue,
    this.flight,
    this.reviewed,
    this.retained,
    this.stationContext,
    this.firstWork,
    this.pendingCreation,
    this.retainedDraft,
    this.registration,
    this.pendingFlight,
    this.savedTitles = const {},
    this.pendingCustomerName,
    this.flights,
  });
  final OperationsApi api;
  final OperationsQueue queue;
  final WorkJson? flight;
  final QueuedOperation? reviewed;
  final WorkJson? retained;
  final WorkJson? stationContext;
  final WorkJson? firstWork;
  final QueuedOperation? pendingCreation;
  final WorkJson? retainedDraft;
  final WorkJson? registration;
  final WorkJson? pendingFlight;
  final Map<String, Map<String, String>> savedTitles;
  final String? pendingCustomerName;
  final FlightsRepository? flights;

  @override
  State<_AdHocPage> createState() => _AdHocPageState();
}

class _AdHocPageState extends State<_AdHocPage> {
  late Future<WorkJson?> contextResult = _getContext();
  WorkJson? _scratchContext;
  WorkJson? _verifiedRegistration;
  String? _scopeProblem;
  bool _checkingScope = true;
  bool planningDirty = false;
  bool _staEdited = false;
  bool _stdEdited = false;
  bool get _isScratch => widget.flight == null && widget.reviewed == null;
  bool get _isNewPlanning => _isScratch && widget.pendingCreation == null;
  bool get _canEditSavedPlanning =>
      widget.pendingCreation?.canEditAdHocPlanning == true;
  WorkJson? get proposal => widget.retained ?? widget.flight;
  late final String flightId =
      workText(widget.flight?['id']) ??
      widget.reviewed?.flightId ??
      widget.pendingCreation?.flightId ??
      newWorkId();
  late String? customer = workText(proposal?['customerId']);
  late String? customerName =
      widget.pendingCustomerName ??
      (customer == widget.flight?['customerId']
          ? workText(widget.flight?['customerName'])
          : null);
  late String? number = workText(proposal?['flightNumber']);
  late final DateTime _suggestedArrival = _minuteNow();
  late final DateTime _suggestedDeparture = _suggestedArrival.add(
    const Duration(hours: 1),
  );
  late String? sta = _isNewPlanning
      ? _suggestedArrival.toIso8601String()
      : workText(proposal?['scheduledArrivalUtc']);
  late String? std = _isNewPlanning
      ? _suggestedDeparture.toIso8601String()
      : workText(proposal?['scheduledDepartureUtc']);
  late bool isFlight = proposal?['isFlight'] != false;
  String? error;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    if (_isScratch) unawaited(_loadScratchContext());
  }

  static DateTime _minuteNow() {
    final now = DateTime.now().toUtc();
    return DateTime.utc(now.year, now.month, now.day, now.hour, now.minute);
  }

  Future<WorkJson?> _getContext() async =>
      widget.flight ?? widget.stationContext;

  bool _validStationContext(WorkJson station) =>
      workText(station['stationId']) != null &&
      workText(station['currentStaffMemberId']) != null &&
      workLocation(station) != null;

  String? _registrationProblem(WorkJson? detail, WorkJson station) {
    final registered = widget.registration;
    if (registered == null) return null;
    if (detail == null ||
        !_sameAdHocId(detail['id'], flightId) ||
        !_sameAdHocId(detail['stationId'], station['stationId']) ||
        !_sameAdHocId(
          detail['currentStaffMemberId'],
          station['currentStaffMemberId'],
        ) ||
        !_sameAdHocId(detail['createdByUserId'], widget.api.subject) ||
        detail['isAdHocFlight'] != true ||
        detail['isFlight'] != isFlight ||
        !workFlag(detail, 'canEditFlightDetails') ||
        workFlag(detail, 'hasCancellationSubmission') ||
        !validWorkVersion(detail['rowVersion']) ||
        detail['rowVersion'] != registered['rowVersion'] ||
        flightLocked(detail) ||
        hasOwnCancellation(detail)) {
      return 'The registered flight changed online. Reopen it from Flights to check the saved work.';
    }
    return null;
  }

  String? _contextProblem(WorkJson? current) {
    if (current == null) {
      return 'Station context is unavailable. Connect and try again.';
    }
    if (!widget.api.isActive ||
        !_validStationContext(current) ||
        (widget.registration == null && !workFlag(current, 'canCreate'))) {
      return 'Your station or account cannot save AdHoc details.';
    }
    final previous = _scratchContext;
    final expectedStation =
        widget.pendingCreation?.expectedStationId ?? previous?['stationId'];
    final expectedStaff =
        previous?['currentStaffMemberId'] ??
        widget.pendingFlight?['currentStaffMemberId'];
    if ((expectedStation != null &&
            !_sameAdHocId(expectedStation, current['stationId'])) ||
        (expectedStaff != null &&
            !_sameAdHocId(expectedStaff, current['currentStaffMemberId'])) ||
        (previous != null &&
            previous['stationTimeZoneId'] != current['stationTimeZoneId'])) {
      return 'Your station or employee details changed. Reopen this form to continue.';
    }
    if (widget.pendingCreation case final pending?
        when pending.adHocPlanningPublished ||
            pending.adHocAmendmentMaterialized) {
      return _registrationProblem(widget.registration, current) ??
          (validWorkVersion(widget.pendingFlight?['rowVersion'])
              ? _registrationProblem(widget.pendingFlight, current)
              : null);
    }
    if (widget.pendingCreation != null &&
        !_canEditSavedPlanning &&
        widget.pendingCreation?.hasAdHocWork != true &&
        !_canStartAdHocWork(current, nonFlight: !isFlight)) {
      return 'Your current permissions cannot save this first work.';
    }
    return null;
  }

  Future<void> _loadScratchContext() async {
    const key = adHocContextPath;
    final api = widget.api;
    if (_scratchContext == null) {
      try {
        final cached = asWorkJson((await api.cached(key))?.value);
        if (!mounted) return;
        if (_contextProblem(cached) == null) {
          setState(() => _scratchContext = cached);
        }
      } on Exception {
        // A live context can still open the editor if private cache is unavailable.
      }
    }
    if (!mounted) return;
    try {
      final fresh = asWorkJson(await api.read(key));
      if (!mounted) return;
      final problem = _contextProblem(fresh);
      setState(() {
        _scopeProblem = problem;
        if (problem == null) _scratchContext = fresh;
      });
      if (fresh != null && _validStationContext(fresh) && api.isActive) {
        try {
          await api.cache(key, fresh);
        } on Exception {
          // The verified context can still be used for this open form.
        }
      }
      if (fresh != null && problem == null && widget.registration != null) {
        await _refreshRegistration(fresh);
      }
    } on OperationsException catch (error) {
      if (!mounted) return;
      final status = error.statusCode;
      final denied =
          status != null && status < 500 && status != 408 && status != 429;
      if (denied || !api.isActive) {
        setState(() {
          _scopeProblem = 'Your station or account cannot save AdHoc details.';
        });
        if (api.isActive) {
          try {
            await api.removeCached(key);
          } on Exception {
            // The current form stays blocked even when storage is unavailable.
          }
        }
      }
    } on Exception {
      // The last authorized account-scoped context supports local saves offline.
    } finally {
      if (mounted) setState(() => _checkingScope = false);
    }
  }

  Future<void> _refreshRegistration(WorkJson station) async {
    try {
      final detail = asWorkJson(
        await widget.api.read('$_flightsPath/mobile/$flightId'),
      );
      if (!mounted) return;
      final problem = _registrationProblem(detail, station);
      setState(() {
        _scopeProblem = problem;
        if (problem == null) _verifiedRegistration = detail;
      });
    } on OperationsException catch (failure) {
      final code = failure.statusCode;
      if (mounted && code != null && code < 500 && code != 408 && code != 429) {
        setState(() {
          _scopeProblem = 'The registered flight changed online. Reopen it from Flights to check the saved work.';
        });
      }
    }
  }

  WorkJson _workGrants(WorkJson station) {
    final registered = _verifiedRegistration ?? widget.registration;
    if (registered == null) return station;
    final allowed = registered['allowedServiceIds'];
    final stationServices = station['allowedServiceIds'];
    return {
      ...station,
      for (final permission in [
        'canSaveArrival',
        'canSaveDeparture',
        'canSaveServices',
        'canSaveTasks',
        'canSaveFlightResources',
      ])
        permission:
            workFlag(station, permission) && workFlag(registered, permission),
      'canAddServices': registered['canAddServices'],
      'canAddTasks': registered['canAddTasks'],
      'allowedServiceIds': allowed is List && stationServices is List
          ? stationServices
                .where((id) => allowed.any((other) => _sameAdHocId(id, other)))
                .toList()
          : const <String>[],
    };
  }

  WorkJson get _planning => {
    'customerId': customer,
    'flightNumber': number?.toUpperCase(),
    'scheduledArrivalUtc': sta,
    'scheduledDepartureUtc': std,
    'isFlight': isFlight,
  };

  bool _changedPlanning(WorkJson original) =>
      customer?.toLowerCase() !=
          workText(original['customerId'])?.toLowerCase() ||
      number?.toUpperCase() !=
          workText(original['flightNumber'])?.toUpperCase() ||
      workTime(sta) != workTime(original['scheduledArrivalUtc']) ||
      workTime(std) != workTime(original['scheduledDepartureUtc']);

  String? _validatePlanning() {
    final normalized = number?.toUpperCase();
    final arrival = workTime(sta);
    final departure = workTime(std);
    final now = DateTime.now().toUtc();
    if (customer == null ||
        isFlight &&
            (normalized == null || arrival == null || departure == null)) {
      return isFlight
          ? 'Choose a customer and enter the flight number, STA and STD.'
          : 'Choose a customer.';
    }
    if ((normalized?.length ?? 0) > 12) {
      return 'Enter a flight number with up to 12 characters.';
    }
    if (sta != null && arrival == null || std != null && departure == null) {
      return 'Choose valid schedule times.';
    }
    if (arrival != null && departure != null && departure.isBefore(arrival)) {
      return 'STD cannot precede STA.';
    }
    if (isFlight &&
        arrival != null &&
        arrival.isAfter(now.add(const Duration(hours: 12)))) {
      return 'STA cannot be more than 12 hours ahead.';
    }
    final firstWork = _isScratch ? null : widget.firstWork;
    if (firstWork != null &&
        isFlight &&
        customer == unknownCustomerId &&
        firstWork['arrival'] != null &&
        workText(asWorkJson(firstWork['arrival'])?['remarks']) == null) {
      return 'Enter Arrival Remarks for the Unknown customer.';
    }
    return null;
  }

  Future<void> _save(WorkJson source) async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_validatePlanning() case final issue?) {
      setState(() => error = issue);
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      if (widget.reviewed != null &&
          !await confirmWorkAction(
            context,
            'Save reviewed AdHoc details?',
            'Confirm the customer, flight number and station-local schedule.',
            action: 'Save reviewed details',
          )) {
        return;
      }
      final existing = widget.flight != null;
      final label =
          '${number?.toUpperCase() ?? customerName ?? 'AdHoc'} · ${existing ? 'Planning details' : 'New AdHoc'}';
      if (widget.pendingCreation case final pending?) {
        await widget.queue.updatePendingAdHoc(
          pending.id,
          expectedRevision: pending.adHocRevision,
          planning: _planning,
          label: label,
        );
      } else {
        await widget.queue.enqueue(
          id: newWorkId(),
          flightId: flightId,
          label: label,
          method: 'PUT',
          path:
              '$_flightsPath/mobile/adhoc/$flightId${existing ? '/details' : ''}',
          ifMatch: existing ? '"${source['rowVersion']}"' : null,
          expectedStationId: existing ? null : workText(source['stationId']),
          replacesReviewedId: widget.reviewed?.id,
          body: _planning,
          adHocWork: widget.firstWork,
        );
      }
      if (mounted) {
        _workSnack(context, 'AdHoc details saved on this device.');
        Navigator.pop(context);
      }
    } on Exception catch (failure) {
      if (mounted) {
        setState(
          () => error = failure is OperationsException ? failure.message : 'Could not save the AdHoc details on this device. Your edits are still open.',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void _editPlanning(VoidCallback update) {
    setState(() {
      update();
      planningDirty = true;
    });
  }

  Widget _planningFields(
    WorkJson source,
    tz.Location station, {
    required bool enabled,
    required bool typeLocked,
  }) {
    final canEdit =
        enabled && (widget.pendingCreation == null || _canEditSavedPlanning);
    final registrationStarted =
        widget.pendingCreation?.attempted == true ||
        widget.pendingCreation?.hasAdHocAmendment == true;
    return WorkSection(
      isFlight ? 'Flight details' : 'Work order details',
      children: [
        ListTile(
          title: Text(workLabel(context, 'Station')),
          subtitle: Text(workText(source['stationIata']) ?? station.name),
        ),
        if (widget.flight == null)
          SwitchListTile.adaptive(
            title: Text(workLabel(context, 'Is flight')),
            subtitle: Text(
              workLabel(
                context,
                widget.pendingCreation?.hasAdHocWork == true
                    ? 'Planning is locked after first work is saved.'
                    : widget.pendingCreation != null && !_canEditSavedPlanning
                    ? 'Planning is already saved.'
                    : registrationStarted
                    ? 'The flight type is fixed once registration starts.'
                    : typeLocked
                    ? 'The type is fixed while first work is retained.'
                    : isFlight
                    ? 'A flight number and schedule are required.'
                    : 'A customer is required. The flight number and schedule are optional.',
              ),
            ),
            value: isFlight,
            onChanged: canEdit && !typeLocked && !registrationStarted
                ? (value) => _editPlanning(() {
                    isFlight = value;
                    if (_isNewPlanning && !_staEdited) {
                      sta = value ? _suggestedArrival.toIso8601String() : null;
                    }
                    if (_isNewPlanning && !_stdEdited) {
                      std = value
                          ? _suggestedDeparture.toIso8601String()
                          : null;
                    }
                  })
                : null,
          ),
        WorkOptionRow(
          label: 'Customer',
          catalog: 'customers',
          catalogs: WorkCatalogs(widget.api, workText(source['stationId'])),
          selected: customer,
          currentName: customerName,
          onChanged: canEdit
              ? (option) => _editPlanning(() {
                  customer = workText(option?['id']);
                  customerName = workText(option?['name']);
                })
              : null,
        ),
        WorkTextRow(
          label: 'Flight number',
          value: number,
          maxLength: 12,
          uppercase: true,
          onChanged: canEdit
              ? (value) => _editPlanning(() => number = value)
              : null,
        ),
        WorkDateRow(
          label: 'Scheduled arrival',
          station: station,
          value: sta,
          onChanged: canEdit
              ? (value) => _editPlanning(() {
                  sta = value;
                  _staEdited = true;
                })
              : null,
        ),
        WorkDateRow(
          label: 'Scheduled departure',
          station: station,
          value: std,
          seed: sta,
          onChanged: canEdit
              ? (value) => _editPlanning(() {
                  std = value;
                  _stdEdited = true;
                })
              : null,
        ),
      ],
    );
  }

  VoidCallback? get _retryScratchScope => _checkingScope
      ? null
      : () {
          setState(() => _checkingScope = true);
          unawaited(_loadScratchContext());
        };

  Widget _scopeUnavailable(String message, VoidCallback? retry) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(workLabel(context, message), textAlign: TextAlign.center),
          TextButton(
            onPressed: retry,
            child: Text(workLabel(context, 'Retry')),
          ),
        ],
      ),
    ),
  );

  Widget _scratchPage() {
    final source = _scratchContext;
    final station = source == null ? null : workLocation(source);
    if (source == null || station == null) {
      return WorkFormScaffold(
        title: _adHocEditorTitle(widget.pendingCreation),
        onSubmit: null,
        body: _checkingScope
            ? const Center(child: CircularProgressIndicator.adaptive())
            : _scopeUnavailable(
                _scopeProblem ??
                    'Station context is unavailable. Connect and try again.',
                _retryScratchScope,
              ),
      );
    }
    final pending = widget.pendingCreation;
    if (pending?.adHocAmendmentPending == true &&
        pending?.hasAdHocWork != true &&
        !_canStartAdHocWork(_workGrants(source), nonFlight: !isFlight)) {
      final allowed =
          !_checkingScope && _scopeProblem == null && _canEditSavedPlanning;
      return WorkFormScaffold(
        title: _adHocEditorTitle(widget.pendingCreation),
        busy: saving,
        onSubmit: allowed && planningDirty ? () => _save(source) : null,
        body: WorkFormBody(
          error: error ?? _scopeProblem,
          children: [
            _planningFields(
              source,
              station,
              enabled: allowed,
              typeLocked: true,
            ),
          ],
        ),
      );
    }
    return _planningAndWorkPage(source, station);
  }

  Widget _planningAndWorkPage(
    WorkJson source,
    tz.Location station, {
    WorkJson? baseline,
  }) {
    final changed = baseline == null
        ? planningDirty
        : _changedPlanning(baseline);
    return _FlightWorkPage(
      api: widget.api,
      queue: widget.queue,
      flights: widget.flights,
      flight: {
        ...(baseline ?? _workGrants(source)),
        ..._planning,
        'id': flightId,
        'customerName': customerName,
        'operationTypeId': adHocTypeId,
        'isAdHocFlight': true,
      },
      draft: widget.retainedDraft,
      retained: widget.firstWork,
      creation: _AdHocCreation(
        planning: _planning,
        planningFields: (typeLocked, enabled) => _planningFields(
          source,
          station,
          enabled: enabled,
          typeLocked: typeLocked,
        ),
        validatePlanning: () =>
            (baseline == null && widget.pendingCreation == null || changed)
            ? _validatePlanning()
            : null,
        planningDirty: changed,
        planningBaseline: baseline,
        recordedDetail:
            baseline ??
            (_scopeProblem == null
                ? _verifiedRegistration ?? widget.registration
                : null),
        pending: widget.pendingCreation,
        scopeProblem: _scopeProblem,
        retryScope: _scopeProblem == null ? null : _retryScratchScope,
        savedTitles: widget.savedTitles,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isScratch) return _scratchPage();
    if (widget.flight case final baseline? when widget.reviewed == null) {
      return _planningAndWorkPage(
        baseline,
        workLocation(baseline)!,
        baseline: baseline,
      );
    }
    return FutureBuilder<WorkJson?>(
      future: contextResult,
      builder: (context, snapshot) {
        final source = snapshot.data;
        final station = source == null ? null : workLocation(source);
        final allowed =
            source != null &&
            station != null &&
            workText(source['stationId']) != null &&
            (widget.flight != null
                ? workFlag(source, 'canEditFlightDetails')
                : workFlag(source, 'canCreate'));
        return WorkFormScaffold(
          title: widget.flight == null ? 'New AdHoc' : 'Edit flight details',
          busy: saving,
          onSubmit: allowed ? () => _save(source) : null,
          body: snapshot.connectionState != ConnectionState.done
              ? const Center(child: CircularProgressIndicator.adaptive())
              : !allowed
              ? _scopeUnavailable(
                  snapshot.hasError || source == null
                      ? 'Station context is unavailable. Connect and try again.'
                      : 'Your station or account cannot save AdHoc details.',
                  () {
                    final next = _getContext();
                    setState(() {
                      contextResult = next;
                    });
                  },
                )
              : WorkFormBody(
                  error: error,
                  children: [
                    if (widget.reviewed != null && widget.flight != null)
                      AdHocCreationAttribution(
                        flight: widget.flight!,
                        padding: const EdgeInsets.only(bottom: 16),
                      ),
                    if (widget.reviewed != null && widget.flight != null)
                      WorkSection(
                        'Recorded planning',
                        children: [
                          ListTile(
                            title: Text(_flightName(widget.flight!)),
                            subtitle: Text(
                              workText(widget.flight!['customerName']) ??
                                  'Customer unavailable',
                            ),
                          ),
                          ListTile(
                            title: const Text('STA'),
                            subtitle: Text(
                              formatWorkTime(
                                    context,
                                    station,
                                    widget.flight!['scheduledArrivalUtc'],
                                  ) ??
                                  'No schedule',
                            ),
                          ),
                          ListTile(
                            title: const Text('STD'),
                            subtitle: Text(
                              formatWorkTime(
                                    context,
                                    station,
                                    widget.flight!['scheduledDepartureUtc'],
                                  ) ??
                                  'No schedule',
                            ),
                          ),
                        ],
                      ),
                    _planningFields(
                      source,
                      station,
                      enabled: !saving,
                      typeLocked: widget.firstWork != null,
                    ),
                  ],
                ),
        );
      },
    );
  }
}
