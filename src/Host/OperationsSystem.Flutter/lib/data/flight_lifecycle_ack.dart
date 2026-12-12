import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'operations_api.dart';

const flightScopeCacheKey = 'flights-scope:1';
const flightPreparedDetailsSlot = 'preparedDetailsSlot';
const flightPreparedDetailsRevision = 'preparedDetailsRevision';

String flightDetailCacheKey(String scope, String id) =>
    'flight-detail:$scope:$id';
String flightCompleteCacheKey(String scope) => 'flights-complete:$scope';
String flightPreparedDetailsCacheKey(String scope, int slot) =>
    'flights-prepared-details:$scope:$slot';

Future<CachedResponse?> readFlightPreparedDetails(
  OperationsApi api,
  String scope,
  int slot,
  String revision,
) async {
  final cached = await api.cached(flightPreparedDetailsCacheKey(scope, slot));
  final payload = cached?.value;
  if (payload is! Map<String, dynamic> ||
      payload['revision'] != revision ||
      payload['details'] is! Map<String, dynamic>) {
    return null;
  }
  return CachedResponse(payload['details'], cached!.savedAt);
}

/// Orders canonical SQL Server rowversions for an already-matched flight.
/// Other version formats are opaque and must use the existing read fence.
int? compareFlightRowVersions(Object? left, Object? right) {
  final a = FlightTerminalAck._versionBytes(left);
  final b = FlightTerminalAck._versionBytes(right);
  if (a == null || b == null) return null;
  for (var i = 0; i < a.length; i++) {
    final order = a[i].compareTo(b[i]);
    if (order != 0) return order;
  }
  return 0;
}

bool isNextFlightRowVersion(Object? before, Object? after) {
  final previous = FlightTerminalAck._versionBytes(before);
  final current = FlightTerminalAck._versionBytes(after);
  if (previous == null || current == null) return false;
  var carry = 1;
  for (var index = previous.length - 1; index >= 0; index--) {
    final next = previous[index] + carry;
    if (current[index] != (next & 0xff)) return false;
    carry = next >> 8;
  }
  return carry == 0;
}

typedef SavedFlightWorkAttempt = ({
  String operationId,
  DateTime savedAt,
  String staffMemberId,
  // A verified creation has no preceding server row version.
  String? rowVersion,
});

/// Records current lifecycle evidence from a full flight write response.
/// A full non-terminal response can supersede an existing terminal marker.
/// Incomplete evidence does not change acknowledgement semantics.
/// A storage failure propagates so the caller can keep the frozen request.
Future<void> saveTerminalFlightAck(
  OperationsApi api, {
  required String flightId,
  required Map<String, dynamic> detail,
  String? expectedStationId,
  SavedFlightWorkAttempt? savedWork,
  bool fenceOlderDetails = false,
}) async {
  final evidence = FlightTerminalAck._fromDetail(detail);
  if (evidence == null ||
      evidence.flightId != flightId.toLowerCase() ||
      (expectedStationId != null &&
          evidence.stationId != expectedStationId.toLowerCase())) {
    return;
  }
  await FlightTerminalAcks.of(api)
      ._save(evidence, detail, savedWork, fenceOlderDetails: fenceOlderDetails);
}

class FlightTerminalAck {
  const FlightTerminalAck._({
    required this.flightId,
    required this.stationId,
    required this.rowVersion,
    required this.autoClosed,
    required this.terminalAt,
    required this.visibleFrom,
  });

  final String flightId;
  final String stationId;
  final String rowVersion;
  final bool autoClosed;
  final DateTime? terminalAt;
  final DateTime? visibleFrom;

  bool get _terminal => autoClosed || terminalAt != null;

  bool excludes(DateTime now) =>
      autoClosed ||
      terminalAt?.isBefore(now.subtract(const Duration(hours: 12))) == true ||
      visibleFrom?.isAfter(now) == true;

