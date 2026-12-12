import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'flight_lifecycle_ack.dart';
import 'operations_api.dart';
import 'session.dart';

enum QueuedOperationState { pending, review, failed }

const _flightsPath = '/api/v1/operations/flights';
const _adHocPath = '$_flightsPath/mobile/adhoc';

bool _isNonemptyGuid(Object? value) =>
    value is String &&
    value != '00000000-0000-0000-0000-000000000000' &&
    RegExp(
      r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
      caseSensitive: false,
    ).hasMatch(value);

String? _returnToRampOccurrenceId(
  String? flightId,
  String method,
  String path,
) {
  final prefix = '$_flightsPath/$flightId/returns-to-ramp/';
  if (flightId == null || method != 'PUT' || !path.startsWith(prefix)) {
    return null;
  }
  final id = path.substring(prefix.length);
  return _isNonemptyGuid(id) ? id : null;
}

bool _validVersion(String value, {bool allowZero = true}) {
  try {
    final decoded = base64Decode(value);
    return decoded.length == 8 &&
        (allowZero ||
            (decoded.any((byte) => byte != 0) &&
                base64Encode(decoded) == value));
  } on FormatException {
    return false;
  }
}

int? _utcTicks(Object wire) {
  if (wire is! String ||
      !RegExp(r'(Z|[+-]\d\d:\d\d)$', caseSensitive: false).hasMatch(wire)) {
    return null;
  }
  final parsed = DateTime.tryParse(wire);
  if (parsed == null) return null;
  // DateTimeOffset has 100 ns precision, one digit more than Dart DateTime.
  final digit = RegExp(r'\.\d{6}(\d)').firstMatch(wire)?.group(1);
  return parsed.microsecondsSinceEpoch * 10 +
      (digit == null ? 0 : int.parse(digit));
}

/// The verified absence and chronology of a new return when its Save was made.
class ReturnToRampCreation {
  const ReturnToRampCreation._({
    required this.flightId,
    required this.occurrenceId,
    required this.stationId,
    required this.staffMemberId,
    required this.rowVersion,
    required this.lastSequence,
    required this._departureBoundary,
    required this._timeline,
  });

  final String flightId;
  final String occurrenceId;
  final String stationId;
  final String staffMemberId;
  final String rowVersion;
  final int lastSequence;
  final int _departureBoundary;
  final String? _timeline;

  bool matchesScope(ReturnToRampCreation other) =>
      flightId.toLowerCase() == other.flightId.toLowerCase() &&
      occurrenceId.toLowerCase() == other.occurrenceId.toLowerCase() &&
      stationId.toLowerCase() == other.stationId.toLowerCase() &&
      staffMemberId.toLowerCase() == other.staffMemberId.toLowerCase();

  bool sameTimeline(ReturnToRampCreation other) =>
      lastSequence == other.lastSequence &&
      _departureBoundary == other._departureBoundary &&
      (_timeline == null || _timeline == other._timeline);

  bool allowsArrival(Object? wire) {
    final arrival = wire == null ? null : _utcTicks(wire);
    return arrival != null && arrival > _departureBoundary;
  }

  static ReturnToRampCreation? fromDetail(
    Map<String, dynamic> detail,
    String occurrenceId,
  ) {
    final last = detail['lastReturnToRampSequence'];
    final returns = detail['returnToRamps'];
    final departures = detail['departureSubmissions'];
    if (detail['isFlight'] != true ||
        detail['canSaveReturnsToRamp'] != true ||
        detail['hasCancellationSubmission'] != false ||
        detail['cancellationSubmissions'] is! List ||
        (detail['cancellationSubmissions'] as List).isNotEmpty ||
        returns is! List ||
        departures is! List ||
        departures.isEmpty ||
        last is! int ||
        last < 0 ||
        last >= 2147483647) {
      return null;
    }
    int? departureBoundary;
    for (final report in departures) {
      if (report is! Map<String, dynamic> || report['atd'] == null) return null;
      final time = _utcTicks(report['atd'] as Object);
      if (time == null) return null;
      if (departureBoundary == null || time > departureBoundary) {
        departureBoundary = time;
      }
    }
    final normalDeparture = departureBoundary;
    if (returns.isNotEmpty) departureBoundary = null;
    final ids = <String>{};
    final sequences = <int>{};
    final timeline = <int, List<Object>>{};
    for (final item in returns) {
      if (item is! Map<String, dynamic>) return null;
      final id = item['id'];
      final sequence = item['sequence'];
      final arrive = item['arrivedAtUtc'];
      final depart = item['departedAtUtc'];
      if (id is! String ||
          !_isNonemptyGuid(id) ||
          id.toLowerCase() == occurrenceId.toLowerCase() ||
          !ids.add(id.toLowerCase()) ||
          sequence is! int ||
          sequence < 1 ||
          sequence > last ||
          !sequences.add(sequence) ||
          item['isOpen'] != false ||
          arrive == null ||
          depart == null) {
        return null;
      }
      final start = _utcTicks(arrive as Object);
      final end = _utcTicks(depart as Object);
      if (start == null || end == null || end < start) return null;
      timeline[sequence] = [id.toLowerCase(), sequence, start, end];
      if (departureBoundary == null || end > departureBoundary) {
        departureBoundary = end;
      }
    }
    // A missing most recent sequence may be a partial read. Older gaps can
    // represent removed returns and do not invalidate a complete live list.
    if ((last > 0 && !sequences.contains(last)) || departureBoundary == null) {
      return null;
    }
    return _fromJson({
      'flightId': detail['id'],
      'occurrenceId': occurrenceId,
      'stationId': detail['stationId'],
      'staffMemberId': detail['currentStaffMemberId'],
      'rowVersion': detail['rowVersion'],
      'lastSequence': last,
      'departureBoundary': departureBoundary,
      'timeline': jsonEncode([
        normalDeparture,
        for (final sequence in timeline.keys.toList()..sort())
          timeline[sequence],
      ]),
    });
  }

  static ReturnToRampCreation? _fromJson(Object? source) {
    if (source is! Map<String, dynamic>) return null;
    final flight = source['flightId'];
    final occurrence = source['occurrenceId'];
    final station = source['stationId'];
    final staff = source['staffMemberId'];
    final version = source['rowVersion'];
    final sequence = source['lastSequence'];
    final boundary = source['departureBoundary'];
    if (flight is! String ||
        flight.trim().isEmpty ||
        occurrence is! String ||
        !_isNonemptyGuid(occurrence) ||
        station is! String ||
        station.trim().isEmpty ||
        staff is! String ||
        staff.trim().isEmpty ||
        version is! String ||
        !_validVersion(version, allowZero: false) ||
        sequence is! int ||
        sequence < 0 ||
        sequence >= 2147483647 ||
        boundary is! int) {
      return null;
    }
    return ReturnToRampCreation._(
      flightId: flight,
      occurrenceId: occurrence,
      stationId: station,
      staffMemberId: staff,
      rowVersion: version,
      lastSequence: sequence,
      departureBoundary: boundary,
      timeline: source['timeline'] is String
          ? source['timeline'] as String
          : null,
    );
  }

  Map<String, Object> _toJson() => {
    'flightId': flightId,
    'occurrenceId': occurrenceId,
    'stationId': stationId,
    'staffMemberId': staffMemberId,
    'rowVersion': rowVersion,
    'lastSequence': lastSequence,
    'departureBoundary': _departureBoundary,
    if (_timeline != null) 'timeline': _timeline,
  };
}

/// Draft input retained alongside one Save. A null value removes the draft.
class OperationDraftUpdate {
  const OperationDraftUpdate(this.key, this.value);

  final String key;
  final Object? value;
}

typedef AdHocPlanningReview = ({
  Map<String, dynamic> detail,
  bool canKeepSavedPlanning,
  bool alreadyCurrent,
  AdHocPlanningComparison? comparison,
});

enum AdHocPlanningField {
  customerId,
  flightNumber,
  scheduledArrivalUtc,
  scheduledDepartureUtc,
}

typedef AdHocPlanningValues = ({
  String? saved,
  String? recorded,
  bool? useSaved,
});

/// A comparison from the exact version on which the saved proposal was based.
/// An absent default means this field needs an explicit choice.
class AdHocPlanningComparison {
  AdHocPlanningComparison._(
    this.fields,
    this._isFlight,
    this._requiresKnownCustomer,
    this.scheduleNeedsChoices,
  );

  final Map<AdHocPlanningField, AdHocPlanningValues> fields;
  final bool _isFlight;
  final bool _requiresKnownCustomer;
  final bool scheduleNeedsChoices;

  static const _unknownCustomer = '50000000-0000-0000-0000-000000000001';

  static AdHocPlanningComparison? fromPlans({
    required Map<String, dynamic> original,
    required Map<String, dynamic> saved,
    required Map<String, dynamic> recorded,
    required Map<String, dynamic> work,
  }) {
    final isFlight = recorded['isFlight'];
    if (isFlight is! bool ||
        original['isFlight'] != isFlight ||
        [
          original,
          saved,
          recorded,
        ].any((plan) => plan['customerId'] is! String)) {
      return null;
    }
    const arrival = AdHocPlanningField.scheduledArrivalUtc;
    const departure = AdHocPlanningField.scheduledDepartureUtc;
    const customer = AdHocPlanningField.customerId;
    final fields = <AdHocPlanningField, AdHocPlanningValues>{};
    for (final field in AdHocPlanningField.values) {
      final oldValue = original[field.name];
      final local = saved[field.name];
      final live = recorded[field.name];
      if ([
        oldValue,
        local,
        live,
      ].any((value) => value != null && value is! String)) {
        return null;
      }
      final old = _comparable(field, oldValue as String?);
      final proposed = _comparable(field, local as String?);
      final current = _comparable(field, live as String?);
      fields[field] = (
        recorded: live,
        saved: local,
        useSaved: proposed == current || proposed == old
            ? false
            : current == old
            ? true
            : null,
      );
    }
    final start = _defaultValue(fields[arrival]!);
    final end = _defaultValue(fields[departure]!);
    final scheduleNeedsChoices =
        fields[arrival]!.useSaved != null &&
        fields[departure]!.useSaved != null &&
        _reversedSchedule(start, end);
    if (scheduleNeedsChoices) {
      for (final field in [arrival, departure]) {
        final value = fields[field]!;
        fields[field] = (
          saved: value.saved,
          recorded: value.recorded,
          useSaved: null,
        );
      }
    }
    final workArrival = work['arrival'];
    final remarks = workArrival is Map ? workArrival['remarks'] : null;
    final requiresKnownCustomer =
        isFlight &&
        workArrival != null &&
        (remarks is! String || remarks.trim().isEmpty);
    final customerValue = fields[customer]!;
    if (requiresKnownCustomer &&
        _defaultValue(customerValue)?.toLowerCase() == _unknownCustomer &&
        !sameValue(customer, customerValue.saved, customerValue.recorded)) {
      fields[customer] = (
        saved: customerValue.saved,
        recorded: customerValue.recorded,
        useSaved: null,
      );
    }
    return AdHocPlanningComparison._(
      Map.unmodifiable(fields),
      isFlight,
      requiresKnownCustomer,
      scheduleNeedsChoices,
    );
  }

  static String? _defaultValue(AdHocPlanningValues value) =>
      switch (value.useSaved) {
        true => value.saved,
        false => value.recorded,
        null => null,
      };

  static Object? _comparable(AdHocPlanningField field, String? value) {
    if (value == null) return null;
    return switch (field) {
      AdHocPlanningField.customerId => value.toLowerCase(),
      AdHocPlanningField.flightNumber =>
        value.trim().isEmpty ? null : value.trim().toUpperCase(),
      _ => _utcTicks(value) ?? value,
    };
  }

  static bool sameValue(
    AdHocPlanningField field,
    String? left,
    String? right,
  ) => _comparable(field, left) == _comparable(field, right);

  static bool _reversedSchedule(Object? arrival, Object? departure) {
    final start = arrival == null ? null : _utcTicks(arrival);
    final end = departure == null ? null : _utcTicks(departure);
    return start != null && end != null && end < start;
  }

  Map<String, dynamic>? resolve(Map<AdHocPlanningField, bool> choices) {
    final needed = fields.entries.where(
      (entry) => entry.value.useSaved == null,
    );
    if (choices.length != needed.length ||
        needed.any((entry) => !choices.containsKey(entry.key))) {
      return null;
    }
    return {
      'isFlight': _isFlight,
      for (final entry in fields.entries)
        entry.key.name: (entry.value.useSaved ?? choices[entry.key]!)
            ? entry.value.saved
            : entry.value.recorded,
    };
  }

  String? validate(Map<String, dynamic> planning) {
    final customer = planning['customerId'];
    final number = (planning['flightNumber'] as String?)?.trim() ?? '';
    final arrival = planning['scheduledArrivalUtc'];
    final departure = planning['scheduledDepartureUtc'];
    if (customer is! String ||
        customer.trim().isEmpty ||
        _isFlight && (number.isEmpty || arrival == null || departure == null)) {
      return _isFlight
          ? 'Choose a customer and enter the flight number, STA and STD.'
          : 'Choose a customer.';
    }
    if (number.length > 12) {
      return 'Enter a flight number with up to 12 characters.';
    }
    if (arrival != null && _utcTicks(arrival) == null ||
        departure != null && _utcTicks(departure) == null) {
      return 'Choose valid schedule times.';
    }
    if (_reversedSchedule(arrival, departure)) return 'STD cannot precede STA.';
    if (_isFlight &&
        DateTime.parse(arrival as String)
            .isAfter(DateTime.now().toUtc().add(const Duration(hours: 12)))) {
      return 'STA cannot be more than 12 hours ahead.';
    }
    if (_requiresKnownCustomer && customer.toLowerCase() == _unknownCustomer) {
      final customerOptions = fields[AdHocPlanningField.customerId]!;
      final canChoose = [customerOptions.saved, customerOptions.recorded].any(
        (option) => option != null && option.toLowerCase() != _unknownCustomer,
      );
      return canChoose
          ? 'Choose a customer other than Unknown. Arrival Remarks cannot be edited here.'
          : 'Use Discard planning in Sync Hub to retain the work. Add Arrival Remarks when reviewing it.';
    }
    return null;
  }
}

const _flightActualFields = {
  'arrival': [
    'ata',
    'aircraftTypeId',
    'aircraftTailNumber',
    'customerWorkReferenceNumber',
    'remarks',
  ],
  'departure': ['atd', 'remarks'],
};

const _recordReviewCollections = {
  'serviceChanges': 'services',
  'taskChanges': 'tasks',
};
const _taskReviewResources = ['tools', 'materials', 'generalSupports'];

class QueuedOperation {
  const QueuedOperation({
    required this.id,
    required this.label,
    required this.method,
    required this.path,
    required this.createdAt,
    this.flightId,
    this.ifMatch,
    this.expectedStationId,
    this.draftKey,
    this.state = QueuedOperationState.pending,
    this.attempted = false,
    this.error,
    this.cancellationStaffMemberId,
    this.expectedCancellationSubmissionId,
    this.cancellationReversionRequested = false,
    this.actualsReviewBase,
    this.recordReviewBase,
    this.returnToRampCreation,
    this.returnToRampReviewBase,
    this.returnRevision = 0,
    this._returnAttemptRevision,
    this.batchRevision = 0,
    this._batchAttemptRevision,
    this._batchIsFlight,
    this.waitsForOperationId,
    this.requiresReturnTimelineCheck = false,
    this.hasAdHocWork = false,
    this.adHocRevision = 0,
    this._adHocDraft = false,
    this._adHocPlanningAlternate = false,
    this._adHocAmendmentAlternate,
    this._adHocReviewBaseAlternate,
    this._reviewedAdHocAmendment = false,
    this._existingAdHocPlanning = false,
    this._adHocWorkAlternate = false,
    this._finalizeAdHocDraft = false,
  });

  factory QueuedOperation.fromJson(Map<String, dynamic> data) =>
      QueuedOperation(
        id: data['id'] as String,
        label: data['label'] as String,
        method: data['method'] as String,
        path: data['path'] as String,
        createdAt: DateTime.parse(data['createdAt'] as String),
        flightId: data['flightId'] as String?,
        ifMatch: data['ifMatch'] as String?,
        expectedStationId: data['expectedStationId'] as String?,
        draftKey: data['draftKey'] as String?,
        state: QueuedOperationState.values.byName(data['state'] as String),
        attempted: data['attempted'] == true,
        error: data['error'] as String?,
        cancellationStaffMemberId: data['cancellationStaffMemberId'] as String?,
        expectedCancellationSubmissionId:
            data['expectedCancellationSubmissionId'] as String?,
        cancellationReversionRequested:
            data['cancellationReversionRequested'] == true,
        actualsReviewBase: data['actualsReviewBase'] as Map<String, dynamic>?,
        recordReviewBase: data['recordReviewBase'] as Map<String, dynamic>?,
        returnToRampCreation: ReturnToRampCreation._fromJson(
          data['returnToRampCreation'],
        ),
        returnToRampReviewBase:
            data['returnToRampReviewBase'] is Map<String, dynamic>
            ? data['returnToRampReviewBase'] as Map<String, dynamic>
            : null,
        returnRevision: data['returnRevision'] as int? ?? 0,
        returnAttemptRevision: data['returnAttemptRevision'] as int?,
        batchRevision: data['batchRevision'] as int? ?? 0,
        batchAttemptRevision: data['batchAttemptRevision'] as int?,
        batchIsFlight: data['batchIsFlight'] as bool?,
        waitsForOperationId: data['waitsForOperationId'] as String?,
        requiresReturnTimelineCheck:
            data['requiresReturnTimelineCheck'] == true,
        hasAdHocWork: data['hasAdHocWork'] == true,
        adHocRevision: data['adHocRevision'] as int? ?? 0,
        adHocDraft: data['adHocDraft'] == true,
        adHocPlanningAlternate: data['adHocPlanningAlternate'] == true,
        adHocAmendmentAlternate: data['adHocAmendmentAlternate'] as bool?,
        adHocReviewBaseAlternate: data['adHocReviewBaseAlternate'] as bool?,
        reviewedAdHocAmendment: data['reviewedAdHocAmendment'] == true,
        existingAdHocPlanning: data['existingAdHocPlanning'] == true,
        adHocWorkAlternate: data['adHocWorkAlternate'] == true,
        finalizeAdHocDraft: data['finalizeAdHocDraft'] == true,
      );

  final String id;
  final String label;
  final String method;
  final String path;
  final DateTime createdAt;
  final String? flightId;
  final String? ifMatch;
  final String? expectedStationId;
  final String? draftKey;
  final QueuedOperationState state;
  final bool attempted;
  final String? error;
  final String? cancellationStaffMemberId;
  final String? expectedCancellationSubmissionId;
  final bool cancellationReversionRequested;
  final Map<String, dynamic>? actualsReviewBase;
  final Map<String, dynamic>? recordReviewBase;
  final ReturnToRampCreation? returnToRampCreation;
  final Map<String, dynamic>? returnToRampReviewBase;
  final int returnRevision;
  final int? _returnAttemptRevision;
  final int batchRevision;
  final int? _batchAttemptRevision;
  final bool? _batchIsFlight;
  final String? waitsForOperationId;
  final bool requiresReturnTimelineCheck;
  final bool hasAdHocWork;
  final int adHocRevision;
  final bool _adHocDraft;
  final bool _adHocPlanningAlternate;
  final bool? _adHocAmendmentAlternate;
  final bool? _adHocReviewBaseAlternate;
  final bool _reviewedAdHocAmendment;
  final bool _existingAdHocPlanning;
  final bool _adHocWorkAlternate;
  final bool _finalizeAdHocDraft;