  static FlightTerminalAck? _fromDetail(Map<String, dynamic> detail) {
    final flightId = _id(detail['id']);
    final stationId = _id(detail['stationId']);
    final version = _version(detail['rowVersion']);
    final sta = _instant(detail['scheduledArrivalUtc']);
    final std = _instant(detail['scheduledDepartureUtc']);
    final arrivals = _records(detail['arrivalSubmissions']);
    final departures = _records(detail['departureSubmissions']);
    final cancellations = _records(detail['cancellationSubmissions']);
    final returns = _records(detail['returnToRamps']);
    final autoClosed = detail['isAutoClosed'];
    final isFlight = detail['isFlight'];
    final zone = detail['stationTimeZoneId'];
    if (flightId == null ||
        stationId == null ||
        version == null ||
        isFlight is! bool ||
        zone is! String ||
        zone.isEmpty ||
        autoClosed is! bool ||
        (isFlight && (sta == null || std == null || std.isBefore(sta))) ||
        arrivals == null ||
        departures == null ||
        cancellations == null ||
        returns == null ||
        detail['hasCancellationSubmission'] != cancellations.isNotEmpty ||
        arrivals.any((record) => _instant(record['ata']) == null) ||
        returns.any(
          (record) =>
              _instant(record['arrivedAtUtc']) == null ||
              record['isOpen'] != (record['departedAtUtc'] == null),
        )) {
      return null;
    }
    final actualTimes = [
      ...departures.map((record) => record['atd']),
      ...cancellations.map((record) => record['canceledAtUtc']),
      ...returns.map((record) => record['departedAtUtc']).nonNulls,
    ];
    DateTime? terminalAt;
    for (final value in actualTimes) {
      final time = _instant(value);
      if (time == null) return null;
      if (terminalAt == null || time.isAfter(terminalAt)) terminalAt = time;
    }
    final open =
        (arrivals.isNotEmpty && departures.isEmpty) ||
        returns.any((report) => report['isOpen'] == true);
    if (!isFlight || open) terminalAt = null;
    return FlightTerminalAck._(
      flightId: flightId,
      stationId: stationId,
      rowVersion: version,
      autoClosed: autoClosed,
      terminalAt: terminalAt,
      visibleFrom: isFlight && !open && terminalAt == null
          ? sta!.subtract(const Duration(hours: 12))
          : null,
    );
  }

  Map<String, Object?> _toJson() => {
    'id': flightId,
    'stationId': stationId,
    'rowVersion': rowVersion,
    'autoClosed': autoClosed,
    'terminalAt': terminalAt?.toIso8601String(),
    'visibleFrom': visibleFrom?.toIso8601String(),
  };

  static FlightTerminalAck? _fromJson(Map<String, dynamic> value) {
    final flightId = _id(value['id']);
    final stationId = _id(value['stationId']);
    final version = _version(value['rowVersion']);
    final autoClosed = value['autoClosed'];
    final terminalAt = _instant(value['terminalAt']);
    final visibleFrom = _instant(value['visibleFrom']);
    if (flightId == null ||
        stationId == null ||
        version == null ||
        autoClosed is! bool ||
        (value['terminalAt'] != null && terminalAt == null) ||
        (value['visibleFrom'] != null && visibleFrom == null)) {
      return null;
    }
    return FlightTerminalAck._(
      flightId: flightId,
      stationId: stationId,
      rowVersion: version,
      autoClosed: autoClosed,
      terminalAt: terminalAt,
      visibleFrom: visibleFrom,
    );
  }

  static String? _id(Object? value) =>
      value is String && value.isNotEmpty ? value.toLowerCase() : null;

  static String? _version(Object? value) =>
      _versionBytes(value) == null ? null : value as String;

  static List<int>? _versionBytes(Object? value) {
    if (value is! String) return null;
    try {
      final bytes = base64Decode(value);
      return bytes.length == 8 &&
              bytes.any((byte) => byte != 0) &&
              base64Encode(bytes) == value
          ? bytes
          : null;
    } on FormatException {
      return null;
    }
  }