  bool get canDiscard => !attempted || state != QueuedOperationState.pending;
  bool get canSynchronize =>
      state == QueuedOperationState.pending && waitsForOperationId == null;
  bool get isCancellationSave =>
      flightId != null &&
      method == 'PUT' &&
      path == '$_flightsPath/$flightId/cancellation';
  String? get cancellationReversionTargetId =>
      flightId != null &&
          method == 'DELETE' &&
          path.startsWith('$_flightsPath/$flightId/cancellation/')
      ? path.split('/').last
      : null;
  bool get hasCancellationChange =>
      isCancellationSave || cancellationReversionTargetId != null;
  String? get returnToRampOccurrenceId =>
      _returnToRampOccurrenceId(flightId, method, path);
  bool get canEditPendingReturn =>
      state == QueuedOperationState.pending &&
      returnToRampOccurrenceId != null &&
      (returnToRampCreation != null || returnToRampReviewBase != null);
  int get _activeReturnRevision =>
      attempted ? _returnAttemptRevision ?? 0 : returnRevision;

  bool get _isOrdinaryBatch =>
      flightId != null &&
      method == 'PUT' &&
      path == '$_flightsPath/$flightId/operations-batch' &&
      !hasAdHocWork &&
      !hasAdHocAmendment &&
      !_finalizeAdHocDraft;
  Map<String, dynamic>? get _batchScope =>
      recordReviewBase ?? actualsReviewBase;
  bool get canEditPendingBatch =>
      state == QueuedOperationState.pending &&
      _isOrdinaryBatch &&
      _batchScope != null;
  int get _activeBatchRevision =>
      attempted ? _batchAttemptRevision ?? 0 : batchRevision;
  int get _workRevision =>
      returnToRampOccurrenceId == null ? batchRevision : returnRevision;
  int get _activeWorkRevision => returnToRampOccurrenceId == null
      ? _activeBatchRevision
      : _activeReturnRevision;

  bool get adHocPlanningPublished =>
      (hasAdHocWork || _finalizeAdHocDraft) &&
      path == '$_flightsPath/$flightId/operations-batch';
  bool get hasAdHocAmendment =>
      _adHocAmendmentAlternate != null || _reviewedAdHocAmendment;
  bool get adHocAmendmentPending =>
      hasAdHocAmendment && !adHocPlanningPublished;
  bool get adHocAmendmentMaterialized =>
      hasAdHocAmendment &&
      method == 'PUT' &&
      flightId != null &&
      path == '$_adHocPath/$flightId/details';
  bool get isExistingAdHocPlanning =>
      _existingAdHocPlanning && adHocAmendmentMaterialized;
  bool get isGroupedAdHocPlanningReview =>
      state != QueuedOperationState.pending &&
      adHocAmendmentMaterialized &&
      hasAdHocWork &&
      _adHocAmendmentAlternate != null;
  bool get canEditAdHocPlanning =>
      state == QueuedOperationState.pending &&
      !hasAdHocWork &&
      !_reviewedAdHocAmendment &&
      (_isAdHocCreation || adHocAmendmentMaterialized && !attempted);
  bool get canEditAdHocWork =>
      state == QueuedOperationState.pending &&
      !_finalizeAdHocDraft &&
      !_reviewedAdHocAmendment &&
      (_isAdHocCreation ||
          adHocAmendmentMaterialized ||
          adHocPlanningPublished && !attempted);
  bool get _isAdHocCreation =>
      method == 'PUT' &&
      flightId != null &&
      expectedStationId != null &&
      path == '$_adHocPath/$flightId';

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'method': method,
    'path': path,
    'createdAt': createdAt.toIso8601String(),
    'flightId': flightId,
    'ifMatch': ifMatch,
    'expectedStationId': expectedStationId,
    'draftKey': draftKey,
    'state': state.name,
    'attempted': attempted,
    'error': error,
    if (cancellationStaffMemberId != null)
      'cancellationStaffMemberId': cancellationStaffMemberId,
    if (expectedCancellationSubmissionId != null)
      'expectedCancellationSubmissionId': expectedCancellationSubmissionId,
    if (cancellationReversionRequested) 'cancellationReversionRequested': true,
    if (actualsReviewBase != null) 'actualsReviewBase': actualsReviewBase,
    if (recordReviewBase != null) 'recordReviewBase': recordReviewBase,
    if (returnToRampCreation != null)
      'returnToRampCreation': returnToRampCreation!._toJson(),
    if (returnToRampReviewBase != null)
      'returnToRampReviewBase': returnToRampReviewBase,
    if (returnRevision != 0) 'returnRevision': returnRevision,
    if (_returnAttemptRevision != null)
      'returnAttemptRevision': _returnAttemptRevision,
    if (batchRevision != 0) 'batchRevision': batchRevision,
    if (_batchAttemptRevision != null)
      'batchAttemptRevision': _batchAttemptRevision,
    if (_batchIsFlight != null) 'batchIsFlight': _batchIsFlight,
    if (waitsForOperationId != null) 'waitsForOperationId': waitsForOperationId,
    if (requiresReturnTimelineCheck) 'requiresReturnTimelineCheck': true,
    if (hasAdHocWork) 'hasAdHocWork': true,
    if (adHocRevision != 0) 'adHocRevision': adHocRevision,
    if (_adHocDraft) 'adHocDraft': true,
    if (_adHocPlanningAlternate) 'adHocPlanningAlternate': true,
    if (_adHocAmendmentAlternate != null)
      'adHocAmendmentAlternate': _adHocAmendmentAlternate,
    if (_adHocReviewBaseAlternate != null)
      'adHocReviewBaseAlternate': _adHocReviewBaseAlternate,
    if (_reviewedAdHocAmendment) 'reviewedAdHocAmendment': true,
    if (_existingAdHocPlanning) 'existingAdHocPlanning': true,
    if (_adHocWorkAlternate) 'adHocWorkAlternate': true,
    if (_finalizeAdHocDraft) 'finalizeAdHocDraft': true,
  };

  QueuedOperation _withState(
    QueuedOperationState state, {
    required bool attempted,
    String? error,
    String? method,
    String? path,
    String? ifMatch,
    String? draftKey,
    String? label,
    String? cancellationStaffMemberId,
    String? expectedCancellationSubmissionId,
    bool? cancellationReversionRequested,
    bool? hasAdHocWork,
    int? adHocRevision,
    bool? adHocDraft,
    bool? adHocPlanningAlternate,
    bool? adHocAmendmentAlternate,
    bool? adHocReviewBaseAlternate,
    bool? existingAdHocPlanning,
    bool? adHocWorkAlternate,
    bool? finalizeAdHocDraft,
    String? waitsForOperationId,
    bool releaseDependency = false,
    int? returnRevision,
    int? returnAttemptRevision,
    bool clearReturnAttempt = false,
    int? batchRevision,
    int? batchAttemptRevision,
    bool clearBatchAttempt = false,
    Map<String, dynamic>? actualsReviewBase,
    Map<String, dynamic>? recordReviewBase,
    bool clearReturnCreation = false,
    Map<String, dynamic>? returnToRampReviewBase,
    bool? requiresReturnTimelineCheck,
  }) => QueuedOperation(
    id: id,
    label: label ?? this.label,
    method: method ?? this.method,
    path: path ?? this.path,
    createdAt: createdAt,
    flightId: flightId,
    ifMatch: path == null ? this.ifMatch : ifMatch,
    expectedStationId: expectedStationId,
    draftKey: draftKey ?? this.draftKey,
    state: state,
    attempted: attempted,
    error: error,
    cancellationStaffMemberId:
        cancellationStaffMemberId ?? this.cancellationStaffMemberId,
    expectedCancellationSubmissionId:
        expectedCancellationSubmissionId ??
        this.expectedCancellationSubmissionId,
    cancellationReversionRequested:
        cancellationReversionRequested ?? this.cancellationReversionRequested,
    actualsReviewBase: actualsReviewBase ?? this.actualsReviewBase,
    recordReviewBase: recordReviewBase ?? this.recordReviewBase,
    returnToRampCreation: clearReturnCreation ? null : returnToRampCreation,
    returnToRampReviewBase:
        returnToRampReviewBase ?? this.returnToRampReviewBase,
    returnRevision: returnRevision ?? this.returnRevision,
    returnAttemptRevision: clearReturnAttempt
        ? null
        : returnAttemptRevision ?? _returnAttemptRevision,
    batchRevision: batchRevision ?? this.batchRevision,
    batchAttemptRevision: clearBatchAttempt
        ? null
        : batchAttemptRevision ?? _batchAttemptRevision,
    batchIsFlight: _batchIsFlight,
    waitsForOperationId: releaseDependency
        ? null
        : waitsForOperationId ?? this.waitsForOperationId,
    requiresReturnTimelineCheck:
        requiresReturnTimelineCheck ?? this.requiresReturnTimelineCheck,
    hasAdHocWork: hasAdHocWork ?? this.hasAdHocWork,
    adHocRevision: adHocRevision ?? this.adHocRevision,
    adHocDraft: adHocDraft ?? _adHocDraft,
    adHocPlanningAlternate: adHocPlanningAlternate ?? _adHocPlanningAlternate,
    adHocAmendmentAlternate:
        adHocAmendmentAlternate ?? _adHocAmendmentAlternate,
    adHocReviewBaseAlternate:
        adHocReviewBaseAlternate ?? _adHocReviewBaseAlternate,
    reviewedAdHocAmendment: _reviewedAdHocAmendment,
    existingAdHocPlanning: existingAdHocPlanning ?? _existingAdHocPlanning,
    adHocWorkAlternate: adHocWorkAlternate ?? _adHocWorkAlternate,
    finalizeAdHocDraft: finalizeAdHocDraft ?? _finalizeAdHocDraft,
  );
}

/// Each accepted Save commits an immutable body and optional draft together
/// through a single manifest replacement.
/// A failed transfer retains the exact request, including IDs and If-Match.
class OperationsQueue extends ChangeNotifier {
  OperationsQueue(this.api, {this.autoSynchronize = true, this.onSaved});

  final OperationsApi api;
  final bool autoSynchronize;
  final Future<void> Function()? onSaved;
  final acknowledged = ValueNotifier<int>(0);
  Future<void> _tail = Future<void>.value();
  Future<void>? _draining;
  bool _runAgain = false;
  bool _disposed = false;
  int _saveRevision = 0;
  String? storageError;

  bool get syncing => _draining != null;
  int get saveRevision => _saveRevision;

  Future<List<QueuedOperation>> entries() => _serialized(_load);

  Future<void> get storageSettled => _tail;

  Future<Object?> bodyFor(String id) => _serialized(() async {
    final entry = await _entry(id);
    if (entry == null ||
        entry._finalizeAdHocDraft ||
        (entry.cancellationReversionRequested &&
            entry.cancellationReversionTargetId != null)) {
      return null;
    }
    return _readJson(
      entry.returnToRampOccurrenceId != null || entry._isOrdinaryBatch
          ? _workBodyFile(entry, entry._workRevision)
          : _requestFile(entry),
    );
  });

  Future<
    ({QueuedOperation entry, Map<String, dynamic> desired, Object? draft})?
  >
  pendingBatchFor(String id) => _serialized(() async {
    final entry = await _entry(id);
    if (entry == null || !entry.canEditPendingBatch) return null;
    final desired = await _readJson(_workBodyFile(entry, entry.batchRevision));
    if (desired is! Map<String, dynamic>) return null;
    return (
      entry: entry,
      desired: desired,
      draft: await _readDraftIfPresent(entry),
    );
  });

  Future<void> updatePendingBatch(
    String id, {
    required int expectedRevision,
    required Map<String, dynamic> desired,
    required OperationDraftUpdate draft,
    Map<String, dynamic>? actualsReviewBase,
    Map<String, dynamic>? recordReviewBase,
  }) async {
    _validateBatchChanges(desired);
    final hasChanges = _hasBatchChanges(desired);
    final encoded = hasChanges ? await compute(jsonEncode, desired) : '{}';
    await _serialized(() async {
      final items = await _load();
      final index = items.indexWhere((item) => item.id == id);
      final entry = index < 0 ? null : items[index];
      if (entry == null ||
          !entry.canEditPendingBatch ||
          entry.batchRevision != expectedRevision ||
          !_usableIfMatch(entry.ifMatch) ||
          draft.key.isEmpty ||
          (entry.draftKey != null && entry.draftKey != draft.key) ||
          items.any((item) => item.id != id && item.draftKey == draft.key)) {
        throw const OperationsException(
          'The saved work changed. Reopen it before saving again.',
        );
      }
      if (entry.attempted) {
        final earlier =
            await _readJson(_requestFile(entry)) as Map<String, dynamic>;
        if (_flightActualFields.keys.any(
          (kind) => earlier[kind] is Map && desired[kind] is! Map,
        )) {
          throw const OperationsException(
            'Sync the earlier actuals before removing them from these edits.',
          );
        }
      }
      final actuals = actualsReviewBase == null
          ? null
          : _projectActualsBase(
              actualsReviewBase,
              desired,
              method: entry.method,
              path: entry.path,
              flightId: entry.flightId,
              ifMatch: entry.ifMatch,
            );
      final records = recordReviewBase == null
          ? null
          : _projectRecordReviewBase(
              recordReviewBase,
              desired,
              method: entry.method,
              path: entry.path,
              flightId: entry.flightId,
              ifMatch: entry.ifMatch,
              expectedStationId: entry.expectedStationId,
            );
      final scope = entry._batchScope!;
      if ((actuals != null && !_sameReviewActor(scope, actuals)) ||
          (records != null && !_sameReviewActor(scope, records))) {
        throw const OperationsException(
          'Your flight access changed. Reopen the saved work before editing.',
        );
      }
      final updated = entry._withState(
        QueuedOperationState.pending,
        attempted: entry.attempted,
        draftKey: draft.key,
        batchRevision: entry.batchRevision + 1,
        actualsReviewBase: _addBatchReviewBase(
          entry.actualsReviewBase,
          actuals,
        ),
        recordReviewBase: _addBatchReviewBase(entry.recordReviewBase, records),
      );
      await _storeWorkRevision(items, index, updated, encoded, draft.value);
      if (!updated.attempted && updated._batchIsFlight == true && !hasChanges) {
        await _removeEntry(items, index);
      }
    });
    await _afterEnqueue();
  }

  void _validateBatchChanges(Map<String, dynamic> desired) {
    if (desired.keys.any(
          (kind) =>
              !_flightActualFields.containsKey(kind) &&
              !_recordReviewCollections.containsKey(kind) &&
              !_taskReviewResources.contains(kind),
        ) ||
        _flightActualFields.keys.any(
          (kind) =>
              desired[kind] != null && desired[kind] is! Map<String, dynamic>,
        ) ||
        _taskReviewResources.any(
          (kind) => desired[kind] != null && desired[kind] is! List,
        )) {
      throw ArgumentError('Expected valid flight work changes.');
    }
    for (final kind in _recordReviewCollections.keys) {
      if (desired[kind] == null) continue;
      final rows = _indexReviewRecords(desired[kind], idKey: 'recordId');
      if (rows.values.any(
        (row) =>
            !row.containsKey('input') ||
            (row['input'] != null && row['input'] is! Map<String, dynamic>),
      )) {
        throw ArgumentError(
          'Expected a save or deletion for each work record.',
        );
      }
    }
  }

  bool _hasBatchChanges(Map<String, dynamic> work) =>
      _flightActualFields.keys.any((key) => work[key] is Map) ||
      _recordReviewCollections.keys.any(
        (key) => work[key] is List && (work[key] as List).isNotEmpty,
      ) ||
      _taskReviewResources.any((key) => work[key] is List);

  Map<String, dynamic>? _addBatchReviewBase(
    Map<String, dynamic>? original,
    Map<String, dynamic>? extra,
  ) {
    if (original == null) return extra;
    if (extra == null) return original;
    return {
      ...extra,
      ...original,
      for (final key in [..._recordReviewCollections.keys, 'batchResources'])
        if (original[key] is Map || extra[key] is Map)
          key: <String, dynamic>{
            ...?extra[key] as Map<String, dynamic>?,
            ...?original[key] as Map<String, dynamic>?,
          },
    };
  }

  Future<
    ({QueuedOperation entry, Map<String, dynamic> desired, Object? draft})?
  >
  pendingReturnFor(String id) => _serialized(() async {
    final entry = await _entry(id);
    if (entry == null || !entry.canEditPendingReturn) return null;
    final desired = await _readJson(_returnBodyFile(id, entry.returnRevision));
    return desired is Map<String, dynamic>
        ? (
            entry: entry,
            desired: desired,
            draft: await _readDraftIfPresent(entry),
          )
        : null;
  });

  Future<void> updatePendingReturn(
    String id, {
    required int expectedRevision,
    required Map<String, dynamic> desired,
    required OperationDraftUpdate draft,
  }) async {
    final encoded = await compute(jsonEncode, desired);
    await _serialized(() async {
      final items = await _load();
      final index = items.indexWhere((item) => item.id == id);
      final entry = index < 0 ? null : items[index];
      if (entry == null ||
          !entry.canEditPendingReturn ||
          entry.returnRevision != expectedRevision ||
          !_usableIfMatch(entry.ifMatch) ||
          draft.key.isEmpty ||
          (entry.draftKey != null && entry.draftKey != draft.key) ||
          items.any((item) => item.id != id && item.draftKey == draft.key)) {
        throw const OperationsException(
          'The saved return changed. Reopen it before saving again.',
        );
      }
      await _validatePendingReturn(items, entry, desired);
      await _storeWorkRevision(
        items,
        index,
        entry._withState(
          QueuedOperationState.pending,
          attempted: entry.attempted,
          returnRevision: entry.returnRevision + 1,
          draftKey: draft.key,
        ),
        encoded,
        draft.value,
      );
    });
    await _afterEnqueue();
  }

  Future<void> _validatePendingReturn(
    List<QueuedOperation> items,
    QueuedOperation entry,
    Map<String, dynamic> desired,
  ) async {
    final arrival = desired['arrival'];
    final start = arrival is Map ? _returnTime(arrival['arrivedAtUtc']) : null;
    final departure = desired['departure'];
    final end = departure is Map
        ? _returnTime(departure['departedAtUtc'])
        : null;
    if (start == null ||
        (departure != null && (end == null || end < start)) ||
        entry.returnToRampCreation?.allowsArrival(arrival['arrivedAtUtc']) ==
            false ||
        !['services', 'tasks'].every((key) => desired[key] is List)) {
      throw const OperationsException(
        'Check the saved return’s arrival, departure and work.',
      );
    }
    final child = items
        .where((item) => item.waitsForOperationId == entry.id)
        .firstOrNull;
    if (child != null) {
      final input = await _readJson(
        _returnBodyFile(child.id, child.returnRevision),
      );
      final next = input is Map ? input['arrival'] : null;
      final nextStart = next is Map ? _returnTime(next['arrivedAtUtc']) : null;
      if (end == null || nextStart == null || end >= nextStart) {
        throw const OperationsException(
          'This return must close before the next saved return starts.',
        );
      }
    }
  }

  Future<void> _storeWorkRevision(
    List<QueuedOperation> items,
    int index,
    QueuedOperation next,
    String encoded,
    Object? draft,
  ) async {
    final previous = items[index];
    final bodyFile = _workBodyFile(next, next._workRevision);
    final draftFile = _pendingDraftFile(next);
    try {
      await writeAtomic(await bodyFile, encoded);
      if (next.draftKey != null) {
        await writeAtomic(await draftFile, await compute(jsonEncode, draft));
      }
      items[index] = next;
      await _save(items);
    } catch (_) {
      await _deleteFiles([bodyFile, draftFile]);
      rethrow;
    }
    final staleBodies = {previous._workRevision, previous._activeWorkRevision}
      ..remove(next._activeWorkRevision);
    await _deleteFiles([
      for (final revision in staleBodies) _workBodyFile(previous, revision),
      if (previous.draftKey != null) _pendingDraftFile(previous),
    ]);
  }

  int? _returnTime(Object? value) => value == null ? null : _utcTicks(value);