  static final _zoneOffset = RegExp(
    r'(Z|[+-]\d\d:\d\d)$',
    caseSensitive: false,
  );

  static DateTime? _instant(Object? value) =>
      value is String && _zoneOffset.hasMatch(value)
      ? DateTime.tryParse(value)?.toUtc()
      : null;

  static List<Map<String, dynamic>>? _records(Object? value) =>
      value is List && value.every((row) => row is Map<String, dynamic>)
      ? value.cast<Map<String, dynamic>>()
      : null;
}

typedef FlightTerminalAckSnapshot = Map<(String, String), FlightTerminalAck>;

typedef _FlightStationScope = ({String generation, String stationId});

_FlightStationScope? _authorizedScope(
  Object? value,
  String flightId, {
  String? stationId,
}) {
  if (value is! Map<String, dynamic>) return null;
  final station = value['stationId'];
  final generation = value['generation'];
  final denied = value['denied'];
  if (value['profileFlightViewDenied'] == true ||
      station is! String ||
      station.isEmpty ||
      stationId != null && station.toLowerCase() != stationId.toLowerCase() ||
      generation is! String ||
      generation.isEmpty ||
      (denied is List && denied.contains(flightId))) {
    return null;
  }
  return (stationId: station, generation: generation);
}

/// A local My Work card records a durable save, without carrying detail access.
class SavedFlightWork {
  const SavedFlightWork._({
    required this.operationId,
    required this.savedAt,
    required this.stationGeneration,
    required this.flightId,
    required this.stationId,
    required this.card,
  });

  final String operationId;
  final DateTime savedAt;
  final String stationGeneration;
  final String flightId;
  final String stationId;
  final Map<String, dynamic>? card;

  SavedFlightWork _retired() => SavedFlightWork._(
    operationId: operationId,
    savedAt: savedAt,
    stationGeneration: stationGeneration,
    flightId: flightId,
    stationId: stationId,
    card: null,
  );

  Map<String, dynamic> _toJson() => {
    'operationId': operationId,
    'savedAt': savedAt.toIso8601String(),
    'stationGeneration': stationGeneration,
    'flightId': flightId,
    'stationId': stationId,
    if (card != null) 'card': card,
  };

  static SavedFlightWork? _fromJson(Map<String, dynamic> value) {
    final operationId = value['operationId'];
    final savedAt = FlightTerminalAck._instant(value['savedAt']);
    final generation = value['stationGeneration'];
    final flightId = FlightTerminalAck._id(value['flightId']);
    final stationId = FlightTerminalAck._id(value['stationId']);
    final card = value['card'];
    if (operationId is! String ||
        operationId.isEmpty ||
        savedAt == null ||
        generation is! String ||
        generation.isEmpty ||
        flightId == null ||
        stationId == null ||
        (card != null &&
            (card is! Map<String, dynamic> ||
                FlightTerminalAck._id(card['id']) != flightId ||
                FlightTerminalAck._id(card['stationId']) != stationId))) {
      return null;
    }
    return SavedFlightWork._(
      operationId: operationId,
      savedAt: savedAt,
      stationGeneration: generation,
      flightId: flightId,
      stationId: stationId,
      card: card == null
          ? null
          : Map.unmodifiable(card as Map<String, dynamic>),
    );
  }