  // A staged reversion retains its original cancellation as display and review
  // evidence even after the active HTTP request becomes a bodyless DELETE.
  Future<Object?> cancellationBodyFor(String id) => _serialized(() async {
    final entry = await _entry(id);
    if (entry == null ||
        (!entry.isCancellationSave && !entry.cancellationReversionRequested)) {
      return null;
    }
    return _readJson(_bodyFile(id));
  });

  Future<Object?> creationBodyFor(String id) => _serialized(() async {
    final entry = await _entry(id);
    if (entry == null ||
        entry._reviewedAdHocAmendment ||
        (!entry._isAdHocCreation &&
            !entry.adHocPlanningPublished &&
            !entry.adHocAmendmentMaterialized)) {
      return null;
    }
    return _readJson(_planningFile(entry));
  });

  Future<Object?> adHocWorkBodyFor(String id) => _serialized(() async {
    final entry = await _entry(id);
    return entry != null && entry.hasAdHocWork
        ? _readJson(_pendingWorkFile(entry))
        : null;
  });

  Future<Map<String, dynamic>?> adHocAcknowledgmentFor(String id) =>
      _serialized(() async {
        final entry = await _entry(id);
        if (entry == null ||
            entry._reviewedAdHocAmendment ||
            (!entry.adHocPlanningPublished &&
                !entry.adHocAmendmentMaterialized)) {
          return null;
        }
        return (await _readJson(_adHocContinuationAckFile(entry)))
            as Map<String, dynamic>?;
      });

  /// Reads one consistent snapshot. Editor reads include the draft and the
  /// receipt for the planning step that the current request depends on.
  Future<
    ({
      QueuedOperation entry,
      Map<String, dynamic> planning,
      Map<String, dynamic>? work,
      Object? draft,
      Map<String, dynamic>? acknowledgment,
    })?
  >
  pendingAdHocFor(String id, {bool forEditing = true}) => _serialized(() async {
    final entry = await _entry(id);
    if (entry == null ||
        entry._finalizeAdHocDraft ||
        (!entry._isAdHocCreation &&
            !entry.adHocPlanningPublished &&
            !entry.adHocAmendmentMaterialized) ||
        (forEditing &&
            !entry.canEditAdHocWork &&
            !entry.canEditAdHocPlanning)) {
      return null;
    }
    return (
      entry: entry,
      planning: (await _readJson(
        _desiredPlanningFile(entry),
      )) as Map<String, dynamic>,
      work: entry.hasAdHocWork
          ? (await _readJson(_pendingWorkFile(entry))) as Map<String, dynamic>
          : null,
      draft: forEditing && entry.draftKey != null
          ? await _readDraft(entry)
          : null,
      acknowledgment:
          forEditing &&
              !entry._reviewedAdHocAmendment &&
              (entry.adHocPlanningPublished || entry.adHocAmendmentMaterialized)
          ? (await _readJson(_adHocContinuationAckFile(entry)))
                as Map<String, dynamic>
          : null,
    );
  });

  Future<QueuedOperation?> _entry(String id) async =>
      (await _load()).where((entry) => entry.id == id).firstOrNull;

  Future<AdHocPlanningReview?> readAdHocPlanningReview(
    String id, {
    required int expectedRevision,
  }) async {
    final detail = await _readGroupedAdHocReviewDetail(id, expectedRevision);
    if (detail == null) return null;
    return _serialized(() async {
      final entry = await _entry(id);
      if (entry == null ||
          !entry.isGroupedAdHocPlanningReview ||
          entry.adHocRevision != expectedRevision) {
        return null;
      }
      return _checkAdHocPlanningReview(entry, detail);
    });
  }

  /// Records the operator's choice against the exact online version they saw.
  /// A merged plan replaces the rejected planning request, never the first work.
  Future<void> resumeReviewedAdHocAmendment(
    String id, {
    required int expectedRevision,
    required String expectedRowVersion,
    Map<AdHocPlanningField, bool>? planningChoices,
  }) async {
    final detail = await _readGroupedAdHocReviewDetail(id, expectedRevision);
    if (detail == null || detail['rowVersion'] != expectedRowVersion) {
      throw _staleAdHocPlanningReview;
    }
    await _serialized(() async {
      final items = await _load();
      final index = items.indexWhere((entry) => entry.id == id);
      if (index < 0) throw _staleAdHocPlanningReview;
      final entry = items[index];
      if (!entry.isGroupedAdHocPlanningReview ||
          entry.adHocRevision != expectedRevision) {
        throw _staleAdHocPlanningReview;
      }
      final review = await _checkAdHocPlanningReview(entry, detail);
      if (review == null || !review.canKeepSavedPlanning) {
        throw const OperationsException(
          'The registered flight cannot accept the saved planning and first work.',
        );
      }
      final selected = planningChoices == null
          ? null
          : review.comparison?.resolve(planningChoices);
      if (planningChoices != null && selected == null) {
        throw _staleAdHocPlanningReview;
      }
      if (selected != null) {
        if (review.comparison!.validate(selected) case final issue?) {
          throw OperationsException(issue);
        }
      }
      if (selected == null
          ? review.alreadyCurrent
          : _matchesPlanning(detail, selected)) {
        if (selected != null &&
            !_canReleaseWork(
              detail,
              (await _readJson(_pendingWorkFile(entry)))
                  as Map<String, dynamic>,
            )) {
          throw const OperationsException(
            'The registered flight cannot accept the saved planning and first work.',
          );
        }
        await _advanceAdHocWork(items, index, detail);
        return;
      }

      final replace =
          selected != null &&
          !_matchesPlanning(
            selected,
            (await _readJson(_desiredPlanningFile(entry)))
                as Map<String, dynamic>,
          );
      final pending = entry._withState(
        QueuedOperationState.pending,
        attempted: false,
        path: entry.path,
        ifMatch: expectedRowVersion,
        adHocRevision: entry.adHocRevision + 1,
        adHocAmendmentAlternate: replace
            ? !entry._adHocAmendmentAlternate!
            : entry._adHocAmendmentAlternate,
        adHocReviewBaseAlternate: !(entry._adHocReviewBaseAlternate ?? true),
      );
      final base = await _adHocReviewBaseFile(pending);
      final replacement = replace ? await _amendmentFile(pending) : null;
      try {
        await writeAtomic(base, jsonEncode(detail));
        if (replacement != null) {
          await writeAtomic(replacement, jsonEncode(selected));
        }
        items[index] = pending;
        await _save(items);
      } catch (_) {
        await _deleteFiles([
          Future.value(base),
          if (replacement != null) Future.value(replacement),
        ]);
        rethrow;
      }
      await _deleteFiles([
        if (entry._adHocReviewBaseAlternate != null)
          _adHocReviewBaseFile(entry),
        if (replace) _amendmentFile(entry),
      ]);
    });
    await _afterEnqueue();
  }

  static const _staleAdHocPlanningReview = OperationsException(
    'This planning review changed. Reopen it to check the current flight.',
  );

  Future<Map<String, dynamic>?> _readGroupedAdHocReviewDetail(
    String id,
    int expectedRevision,
  ) async {
    final entry = await _serialized(() => _entry(id));
    if (entry == null ||
        !entry.isGroupedAdHocPlanningReview ||
        entry.adHocRevision != expectedRevision) {
      return null;
    }
    await _verifyStation(entry);
    final detail = await api.read('$_flightsPath/mobile/${entry.flightId}');
    return detail is Map<String, dynamic> ? detail : null;
  }

  Future<AdHocPlanningReview?> _checkAdHocPlanningReview(
    QueuedOperation entry,
    Map<String, dynamic> detail,
  ) async {
    if (!_matchesAdHocIdentity(entry, detail) ||
        !_usableVersion(detail['rowVersion'])) {
      return null;
    }
    final registration = (await _readJson(
      _adHocAcknowledgmentFile(entry.id),
    )) as Map<String, dynamic>;
    final desired =
        (await _readJson(_desiredPlanningFile(entry))) as Map<String, dynamic>;
    if (!_matchesAdHocIdentity(entry, registration) ||
        !_usableVersion(registration['rowVersion']) ||
        detail['isFlight'] != (desired['isFlight'] ?? true) ||
        !_sameId(
          detail['currentStaffMemberId'],
          registration['currentStaffMemberId'],
        )) {
      return null;
    }
    final alreadyCurrent = _matchesPlanning(detail, desired);
    final work =
        (await _readJson(_pendingWorkFile(entry))) as Map<String, dynamic>;
    final basis = !entry.isExistingAdHocPlanning
        ? null
        : entry._adHocReviewBaseAlternate == null
        ? registration
        : await _readJson(_adHocReviewBaseFile(entry));
    final comparison =
        entry.isExistingAdHocPlanning &&
            basis is Map<String, dynamic> &&
            _matchesAdHocIdentity(entry, basis) &&
            _sameId(
              basis['currentStaffMemberId'],
              registration['currentStaffMemberId'],
            ) &&
            _usableVersion(basis['rowVersion']) &&
            _etag(basis['rowVersion'] as String) == _etag(entry.ifMatch)
        ? AdHocPlanningComparison.fromPlans(
            original: basis,
            saved: desired,
            recorded: detail,
            work: work,
          )
        : null;
    return (
      detail: detail,
      canKeepSavedPlanning: alreadyCurrent
          ? _canReleaseWork(detail, work)
          : _canAmendAdHoc(detail),
      alreadyCurrent: alreadyCurrent,
      comparison: comparison,
    );
  }

  Future<Object?> savedDraft(String key) => _serialized(() async {
    final entry = (await _load())
        .where((item) => item.draftKey == key)
        .firstOrNull;
    final draft = await (entry == null
        ? api.savedDraft(key)
        : _readDraft(entry));
    api.requireActive();
    return draft;
  });

  Future<void> saveDraft(OperationDraftUpdate draft) => _serialized(() async {
    if (draft.key.isEmpty) {
      throw ArgumentError('Expected a stable key for the saved draft.');
    }
    if ((await _load()).any((item) => item.draftKey == draft.key)) {
      throw const OperationsException(
        'This flight already has a saved change. Open Sync Hub to check it.',
      );
    }
    await _writeDraft(draft.key, draft.value);
  });

  Future<void> enqueue({
    required String id,
    required String label,
    required String method,
    required String path,
    Object? body,
    String? ifMatch,
    String? flightId,
    String? expectedStationId,
    String? replacesReviewedId,
    String? cancellationStaffMemberId,
    String? expectedCancellationSubmissionId,
    Map<String, dynamic>? actualsReviewBase,
    bool reviewedActuals = false,
    Map<String, dynamic>? recordReviewBase,
    bool reviewedRecords = false,
    bool? batchIsFlight,
    ReturnToRampCreation? returnToRampCreation,
    Map<String, dynamic>? returnToRampReviewBase,
    String? waitsForOperationId,
    OperationDraftUpdate? draft,
    Map<String, Object?>? adHocWork,
    Map<String, dynamic>? adHocPlanningBaseline,
  }) async {
    if (id.isEmpty || !['PUT', 'POST', 'DELETE'].contains(method)) {
      throw ArgumentError('Expected a stable ID and an operational write.');
    }
    if (draft?.key.isEmpty ?? false) {
      throw ArgumentError('Expected a stable key for the saved draft.');
    }
    final originalPlanning = adHocPlanningBaseline;
    if (originalPlanning != null &&
        (method != 'PUT' ||
            flightId == null ||
            path != '$_adHocPath/$flightId/details' ||
            !_sameId(originalPlanning['id'], flightId) ||
            !_sameId(originalPlanning['stationId'], expectedStationId) ||
            !_sameId(originalPlanning['createdByUserId'], api.subject) ||
            !_usableVersion(originalPlanning['rowVersion']) ||
            _etag(originalPlanning['rowVersion'] as String) != _etag(ifMatch) ||
            originalPlanning['currentStaffMemberId'] is! String ||
            (originalPlanning['currentStaffMemberId'] as String).isEmpty ||
            originalPlanning['isAdHocFlight'] != true ||
            originalPlanning['customerId'] is! String ||
            !_canAmendAdHoc(originalPlanning) ||
            body is! Map<String, dynamic> ||
            originalPlanning['isFlight'] is! bool ||
            originalPlanning['isFlight'] != (body['isFlight'] ?? true))) {
      throw ArgumentError(
        'Expected the current recorded planning for this AdHoc flight.',
      );
    }
    if (returnToRampCreation != null) {
      final occurrenceId = _returnToRampOccurrenceId(flightId, method, path);
      final arrival = body is Map<String, dynamic> ? body['arrival'] : null;
      if (!_sameId(returnToRampCreation.flightId, flightId) ||
          !_sameId(returnToRampCreation.occurrenceId, occurrenceId) ||
          _etag(ifMatch) != _etag(returnToRampCreation.rowVersion) ||
          (expectedStationId != null &&
              !_sameId(expectedStationId, returnToRampCreation.stationId)) ||
          arrival is! Map<String, dynamic> ||
          !returnToRampCreation.allowsArrival(arrival['arrivedAtUtc'])) {
        throw ArgumentError(
          'Expected scoped creation evidence for the saved return.',
        );
      }
    }
    final returnBase = returnToRampReviewBase == null
        ? null
        : _projectReturnReviewBase(
            returnToRampReviewBase,
            flightId,
            method,
            path,
            ifMatch,
          );
    if (returnBase != null &&
        (returnToRampCreation != null ||
            expectedStationId != null &&
                !_sameId(returnBase['stationId'], expectedStationId))) {
      throw ArgumentError('Expected the original recorded return for review.');
    }
    final actualsBase = actualsReviewBase == null
        ? null
        : _projectActualsBase(
            actualsReviewBase,
            body,
            method: method,
            path: path,
            flightId: flightId,
            ifMatch: ifMatch,
          );
    final recordsBase = recordReviewBase == null
        ? null
        : _projectRecordReviewBase(
            recordReviewBase,
            body,
            method: method,
            path: path,
            flightId: flightId,
            ifMatch: ifMatch,
            expectedStationId: expectedStationId,
          );
    if (actualsBase != null &&
        recordsBase != null &&
        !_sameReviewActor(actualsBase, recordsBase)) {
      throw ArgumentError('Expected the same flight scope for reviewed work.');
    }
    final encoded = await compute(jsonEncode, body);
    final originalEncoded = originalPlanning == null
        ? null
        : await compute(jsonEncode, originalPlanning);
    final workEncoded = adHocWork == null
        ? null
        : await compute(jsonEncode, adHocWork);
    await _serialized(() async {
      final items = await _load();
      if (items.any((item) => item.id == id)) {
        throw const OperationsException('This Save is already on the device.');
      }
      final index = replacesReviewedId == null
          ? items.lastIndexWhere((item) => _sameId(item.flightId, flightId))
          : items.indexWhere(
              (item) =>
                  item.id == replacesReviewedId &&
                  _sameId(item.flightId, flightId),
            );
      final previous = index < 0 ? null : items[index];
      if (waitsForOperationId != null &&
          (replacesReviewedId != null ||
              previous == null ||
              previous.id != waitsForOperationId ||
              previous.state != QueuedOperationState.pending ||
              returnToRampCreation?._timeline == null ||
              _etag(previous.ifMatch) != _etag(ifMatch) ||
              !await _canStageDependentReturn(
                previous,
                returnToRampCreation!,
              ))) {
        throw const OperationsException(
          'Earlier flight work changed. Reopen this return before saving.',
        );
      }
      final previousBase =
          previous?.recordReviewBase ?? previous?.actualsReviewBase;
      final replacementBase = recordsBase ?? actualsBase;
      final ordinaryReview =
          reviewedRecords ||
          (reviewedActuals &&
              previous?.adHocPlanningPublished != true &&
              previous?.hasAdHocAmendment != true);
      if (ordinaryReview &&
          (replacesReviewedId == null ||
              previous?.id != replacesReviewedId ||
              previous?.state == QueuedOperationState.pending ||
              previous?.hasAdHocAmendment == true ||
              previous?.adHocPlanningPublished == true ||
              previous?.method != method ||
              previous?.path != path ||
              !_isOperationsBatch(method, path, flightId) ||
              !_usableIfMatch(ifMatch) ||
              (previousBase != null &&
                  replacementBase != null &&
                  !_sameReviewActor(previousBase, replacementBase)))) {
        throw const OperationsException(
          'The saved change is no longer available for replacement.',
        );
      }
      if (replacesReviewedId != null &&
          (previous?.id != replacesReviewedId ||
              previous?.waitsForOperationId != null ||
              (previous?.requiresReturnTimelineCheck == true &&
                  items
                      .take(index)
                      .any((item) => _sameId(item.flightId, flightId))) ||
              (previous?.state == QueuedOperationState.pending &&
                  (reviewedActuals ||
                      previous?.returnToRampOccurrenceId != null)) ||
              (previous?.returnToRampOccurrenceId != null &&
                  (previous?.path != path ||
                      method != 'PUT' ||
                      !_usableIfMatch(ifMatch))) ||
              previous?.canDiscard != true)) {
        throw const OperationsException(
          'The saved change is no longer available for replacement.',
        );
      }
      if (previous != null &&
          replacesReviewedId == null &&
          waitsForOperationId == null) {
        throw const OperationsException(
          'This flight already has a saved change. Open Sync Hub to check it.',
        );
      }
      final previousReturn = previous?.returnToRampCreation;
      if (replacesReviewedId != null &&
          (previousReturn != null || returnToRampCreation != null) &&
          (previousReturn == null ||
              returnToRampCreation == null ||
              previous?.state != QueuedOperationState.review ||
              (previous?.attempted != true &&
                  previous?.requiresReturnTimelineCheck != true) ||
              !previousReturn.matchesScope(returnToRampCreation))) {
        throw const OperationsException(
          'The saved return changed. Reopen it before replacing this Save.',
        );
      }
      final previousReturnBase = previous?.returnToRampReviewBase;
      final previousOccurrence = previousReturnBase?['occurrence'];
      if (replacesReviewedId != null &&
          previousReturnBase != null &&
          (returnBase == null ||
              !_sameReviewActor(previousReturnBase, returnBase) ||
              previousOccurrence is! Map<String, dynamic> ||
              previousOccurrence['sequence'] !=
                  (returnBase['occurrence'] as Map)['sequence'])) {
        throw const OperationsException(
          'The saved return changed. Reopen it before replacing this Save.',
        );
      }
      if (previous?.cancellationReversionRequested == true) {
        throw const OperationsException(
          'Review the saved cancellation reversion in Sync Hub.',
        );
      }
      if (previous?.hasAdHocAmendment == true &&
          (!previous!.adHocAmendmentMaterialized ||
              previous.state == QueuedOperationState.pending ||
              method != 'PUT' ||
              path != previous.path ||
              !_usableIfMatch(ifMatch) ||
              adHocWork != null ||
              (expectedStationId != null &&
                  !_sameId(expectedStationId, previous.expectedStationId)))) {
        throw const OperationsException(
          'Review the saved planning amendment against the registered flight.',
        );
      }
      if (previous?.hasAdHocWork == true &&
          previous?.adHocPlanningPublished == false &&
          adHocWork == null) {
        throw const OperationsException(
          'Keep the staged work when replacing these planning details.',
        );
      }
      final retainedDraft =
          draft ??
          ((previous?.hasAdHocWork == true ||
                      previous?.hasAdHocAmendment == true) &&
                  previous?.draftKey != null
              ? OperationDraftUpdate(
                  previous!.draftKey!,
                  await _readDraft(previous),
                )
              : null);
      if (retainedDraft != null &&
          items.any(
            (item) =>
                item.id != replacesReviewedId &&
                item.draftKey == retainedDraft.key,
          )) {
        throw const OperationsException(
          'This draft belongs to another saved change.',
        );
      }
      final entry = QueuedOperation(
        id: id,
        label: label,
        method: method,
        path: path,
        createdAt: DateTime.now().toUtc(),
        flightId: flightId,
        ifMatch: originalPlanning?['rowVersion'] as String? ?? ifMatch,
        expectedStationId:
            expectedStationId ??
            (previous?.adHocPlanningPublished == true ||
                    previous?.adHocAmendmentMaterialized == true
                ? previous?.expectedStationId
                : null),
        draftKey: retainedDraft?.key,
        cancellationStaffMemberId: cancellationStaffMemberId,
        expectedCancellationSubmissionId: expectedCancellationSubmissionId,
        actualsReviewBase: actualsBase,
        recordReviewBase: recordsBase,
        batchIsFlight: batchIsFlight,
        returnToRampCreation: returnToRampCreation,
        returnToRampReviewBase: returnBase,
        waitsForOperationId: waitsForOperationId,
        requiresReturnTimelineCheck:
            waitsForOperationId != null ||
            previous?.requiresReturnTimelineCheck == true,
        hasAdHocWork: adHocWork != null,
        adHocAmendmentAlternate: originalPlanning == null ? null : false,
        existingAdHocPlanning: originalPlanning != null,
        reviewedAdHocAmendment:
            originalPlanning == null && previous?.hasAdHocAmendment == true,
      );
      if (adHocWork != null) {
        if (originalPlanning == null &&
            (!entry._isAdHocCreation || ifMatch != null)) {
          throw ArgumentError(
            'First work must be staged with its AdHoc planning.',
          );
        }
        _validateAdHocWork(body, adHocWork);
      }
      if (previous != null &&
          waitsForOperationId == null &&
          previous.draftKey != retainedDraft?.key) {
        await _publishDraft(previous);
      }
      try {
        if (originalEncoded == null) {
          await writeAtomic(await _bodyFile(id), encoded);
        } else {
          // The recorded baseline and desired request must survive independently.
          await writeAtomic(
            await _bodyFile(id),
            jsonEncode({
              for (final field in [
                'customerId',
                'flightNumber',
                'scheduledArrivalUtc',
                'scheduledDepartureUtc',
                'isFlight',
              ])
                field: originalPlanning![field],
            }),
          );
          await writeAtomic(
            await _adHocAcknowledgmentFile(id),
            originalEncoded,
          );
          await writeAtomic(await _amendmentFile(entry), encoded);
        }
        if (workEncoded != null) {
          await writeAtomic(await _adHocWorkFile(id), workEncoded);
        }
        if (retainedDraft != null) {
          final draftEncoded = await compute(jsonEncode, retainedDraft.value);
          await writeAtomic(await _draftFile(id), draftEncoded);
        }
        if (previous == null || waitsForOperationId != null) {
          items.add(entry);
        } else {
          items[index] = entry;
          final child = items.indexWhere(
            (item) => item.waitsForOperationId == previous.id,
          );
          if (child >= 0) {
            items[child] = items[child]._withState(
              QueuedOperationState.pending,
              attempted: false,
              waitsForOperationId: entry.id,
            );
          }
        }
        await _save(items);
      } catch (_) {
        await _deleteStagedFiles(entry);
        rethrow;
      }
      if (previous != null && waitsForOperationId == null) {
        await _deleteStagedFiles(previous);
      }
    });
    await _afterEnqueue();
  }