  static SavedFlightWork? _fromAck(
    FlightTerminalAck evidence,
    Map<String, dynamic> detail,
    SavedFlightWorkAttempt attempt,
    _FlightStationScope scope,
  ) {
    if (FlightTerminalAck._id(detail['currentStaffMemberId']) !=
            FlightTerminalAck._id(attempt.staffMemberId) ||
        attempt.staffMemberId.isEmpty) {
      return null;
    }
    final arrivals = FlightTerminalAck._records(detail['arrivalSubmissions'])!;
    final ramps = FlightTerminalAck._records(detail['returnToRamps'])!;
    Map<String, dynamic>? latestRamp;
    var latestSequence = 0;
    for (final ramp in ramps) {
      final sequence = ramp['sequence'];
      if (sequence is int && sequence > latestSequence) {
        latestSequence = sequence;
        latestRamp = ramp;
      }
    }
    final work = _workCounts(ramps.isEmpty ? detail : latestRamp);
    final card = {
      for (final key in [
        'flightNumber',
        'customerId',
        'customerName',
        'customerIataCode',
        'customerLogoVersion',
        'stationTimeZoneId',
        'operationTypeName',
        'aircraftTypeModel',
        'scheduledArrivalUtc',
        'scheduledDepartureUtc',
        'scheduledLocalDate',
        'isFlight',
        'isPerLanding',
        'isAdHocFlight',
        'isMyAdHocFlight',
        'approvalStatus',
      ])
        if (detail[key] case final Object value
            when value is String || value is bool || value is num)
          key: value,
      'id': evidence.flightId,
      'stationId': scope.stationId,
      'stationIataCode': detail['stationIata'],
      'lastInteractionAtUtc': attempt.savedAt.toUtc().toIso8601String(),
      'visibilityPolicyVersion': 1,
      'hasArrivalSubmission': arrivals.isNotEmpty,
      'arrivalAircraftTypeModel': _arrivalAircraft(
        arrivals,
        attempt.staffMemberId.toLowerCase(),
      ),
      'hasDepartureSubmission':
          (detail['departureSubmissions'] as List).isNotEmpty,
      'hasCancellationSubmission': detail['hasCancellationSubmission'],
      'hasOpenReturnToRamp': ramps.any((row) => row['isOpen'] == true),
      'latestReturnToRampSequence': latestRamp?['sequence'],
      if (work != null) 'activeWorkCount': work.active,
      if (work != null) 'completedWorkCount': work.completed,
      'latestDepartureAtUtc': _latest(detail, 'departureSubmissions', 'atd'),
      'latestCancellationAtUtc': _latest(
        detail,
        'cancellationSubmissions',
        'canceledAtUtc',
      ),
      'latestReturnToRampDepartureAtUtc': _latest(
        detail,
        'returnToRamps',
        'departedAtUtc',
      ),
    };
    return SavedFlightWork._(
      operationId: attempt.operationId,
      savedAt: attempt.savedAt.toUtc(),
      stationGeneration: scope.generation,
      flightId: evidence.flightId,
      stationId: evidence.stationId,
      card: evidence.autoClosed ? null : Map.unmodifiable(card),
    );
  }

  static String? _arrivalAircraft(
    List<Map<String, dynamic>> arrivals,
    String staffMemberId,
  ) {
    // Detail already orders arrivals by creation time and canonical ID.
    var bestRank = -1;
    String? aircraft;
    for (final arrival in arrivals) {
      final submitter = arrival['submittedByEmployee'];
      final own =
          submitter is Map<String, dynamic> &&
          FlightTerminalAck._id(submitter['staffMemberId']) == staffMemberId;
      final rank = (own ? 2 : 0) + (arrival['isAccepted'] == true ? 1 : 0);
      if (rank <= bestRank) continue;
      bestRank = rank;
      final model = arrival['aircraftTypeModel'];
      aircraft = model is String ? model : null;
    }
    return aircraft;
  }

  static ({int active, int completed})? _workCounts(
    Map<String, dynamic>? cycle,
  ) {
    final services = FlightTerminalAck._records(cycle?['services']);
    final tasks = FlightTerminalAck._records(cycle?['tasks']);
    if (services == null || tasks == null) return null;
    final work = [...services, ...tasks];
    if (work.any((record) => !record.containsKey('endUtc'))) return null;
    final completed = work.where((record) => record['endUtc'] != null).length;
    return (active: work.length - completed, completed: completed);
  }