  bool _isOperationsBatch(String method, String path, String? flightId) =>
      flightId != null &&
      method == 'PUT' &&
      path == '$_flightsPath/$flightId/operations-batch';

  Future<bool> _canStageDependentReturn(
    QueuedOperation previous,
    ReturnToRampCreation creation,
  ) async {
    final occurrenceId = previous.returnToRampOccurrenceId;
    final earlierCreation = previous.returnToRampCreation;
    final scope =
        previous.returnToRampReviewBase ??
        previous.recordReviewBase ??
        previous.actualsReviewBase;
    if (earlierCreation != null
        ? !_sameId(earlierCreation.stationId, creation.stationId) ||
              !_sameId(earlierCreation.staffMemberId, creation.staffMemberId)
        : scope == null ||
              !_sameId(scope['stationId'], creation.stationId) ||
              !_sameId(scope['staffMemberId'], creation.staffMemberId)) {
      return false;
    }
    if (occurrenceId == null) {
      return !previous.hasAdHocWork &&
          !previous.hasAdHocAmendment &&
          _isOperationsBatch(previous.method, previous.path, previous.flightId);
    }
    if (_sameId(occurrenceId, creation.occurrenceId)) return false;
    final input = await _readJson(
      _returnBodyFile(previous.id, previous.returnRevision),
    );
    final departure = input is Map ? input['departure'] : null;
    if (departure is! Map) return false;
    final departed = departure['departedAtUtc'];
    final timeline = jsonDecode(creation._timeline!) as List;
    return departed is String &&
        timeline
            .skip(1)
            .any(
              (row) =>
                  row is List &&
                  _sameId(row[0], occurrenceId) &&
                  row[3] == _utcTicks(departed),
            );
  }

  bool _sameReviewActor(
    Map<String, dynamic> left,
    Map<String, dynamic> right,
  ) =>
      _sameId(left['stationId'], right['stationId']) &&
      _sameId(left['staffMemberId'], right['staffMemberId']);

  Map<String, dynamic> _batchReviewScope(
    Map<String, dynamic> base, {
    required String method,
    required String path,
    required String? flightId,
    required String? ifMatch,
    String? expectedStationId,
  }) {
    final version = base['rowVersion'];
    final station = base['stationId'];
    final staff = base['staffMemberId'];
    if (!_isOperationsBatch(method, path, flightId) ||
        !_sameId(base['flightId'], flightId) ||
        !_usableVersion(version) ||
        _etag(ifMatch) != _etag(version as String) ||
        station is! String ||
        station.trim().isEmpty ||
        (expectedStationId != null && !_sameId(station, expectedStationId)) ||
        staff is! String ||
        staff.trim().isEmpty) {
      throw ArgumentError(
        'Expected scoped review input for the saved batch version.',
      );
    }
    return {
      'flightId': flightId,
      'stationId': station,
      'staffMemberId': staff,
      'rowVersion': version,
    };
  }

  Map<String, dynamic>? _projectActualsBase(
    Map<String, dynamic> base,
    Object? body, {
    required String method,
    required String path,
    required String? flightId,
    required String? ifMatch,
  }) {
    final result = _batchReviewScope(
      base,
      method: method,
      path: path,
      flightId: flightId,
      ifMatch: ifMatch,
    );
    if (body is! Map<String, dynamic>) {
      throw ArgumentError('Expected input for the saved batch.');
    }
    for (final MapEntry(key: kind, value: fields)
        in _flightActualFields.entries) {
      final proposed = body[kind];
      if (proposed is! Map<String, dynamic> || !base.containsKey(kind)) {
        continue;
      }
      final target = proposed['targetSubmissionId'];
      final original = base[kind];
      if (original == null && target == null) {
        result[kind] = null;
      } else if (original is Map<String, dynamic> &&
          _sameId(original['targetSubmissionId'], target) &&
          fields.every(
            (key) =>
                original.containsKey(key) &&
                (original[key] == null || original[key] is String),
          )) {
        result[kind] = {
          'targetSubmissionId': target,
          for (final field in fields) field: original[field],
          if (kind == 'departure' && original.containsKey('signatureVersion'))
            'signatureVersion': _reviewText(original, 'signatureVersion'),
        };
      } else {
        throw ArgumentError(
          'Expected the recorded report for the saved actuals.',
        );
      }
    }
    return _flightActualFields.keys.any(result.containsKey) ? result : null;
  }

  Map<String, dynamic>? _projectRecordReviewBase(
    Map<String, dynamic> base,
    Object? body, {
    required String method,
    required String path,
    required String? flightId,
    required String? ifMatch,
    required String? expectedStationId,
  }) {
    final result = _batchReviewScope(
      base,
      method: method,
      path: path,
      flightId: flightId,
      ifMatch: ifMatch,
      expectedStationId: expectedStationId,
    );
    if (body is! Map<String, dynamic>) {
      throw ArgumentError('Expected input for the saved batch.');
    }
    for (final kind in _recordReviewCollections.keys) {
      if (!base.containsKey(kind)) continue;
      final original = base[kind];
      if (original is! Map<String, dynamic>) {
        throw ArgumentError('Expected a review base keyed by saved record ID.');
      }
      final changes = _indexReviewRecords(body[kind], idKey: 'recordId');
      final records = <String, dynamic>{};
      final seen = <String>{};
      for (final MapEntry(key: id, value: row) in original.entries) {
        final key = id.toLowerCase();
        final change = changes[key];
        if (change == null ||
            !seen.add(key) ||
            !change.containsKey('input') ||
            (change['input'] != null &&
                change['input'] is! Map<String, dynamic>) ||
            (row == null
                ? change['input'] is! Map<String, dynamic>
                : row is! Map<String, dynamic> || !_sameId(row['id'], id))) {
          throw ArgumentError(
            'Expected the recorded base for each saved record.',
          );
        }
        records[change['recordId'] as String] = row == null
            ? null
            : _projectReviewRecord(
                row as Map<String, dynamic>,
                task: kind == 'taskChanges',
              );
      }
      if (records.isNotEmpty) result[kind] = records;
    }
    if (base['batchResources'] case final Map<String, dynamic> resources) {
      result['batchResources'] = {
        for (final kind in _taskReviewResources)
          if (body[kind] is List && resources[kind] is List)
            kind: _projectBatchResources(resources[kind]),
      };
    }
    return _recordReviewCollections.keys.any(result.containsKey) ||
            _taskReviewResources.any((kind) => body[kind] is List) ||
            body.isEmpty
        ? result
        : null;
  }

  /// Builds review provenance from the detail used to open an ordinary Save.
  /// A missing or unusable collection proves no baseline for that collection.
  /// Direct Non-Flight resources only need the original actor for manual review.
  Map<String, dynamic>? captureRecordReviewBase(
    Map<String, dynamic> flight,
    Map<String, dynamic> body,
  ) {
    final flightId = flight['id'];
    final station = flight['stationId'];
    final staff = flight['currentStaffMemberId'];
    final version = flight['rowVersion'];
    if (flightId is! String ||
        flightId.trim().isEmpty ||
        station is! String ||
        station.trim().isEmpty ||
        staff is! String ||
        staff.trim().isEmpty ||
        !_usableVersion(version)) {
      return null;
    }
    final sections = <String, dynamic>{};
    for (final MapEntry(key: kind, value: collection)
        in _recordReviewCollections.entries) {
      if (!body.containsKey(kind)) continue;
      try {
        final originals = _indexReviewRecords(flight[collection]);
        final changes = _indexReviewRecords(body[kind], idKey: 'recordId');
        final records = <String, dynamic>{};
        for (final MapEntry(key: id, value: change) in changes.entries) {
          final recordId = change['recordId'] as String;
          final original = originals[id];
          if (original == null) {
            if (change['input'] is Map<String, dynamic>) {
              records[recordId] = null;
            }
          } else {
            records[recordId] = _projectReviewRecord(
              original,
              task: kind == 'taskChanges',
            );
          }
        }
        if (records.isNotEmpty) sections[kind] = records;
      } on ArgumentError {
        // Older or partial data can still be saved with no inferred baseline.
      }
    }
    final directResources =
        flight['isFlight'] == false &&
        _taskReviewResources.any((kind) => body[kind] is List);
    final resourceBase = <String, dynamic>{};
    if (directResources) {
      for (final kind in _taskReviewResources) {
        if (body[kind] is! List || flight[kind] is! List) continue;
        try {
          resourceBase[kind] = _projectBatchResources(flight[kind]);
        } on ArgumentError {
          // Incomplete recorded data still permits manual resource review.
        }
      }
    }
    return sections.isEmpty &&
            !directResources &&
            !(flight['isFlight'] == false && body.isEmpty)
        ? null
        : {
            'flightId': flightId,
            'stationId': station,
            'staffMemberId': staff,
            'rowVersion': version,
            ...sections,
            if (resourceBase.isNotEmpty) 'batchResources': resourceBase,
          };
  }

  List<Map<String, dynamic>> _projectBatchResources(Object? value) => [
    for (final resource in _indexReviewRecords(value).values)
      {
        'id': resource['id'],
        'resourceId': _reviewText(resource, 'resourceId', required: true),
        'quantity': _reviewQuantity(resource['quantity']),
        'startUtc': _reviewTime(resource, 'startUtc'),
        'endUtc': _reviewTime(resource, 'endUtc'),
        'notes': _reviewText(resource, 'notes'),
      },
  ];

  Map<String, Map<String, dynamic>> _indexReviewRecords(
    Object? source, {
    String idKey = 'id',
  }) {
    if (source is! List) {
      throw ArgumentError(
        'Expected the complete recorded collection for review.',
      );
    }
    final result = <String, Map<String, dynamic>>{};
    for (final row in source) {
      if (row is! Map<String, dynamic> ||
          row[idKey] is! String ||
          (row[idKey] as String).trim().isEmpty) {
        throw ArgumentError('Expected stable IDs for the recorded collection.');
      }
      final key = (row[idKey] as String).toLowerCase();
      if (result.containsKey(key)) {
        throw ArgumentError(
          'Recorded IDs must be unique within each collection.',
        );
      }
      result[key] = row;
    }
    return result;
  }

  /// Captures the recorded occurrence as seen when opening its editor.
  Map<String, dynamic>? captureReturnToRampReviewBase(
    Map<String, dynamic> flight,
    String occurrenceId,
  ) {
    if (flight['isFlight'] != true) return null;
    try {
      final id = flight['id'] as String?;
      final version = flight['rowVersion'] as String?;
      final occurrence = _indexReviewRecords(
        flight['returnToRamps'],
      )[occurrenceId.toLowerCase()];
      if (occurrence == null) return null;
      return _projectReturnReviewBase(
        {
          'flightId': id,
          'stationId': flight['stationId'],
          'staffMemberId': flight['currentStaffMemberId'],
          'rowVersion': version,
          'occurrence': occurrence,
        },
        id,
        'PUT',
        '$_flightsPath/$id/returns-to-ramp/$occurrenceId',
        version,
      );
    } on ArgumentError {
      return null;
    } on TypeError {
      return null;
    }
  }

  Map<String, dynamic> _projectReturnReviewBase(
    Map<String, dynamic> base,
    String? flightId,
    String method,
    String path,
    String? ifMatch,
  ) {
    final id = _returnToRampOccurrenceId(flightId, method, path);
    final occurrence = base['occurrence'];
    final version = base['rowVersion'];
    final station = _reviewText(base, 'stationId', required: true);
    final staff = _reviewText(base, 'staffMemberId', required: true);
    if (id == null ||
        !_sameId(flightId, base['flightId']) ||
        version is! String ||
        !_validVersion(version, allowZero: false) ||
        _etag(ifMatch) != _etag(version) ||
        occurrence is! Map<String, dynamic> ||
        !_sameId(id, occurrence['id'])) {
      throw ArgumentError('Expected the original recorded return for review.');
    }
    final sequence = _reviewNumber(occurrence, 'sequence');
    final arrival = _reviewTime(occurrence, 'arrivedAtUtc', required: true)!;
    final departure = _reviewTime(occurrence, 'departedAtUtc');
    if (sequence < 1 ||
        occurrence['isOpen'] != (departure == null) ||
        (departure != null && _utcTicks(departure)! < _utcTicks(arrival)!)) {
      throw ArgumentError('Expected a complete recorded return for review.');
    }
    return {
      'flightId': flightId,
      'stationId': station,
      'staffMemberId': staff,
      'rowVersion': version,
      'occurrence': {
        'id': occurrence['id'],
        'sequence': sequence,
        'isOpen': departure == null,
        'arrivedAtUtc': arrival,
        'arrivalRemarks': _reviewText(occurrence, 'arrivalRemarks'),
        'receivedByStaffMemberId': _reviewText(
          occurrence,
          'receivedByStaffMemberId',
        ),
        'departedAtUtc': departure,
        'departureRemarks': _reviewText(occurrence, 'departureRemarks'),
        'handledByStaffMemberId': _reviewText(
          occurrence,
          'handledByStaffMemberId',
        ),
        'hasSignature': occurrence['hasSignature'] == true,
        'signatureSignedAtUtc': _reviewTime(occurrence, 'signatureSignedAtUtc'),
        for (final (key, task) in [('services', false), ('tasks', true)])
          key: [
            for (final row in _indexReviewRecords(occurrence[key]).values)
              _projectReviewRecord(row, task: task),
          ],
      },
    };
  }

  Map<String, dynamic> _projectReviewRecord(
    Map<String, dynamic> row, {
    required bool task,
  }) => {
    'id': row['id'],
    if (task) ...{
      'taskType': _reviewNumber(row, 'taskType'),
      'ataChapterId': _reviewText(row, 'ataChapterId'),
      for (final kind in _taskReviewResources)
        kind: _projectBatchResources(row[kind]),
    } else
      'serviceId': _reviewText(row, 'serviceId', required: true),
    'startUtc': _reviewTime(row, 'startUtc', required: true),
    'endUtc': _reviewTime(row, 'endUtc'),
    'customerReferenceNumber': _reviewText(row, 'customerReferenceNumber'),
    'notes': _reviewText(row, 'notes'),
    'performers': [
      for (final performer in _indexReviewRecords(row['performers']).values)
        {
          'id': performer['id'],
          'staffMemberId': _reviewText(
            performer,
            'staffMemberId',
            required: true,
          ),
          'startUtc': _reviewTime(performer, 'startUtc', required: true),
          'endUtc': _reviewTime(performer, 'endUtc'),
          if (task) 'notes': _reviewText(performer, 'notes'),
        },
    ],
    'attachments': [
      for (final attachment in _indexReviewRecords(row['attachments']).values)
        {
          'id': attachment['id'],
          'kind': _reviewNumber(attachment, 'kind'),
          'fileName': _reviewText(attachment, 'fileName', required: true),
          'contentType': _reviewText(attachment, 'contentType', required: true),
          'uploadedAtUtc': _reviewTime(
            attachment,
            'uploadedAtUtc',
            required: true,
          ),
        },
    ],
  };

  String? _reviewText(
    Map<String, dynamic> row,
    String key, {
    bool required = false,
  }) {
    final value = row[key];
    if (!required && value == null) return null;
    if (value is String && (!required || value.trim().isNotEmpty)) return value;
    throw ArgumentError('Expected a recorded value for $key.');
  }

  String? _reviewTime(
    Map<String, dynamic> row,
    String key, {
    bool required = false,
  }) {
    final value = _reviewText(row, key, required: required);
    if (value != null && _utcTicks(value) == null) {
      throw ArgumentError('Expected an offset timestamp for $key.');
    }
    return value;
  }

  int _reviewNumber(Map<String, dynamic> row, String key) {
    final value = row[key];
    if (value is int && value >= 0) return value;
    throw ArgumentError('Expected a numeric recorded value for $key.');
  }

  Object? _reviewQuantity(Object? value) {
    if (value == null ||
        value is num && value.isFinite ||
        value is String && (num.tryParse(value)?.isFinite ?? false)) {
      return value;
    }
    throw ArgumentError('Expected the recorded resource quantity.');
  }

  /// Applies only locally changed fields to the report that was just reviewed.
  /// An absent base means the original report was verified absent at Save.
  Map<String, dynamic> mergeReviewedActual(
    String kind, {
    required Map<String, dynamic>? base,
    required Map<String, dynamic> saved,
    required Map<String, dynamic>? recorded,
  }) => {
    ...?recorded,
    for (final field in _flightActualFields[kind]!)
      if (saved.containsKey(field) &&
          (base == null || !_sameActualField(field, base[field], saved[field])))
        field: saved[field],
    if (kind == 'departure' && saved['signatureContent'] != null) ...{
      'signatureContent': saved['signatureContent'],
      'signatureSignedAtUtc': saved['signatureSignedAtUtc'],
    },
  };

  bool _sameActualField(String field, Object? base, Object? saved) {
    String? value(Object? input) =>
        input is String && input.trim().isNotEmpty ? input.trim() : null;
    final left = value(base);
    final right = value(saved);
    return switch (field) {
      'ata' || 'atd' => left == right || _sameInstant(left, right),
      'aircraftTypeId' ||
      'aircraftTailNumber' ||
      'customerWorkReferenceNumber' =>
        left?.toUpperCase() == right?.toUpperCase(),
      _ => left == right,
    };
  }