  static String? _latest(
    Map<String, dynamic> detail,
    String section,
    String key,
  ) {
    DateTime? latest;
    for (final row in detail[section] as List) {
      final time = FlightTerminalAck._instant(row[key]);
      if (time != null && (latest == null || time.isAfter(latest))) {
        latest = time;
      }
    }
    return latest?.toIso8601String();
  }
}

typedef SavedFlightWorkSnapshot = Map<(String, String), SavedFlightWork>;

/// Evidence remains separate from membership and authorization snapshots.
/// Each network read captures a snapshot so a concurrent ACK can fence it.
class FlightTerminalAcks extends ChangeNotifier {
  FlightTerminalAcks._(this._api);

  static const _cacheKey = 'flight-terminal-acks:1';
  static final _byApi = Expando<FlightTerminalAcks>();

  static FlightTerminalAcks of(OperationsApi api) =>
      _byApi[api] ??= FlightTerminalAcks._(api);

  final OperationsApi _api;
  late final Future<void> ready = _restore();
  Future<void> _writes = Future<void>.value();
  FlightTerminalAckSnapshot _snapshot = const {};
  SavedFlightWorkSnapshot _savedWork = const {};

  FlightTerminalAckSnapshot get snapshot => _snapshot;
  SavedFlightWorkSnapshot get savedWork => _savedWork;

  /// A partial cancellation receipt can change lifecycle evidence only when the
  /// exact authorized precondition and all unchanged fields are available.
  Future<void> saveCancellation({
    required String flightId,
    required String operationId,
    required DateTime savedAt,
    required String attemptedVersion,
    required String acknowledgedVersion,
    String? stationId,
    String? staffMemberId,
    Map<String, dynamic>? submitted,
    String? revertedId,
    List<Map<String, dynamic>>? remaining,
  }) async {
    final id = flightId.toLowerCase();
    // Matching retries can return the aggregate's latest rowversion even if
    // other fields changed. Only consecutive SQL rowversions rule that out.
    if (!isNextFlightRowVersion(attemptedVersion, acknowledgedVersion)) return;
    final scope = _authorizedScope(
      (await _api.cached(flightScopeCacheKey))?.value,
      id,
      stationId: stationId,
    );
    if (scope == null) return;
    for (final baseline in await _cachedDetails(scope.generation, id)) {
      final evidence = FlightTerminalAck._fromDetail(baseline);
      final staff = FlightTerminalAck._id(baseline['currentStaffMemberId']);
      if (evidence == null ||
          evidence.flightId != id ||
          evidence.stationId != scope.stationId.toLowerCase() ||
          evidence.rowVersion != attemptedVersion ||
          staff == null ||
          staffMemberId != null && staff != staffMemberId.toLowerCase()) {
        continue;
      }
      final before = _cancellations(baseline['cancellationSubmissions']);
      if (before == null) continue;
      final List<Map<String, dynamic>> after;
      if (submitted != null) {
        final target = FlightTerminalAck._id(submitted['id']);
        if (target == null ||
            !_cancellationOwner(submitted, staff) ||
            before.entries.any(
              (row) =>
                  _cancellationOwner(row.value, staff) != (row.key == target),
            )) {
          continue;
        }
        after = [
          for (final row in before.entries)
            if (row.key != target) row.value,
          submitted,
        ];
      } else {
        final target = revertedId?.toLowerCase();
        final removed = before[target];
        final retained = _cancellations(remaining);
        if (removed == null ||
            !_cancellationOwner(removed, staff) ||
            retained == null ||
            retained.length != before.length - 1 ||
            !retained.entries.every(
              (row) =>
                  row.key != target &&
                  FlightTerminalAck._instant(row.value['canceledAtUtc']) ==
                      FlightTerminalAck._instant(
                        before[row.key]?['canceledAtUtc'],
                      ),
            )) {
          continue;
        }
        after = retained.values.toList();
      }
      final merged = {
        ...baseline,
        'rowVersion': acknowledgedVersion,
        'hasCancellationSubmission': after.isNotEmpty,
        'cancellationSubmissions': after,
      };
      final updated = FlightTerminalAck._fromDetail(merged);
      if (updated == null) continue;
      await _save(updated, merged, (
        operationId: operationId,
        savedAt: savedAt,
        staffMemberId: staff,
        rowVersion: attemptedVersion,
      ), requiredScope: scope);
      return;
    }
  }

  static Map<String, Map<String, dynamic>>? _cancellations(Object? value) {
    final rows = FlightTerminalAck._records(value);
    if (rows == null) return null;
    final byId = <String, Map<String, dynamic>>{};
    for (final row in rows) {
      final id = FlightTerminalAck._id(row['id']);
      if (id == null ||
          byId.containsKey(id) ||
          FlightTerminalAck._instant(row['canceledAtUtc']) == null) {
        return null;
      }
      byId[id] = row;
    }
    return byId;
  }

  static bool _cancellationOwner(Map<String, dynamic> report, String staff) {
    final submitter = report['submittedByEmployee'];
    return submitter is Map<String, dynamic> &&
        FlightTerminalAck._id(submitter['staffMemberId']) == staff;
  }

  Future<void> _restore() async {
    final stored = (await _api.cached(_cacheKey))?.value;
    final lifecycle = stored is Map ? stored['lifecycle'] : stored;
    final entries = lifecycle is List
        ? lifecycle
              .whereType<Map<String, dynamic>>()
              .map(FlightTerminalAck._fromJson)
              .nonNulls
        : const <FlightTerminalAck>[];
    _snapshot = Map.unmodifiable({
      for (final entry in entries) (entry.flightId, entry.stationId): entry,
    });
    final work = stored is Map ? stored['savedWork'] : null;
    if (work is List) {
      _savedWork = Map.unmodifiable({
        for (final entry
            in work
                .whereType<Map<String, dynamic>>()
                .map(SavedFlightWork._fromJson)
                .nonNulls)
          (entry.flightId, entry.stationId): entry,
      });
    }
  }

  Future<void> _save(
    FlightTerminalAck evidence,
    Map<String, dynamic> detail,
    SavedFlightWorkAttempt? attempt, {
    _FlightStationScope? requiredScope,
    bool fenceOlderDetails = false,
  }) => _write(() async {
    final key = (evidence.flightId, evidence.stationId);
    final previous = _snapshot[key];
    if (previous != null &&
        (compareFlightRowVersions(evidence.rowVersion, previous.rowVersion) ??
                0) <
            0) {
      return;
    }
    Future<_FlightStationScope?> readScope() async => _authorizedScope(
      (await _api.cached(flightScopeCacheKey))?.value,
      evidence.flightId,
      stationId: evidence.stationId,
    );
    var scope = await readScope();
    if (requiredScope != null && scope != requiredScope) return;
    var observed = scope == null
        ? null
        : await _newerAuthorizedDetail(evidence, detail, scope.generation);
    if (scope != null && scope != await readScope()) {
      if (requiredScope != null) return;
      scope = null;
      observed = null;
    }
    final current = observed?.evidence ?? evidence;
    final currentDetail = observed?.detail ?? detail;
    final lifecycle =
        previous?.rowVersion != current.rowVersion &&
            (previous != null ||
                current._terminal ||
                fenceOlderDetails && scope != null)
        ? {..._snapshot, key: current}
        : _snapshot;
    var savedWork = _savedWork;
    final previousWork = _savedWork[key];
    // One durable Save can complete more than one write. Advancing from its
    // preceding acknowledgment can update the card without logging it again.
    final advancesSameSave =
        attempt != null &&
        previousWork != null &&
        previousWork.operationId == attempt.operationId &&
        previousWork.stationGeneration == scope?.generation &&
        previousWork.savedAt == attempt.savedAt &&
        attempt.rowVersion != null &&
        attempt.rowVersion == previous?.rowVersion;
    if (scope != null &&
        attempt != null &&
        evidence.rowVersion != attempt.rowVersion &&
        (advancesSameSave ||
            attempt.operationId != previousWork?.operationId &&
                (previousWork == null ||
                    attempt.savedAt.isAfter(previousWork.savedAt)))) {
      final member = SavedFlightWork._fromAck(
        current,
        currentDetail,
        attempt,
        scope,
      );
      if (member != null) savedWork = {..._savedWork, key: member};
    }
    await _publish(lifecycle, savedWork);
  });