  Future<void> requestCancellationReversion(
    String id, {
    required String staffMemberId,
    required String label,
    String? recordedSubmissionId,
  }) async {
    final changed = await _serialized(() async {
      final items = await _load();
      final index = items.indexWhere((entry) => entry.id == id);
      final current = index < 0 ? null : items[index];
      if (current == null ||
          current.state != QueuedOperationState.pending ||
          !current.attempted ||
          !current.isCancellationSave ||
          !_isNonemptyGuid(staffMemberId) ||
          (current.cancellationStaffMemberId != null &&
              !_sameId(current.cancellationStaffMemberId, staffMemberId)) ||
          (recordedSubmissionId != null &&
              !_isNonemptyGuid(recordedSubmissionId)) ||
          (current.expectedCancellationSubmissionId != null &&
              recordedSubmissionId != null &&
              !_sameId(
                current.expectedCancellationSubmissionId,
                recordedSubmissionId,
              ))) {
        throw const OperationsException(
          'The saved cancellation changed. Reopen the flight before reverting it.',
        );
      }
      if (current.cancellationReversionRequested) return false;
      items[index] = current._withState(
        current.state,
        attempted: true,
        label: label,
        cancellationStaffMemberId: staffMemberId,
        expectedCancellationSubmissionId: recordedSubmissionId,
        cancellationReversionRequested: true,
      );
      await _save(items);
      return true;
    });
    if (changed) await _afterEnqueue();
  }

  /// Applies explicit review using an authorized, freshly loaded flight detail.
  Future<void> saveReviewedCancellationReversion(
    String id,
    Map<String, dynamic> flight,
  ) async {
    final pending = await _serialized(() async {
      final items = await _load();
      final index = items.indexWhere((entry) => entry.id == id);
      final current = index < 0 ? null : items[index];
      final cancellations = flight['cancellationSubmissions'];
      if (current == null ||
          !current.cancellationReversionRequested ||
          current.state == QueuedOperationState.pending ||
          !_sameId(flight['id'], current.flightId) ||
          !_sameId(
            flight['currentStaffMemberId'],
            current.cancellationStaffMemberId,
          ) ||
          !_usableVersion(flight['rowVersion']) ||
          cancellations is! List ||
          cancellations.any((report) => report is! Map<String, dynamic>)) {
        throw const OperationsException(
          'The saved reversion changed. Reload the flight before reviewing it.',
        );
      }
      final report = cancellations
          .cast<Map<String, dynamic>>()
          .where((report) => _isOwnCancellation(current, report))
          .firstOrNull;
      if (report == null) {
        await _removeEntry(items, index, acknowledgedByServer: true);
        return false;
      }
      final target =
          current.cancellationReversionTargetId ??
          current.expectedCancellationSubmissionId;
      final input = target == null ? await _readJson(_bodyFile(id)) : null;
      if (!_isNonemptyGuid(report['id']) ||
          const {'Approved', 'PendingRtr'}.contains(flight['approvalStatus']) ||
          (target != null
              ? !_sameId(target, report['id'])
              : input is! Map<String, dynamic> ||
                    !_matchesCancellationInput(input, report))) {
        throw const OperationsException(
          'The recorded cancellation no longer matches this reversion.',
        );
      }
      items[index] = _cancellationRevertStep(
        current,
        report['id'] as String,
        flight['rowVersion'] as String,
      );
      await _save(items);
      return true;
    });
    if (pending) {
      await _afterEnqueue();
    } else {
      _changed();
      if (!_disposed) acknowledged.value++;
    }
  }

  Future<void> attachAdHocWork(
    String id, {
    Map<String, Object?>? adHocWork,
    OperationDraftUpdate? draft,
  }) => _updatePendingAdHoc(id, adHocWork: adHocWork, draft: draft);

  Future<void> updatePendingAdHoc(
    String id, {
    required int expectedRevision,
    Map<String, Object?>? planning,
    Map<String, Object?>? adHocWork,
    OperationDraftUpdate? draft,
    String? label,
    bool clearAdHocWork = false,
  }) => _updatePendingAdHoc(
    id,
    expectedRevision: expectedRevision,
    planning: planning,
    adHocWork: adHocWork,
    draft: draft,
    label: label,
    clearAdHocWork: clearAdHocWork,
  );

  Future<void> _updatePendingAdHoc(
    String id, {
    int? expectedRevision,
    Map<String, Object?>? planning,
    Map<String, Object?>? adHocWork,
    OperationDraftUpdate? draft,
    String? label,
    bool clearAdHocWork = false,
  }) async {
    if (planning == null &&
        adHocWork == null &&
        draft == null &&
        !clearAdHocWork) {
      throw ArgumentError('Expected an AdHoc planning, work or draft update.');
    }
    if (clearAdHocWork && adHocWork != null) {
      throw ArgumentError('Expected a single change for first work.');
    }
    if (draft?.key.isEmpty ?? false) {
      throw ArgumentError('Expected a stable key for the saved draft.');
    }
    final planningEncoded = planning == null
        ? null
        : await compute(jsonEncode, planning);
    final workEncoded = adHocWork == null
        ? null
        : await compute(jsonEncode, adHocWork);
    final draftEncoded = draft == null
        ? null
        : await compute(jsonEncode, draft.value);
    await _serialized(() async {
      final items = await _load();
      final index = items.indexWhere((entry) => entry.id == id);
      final current = index < 0 ? null : items[index];
      if (current == null ||
          (!current.canEditAdHocWork && !current.canEditAdHocPlanning) ||
          (expectedRevision == null
              ? !current._isAdHocCreation ||
                    current.hasAdHocWork ||
                    current.hasAdHocAmendment
              : current.adHocRevision != expectedRevision) ||
          (planning != null && !current.canEditAdHocPlanning) ||
          ((adHocWork != null || clearAdHocWork) &&
              !current.canEditAdHocWork) ||
          (clearAdHocWork && !current.hasAdHocWork)) {
        throw const OperationsException(
          'This saved AdHoc changed. Reopen the current flight before saving again.',
        );
      }
      final amending =
          planning != null &&
          (current.attempted || current.adHocAmendmentMaterialized);
      if (amending) {
        final original =
            (await _readJson(_planningFile(current))) as Map<String, dynamic>;
        if ((original['isFlight'] ?? true) != (planning['isFlight'] ?? true)) {
          throw const OperationsException(
            'The flight type is fixed once registration starts.',
          );
        }
      }
      if (draft != null &&
          items.any((entry) => entry.id != id && entry.draftKey == draft.key)) {
        throw const OperationsException(
          'This draft belongs to another saved change.',
        );
      }
      if (draft != null &&
          current.draftKey != null &&
          current.draftKey != draft.key) {
        throw const OperationsException(
          'Reopen the saved flight before replacing its draft.',
        );
      }
      if (adHocWork != null) {
        final latestPlanning =
            planning ?? await _readJson(_desiredPlanningFile(current));
        _validateAdHocWork(latestPlanning, adHocWork);
      }
      // Never replace the referenced planning or draft file before publishing
      // the manifest. These paths do not belong to the old entry.
      final updated = current._withState(
        current.state,
        attempted: current.attempted,
        error: current.error,
        label: planning == null ? null : label,
        hasAdHocWork:
            !clearAdHocWork && (current.hasAdHocWork || adHocWork != null),
        draftKey: draft?.key,
        adHocRevision: current.adHocRevision + 1,
        adHocDraft: draft == null ? null : !current._adHocDraft,
        adHocPlanningAlternate: planning == null || amending
            ? null
            : !current._adHocPlanningAlternate,
        adHocAmendmentAlternate: amending
            ? !(current._adHocAmendmentAlternate ?? true)
            : null,
        adHocWorkAlternate: adHocWork == null
            ? null
            : !current._adHocWorkAlternate,
        finalizeAdHocDraft: clearAdHocWork && current.adHocPlanningPublished,
      );
      final staged = <(Future<File> Function(), String)>[
        if (planningEncoded != null)
          (
            () => amending ? _amendmentFile(updated) : _planningFile(updated),
            planningEncoded,
          ),
        if (workEncoded != null) (() => _pendingWorkFile(updated), workEncoded),
        if (draftEncoded != null)
          (() => _pendingDraftFile(updated), draftEncoded),
      ];
      try {
        for (final (file, contents) in staged) {
          await writeAtomic(await file(), contents);
        }
        items[index] = updated;
        await _save(items);
      } catch (_) {
        await _deleteFiles(staged.map((item) => item.$1()).toList());
        rethrow;
      }
      await _deleteFiles([
        if (planning != null && !amending) _planningFile(current),
        if (amending && current.hasAdHocAmendment) _amendmentFile(current),
        if (current.hasAdHocWork && (adHocWork != null || clearAdHocWork))
          _pendingWorkFile(current),
        if (current.draftKey != null && draft != null)
          _pendingDraftFile(current),
      ]);
    });
    await _afterEnqueue();
  }

  Future<void> _afterEnqueue() async {
    _saveRevision++;
    _changed();
    if (autoSynchronize) {
      if (syncing) _runAgain = true;
      unawaited(synchronize());
    }
    await onSaved?.call();
  }

  Future<void> synchronize({bool Function()? shouldStop}) {
    final running = _draining;
    if (running != null) return running;
    if (_disposed || !api.isActive) return Future<void>.value();
    final work = _drain(shouldStop).whenComplete(() {
      _draining = null;
      _changed();
      if (_runAgain) {
        _runAgain = false;
        unawaited(synchronize());
      }
    });
    _draining = work;
    _changed();
    return work;
  }

  Future<void> _drain(bool Function()? shouldStop) async {
    try {
      storageError = null;
      if (shouldStop?.call() == true) return;
      final pending = (await entries()).where((item) => item.canSynchronize);
      for (final item in pending) {
        var current = item;
        while (!_disposed && api.isActive) {
          if (shouldStop?.call() == true) return;
          final result = await _send(current, shouldStop: shouldStop);
          if (result.stop) return;
          final next = result.next;
          if (next == null) break;
          current = next;
        }
      }
    } on OperationsException catch (error) {
      if (api.isActive) storageError = error.message;
    } on FileSystemException {
      storageError = 'Could not access saved changes on this device.';
    }
  }

  Future<({bool stop, QueuedOperation? next})> _send(
    QueuedOperation item, {
    bool Function()? shouldStop,
  }) async {
    const skip = (stop: false, next: null);
    const stop = (stop: true, next: null);
    if (item._finalizeAdHocDraft) {
      await _remove(item.id);
      return skip;
    }
    try {
      await _verifyStation(item);
      if (shouldStop?.call() == true) return stop;
      if (item.returnRevision != 0 ||
          item.requiresReturnTimelineCheck && !item.attempted) {
        await _verifyReturnScope(item);
      }
      if (item.batchRevision != 0) await _verifyBatchScope(item);
      if ((item.adHocPlanningPublished ||
              item.adHocAmendmentMaterialized &&
                  !item._reviewedAdHocAmendment) &&
          !item.attempted) {
        await _verifyAdHocContinuation(item);
      }
    } on OperationsException catch (error) {
      if (!api.isActive) return stop;
      // Preflight cannot resolve an earlier attempt with an unknown outcome.
      final latest = await _setState(
        item,
        item.attempted || _transient(error)
            ? QueuedOperationState.pending
            : QueuedOperationState.review,
        error: error.message,
        preflight: true,
      );
      return (stop: false, next: latest);
    }
    if (shouldStop?.call() == true) return stop;
    try {
      final prepared = await _prepare(item);
      final body = prepared.body;
      if (body == null) return (stop: false, next: prepared.latest);
      final response = await api.sendEncoded(
        item.method,
        item.path,
        ifMatch: _etag(item.ifMatch),
        body: body == 'null' ? null : body,
      );
      final acknowledgedChange = await _completeAttempt(
        item,
        response.bodyBytes,
        requestBody: body,
      );
      if (!acknowledgedChange.accepted) return stop;
      if (!_disposed) acknowledged.value++;
      return (stop: false, next: acknowledgedChange.next);
    } on OperationsException catch (error) {
      if (!api.isActive || _transient(error)) return stop;
      final unableToVerifyReplay =
          (item.returnRevision != 0 ||
              item.batchRevision != 0 ||
              item._existingAdHocPlanning) &&
          item.attempted &&
          (error.statusCode == 403 || error.statusCode == 404);
      await _setState(
        item,
        unableToVerifyReplay
            ? QueuedOperationState.pending
            : error.statusCode == 409 || error.statusCode == 412
            ? QueuedOperationState.review
            : QueuedOperationState.failed,
        error: error.message,
      );
      return skip;
    }
  }

  bool _transient(OperationsException error) {
    final code = error.statusCode;
    return code == null ||
        code == 401 ||
        code == 408 ||
        code == 429 ||
        code >= 500;
  }

  Future<({bool accepted, QueuedOperation? next})> _completeAttempt(
    QueuedOperation item,
    List<int> bytes, {
    required String requestBody,
  }) => _serialized(() async {
    final detail = _acknowledgedDetail(bytes);
    if (detail == null) return (accepted: false, next: null);
    final items = await _load();
    final index = items.indexWhere((current) => current.id == item.id);
    if (index < 0 ||
        items[index].path != item.path ||
        !items[index].attempted) {
      return (accepted: true, next: null);
    }
    final current = items[index];
    if (current._activeWorkRevision != item._activeWorkRevision ||
        current.ifMatch != item.ifMatch) {
      return (accepted: true, next: null);
    }
    if (current._isAdHocCreation) {
      await _recordAdHocCreation(current, detail, requestBody);
    }
    if (current.adHocAmendmentPending) {
      return _completeAdHocAmendment(items, index, detail);
    }
    if (current.cancellationReversionRequested) {
      final version = detail['rowVersion'];
      if (!_usableVersion(version)) return (accepted: false, next: null);
      if (current.isCancellationSave) {
        final submission = detail['submission'];
        final input = await _readJson(_bodyFile(current.id));
        if (submission is! Map<String, dynamic> ||
            !_isOwnCancellation(current, submission) ||
            !_isNonemptyGuid(submission['id']) ||
            (current.expectedCancellationSubmissionId != null &&
                !_sameId(
                  current.expectedCancellationSubmissionId,
                  submission['id'],
                )) ||
            input is! Map<String, dynamic> ||
            !_matchesCancellationInput(input, submission)) {
          return (accepted: false, next: null);
        }
        final advanced = _cancellationRevertStep(
          current,
          submission['id'] as String,
          version as String,
        );
        items[index] = advanced;
        await _save(items);
        return (accepted: true, next: advanced);
      }
      final target = current.cancellationReversionTargetId;
      final records = detail['cancellationSubmissions'];
      if (target == null ||
          records is! List ||
          records.any(
            (report) =>
                report is! Map<String, dynamic> ||
                !_isNonemptyGuid(report['id']) ||
                _sameId(report['id'], target),
          )) {
        return (accepted: false, next: null);
      }
    }
    if (current.hasAdHocWork) {
      if (!_matchesAdHocIdentity(current, detail) ||
          !_usableVersion(detail['rowVersion'])) {
        // A malformed or mismatched success cannot resolve the exact attempt.
        return (accepted: false, next: null);
      }
      final planning = (await _readJson(
        _desiredPlanningFile(current),
      )) as Map<String, dynamic>;
      if (detail['isFlight'] != (planning['isFlight'] ?? true) ||
          (current.hasAdHocAmendment && !_matchesPlanning(detail, planning))) {
        return (accepted: false, next: null);
      }
      if (!current.adHocPlanningPublished) {
        final work = (await _readJson(
          _pendingWorkFile(current),
        )) as Map<String, dynamic>;
        return _advanceAdHocWork(
          items,
          index,
          detail,
          reviewMessage:
              _matchesPlanning(detail, planning) &&
                  _canReleaseWork(detail, work)
              ? null
              : 'The created flight changed online. Review the saved work before synchronizing it.',
        );
      }
    }
    final flightId = current.flightId;
    if (flightId != null && current.method == 'PUT') {
      final flightPath = '$_flightsPath/$flightId';
      final batch = current.path == '$flightPath/operations-batch';
      final occurrenceId = current.returnToRampOccurrenceId;
      if (batch || occurrenceId != null) {
        if ((detail.containsKey('id') && !_sameId(detail['id'], flightId)) ||
            (current.expectedStationId != null &&
                detail.containsKey('stationId') &&
                !_sameId(detail['stationId'], current.expectedStationId))) {
          return (accepted: false, next: null);
        }
        if (batch && current.batchRevision != 0) {
          if (!_matchesBatchScope(current, detail) ||
              !_usableVersion(detail['rowVersion'])) {
            return (accepted: false, next: null);
          }
          if (current._activeBatchRevision != current.batchRevision) {
            final desired = await _readJson(
              _workBodyFile(current, current.batchRevision),
            ) as Map<String, dynamic>;
            final earlier =
                await compute(jsonDecode, requestBody) as Map<String, dynamic>;
            final correction = await _continueEditedBatch(
              items,
              index,
              detail,
              earlier,
              desired,
            );
            if (correction != null) {
              if (correction.accepted) {
                await saveTerminalFlightAck(
                  api,
                  flightId: flightId,
                  detail: detail,
                  expectedStationId: current.expectedStationId,
                );
              }
              return correction;
            }
          }
        }
        final returnInput = occurrenceId == null
            ? null
            : await compute(jsonDecode, requestBody);
        final returnMatches =
            occurrenceId != null &&
            returnInput is Map<String, dynamic> &&
            _matchesReturnToRampAck(
              detail,
              occurrenceId,
              returnInput,
              creation: current.returnToRampCreation,
            );
        if (current.returnToRampCreation != null && !returnMatches) {
          return (accepted: false, next: null);
        }
        if (occurrenceId != null && current.returnRevision != 0) {
          if (!returnMatches) return (accepted: false, next: null);
          final recorded = captureReturnToRampReviewBase(detail, occurrenceId);
          if (recorded == null ||
              !_matchesReturnReceipt(current, recorded, returnInput)) {
            return (accepted: false, next: null);
          }
          if (current._activeReturnRevision != current.returnRevision) {
            final desired = await (await _returnBodyFile(
              current.id,
              current.returnRevision,
            )).readAsString();
            if (desired != requestBody) {
              await _recordReturnAck(
                current,
                detail,
                occurrenceId,
                returnInput,
              );
              return _continueEditedReturn(
                items,
                index,
                detail,
                recorded,
                returnInput,
                desired,
              );
            }
          }
        }
        if (batch) {
          await saveTerminalFlightAck(
            api,
            flightId: flightId,
            detail: detail,
            expectedStationId: current.expectedStationId,
            savedWork: await _savedFlightWork(current, detail, requestBody),
          );
        } else if (returnMatches) {
          await _recordReturnAck(current, detail, occurrenceId, returnInput);
        }
      }
    }
    if (flightId != null && current.hasCancellationChange) {
      await _recordCancellationLifecycle(
        current,
        flightId,
        detail,
        requestBody,
      );
    }
    final next = _releaseDependentReturn(items, current, detail);
    await _removeEntry(items, index, acknowledgedByServer: true);
    return (accepted: true, next: next);
  });

  Future<void> _recordAdHocCreation(
    QueuedOperation entry,
    Map<String, dynamic> receipt,
    String requestBody,
  ) async {
    final staff = receipt['currentStaffMemberId'];
    final createdAt = receipt['createdAtUtc'];
    if (entry.ifMatch != null ||
        !_isNonemptyGuid(entry.flightId) ||
        !_isNonemptyGuid(staff) ||
        !_matchesAdHocIdentity(entry, receipt) ||
        !_usableVersion(receipt['rowVersion']) ||
        createdAt is! String ||
        _utcTicks(createdAt) == null) {
      return;
    }
    final input = await compute(jsonDecode, requestBody);
    if (input is! Map<String, dynamic> ||
        receipt['isFlight'] != (input['isFlight'] ?? true)) {
      return;
    }
    // A successful create replay validates the original fingerprint on the
    // server, even when the current planning details have since changed.
    await saveTerminalFlightAck(
      api,
      flightId: entry.flightId!,
      detail: receipt,
      expectedStationId: entry.expectedStationId,
      savedWork: (
        operationId: entry.id,
        savedAt: entry.createdAt,
        staffMemberId: staff as String,
        rowVersion: null,
      ),
    );
  }

  Future<void> _recordCancellationLifecycle(
    QueuedOperation entry,
    String flightId,
    Map<String, dynamic> receipt,
    String requestBody,
  ) async {
    if (!_isNonemptyGuid(flightId) || !_usableIfMatch(entry.ifMatch)) return;
    final match = _etag(entry.ifMatch)!;
    final before = match.substring(1, match.length - 1);
    final after = receipt['rowVersion'] as String;
    final lifecycle = FlightTerminalAcks.of(api);
    if (entry.isCancellationSave) {
      final report = receipt['submission'];
      if (report is! Map<String, dynamic> ||
          !_isNonemptyGuid(report['id']) ||
          !_isOwnCancellation(entry, report) ||
          entry.expectedCancellationSubmissionId != null &&
              !_sameId(entry.expectedCancellationSubmissionId, report['id'])) {
        return;
      }
      final input = jsonDecode(requestBody);
      if (input is! Map<String, dynamic> ||
          !_matchesCancellationInput(input, report)) {
        return;
      }
      await lifecycle.saveCancellation(
        flightId: flightId,
        operationId: entry.id,
        savedAt: entry.createdAt,
        attemptedVersion: before,
        acknowledgedVersion: after,
        stationId: entry.expectedStationId,
        staffMemberId: entry.cancellationStaffMemberId,
        submitted: report,
      );
      return;
    }
    final target = entry.cancellationReversionTargetId;
    final remaining = receipt['cancellationSubmissions'];
    if (!_isNonemptyGuid(target) ||
        entry.path != '$_flightsPath/$flightId/cancellation/$target' ||
        remaining is! List ||
        remaining.any(
          (report) =>
              report is! Map<String, dynamic> || !_isNonemptyGuid(report['id']),
        )) {
      return;
    }
    await lifecycle.saveCancellation(
      flightId: flightId,
      operationId: entry.id,
      savedAt: entry.createdAt,
      attemptedVersion: before,
      acknowledgedVersion: after,
      stationId: entry.expectedStationId,
      staffMemberId: entry.cancellationStaffMemberId,
      revertedId: target,
      remaining: remaining.cast<Map<String, dynamic>>(),
    );
  }

  Future<void> _recordReturnAck(
    QueuedOperation entry,
    Map<String, dynamic> detail,
    String occurrenceId,
    Map<String, dynamic> request,
  ) {
    final work = _savedReturnWork(entry, detail, occurrenceId, request);
    final reviewedStation = entry.returnToRampReviewBase?['stationId'];
    return saveTerminalFlightAck(
      api,
      flightId: entry.flightId!,
      detail: detail,
      expectedStationId:
          entry.returnToRampCreation?.stationId ??
          (reviewedStation is String
              ? reviewedStation
              : entry.expectedStationId),
      savedWork: work,
      fenceOlderDetails: work != null,
    );
  }

  SavedFlightWorkAttempt? _savedReturnWork(
    QueuedOperation entry,
    Map<String, dynamic> detail,
    String occurrenceId,
    Map<String, dynamic> request,
  ) {
    if (!_usableIfMatch(entry.ifMatch)) return null;
    final match = _etag(entry.ifMatch)!;
    final version = match.substring(1, match.length - 1);
    if ((compareFlightRowVersions(detail['rowVersion'], version) ?? 0) <= 0) {
      return null;
    }
    final creation = entry.returnToRampCreation;
    final original = entry.returnToRampReviewBase;
    final staff = creation?.staffMemberId ?? original?['staffMemberId'];
    if (staff is! String) return null;
    if (creation == null) {
      final before = original?['occurrence'];
      final recorded = captureReturnToRampReviewBase(detail, occurrenceId);
      final receipt = (detail['returnToRamps'] as List)
          .whereType<Map<String, dynamic>>()
          .firstWhere((row) => _sameId(row['id'], occurrenceId));
      if (original == null ||
          original['rowVersion'] != version ||
          before is! Map<String, dynamic> ||
          recorded == null ||
          !_sameId(receipt['updatedByUserId'], api.subject) ||
          !_matchesReturnReceipt(entry, recorded, request) ||
          // A matching replay can return a version advanced by another write.
          (_matchesReturnTimes(before, request) &&
              _matchesReturnReceipt(entry, original, request))) {
        return null;
      }
    }
    return (
      operationId: entry.id,
      savedAt: entry.createdAt,
      staffMemberId: staff,
      rowVersion: version,
    );
  }

  Future<SavedFlightWorkAttempt?> _savedFlightWork(
    QueuedOperation entry,
    Map<String, dynamic> detail,
    String requestBody,
  ) async {
    final base = entry._batchScope;
    final version = base?['rowVersion'];
    final staff = base?['staffMemberId'];
    if (!entry._isOrdinaryBatch ||
        version is! String ||
        staff is! String ||
        !_usableVersion(version) ||
        _etag(version) != _etag(entry.ifMatch) ||
        !_matchesBatchScope(entry, detail) ||
        detail['rowVersion'] == version) {
      return null;
    }
    final input = await compute(jsonDecode, requestBody);
    if (input is! Map<String, dynamic> || !_hasBatchChanges(input)) return null;
    return (
      operationId: entry.id,
      savedAt: entry.createdAt,
      staffMemberId: staff,
      rowVersion: version,
    );
  }

  // The batch endpoint acknowledges an old row version only when every member
  // still matches. Compare untouched members before using the returned version.
  Future<({bool accepted, QueuedOperation? next})?> _continueEditedBatch(
    List<QueuedOperation> items,
    int index,
    Map<String, dynamic> detail,
    Map<String, dynamic> earlier,
    Map<String, dynamic> desired,
  ) async {
    final entry = items[index];
    final correction = <String, dynamic>{};
    final actualsBase = <String, dynamic>{...?entry.actualsReviewBase};
    final recordsBase = <String, dynamic>{...?entry.recordReviewBase};
    var verified = true;
    try {
      for (final MapEntry(key: kind, value: fields)
          in _flightActualFields.entries) {
        final saved = desired[kind] as Map<String, dynamic>?;
        final sent = earlier[kind] as Map<String, dynamic>?;
        if (jsonEncode(saved) == jsonEncode(sent)) continue;
        if (saved == null) return (accepted: false, next: null);
        final recorded = _batchActual(detail, kind, sent ?? saved);
        final base = actualsBase[kind] as Map<String, dynamic>?;
        final compare = sent ?? base;
        final actualMatches = compare == null
            ? actualsBase.containsKey(kind) &&
                  (detail['${kind}Submissions'] as List).isEmpty
            : recorded != null &&
                  fields.every(
                    (field) => _sameActualField(
                      field,
                      compare[field],
                      recorded[field],
                    ),
                  );
        final sameSignature =
            kind != 'departure' ||
            saved['signatureContent'] == null ||
            sent?['signatureContent'] != null ||
            recorded?['hasSignature'] == false ||
            (base?.containsKey('signatureVersion') == true &&
                base!['signatureVersion'] == recorded?['signatureVersion']);
        final matches = actualMatches && sameSignature;
        if (sent != null && !actualMatches) {
          return (accepted: false, next: null);
        }
        verified = verified && matches;
        correction[kind] = {
          ...saved,
          if (sent != null && recorded != null)
            'targetSubmissionId': recorded['id'],
        };
        if (matches) {
          actualsBase[kind] = recorded == null
              ? null
              : {
                  'targetSubmissionId': recorded['id'],
                  for (final field in fields) field: recorded[field],
                  if (kind == 'departure')
                    'signatureVersion': recorded['signatureVersion'],
                };
        }
      }

      for (final MapEntry(key: kind, value: collection)
          in _recordReviewCollections.entries) {
        final frozenRows = _batchChanges(earlier, kind);
        final desiredRows = _batchChanges(desired, kind);
        if (frozenRows.isEmpty && desiredRows.isEmpty) continue;
        final originals = <String, dynamic>{
          for (final row in (recordsBase[kind] as Map? ?? {}).entries)
            (row.key as String).toLowerCase(): row.value,
        };
        final savedRows = _indexReviewRecords(detail[collection]);
        final patch = <Map<String, dynamic>>[];
        final base = <String, dynamic>{};
        for (final (key, row) in [
          for (final row in desiredRows.entries) (row.key, row.value),
          for (final row in frozenRows.entries)
            if (!desiredRows.containsKey(row.key) &&
                originals.containsKey(row.key) &&
                originals[row.key] == null &&
                row.value['input'] != null)
              (
                row.key,
                <String, dynamic>{
                  'recordId': row.value['recordId'],
                  'input': null,
                },
              ),
        ]) {
          final sent = frozenRows[key];
          if (jsonEncode(row) == jsonEncode(sent)) continue;
          final target = savedRows[key];
          final projected = target == null
              ? null
              : _projectReviewRecord(target, task: kind == 'taskChanges');
          final original = originals[key];
          final earlierInput = sent?['input'] as Map<String, dynamic>?;
          final input = row['input'] as Map<String, dynamic>?;
          // With no attachment collection the API preserves current files.
          final matches = sent == null
              ? originals.containsKey(key) &&
                    jsonEncode(original) == jsonEncode(projected)
              : earlierInput != null &&
                    projected != null &&
                    (input?['attachments'] == null ||
                        earlierInput['attachments'] != null ||
                        jsonEncode(original?['attachments']) ==
                            jsonEncode(projected['attachments']));
          if (sent != null && (earlierInput == null) != (target == null)) {
            return (accepted: false, next: null);
          }
          verified = verified && matches;
          patch.add(row);
          if (matches || originals.containsKey(key)) {
            base[row['recordId'] as String] = matches ? projected : original;
          }
        }
        if (patch.isNotEmpty) correction[kind] = patch;
        recordsBase[kind] = base;
      }

      final resourceBase = <String, dynamic>{
        ...?recordsBase['batchResources'] as Map<String, dynamic>?,
      };
      for (final kind in _taskReviewResources) {
        final saved = desired[kind];
        final sent = earlier[kind];
        if (saved == null || jsonEncode(saved) == jsonEncode(sent)) continue;
        final recorded = _projectBatchResources(detail[kind]);
        final expected = sent ?? resourceBase[kind];
        final matches =
            expected != null && _sameReturnNestedRows(expected, recorded);
        verified = verified && matches;
        correction[kind] = saved;
        if (matches) resourceBase[kind] = recorded;
      }
      if (resourceBase.isNotEmpty) recordsBase['batchResources'] = resourceBase;
    } on ArgumentError {
      return (accepted: false, next: null);
    } on TypeError {
      return (accepted: false, next: null);
    }
    if (!_hasBatchChanges(correction)) return null;
    final canContinue = verified && _allowsBatch(detail, correction);
    final proof = entry._batchScope!;
    final scope = {
      'flightId': proof['flightId'],
      'stationId': proof['stationId'],
      'staffMemberId': proof['staffMemberId'],
      'rowVersion': detail['rowVersion'],
    };
    final next = entry._withState(
      canContinue ? QueuedOperationState.pending : QueuedOperationState.review,
      attempted: false,
      path: entry.path,
      ifMatch: detail['rowVersion'] as String,
      error: canContinue
          ? null
          : 'Review your latest edits against the recorded flight.',
      batchRevision: entry.batchRevision + 1,
      clearBatchAttempt: true,
      existingAdHocPlanning: false,
      // A later edit of an acknowledged member needs a new comparison.
      actualsReviewBase: {
        ...scope,
        for (final kind in _flightActualFields.keys)
          if (correction.containsKey(kind) && actualsBase.containsKey(kind))
            kind: actualsBase[kind],
      },
      recordReviewBase: {
        ...scope,
        for (final kind in _recordReviewCollections.keys)
          if (correction.containsKey(kind) && recordsBase.containsKey(kind))
            kind: recordsBase[kind],
        if (recordsBase['batchResources'] is Map)
          'batchResources': {
            for (final row in (recordsBase['batchResources'] as Map).entries)
              if (correction.containsKey(row.key)) row.key: row.value,
          },
      },
    );
    await _storeWorkRevision(
      items,
      index,
      next,
      await compute(jsonEncode, correction),
      await _readDraftIfPresent(entry),
    );
    return (accepted: true, next: canContinue ? next : null);
  }

  Map<String, Map<String, dynamic>> _batchChanges(
    Map<String, dynamic> body,
    String kind,
  ) => _indexReviewRecords(body[kind] ?? const [], idKey: 'recordId');

  Map<String, dynamic>? _batchActual(
    Map<String, dynamic> detail,
    String kind,
    Map<String, dynamic> input,
  ) {
    final rows = _indexReviewRecords(detail['${kind}Submissions']);
    final target = input['targetSubmissionId'];
    if (target is String) return rows[target.toLowerCase()];
    return rows.values.where((row) {
      final submitter = row['submittedByEmployee'];
      return submitter is Map &&
          _sameId(submitter['staffMemberId'], detail['currentStaffMemberId']);
    }).singleOrNull;
  }

  bool _matchesBatchScope(QueuedOperation entry, Map<String, dynamic> detail) {
    final scope = entry._batchScope;
    return scope != null &&
        _sameId(detail['id'], entry.flightId) &&
        _sameId(detail['stationId'], scope['stationId']) &&
        _sameId(detail['currentStaffMemberId'], scope['staffMemberId']) &&
        detail['isFlight'] is bool &&
        (entry._batchIsFlight == null ||
            detail['isFlight'] == entry._batchIsFlight);
  }

  bool _allowsBatch(Map<String, dynamic> detail, Map<String, dynamic> work) =>
      detail['approvalStatus'] != 'Approved' &&
      detail['approvalStatus'] != 'PendingRtr' &&
      (work['arrival'] == null || detail['canSaveArrival'] == true) &&
      (work['departure'] == null || detail['canSaveDeparture'] == true) &&
      (_batchChanges(work, 'serviceChanges').isEmpty ||
          detail['canSaveServices'] == true) &&
      (_batchChanges(work, 'taskChanges').isEmpty ||
          detail['canSaveTasks'] == true) &&
      (detail['isFlight'] == true ||
          !_taskReviewResources.any(work.containsKey) &&
              detail['nonFlightWorkOrderSubmittedAtUtc'] != null ||
          detail['canSaveFlightResources'] == true);

  Future<void> _verifyBatchScope(QueuedOperation entry) async {
    final value = await api.read('$_flightsPath/mobile/${entry.flightId}');
    if (value is Map<String, dynamic> && _matchesBatchScope(entry, value)) {
      if (entry.attempted) return;
      if (_usableVersion(value['rowVersion']) &&
          _etag(value['rowVersion'] as String) == _etag(entry.ifMatch)) {
        final request = await _readJson(_requestFile(entry));
        if (request is Map<String, dynamic> &&
            (entry._existingAdHocPlanning
                ? _canReleaseWork(value, request)
                : _allowsBatch(value, request))) {
          return;
        }
      }
    }
    throw OperationsException(
      entry.attempted
          ? 'The earlier save could not be verified under your current flight access.'
          : 'The flight changed. Review the saved work before sending it.',
      statusCode: 409,
    );
  }

  Future<({bool accepted, QueuedOperation? next})> _continueEditedReturn(
    List<QueuedOperation> items,
    int index,
    Map<String, dynamic> detail,
    Map<String, dynamic> recorded,
    Map<String, dynamic> earlier,
    String desired,
  ) async {
    final entry = items[index];
    final canContinue =
        _returnReceiptAllowsCorrection(detail, recorded) &&
        !_inheritedReturnMediaChanged(entry, recorded, earlier);
    final next = entry._withState(
      canContinue ? QueuedOperationState.pending : QueuedOperationState.review,
      attempted: false,
      path: entry.path,
      ifMatch: recorded['rowVersion'] as String,
      error: canContinue
          ? null
          : 'Review your latest return edits against the recorded flight.',
      returnRevision: entry.returnRevision + 1,
      clearReturnAttempt: true,
      clearReturnCreation: true,
      returnToRampReviewBase: recorded,
      requiresReturnTimelineCheck: true,
    );
    await _storeWorkRevision(
      items,
      index,
      next,
      desired,
      await _readDraftIfPresent(entry),
    );
    return (accepted: true, next: canContinue ? next : null);
  }

  bool _returnReceiptAllowsCorrection(
    Map<String, dynamic> detail,
    Map<String, dynamic> recorded,
  ) {
    final target = recorded['occurrence'] as Map;
    final occurrence = (detail['returnToRamps'] as List)
        .whereType<Map<String, dynamic>>()
        .firstWhere((item) => _sameId(item['id'], target['id']));
    final approvedThrough = detail['approvedReturnToRampSequence'];
    final locked =
        detail['approvalStatus'] == 'Approved' ||
        detail['approvalStatus'] == 'PendingRtr';
    return detail['canSaveReturnsToRamp'] == true &&
        detail['hasCancellationSubmission'] == false &&
        detail['cancellationSubmissions'] is List &&
        (detail['cancellationSubmissions'] as List).isEmpty &&
        occurrence['canEdit'] == true &&
        (!locked ||
            approvedThrough is int &&
                (target['sequence'] as int) > approvedThrough);
  }

  bool _matchesReturnReceipt(
    QueuedOperation entry,
    Map<String, dynamic> recorded,
    Map<String, dynamic> request,
  ) {
    final original = entry.returnToRampReviewBase;
    final occurrence = recorded['occurrence'] as Map<String, dynamic>;
    final originalOccurrence = original?['occurrence'] as Map<String, dynamic>?;
    if (original != null &&
        (!_sameReviewActor(original, recorded) ||
            originalOccurrence?['sequence'] != occurrence['sequence'])) {
      return false;
    }
    final arrival = request['arrival'] as Map;
    final departure = request['departure'] as Map?;
    if (_returnText(arrival['remarks']) !=
            _returnText(occurrence['arrivalRemarks']) ||
        _returnText(departure?['remarks']) !=
            _returnText(occurrence['departureRemarks'])) {
      return false;
    }
    if (departure?['signatureContent'] != null) {
      if (occurrence['hasSignature'] != true ||
          !_sameInstant(
            departure?['signatureSignedAtUtc'],
            occurrence['signatureSignedAtUtc'],
          )) {
        return false;
      }
    } else if (departure == null || departure['removeSignature'] == true) {
      if (occurrence['hasSignature'] != false) return false;
    }
    try {
      for (final kind in ['services', 'tasks']) {
        final changes = _indexReviewRecords(request[kind], idKey: 'recordId');
        final records = _indexReviewRecords(occurrence[kind]);
        if (changes.length != records.length) return false;
        for (final MapEntry(key: id, value: row) in changes.entries) {
          final input = row['input'];
          final actual = records[id];
          if (input is! Map<String, dynamic> || actual == null) return false;
          for (final key in actual.keys.where((key) => key != 'id')) {
            if (key == 'attachments' && input[key] == null) continue;
            if (actual[key] is List) {
              if (!_sameReturnNestedRows(input[key], actual[key])) return false;
            } else if (!_sameReturnField(key, input[key], actual[key])) {
              return false;
            }
          }
        }
      }
    } on ArgumentError {
      return false;
    }
    return true;
  }