  Future<({FlightTerminalAck evidence, Map<String, dynamic> detail})?>
  _newerAuthorizedDetail(
    FlightTerminalAck evidence,
    Map<String, dynamic> receipt,
    String generation,
  ) async {
    final staff = FlightTerminalAck._id(receipt['currentStaffMemberId']);
    if (staff == null) return null;
    ({FlightTerminalAck evidence, Map<String, dynamic> detail})? newest;
    for (final value in await _cachedDetails(generation, evidence.flightId)) {
      if (FlightTerminalAck._id(value['currentStaffMemberId']) != staff) {
        continue;
      }
      final observation = FlightTerminalAck._fromDetail(value);
      if (observation != null &&
          observation.flightId == evidence.flightId &&
          observation.stationId == evidence.stationId &&
          (compareFlightRowVersions(
                    observation.rowVersion,
                    newest?.evidence.rowVersion ?? evidence.rowVersion,
                  ) ??
                  0) >
              0) {
        newest = (evidence: observation, detail: value);
      }
    }
    return newest;
  }

  Future<Iterable<Map<String, dynamic>>> _cachedDetails(
    String generation,
    String id,
  ) async {
    final [live, complete] = await Future.wait([
      _api.cached(flightDetailCacheKey(generation, id)),
      _api.cached(flightCompleteCacheKey(generation)),
    ]);
    final preparedReceipt = complete?.value;
    Object? prepared;
    if (preparedReceipt
        case {
          flightPreparedDetailsSlot: final int slot,
          flightPreparedDetailsRevision: final String revision,
        }
        when slot == 0 || slot == 1) {
      final batch = await readFlightPreparedDetails(
        _api,
        generation,
        slot,
        revision,
      );
      prepared = (batch?.value as Map<String, dynamic>?)?[id];
    }
    return [live?.value, prepared].whereType<Map<String, dynamic>>();
  }

  /// Only records present when the authoritative read started can be retired.
  Future<void> retireSavedWork(
    String stationGeneration,
    SavedFlightWorkSnapshot observed, {
    Set<String>? flightIds,
  }) => _write(() async {
    final keys = observed.keys.where((key) {
      final entry = observed[key]!;
      return entry.stationGeneration == stationGeneration &&
          entry.card != null &&
          identical(entry, _savedWork[key]) &&
          (flightIds == null || flightIds.contains(entry.flightId));
    }).toList();
    if (keys.isEmpty) return;
    await _publish(_snapshot, {
      ..._savedWork,
      for (final key in keys) key: _savedWork[key]!._retired(),
    });
  });

  Future<void> _publish(
    FlightTerminalAckSnapshot lifecycle,
    SavedFlightWorkSnapshot savedWork,
  ) async {
    if (identical(lifecycle, _snapshot) && identical(savedWork, _savedWork)) {
      return;
    }
    await _api.cache(_cacheKey, {
      'lifecycle': [for (final entry in lifecycle.values) entry._toJson()],
      'savedWork': [for (final entry in savedWork.values) entry._toJson()],
    });
    if (!identical(lifecycle, _snapshot)) {
      _snapshot = Map.unmodifiable(lifecycle);
    }
    if (!identical(savedWork, _savedWork)) {
      _savedWork = Map.unmodifiable(savedWork);
    }
    notifyListeners();
  }

  Future<void> _write(Future<void> Function() operation) {
    final write = _writes.then((_) async {
      await ready;
      await operation();
    });
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }
}