  bool _inheritedReturnMediaChanged(
    QueuedOperation entry,
    Map<String, dynamic> recorded,
    Map<String, dynamic> earlier,
  ) {
    final before = entry.returnToRampReviewBase?['occurrence'] as Map?;
    final after = recorded['occurrence'] as Map;
    final departure = earlier['departure'];
    if (departure is Map &&
        departure['signatureContent'] == null &&
        departure['removeSignature'] != true &&
        ((before?['hasSignature'] == true) != after['hasSignature'] ||
            !_sameReturnField(
              'signatureSignedAtUtc',
              before?['signatureSignedAtUtc'],
              after['signatureSignedAtUtc'],
            ))) {
      return true;
    }
    for (final kind in ['services', 'tasks']) {
      final latest = _indexReviewRecords(after[kind]);
      final original = _indexReviewRecords(before?[kind] ?? []);
      for (final row in _indexReviewRecords(
        earlier[kind],
        idKey: 'recordId',
      ).entries) {
        final input = row.value['input'] as Map;
        if (input['attachments'] == null &&
            jsonEncode(original[row.key]?['attachments'] ?? []) !=
                jsonEncode(latest[row.key]?['attachments'] ?? [])) {
          return true;
        }
      }
    }
    return false;
  }

  bool _sameReturnNestedRows(Object? expected, Object? actual) {
    final input = _indexReviewRecords(expected);
    final saved = _indexReviewRecords(actual);
    return input.length == saved.length &&
        input.entries.every((row) {
          final receipt = saved[row.key];
          return receipt != null &&
              receipt.keys
                  .where((key) => key != 'uploadedAtUtc')
                  .every(
                    (key) =>
                        _sameReturnField(key, row.value[key], receipt[key]),
                  );
        });
  }

  String? _returnText(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  bool _sameReturnField(String key, Object? left, Object? right) {
    if (left == right) return true;
    if (key.endsWith('Utc')) return _sameInstant(left, right);
    if (key == 'quantity') {
      final quantity = _returnDecimal(left);
      return quantity != null && quantity == _returnDecimal(right);
    }
    if (left != null && left is! String || right != null && right is! String) {
      return false;
    }
    final a = _returnText(left);
    final b = _returnText(right);
    if (key == 'id' ||
        key.endsWith('Id') ||
        key == 'customerReferenceNumber' ||
        key == 'contentType') {
      return a?.toLowerCase() == b?.toLowerCase();
    }
    return a == b;
  }

  String? _returnDecimal(Object? value) {
    if (value is! String && value is! num) return null;
    final parts = RegExp(r'^(\d+)(?:\.(\d+))?$')
        .firstMatch(value.toString().trim());
    if (parts == null) return null;
    final intPart = BigInt.parse(parts.group(1)!);
    final fraction = parts.group(2)?.replaceFirst(RegExp(r'0+$'), '') ?? '';
    return '$intPart.$fraction';
  }

  QueuedOperation? _releaseDependentReturn(
    List<QueuedOperation> items,
    QueuedOperation acknowledged,
    Map<String, dynamic> detail,
  ) {
    final index = items.indexWhere(
      (item) => item.waitsForOperationId == acknowledged.id,
    );
    if (index < 0) return null;
    final dependent = items[index];
    final proof = dependent.returnToRampCreation!;
    final recorded = ReturnToRampCreation.fromDetail(
      detail,
      proof.occurrenceId,
    );
    final canContinue =
        recorded != null &&
        proof.matchesScope(recorded) &&
        proof.sameTimeline(recorded);
    final updated = dependent._withState(
      canContinue ? QueuedOperationState.pending : QueuedOperationState.review,
      attempted: false,
      error: canContinue ? null : 'Review this return against the recorded flight timeline before sending it.',
      path: dependent.path,
      ifMatch: canContinue ? recorded.rowVersion : dependent.ifMatch,
      releaseDependency: true,
    );
    items[index] = updated;
    return canContinue ? updated : null;
  }

  Future<void> _verifyReturnScope(QueuedOperation item) async {
    final value = await api.read('$_flightsPath/mobile/${item.flightId}');
    if (item.attempted) {
      if (value is Map<String, dynamic> &&
          _canReplayEditedReturn(item, value)) {
        return;
      }
      throw const OperationsException(
        'The earlier return could not be verified under your current flight access.',
        statusCode: 409,
      );
    }
    if (value is Map<String, dynamic> &&
        value['rowVersion'] is String &&
        _etag(value['rowVersion'] as String?) == _etag(item.ifMatch)) {
      final proof = item.returnToRampCreation;
      if (proof != null) {
        final latest = ReturnToRampCreation.fromDetail(
          value,
          proof.occurrenceId,
        );
        if (latest != null &&
            proof.matchesScope(latest) &&
            proof.sameTimeline(latest)) {
          return;
        }
      } else if (item.returnToRampReviewBase case final base?) {
        final latest = captureReturnToRampReviewBase(
          value,
          item.returnToRampOccurrenceId!,
        );
        if (latest != null &&
            _returnReceiptAllowsCorrection(value, latest) &&
            _sameId(latest['flightId'], item.flightId) &&
            _sameReviewActor(base, latest) &&
            jsonEncode(base['occurrence']) ==
                jsonEncode(latest['occurrence'])) {
          return;
        }
      }
    }
    throw const OperationsException(
      'The flight changed after the earlier save. Review this return before sending it.',
      statusCode: 409,
    );
  }

  bool _canReplayEditedReturn(
    QueuedOperation item,
    Map<String, dynamic> value,
  ) {
    final creation = item.returnToRampCreation;
    final base = item.returnToRampReviewBase;
    if (!_sameId(value['id'], item.flightId) ||
        !_sameId(
          value['stationId'],
          creation?.stationId ?? base?['stationId'],
        ) ||
        !_sameId(
          value['currentStaffMemberId'],
          creation?.staffMemberId ?? base?['staffMemberId'],
        ) ||
        !_usableVersion(value['rowVersion']) ||
        value['isFlight'] != true ||
        value['canSaveReturnsToRamp'] != true ||
        value['hasCancellationSubmission'] != false ||
        value['cancellationSubmissions'] is! List ||
        (value['cancellationSubmissions'] as List).isNotEmpty) {
      return false;
    }
    try {
      final target = _indexReviewRecords(
        value['returnToRamps'],
      )[item.returnToRampOccurrenceId!.toLowerCase()];
      if (creation != null) {
        return target == null ||
            (target['sequence'] == creation.lastSequence + 1 &&
                _sameId(target['createdByUserId'], api.subject));
      }
      return target != null &&
          target['sequence'] == (base?['occurrence'] as Map?)?['sequence'];
    } on ArgumentError {
      return false;
    }
  }

  bool _matchesReturnToRampAck(
    Map<String, dynamic> detail,
    String occurrenceId,
    Map<String, dynamic> input, {
    ReturnToRampCreation? creation,
  }) {
    final returns = detail['returnToRamps'];
    if (detail['isFlight'] != true ||
        !_usableVersion(detail['rowVersion']) ||
        returns is! List) {
      return false;
    }
    final matches = returns
        .whereType<Map<String, dynamic>>()
        .where((occurrence) => _sameId(occurrence['id'], occurrenceId))
        .toList();
    if (matches.length != 1) return false;
    final occurrence = matches.single;
    final sequence = occurrence['sequence'];
    if (sequence is! int || sequence < 1) return false;
    if (creation != null &&
        (!_sameId(detail['id'], creation.flightId) ||
            !_sameId(detail['stationId'], creation.stationId) ||
            !_sameId(detail['currentStaffMemberId'], creation.staffMemberId) ||
            !_sameId(occurrence['createdByUserId'], api.subject) ||
            sequence != creation.lastSequence + 1)) {
      return false;
    }

    return _matchesReturnTimes(occurrence, input);
  }

  bool _matchesReturnTimes(
    Map<String, dynamic> occurrence,
    Map<String, dynamic> input,
  ) {
    final arrival = input['arrival'];
    if (arrival is! Map<String, dynamic> ||
        arrival['arrivedAtUtc'] == null ||
        !_sameInstant(arrival['arrivedAtUtc'], occurrence['arrivedAtUtc'])) {
      return false;
    }
    final departure = input['departure'];
    if (departure == null) {
      return occurrence['isOpen'] == true &&
          occurrence['departedAtUtc'] == null;
    }
    return departure is Map<String, dynamic> &&
        departure['departedAtUtc'] != null &&
        occurrence['isOpen'] == false &&
        _sameInstant(departure['departedAtUtc'], occurrence['departedAtUtc']);
  }

  Future<({bool accepted, QueuedOperation? next})> _completeAdHocAmendment(
    List<QueuedOperation> items,
    int index,
    Map<String, dynamic> detail,
  ) async {
    const pending = (accepted: false, next: null);
    final entry = items[index];
    if (!_matchesAdHocIdentity(entry, detail) ||
        !_usableVersion(detail['rowVersion'])) {
      return pending;
    }
    final desired = (await _readJson(
      entry._reviewedAdHocAmendment
          ? _planningFile(entry)
          : _amendmentFile(entry),
    )) as Map<String, dynamic>;
    final matchesDesired = _matchesPlanning(detail, desired);
    final original = entry.adHocAmendmentMaterialized
        ? null
        : (await _readJson(_planningFile(entry))) as Map<String, dynamic>;
    final registration = entry.isExistingAdHocPlanning
        ? (await _readJson(_adHocAcknowledgmentFile(entry.id)))
              as Map<String, dynamic>
        : null;
    if (registration != null) {
      final versionOrder = compareFlightRowVersions(
        detail['rowVersion'],
        entry.ifMatch,
      );
      if (!_sameId(
            detail['currentStaffMemberId'],
            registration['currentStaffMemberId'],
          ) ||
          versionOrder == null ||
          versionOrder < 0) {
        return pending;
      }
      final base = entry._adHocReviewBaseAlternate == null
          ? registration
          : (await _readJson(_adHocReviewBaseFile(entry)))
                as Map<String, dynamic>;
      final changedPlan = !_matchesPlanning(base, desired);
      if (versionOrder == 0 && changedPlan) return pending;
      if (matchesDesired && changedPlan) {
        await _recordAdHocPlanningChange(entry, base, detail);
      }
    }
    if (original != null &&
        detail['isFlight'] != (original['isFlight'] ?? true)) {
      return pending;
    }
    if (matchesDesired) {
      // The create replay can already report the desired plan after another device made it.
      if (entry.hasAdHocWork) {
        final verified =
            registration ??
            (original == null
                ? (await _readJson(_adHocAcknowledgmentFile(entry.id)))
                      as Map<String, dynamic>
                : detail);
        final work =
            (await _readJson(_pendingWorkFile(entry))) as Map<String, dynamic>;
        return _advanceAdHocWork(
          items,
          index,
          detail,
          reviewMessage:
              _sameId(
                    detail['currentStaffMemberId'],
                    verified['currentStaffMemberId'],
                  ) &&
                  _canReleaseWork(detail, work)
              ? null
              : 'The flight changed after planning synchronized. Review the saved work before sending it.',
        );
      }
      await _removeEntry(items, index, acknowledgedByServer: true);
      return (accepted: true, next: null);
    }
    if (original == null) return pending;
    final unchanged =
        _matchesPlanning(detail, original) && _canAmendAdHoc(detail);
    // The create receipt confirms identity even when its current planning requires review.
    // Write it before the manifest starts referencing it as the correction's base.
    await writeAtomic(
      await _adHocAcknowledgmentFile(entry.id),
      jsonEncode(detail),
    );
    final next = entry._withState(
      unchanged ? QueuedOperationState.pending : QueuedOperationState.review,
      attempted: false,
      path: '$_adHocPath/${entry.flightId}/details',
      ifMatch: unchanged ? detail['rowVersion'] as String : null,
      adHocRevision: entry.adHocRevision + 1,
      error: unchanged ? null : 'The registered flight changed. Review the saved planning amendment before sending it.',
    );
    items[index] = next;
    await _save(items);
    return (accepted: true, next: unchanged ? next : null);
  }

  Future<void> _recordAdHocPlanningChange(
    QueuedOperation entry,
    Map<String, dynamic> base,
    Map<String, dynamic> receipt,
  ) async {
    final version = entry.ifMatch;
    final staff = base['currentStaffMemberId'];
    final createdAt = base['createdAtUtc'];
    final previousUpdate = base['updatedAtUtc'] ?? createdAt;
    final updatedAt = receipt['updatedAtUtc'];
    // The endpoint can return an unchanged current plan before checking the
    // precondition. Only the next canonical version of the same scoped record
    // proves a single new plan transition since the captured baseline.
    if (version == null ||
        !_isNonemptyGuid(entry.flightId) ||
        !_isNonemptyGuid(staff) ||
        !_matchesAdHocIdentity(entry, base) ||
        !_sameId(staff, receipt['currentStaffMemberId']) ||
        base['rowVersion'] != version ||
        !_canAmendAdHoc(base) ||
        !isNextFlightRowVersion(version, receipt['rowVersion']) ||
        createdAt is! String ||
        !_sameInstant(createdAt, receipt['createdAtUtc']) ||
        previousUpdate is! String ||
        updatedAt is! String) {
      return;
    }
    final before = _utcTicks(previousUpdate);
    final after = _utcTicks(updatedAt);
    if (before == null || after == null || after <= before) return;
    await saveTerminalFlightAck(
      api,
      flightId: entry.flightId!,
      detail: receipt,
      expectedStationId: entry.expectedStationId,
      savedWork: (
        operationId: entry.id,
        savedAt: entry.createdAt,
        staffMemberId: staff as String,
        rowVersion: version,
      ),
      fenceOlderDetails: true,
    );
  }

  Future<({bool accepted, QueuedOperation? next})> _advanceAdHocWork(
    List<QueuedOperation> items,
    int index,
    Map<String, dynamic> detail, {
    String? reviewMessage,
  }) async {
    final entry = items[index];
    final canRelease = reviewMessage == null;
    if (entry.isExistingAdHocPlanning) {
      final base = canRelease
          ? detail
          : (await _readJson(_adHocAcknowledgmentFile(entry.id)))
                as Map<String, dynamic>;
      final next = await _promoteAdHocWork(
        items,
        index,
        base,
        reviewMessage: reviewMessage,
      );
      return (accepted: true, next: next.canSynchronize ? next : null);
    }
    final advanced = entry._withState(
      canRelease ? QueuedOperationState.pending : QueuedOperationState.review,
      attempted: false,
      path: '$_flightsPath/${entry.flightId}/operations-batch',
      ifMatch: canRelease ? detail['rowVersion'] as String : null,
      adHocRevision: entry.hasAdHocAmendment ? entry.adHocRevision + 1 : null,
      error: reviewMessage,
    );
    // The correction still references the registration receipt until this
    // manifest switches to work. Write its next receipt to a different file.
    await writeAtomic(
      await _adHocContinuationAckFile(advanced),
      jsonEncode(detail),
    );
    items[index] = advanced;
    await _save(items);
    return (accepted: true, next: canRelease ? advanced : null);
  }

  /// Once planning is settled, the untouched work has its own ordinary review.
  Future<QueuedOperation> _promoteAdHocWork(
    List<QueuedOperation> items,
    int index,
    Map<String, dynamic> base, {
    String? reviewMessage,
  }) async {
    final entry = items[index];
    final encoded = await (await _pendingWorkFile(entry)).readAsString();
    final work = await compute(jsonDecode, encoded) as Map<String, dynamic>;
    final draft = await _readDraftIfPresent(entry);
    final version = base['rowVersion'];
    final path = '$_flightsPath/${entry.flightId}/operations-batch';
    if (!_matchesAdHocIdentity(entry, base) || !_usableVersion(version)) {
      throw const OperationsException(
        'The saved work could not be verified. Reopen it from Sync Hub.',
      );
    }
    final actualsBase = _projectActualsBase(
      {
        'flightId': base['id'],
        'stationId': base['stationId'],
        'staffMemberId': base['currentStaffMemberId'],
        'rowVersion': version,
        for (final kind in _flightActualFields.keys)
          if (work[kind] != null) kind: null,
      },
      work,
      method: 'PUT',
      path: path,
      flightId: entry.flightId,
      ifMatch: version as String,
    );
    final recordBase = captureRecordReviewBase(base, work);
    if (actualsBase == null && recordBase == null) {
      throw const OperationsException(
        'The saved work could not be verified. Reopen it from Sync Hub.',
      );
    }
    final flightName =
        _flightNumber(base['flightNumber']) ??
        base['customerName'] ??
        entry.flightId;
    final issue =
        reviewMessage ??
        (_canReleaseWork(base, work)
            ? null
            : 'The flight changed. Review the saved work before sending it.');
    final next = QueuedOperation(
      id: entry.id,
      flightId: entry.flightId,
      createdAt: entry.createdAt,
      label: '$flightName · Operational work',
      method: 'PUT',
      path: path,
      ifMatch: version,
      expectedStationId: entry.expectedStationId,
      draftKey: entry.draftKey,
      state: issue == null
          ? QueuedOperationState.pending
          : QueuedOperationState.review,
      error: issue,
      actualsReviewBase: actualsBase,
      recordReviewBase: recordBase,
      batchRevision: 1,
      batchIsFlight: base['isFlight'] as bool,
      existingAdHocPlanning: true,
    );
    await _storeWorkRevision(items, index, next, encoded, draft);
    await _deleteStagedFiles(entry);
    return next;
  }

  QueuedOperation _cancellationRevertStep(
    QueuedOperation entry,
    String submissionId,
    String version,
  ) => entry._withState(
    QueuedOperationState.pending,
    attempted: false,
    method: 'DELETE',
    path: '$_flightsPath/${entry.flightId}/cancellation/$submissionId',
    ifMatch: version,
  );

  bool _isOwnCancellation(QueuedOperation entry, Map<String, dynamic> report) {
    final employee = report['submittedByEmployee'];
    return employee is Map<String, dynamic> &&
        _sameId(employee['staffMemberId'], entry.cancellationStaffMemberId);
  }

  bool _matchesCancellationInput(
    Map<String, dynamic> input,
    Map<String, dynamic> report,
  ) {
    final type = report['cancellationType'];
    final time = input['canceledAtUtc'];
    String? remarks(Object? input) => switch (input) {
      String value when value.trim().isNotEmpty => value.trim(),
      _ => null,
    };
    return time is String &&
        _sameInstant(time, report['canceledAtUtc']) &&
        (type == 'Planned' || type == 'Unplanned') &&
        (input['cancellationType'] == null ||
            input['cancellationType'] == type) &&
        (report['remarks'] == null || report['remarks'] is String) &&
        remarks(input['remarks']) == remarks(report['remarks']);
  }

  Future<void> _verifyAdHocContinuation(QueuedOperation item) async {
    final snapshot = await pendingAdHocFor(item.id);
    if (snapshot == null ||
        snapshot.entry.adHocRevision != item.adHocRevision) {
      return;
    }
    final acknowledgment = snapshot.acknowledgment;
    final work = snapshot.work;
    final amending = item.adHocAmendmentMaterialized;
    final reviewed = amending && item._adHocReviewBaseAlternate != null;
    final basePlanning = amending
        ? reviewed
              ? acknowledgment
              : await creationBodyFor(item.id)
        : snapshot.planning;
    final live = await api.read('$_flightsPath/mobile/${item.flightId}');
    if (acknowledgment == null ||
        basePlanning is! Map<String, dynamic> ||
        live is! Map<String, dynamic> ||
        !_matchesAdHocIdentity(item, live) ||
        !_sameId(
          live['currentStaffMemberId'],
          acknowledgment['currentStaffMemberId'],
        ) ||
        (reviewed && acknowledgment['rowVersion'] != item.ifMatch) ||
        live['rowVersion'] != item.ifMatch ||
        !_matchesPlanning(live, basePlanning) ||
        (amending
            ? !_canAmendAdHoc(live)
            : work == null || !_canReleaseWork(live, work))) {
      throw OperationsException(
        amending
            ? 'The registered flight changed. Review the saved planning amendment before sending it.'
            : 'The flight changed after planning synchronized. Review the saved work before sending it.',
        statusCode: 409,
      );
    }
  }

  bool _matchesAdHocIdentity(
    QueuedOperation item,
    Map<String, dynamic> detail,
  ) =>
      _sameId(detail['id'], item.flightId) &&
      _sameId(detail['stationId'], item.expectedStationId) &&
      _sameId(detail['createdByUserId'], api.subject) &&
      detail['currentStaffMemberId'] is String &&
      (detail['currentStaffMemberId'] as String).isNotEmpty &&
      detail['isAdHocFlight'] == true;

  bool _sameId(Object? a, Object? b) =>
      a is String &&
      a.isNotEmpty &&
      b is String &&
      a.toLowerCase() == b.toLowerCase();

  bool _matchesPlanning(
    Map<String, dynamic> detail,
    Map<String, dynamic> planning,
  ) =>
      detail['isFlight'] == (planning['isFlight'] ?? true) &&
      _sameId(detail['customerId'], planning['customerId']) &&
      _flightNumber(detail['flightNumber']) ==
          _flightNumber(planning['flightNumber']) &&
      _sameInstant(
        detail['scheduledArrivalUtc'],
        planning['scheduledArrivalUtc'],
      ) &&
      _sameInstant(
        detail['scheduledDepartureUtc'],
        planning['scheduledDepartureUtc'],
      );

  String? _flightNumber(Object? value) {
    final text = value is String ? value.trim() : '';
    return text.isEmpty ? null : text.toUpperCase();
  }

  bool _sameInstant(Object? a, Object? b) {
    if (a == null || b == null) return a == null && b == null;
    final left = _utcTicks(a);
    return left != null && left == _utcTicks(b);
  }

  bool _canAmendAdHoc(Map<String, dynamic> detail) =>
      detail['canEditFlightDetails'] == true &&
      detail['hasCancellationSubmission'] == false &&
      detail['nonFlightWorkOrderSubmittedAtUtc'] == null &&
      [
        'arrivalSubmissions',
        'departureSubmissions',
        'cancellationSubmissions',
        'services',
        'tasks',
        'returnToRamps',
        'tools',
        'materials',
        'generalSupports',
      ].every((key) => detail[key] is List && (detail[key] as List).isEmpty);

  bool _canReleaseWork(
    Map<String, dynamic> detail,
    Map<String, dynamic> work,
  ) =>
      _canAmendAdHoc(detail) &&
      (work['arrival'] == null || detail['canSaveArrival'] == true) &&
      (work['departure'] == null || detail['canSaveDeparture'] == true) &&
      _canSaveServices(detail, work['serviceChanges'] as List?) &&
      ((work['taskChanges'] as List?)?.isNotEmpty != true ||
          detail['canSaveTasks'] == true && detail['canAddTasks'] != false) &&
      (detail['isFlight'] == true || detail['canSaveFlightResources'] == true);

  bool _canSaveServices(Map<String, dynamic> detail, List? changes) {
    if (changes == null || changes.isEmpty) return true;
    final allowed = detail['allowedServiceIds'];
    if (detail['canSaveServices'] != true ||
        detail['canAddServices'] == false ||
        allowed is! List) {
      return false;
    }
    return changes.every((change) {
      final input = (change as Map)['input'] as Map;
      return allowed.any((id) => _sameId(id, input['serviceId']));
    });
  }

  void _validateAdHocWork(Object? planning, Map<String, Object?> work) {
    const actuals = ['arrival', 'departure'];
    const changes = ['serviceChanges', 'taskChanges'];
    const resources = ['tools', 'materials', 'generalSupports'];
    if (planning is! Map<String, dynamic> ||
        planning['customerId'] is! String ||
        !work.keys.every(
          const {...actuals, ...changes, ...resources}.contains,
        ) ||
        !actuals.every((key) => work[key] == null || work[key] is Map) ||
        !resources.every((key) => work[key] == null || work[key] is List) ||
        !changes.every((key) {
          final entries = work[key];
          return entries == null ||
              entries is List &&
                  entries.every(
                    (entry) =>
                        entry is Map &&
                        entry['recordId'] is String &&
                        entry['input'] is Map,
                  );
        })) {
      throw ArgumentError(
        'Expected valid AdHoc planning and its first operations batch.',
      );
    }
    final hasActuals = actuals.any((key) => work[key] != null);
    final hasChanges = changes.any(
      (key) => (work[key] as List?)?.isNotEmpty == true,
    );
    if (planning['isFlight'] == false
        ? hasActuals
        : resources.any((key) => work[key] != null) ||
              !hasActuals && !hasChanges) {
      throw ArgumentError(
        'First work must match the saved Flight or Non-Flight type.',
      );
    }
  }

  bool _usableVersion(Object? value) =>
      value is String && _validVersion(value, allowZero: false);

  bool _usableIfMatch(String? value) => _usableVersion(
    value != null &&
            value.length > 2 &&
            value.startsWith('"') &&
            value.endsWith('"')
        ? value.substring(1, value.length - 1)
        : value,
  );

  Map<String, dynamic>? _acknowledgedDetail(List<int> bytes) {
    try {
      final data = jsonDecode(utf8.decode(bytes));
      return data is Map<String, dynamic> &&
              data['rowVersion'] is String &&
              _validVersion(data['rowVersion'] as String)
          ? data
          : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _verifyStation(QueuedOperation item) async {
    final expectedStation = item.expectedStationId;
    if (expectedStation == null) return;
    final result = await api.read('$_adHocPath/context');
    if (result is! Map<String, dynamic> || result['stationId'] is! String) {
      throw const OperationsException(
        'The current employee station could not be verified.',
      );
    }
    final stationId = result['stationId'] as String;
    if (stationId.toLowerCase() != expectedStation.toLowerCase()) {
      throw const OperationsException(
        'Your station assignment changed. Review this saved AdHoc before continuing.',
        statusCode: 409,
      );
    }
    if (item._isAdHocCreation && result['canCreate'] == false) {
      throw const OperationsException(
        'AdHoc creation is no longer permitted. Review this saved AdHoc before continuing.',
        statusCode: 403,
      );
    }
    if (item._existingAdHocPlanning &&
        (item.adHocAmendmentMaterialized || item.adHocPlanningPublished)) {
      final original = await _readJson(_adHocAcknowledgmentFile(item.id));
      if (original is! Map<String, dynamic> ||
          !_sameId(
            original['currentStaffMemberId'],
            result['currentStaffMemberId'],
          )) {
        throw const OperationsException(
          'The current employee changed. Review this saved AdHoc before continuing.',
          statusCode: 409,
        );
      }
    }
  }

  Future<({String? body, QueuedOperation? latest})> _prepare(
    QueuedOperation item,
  ) => _serialized(() async {
    final items = await _load();
    final index = items.indexWhere((current) => current.id == item.id);
    if (index < 0) return (body: null, latest: null);
    final current = items[index];
    if (!current.canSynchronize) {
      return (body: null, latest: null);
    }
    if (current.path != item.path ||
        current.ifMatch != item.ifMatch ||
        current._activeWorkRevision != item._activeWorkRevision ||
        current.batchRevision != item.batchRevision ||
        current.adHocRevision != item.adHocRevision) {
      return (body: null, latest: current);
    }
    final body =
        current.cancellationReversionRequested &&
            current.cancellationReversionTargetId != null
        ? 'null'
        : await (await _requestFile(current)).readAsString();
    if (!current.attempted &&
        current.batchRevision != 0 &&
        current._batchIsFlight == true &&
        body == '{}') {
      await _removeEntry(items, index);
      return (body: null, latest: null);
    }
    if (!current.attempted) {
      items[index] = current._withState(
        QueuedOperationState.pending,
        attempted: true,
        returnAttemptRevision: current.returnToRampOccurrenceId == null
            ? null
            : current.returnRevision,
        batchAttemptRevision: current._isOrdinaryBatch
            ? current.batchRevision
            : null,
      );
      await _save(items);
    }
    return (body: body, latest: null);
  });

  String? _etag(String? version) =>
      version == null || version.startsWith('"') ? version : '"$version"';

  Future<void> retry(String id) async {
    final saved = await _serialized(() async {
      final items = await _load();
      final index = items.indexWhere((item) => item.id == id);
      if (index < 0) return false;
      final item = items[index];
      if (item.state == QueuedOperationState.review) {
        throw const OperationsException(
          'Review the latest flight details before replacing this saved change.',
        );
      }
      if (item.waitsForOperationId != null) {
        throw const OperationsException(
          'Sync the earlier flight work before retrying this return.',
        );
      }
      final retryingRejectedReturn =
          item.returnToRampOccurrenceId != null &&
          item.state == QueuedOperationState.failed;
      items[index] = item._withState(
        QueuedOperationState.pending,
        attempted: item.attempted && !retryingRejectedReturn,
        clearReturnAttempt: retryingRejectedReturn,
      );
      await _save(items);
      if (retryingRejectedReturn &&
          item._activeReturnRevision != item.returnRevision) {
        await _deleteFiles([
          _returnBodyFile(item.id, item._activeReturnRevision),
        ]);
      }
      return true;
    });
    if (saved) _saveRevision++;
    _changed();
    if (saved) await onSaved?.call();
    await synchronize();
  }

  Future<void> discard(String id) async {
    await _remove(id);
    _changed();
  }

  Future<void> discardAdHocPlanning(
    String id, {
    required int expectedRevision,
  }) async {
    final retainedWork = await _serialized(() async {
      final items = await _load();
      final index = items.indexWhere((item) => item.id == id);
      final entry = index < 0 ? null : items[index];
      if (entry == null ||
          !entry.adHocAmendmentMaterialized ||
          entry.adHocRevision != expectedRevision) {
        throw const OperationsException(
          'The saved planning changed. Reopen Sync Hub before discarding it.',
        );
      }
      if (!entry.canDiscard) {
        throw const OperationsException(
          'Sync this change before removing it. The server may already have received it.',
        );
      }
      if (!entry.hasAdHocWork) {
        await _removeEntry(items, index);
        return false;
      }
      final original = (await _readJson(
        _adHocAcknowledgmentFile(entry.id),
      )) as Map<String, dynamic>;
      final recordedPlanning =
          (await _readJson(_planningFile(entry))) as Map<String, dynamic>;
      await _promoteAdHocWork(
        items,
        index,
        original,
        reviewMessage: _matchesPlanning(original, recordedPlanning)
            ? null
            : 'The flight changed. Review the saved work before sending it.',
      );
      return true;
    });
    if (retainedWork) {
      await _afterEnqueue();
    } else {
      _changed();
    }
  }

  Future<void> _remove(String id) => _serialized(() async {
    final items = await _load();
    final index = items.indexWhere((item) => item.id == id);
    if (index < 0) return;
    if (items[index].adHocAmendmentMaterialized) {
      throw const OperationsException(
        'The saved planning changed. Reopen Sync Hub before discarding it.',
      );
    }
    if (!items[index].canDiscard) {
      throw const OperationsException(
        'Sync this change before removing it. The server may already have received it.',
      );
    }
    await _removeEntry(items, index);
  });

  Future<void> _removeEntry(
    List<QueuedOperation> items,
    int index, {
    bool acknowledgedByServer = false,
  }) async {
    final entry = items[index];
    if (entry._isAdHocCreation && !acknowledgedByServer) {
      if (entry.draftKey case final key?) await api.removeDraft(key);
    } else {
      await _publishDraft(entry);
    }
    if (!acknowledgedByServer) {
      var precedingId = entry.id;
      for (var next = index + 1; next < items.length; next++) {
        final dependent = items[next];
        if (dependent.waitsForOperationId != precedingId) continue;
        items[next] = dependent._withState(
          QueuedOperationState.review,
          attempted: false,
          error: 'Earlier saved work was discarded. Review this return against the recorded flight timeline.',
          releaseDependency: true,
        );
        precedingId = dependent.id;
      }
    }
    items.removeAt(index);
    await _save(items);
    await _deleteStagedFiles(entry);
  }

  Future<QueuedOperation?> _setState(
    QueuedOperation expected,
    QueuedOperationState state, {
    String? error,
    bool preflight = false,
  }) => _serialized(() async {
    final items = await _load();
    final index = items.indexWhere((item) => item.id == expected.id);
    if (index < 0) return null;
    final current = items[index];
    if (current.state != QueuedOperationState.pending) return null;
    if (preflight &&
        (current.adHocRevision != expected.adHocRevision ||
            current.batchRevision != expected.batchRevision ||
            current._activeWorkRevision != expected._activeWorkRevision)) {
      return current;
    }
    if (current.path != expected.path ||
        current.ifMatch != expected.ifMatch ||
        current._activeWorkRevision != expected._activeWorkRevision) {
      return null;
    }
    items[index] = current._withState(
      state,
      attempted: current.attempted,
      error: error,
    );
    await _save(items);
    return null;
  });

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final next = _tail.then((_) {
      api.requireActive();
      return operation();
    });
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<File> _manifest() async {
    final directory = await api.queueDirectory();
    return File('${directory.path}/changes.json');
  }

  Future<File> _bodyFile(String id) async {
    final directory = await api.queueDirectory();
    return File('${directory.path}/${privateKey(id)}.body');
  }

  Future<File> _draftFile(String id) async {
    final directory = await api.queueDirectory();
    return File('${directory.path}/${privateKey(id)}.draft');
  }

  Future<File> _returnBodyFile(String id, int revision) =>
      revision == 0 ? _bodyFile(id) : _returnFile(id, revision, 'body');

  Future<File> _returnDraftFile(String id, int revision) =>
      revision == 0 ? _draftFile(id) : _returnFile(id, revision, 'draft');

  Future<File> _returnFile(String id, int revision, String kind) async {
    final directory = await api.queueDirectory();
    return File('${directory.path}/${privateKey(id)}.return-$revision.$kind');
  }

  Future<File> _workBodyFile(QueuedOperation entry, int revision) =>
      entry.returnToRampOccurrenceId != null
      ? _returnBodyFile(entry.id, revision)
      : revision == 0
      ? _bodyFile(entry.id)
      : _batchFile(entry.id, revision, 'body');

  Future<File> _batchFile(String id, int revision, String kind) async {
    final directory = await api.queueDirectory();
    return File('${directory.path}/${privateKey(id)}.batch-$revision.$kind');
  }

  Future<File> _adHocWorkFile(String id) => _adHocFile(id, 'work');

  Future<File> _planningFile(QueuedOperation entry) =>
      entry._adHocPlanningAlternate
      ? _adHocFile(entry.id, 'planning-alternate')
      : _bodyFile(entry.id);

  Future<File> _amendmentFile(QueuedOperation entry) => _adHocFile(
    entry.id,
    entry._adHocAmendmentAlternate == true
        ? 'amendment-alternate'
        : 'amendment',
  );

  Future<File> _desiredPlanningFile(QueuedOperation entry) =>
      entry._adHocAmendmentAlternate != null
      ? _amendmentFile(entry)
      : _planningFile(entry);

  Future<File> _requestFile(QueuedOperation entry) {
    if (entry.returnToRampOccurrenceId != null || entry._isOrdinaryBatch) {
      return _workBodyFile(entry, entry._activeWorkRevision);
    }
    if (entry.adHocPlanningPublished) return _pendingWorkFile(entry);
    if (entry.adHocAmendmentMaterialized && !entry._reviewedAdHocAmendment) {
      return _amendmentFile(entry);
    }
    return _planningFile(entry);
  }

  Future<File> _pendingWorkFile(QueuedOperation entry) =>
      entry._adHocWorkAlternate
      ? _adHocFile(entry.id, 'work-alternate')
      : _adHocWorkFile(entry.id);

  Future<File> _pendingDraftFile(QueuedOperation entry) =>
      entry.returnToRampOccurrenceId != null
      ? _returnDraftFile(entry.id, entry.returnRevision)
      : entry.batchRevision != 0
      ? _batchFile(entry.id, entry.batchRevision, 'draft')
      : entry._adHocDraft
      ? _adHocDraftFile(entry.id)
      : _draftFile(entry.id);

  Future<File> _adHocDraftFile(String id) => _adHocFile(id, 'draft');

  Future<File> _adHocAcknowledgmentFile(String id) => _adHocFile(id, 'ack');

  Future<File> _adHocReviewBaseFile(QueuedOperation entry) => _adHocFile(
    entry.id,
    entry._adHocReviewBaseAlternate == true
        ? 'review-base-alternate'
        : 'review-base',
  );

  Future<File> _adHocContinuationAckFile(QueuedOperation entry) =>
      entry.adHocPlanningPublished && entry.hasAdHocAmendment
      ? _adHocFile(entry.id, 'amendment-ack')
      : entry.adHocAmendmentMaterialized &&
            entry._adHocReviewBaseAlternate != null
      ? _adHocReviewBaseFile(entry)
      : _adHocAcknowledgmentFile(entry.id);

  Future<File> _adHocFile(String id, String section) async {
    final directory = await api.queueDirectory();
    return File('${directory.path}/${privateKey(id)}.adhoc-$section');
  }

  Future<Object?> _readJson(Future<File> file) async {
    final value = await compute(jsonDecode, await (await file).readAsString());
    api.requireActive();
    return value;
  }

  Future<Object?> _readDraft(QueuedOperation entry) =>
      _readJson(_pendingDraftFile(entry));

  Future<Object?> _readDraftIfPresent(QueuedOperation entry) async =>
      entry.draftKey == null ? null : _readDraft(entry);

  Future<void> _writeDraft(String key, Object? draft) =>
      draft == null ? api.removeDraft(key) : api.saveDraft(key, draft);

  Future<void> _publishDraft(QueuedOperation entry) async {
    // Promote the committed draft before releasing the manifest reference.
    // A restart during the handoff can repeat the same promotion safely.
    if (entry.draftKey case final key?) {
      await _writeDraft(key, await _readDraft(entry));
    }
  }

  Future<List<QueuedOperation>> _load() async {
    final file = await _manifest();
    if (!await file.exists()) return [];
    try {
      return (jsonDecode(await file.readAsString()) as List<dynamic>)
          .map((item) => QueuedOperation.fromJson(item as Map<String, dynamic>))
          .toList();
    } on FormatException {
      throw const OperationsException('Saved changes could not be read.');
    } on TypeError {
      throw const OperationsException('Saved changes could not be read.');
    } on ArgumentError {
      throw const OperationsException('Saved changes could not be read.');
    }
  }

  Future<void> _save(List<QueuedOperation> items) async {
    await writeAtomic(
      await _manifest(),
      jsonEncode(items.map((item) => item.toJson()).toList()),
    );
  }

  Future<void> _deleteStagedFiles(QueuedOperation entry) => _deleteFiles([
    _bodyFile(entry.id),
    for (final revision in {entry._workRevision, entry._activeWorkRevision})
      if (revision != 0) _workBodyFile(entry, revision),
    if (entry.draftKey != null) ...[
      _draftFile(entry.id),
      _adHocDraftFile(entry.id),
      if (entry._workRevision != 0) _pendingDraftFile(entry),
    ],
    if (entry._isAdHocCreation ||
        entry.adHocPlanningPublished ||
        entry.adHocAmendmentMaterialized) ...[
      _adHocFile(entry.id, 'planning-alternate'),
      _adHocFile(entry.id, 'amendment'),
      _adHocFile(entry.id, 'amendment-alternate'),
      _adHocFile(entry.id, 'amendment-ack'),
      _adHocFile(entry.id, 'review-base'),
      _adHocFile(entry.id, 'review-base-alternate'),
      _adHocWorkFile(entry.id),
      _adHocFile(entry.id, 'work-alternate'),
      _adHocAcknowledgmentFile(entry.id),
    ],
  ]);

  Future<void> _deleteFiles(List<Future<File>> staged) async {
    await Future.wait(
      staged.map((path) async {
        try {
          final file = await path;
          if (await file.exists()) await file.delete();
          final partial = File('${file.path}.tmp');
          if (await partial.exists()) await partial.delete();
        } on FileSystemException {
          // Publication/discard is committed in the manifest.
        } on OperationsException {
          // This session ended after publication/discard was committed.
        }
      }),
    );
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    acknowledged.dispose();
    super.dispose();
  }
}
