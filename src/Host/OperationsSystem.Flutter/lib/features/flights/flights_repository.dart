import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../data/catalogs.dart';
import '../../data/flight_lifecycle_ack.dart';
import '../../data/operations_api.dart';
import '../../data/operations_queue.dart';
import '../../data/session.dart';
import 'flight_media.dart';
import 'flight_visibility.dart';

enum FlightFeed {
  scheduled('Scheduled', 'MyFlights'),
  perLanding('Per Landing', 'PerLanding'),
  adHoc('AdHoc', 'AdHoc'),
  nonFlights('Non-Flights', 'NonFlights'),
  shared('Shared Flights'),
  search('Search'),
  myWork('My Work');

  const FlightFeed(this.label, [this.category]);
  final String label;
  final String? category;
}

class FlightPage {
  const FlightPage(this.items, {required this.hasNext, this.fromCache = false});

  final List<FlightData> items;
  final bool hasNext;
  final bool fromCache;
}

class FlightRead {
  const FlightRead(this.data, {this.fromCache = false});

  final FlightData data;
  final bool fromCache;
}

class FlightPreparationStatus {
  const FlightPreparationStatus._({
    this.preparedAt,
    this.duration,
    this.counts = const {},
    this.registerCount,
  });

  final DateTime? preparedAt;
  final Duration? duration;
  final Map<FlightFeed, int> counts;
  final int? registerCount;

  bool get isReady =>
      preparedAt != null && counts.length == FlightFeed.values.length;
}

const flightsPath = '/api/v1/operations/flights/mobile';
const _scopeKey = flightScopeCacheKey;
const _preparationDurationKey = 'preparationMicroseconds';
const _observedFlightAck = '_observedFlightAck';
const _searchReadOrder = '_searchReadOrder';

class FlightsRepository {
  FlightsRepository(this.api, {DateTime Function()? now})
    : _now = now ?? DateTime.now,
      _terminalAcks = FlightTerminalAcks.of(api) {
    _terminalAcks.addListener(_changed);
  }

  final OperationsApi api;
  final DateTime Function() _now;
  final FlightTerminalAcks _terminalAcks;
  final ValueNotifier<int> cacheRevision = ValueNotifier(0);
  final Map<String, Future<Uint8List?>> _logos = {};
  final Map<String, int> _detailTickets = {};
  final Map<String, int> _historyPageTickets = {};
  final Map<String, int> _searchPageTickets = {};
  final Map<String, int> _searchFlightTickets = {};
  final _searchReadEpoch = DateTime.now().microsecondsSinceEpoch;
  late final Future<void> _initialScope = _restoreScope();
  Future<void> _scopeWrites = Future.value();
  Future<void>? _sync;
  ({String key, Future<CachedResponse?> response})? _preparedDetails;
  String? _station;
  String? _generation;
  bool _profileFlightViewDenied = false;
  bool _savedProfileFlightViewDenied = false;
  Set<String> _denied = {};
  DateTime? _asOf;
  int _ticket = 0;
  int _scopeTicket = 0;
  int _scopeFence = 0;
  int _latestHistoryPageTicket = 0;
  int _historySnapshotTicket = 0;
  bool _disposed = false;

  String? get stationId => _station;

  /// Identifies the station scope that feed pages may be combined within.
  /// Returning to a previous station creates a new generation.
  String? get stationGeneration => _generation;

  bool get isFlightViewDenied => _profileFlightViewDenied;

  /// Applies the current account profile's explicit Flights view permission.
  Future<void> applyProfileFlightViewPermission({required bool allowed}) async {
    await _initialScope;
    if (_disposed || !api.isActive) return;
    final denied = !allowed;
    if (_profileFlightViewDenied == denied) {
      if (_savedProfileFlightViewDenied != denied) await _saveScope();
      return;
    }
    _profileFlightViewDenied = denied;
    if (denied) {
      _sync = null;
      await _revokeScope(++_ticket, profileChanged: true);
    } else {
      _changed();
      await _saveScope();
    }
  }

  void dispose() {
    _disposed = true;
    _terminalAcks.removeListener(_changed);
    _logos.clear();
    _preparedDetails = null;
    cacheRevision.dispose();
  }

  void _changed() {
    if (!_disposed) cacheRevision.value++;
  }

  Future<void> _restoreScope() async {
    final stored = (await api.cached(_scopeKey))?.value;
    await _terminalAcks.ready;
    if (stored is! FlightData) return;
    _profileFlightViewDenied = stored['profileFlightViewDenied'] == true;
    _savedProfileFlightViewDenied = _profileFlightViewDenied;
    if (_profileFlightViewDenied) {
      _changed();
      return;
    }
    _station = stored['stationId'] as String?;
    _generation = stored['generation'] as String?;
    _asOf = flightInstant(stored['asOfUtc']);
    _denied = (stored['denied'] as List?)?.whereType<String>().toSet() ?? {};
  }

  Future<void> _saveScope() {
    final profileFlightViewDenied = _profileFlightViewDenied;
    final value = {
      'stationId': _station,
      'generation': _generation,
      'asOfUtc': _asOf?.toIso8601String(),
      'denied': _denied.toList(),
      if (profileFlightViewDenied) 'profileFlightViewDenied': true,
    };
    final write = _scopeWrites.then((_) async {
      await api.cache(_scopeKey, value);
      _savedProfileFlightViewDenied = profileFlightViewDenied;
    });
    _scopeWrites = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return write;
  }

  Future<void> _saveDetailRevocations(
    String scope,
    int ticket,
    Iterable<String> revoked,
  ) async {
    final observedWork = _terminalAcks.savedWork;
    await _saveScope();
    if (revoked.isNotEmpty && _generation == scope) _changed();
    for (final id in revoked) {
      if (_generation == scope && _detailTickets[id] == ticket) {
        await api.removeCached(flightDetailCacheKey(scope, id));
      }
    }
    if (revoked.isNotEmpty) {
      await _terminalAcks.retireSavedWork(
        scope,
        observedWork,
        flightIds: revoked.toSet(),
      );
    }
  }

  Future<String> _acceptScope(FlightData page, int ticket) async {
    _requireProfileFlightView();
    final station = page['stationId'];
    final asOf = flightInstant(page['asOfUtc']);
    if (station is! String ||
        station.isEmpty ||
        asOf == null ||
        flightInstant(page['windowStartUtc']) !=
            asOf.subtract(const Duration(hours: 12)) ||
        flightInstant(page['windowEndUtc']) !=
            asOf.add(const Duration(hours: 12))) {
      throw const OperationsException(
        'Flight data did not identify a valid station and time window.',
      );
    }

    if (ticket < _scopeFence ||
        ticket < _scopeTicket && (_station != station || _generation == null)) {
      throw const OperationsException(
        'Station access changed. Refresh to continue.',
      );
    }
    if (_station != station || _generation == null) {
      if (_asOf != null && asOf.isBefore(_asOf!)) {
        throw const OperationsException(
          'Station access changed. Refresh to continue.',
        );
      }
      final hadScope = _station != null;
      if (hadScope) _scopeFence = ticket;
      _station = station;
      _generation = DateTime.now().microsecondsSinceEpoch.toString();
      _preparedDetails = null;
      _denied = {};
      _detailTickets.clear();
      _historyPageTickets.clear();
      _latestHistoryPageTicket = _historySnapshotTicket = 0;
      _searchPageTickets.clear();
      _searchFlightTickets.clear();
      _logos.clear();
      _asOf = asOf;
      _scopeTicket = ticket;
      await _saveScope();
      _changed();
    } else if (ticket > _scopeTicket) {
      _scopeTicket = ticket;
      _asOf = asOf;
    }
    final accepted = _generation;
    if (accepted == null || _station != station || ticket < _scopeFence) {
      throw const OperationsException(
        'Station access changed. Refresh to continue.',
      );
    }
    return accepted;
  }

  Future<void> _revokeScope(int ticket, {bool profileChanged = false}) async {
    if (ticket < _scopeTicket) return;
    _scopeTicket = ticket;
    _scopeFence = ticket;
    if (_station == null && _generation == null && !profileChanged) return;
    _station = null;
    _generation = null;
    _preparedDetails = null;
    _asOf = null;
    _denied = {};
    _detailTickets.clear();
    _historyPageTickets.clear();
    _latestHistoryPageTicket = _historySnapshotTicket = 0;
    _searchPageTickets.clear();
    _searchFlightTickets.clear();
    _logos.clear();
    _changed();
    await _saveScope();
  }

  void _requireProfileFlightView() {
    if (_profileFlightViewDenied) {
      throw const OperationsException(
        'You do not have permission to view flights.',
        statusCode: 403,
      );
    }
  }

  String _pageKey(String scope, FlightFeed feed, int page, String search) =>
      'flights-page:$scope:${feed.name}:$page:$search';

  Future<CachedResponse?> _readPreparedDetails(
    String scope,
    FlightData receipt,
  ) async {
    final slot = receipt[flightPreparedDetailsSlot];
    final revision = receipt[flightPreparedDetailsRevision];
    if (slot is! int || (slot != 0 && slot != 1) || revision is! String) {
      return null;
    }
    final key = '$scope:$slot:$revision';
    final memoized = _preparedDetails;
    if (memoized != null && memoized.key == key) return memoized.response;
    final response = readFlightPreparedDetails(api, scope, slot, revision);
    _preparedDetails = (key: key, response: response);
    final result = await response;
    if (result == null && _preparedDetails?.key == key) _preparedDetails = null;
    return result;
  }

  String _scheduledKey(String scope) => 'flights-scheduled:$scope';

  /// Reports the last published offline preparation for this account and station.
  /// The counts apply today's visibility rules to that snapshot, excluding
  /// denied and expired rows and newer, incomplete downloads.
  Future<FlightPreparationStatus> preparationStatus() async {
    const unavailable = FlightPreparationStatus._();
    if (_disposed || !api.isActive) return unavailable;
    try {
      await _initialScope;
      final scope = _generation;
      final station = _station;
      if (scope == null || station == null || _disposed || !api.isActive) {
        return unavailable;
      }

      final snapshot = await api.cached(flightCompleteCacheKey(scope));
      final stored = snapshot?.value;
      if (_generation != scope ||
          _disposed ||
          !api.isActive ||
          stored is! FlightData) {
        return unavailable;
      }

      if (stored.containsKey(flightPreparedDetailsRevision)) {
        final details = await _readPreparedDetails(scope, stored);
        if (details == null ||
            _generation != scope ||
            _disposed ||
            !api.isActive) {
          return unavailable;
        }
      }
      final counts = <FlightFeed, int>{};
      final registerIds = <String>{};
      var registerFeeds = 0;
      for (final feed in FlightFeed.values) {
        final entries = stored[feed.name];
        if (entries is! List) continue;
        final visibleIds = <String>[];
        var valid = true;
        for (final entry in entries) {
          final flight = entry is FlightData ? _itemFlight(feed, entry) : null;
          final id = flight?['id'];
          if (flight == null ||
              flight['stationId'] != station ||
              id is! String) {
            valid = false;
            break;
          }
          if (_visibleInFeed(feed, flight)) visibleIds.add(id.toLowerCase());
        }
        if (!valid) continue;
        counts[feed] = visibleIds.length;
        if (feed.category != null) {
          registerFeeds++;
          registerIds.addAll(visibleIds);
        }
      }
      if (counts.isEmpty) return unavailable;
      final elapsed = stored[_preparationDurationKey];
      return FlightPreparationStatus._(
        preparedAt: snapshot!.savedAt,
        duration: elapsed is int && elapsed >= 0
            ? Duration(microseconds: elapsed)
            : null,
        counts: Map.unmodifiable(counts),
        registerCount:
            registerFeeds ==
                FlightFeed.values.where((feed) => feed.category != null).length
            ? registerIds.length
            : null,
      );
    } on OperationsException {
      if (_disposed || !api.isActive) return unavailable;
      rethrow;
    }
  }

  Future<FlightPage?> cachedPage(
    FlightFeed feed,
    int page,
    String search,
  ) async {
    await _initialScope;
    final scope = _generation;
    if (scope == null) return null;
    final complete = await api.cached(flightCompleteCacheKey(scope));
    final storedPage = feed == FlightFeed.shared
        ? null
        : await api.cached(_pageKey(scope, feed, page, search));
    if (_generation != scope) return null;
    if (storedPage != null &&
        storedPage.value is FlightData &&
        _preferSavedPage(feed, storedPage, complete)) {
      return _visiblePage(
        storedPage.value as FlightData,
        feed,
        fromCache: true,
      );
    }
    final snapshot = complete?.value;
    final scheduled = feed == FlightFeed.scheduled
        ? await api.cached(_scheduledKey(scope))
        : null;
    if (_generation != scope) return null;
    final available =
        scheduled != null &&
            (complete == null || scheduled.savedAt.isAfter(complete.savedAt))
        ? scheduled.value
        : snapshot is FlightData
        ? snapshot[feed.name]
        : null;
    if (available is! List) return null;
    final all = flightRecords(available).where((item) {
      final flight = _itemFlight(feed, item);
      return flight != null &&
          _visibleInFeed(feed, flight) &&
          _matches(feed, flight, search);
    }).toList();
    final start = (page - 1) * 20;
    return FlightPage(
      all.skip(start).take(20).toList(),
      hasNext: all.length > start + 20,
      fromCache: true,
    );
  }

  static bool _preferSavedPage(
    FlightFeed feed,
    CachedResponse page,
    CachedResponse? complete,
  ) {
    if (complete == null) return true;
    if (feed == FlightFeed.search) {
      if ((page.value, complete.value)
          case (
            {_searchReadOrder: [int pageEpoch, int pageTicket]},
            {_searchReadOrder: [int syncEpoch, int syncTicket]},
          )
          when pageEpoch == syncEpoch) {
        // Network reads can finish out of order even when their disk writes do not.
        return pageTicket > syncTicket;
      }
    }
    return page.savedAt.isAfter(complete.savedAt);
  }

  Future<FlightPage> page(FlightFeed feed, int page, String search) async {
    await _initialScope;
    final ticket = ++_ticket;
    final observed = _terminalAcks.snapshot;
    final observedWork = _terminalAcks.savedWork;
    final response = await _requestPage(feed, page, search, ticket: ticket);
    final data = _tracksTerminalAcks(feed)
        ? {
            ...response,
            'items': [
              for (final row in flightRecords(response['items']))
                _stampFeedRead(feed, row, observed),
            ],
          }
        : response;
    final generation = await _acceptScope(data, ticket);
    final pageKey = _pageKey(generation, feed, page, search);
    if (feed == FlightFeed.myWork) {
      if (identical(observed, _terminalAcks.snapshot) &&
          ticket >= _historySnapshotTicket &&
          ticket >= (_historyPageTickets[pageKey] ?? 0)) {
        _historyPageTickets[pageKey] = ticket;
        if (ticket > _latestHistoryPageTicket) {
          _latestHistoryPageTicket = ticket;
        }
        await api.cache(pageKey, data);
        if (page == 1 &&
            search.trim().isEmpty &&
            _generation == generation &&
            _latestHistoryPageTicket == ticket &&
            _completeHistoryPage(data)) {
          await _terminalAcks.retireSavedWork(generation, observedWork);
        }
      }
    } else if (feed == FlightFeed.search) {
      if (identical(observed, _terminalAcks.snapshot) &&
          ticket >= (_searchPageTickets[pageKey] ?? 0)) {
        _searchPageTickets[pageKey] = ticket;
        for (final flight in visibleRows(feed, flightRecords(data['items']))) {
          final id = (flight['id'] as String).toLowerCase();
          if (ticket > (_searchFlightTickets[id] ?? 0)) {
            _searchFlightTickets[id] = ticket;
          }
        }
        await api.cache(pageKey, {
          ...data,
          _searchReadOrder: [_searchReadEpoch, ticket],
        });
      }
    } else if (feed != FlightFeed.shared) {
      await api.cache(pageKey, data);
    }
    if (_generation != generation) {
      throw const OperationsException(
        'Station access changed. Refresh to continue.',
      );
    }
    return _visiblePage(data, feed, fromCache: false);
  }

  bool _completeHistoryPage(FlightData data) {
    final items = data['items'] as List;
    final ids = <String>{};
    return data['hasNextPage'] == false &&
        data['totalCount'] == items.length &&
        items.every(
          (item) =>
              item is FlightData &&
              item['stationId'] == _station &&
              item['id'] is String &&
              (item['id'] as String).isNotEmpty &&
              ids.add((item['id'] as String).toLowerCase()),
        );
  }

  Future<FlightData> _requestPage(
    FlightFeed feed,
    int page,
    String search, {
    required int ticket,
    int pageSize = 20,
    bool offlineIndex = false,
  }) async {
    _requireProfileFlightView();
    try {
      final path = switch (feed) {
        FlightFeed.search =>
          offlineIndex ? '$flightsPath/search/offline' : '$flightsPath/search',
        FlightFeed.shared => '$flightsPath/shares',
        FlightFeed.myWork => '$flightsPath/history',
        _ => flightsPath,
      };
      final data = await api.read(
        path,
        query: {
          'page': '$page',
          'pageSize': '$pageSize',
          'category': ?feed.category,
          if (feed == FlightFeed.shared) 'direction': 'all',
          if (feed == FlightFeed.search && !offlineIndex) ...{
            'browse': 'true',
            'flightNumber': search,
          } else if (search.isNotEmpty)
            'search': search,
        },
      );
      if (data is FlightData &&
          data['items'] is List &&
          data['page'] == page &&
          data['hasNextPage'] is bool &&
          data['totalCount'] is int) {
        return data;
      }
      throw const OperationsException(
        'The flight list response could not be read. Try again.',
      );
    } on OperationsException catch (error) {
      if (error.statusCode == 401 || error.statusCode == 403) {
        await _revokeScope(ticket);
      }
      rethrow;
    }
  }

  FlightPage _visiblePage(
    FlightData page,
    FlightFeed feed, {
    required bool fromCache,
  }) {
    return FlightPage(
      visibleRows(feed, flightRecords(page['items'])),
      hasNext: page['hasNextPage'] == true,
      fromCache: fromCache,
    );
  }

  FlightData? _itemFlight(FlightFeed feed, FlightData item) {
    if (feed != FlightFeed.shared) return item;
    final flight = item['flight'];
    return flight is FlightData ? flight : null;
  }

  bool _visible(FlightData flight, {bool detail = false}) {
    final id = flight['id'];
    return _station != null &&
        flight['stationId'] == _station &&
        id is String &&
        !_denied.contains(id.toLowerCase()) &&
        isFlightVisible(flight, _now(), detail: detail);
  }

  static FlightTerminalAck? _ackFor(
    FlightData flight,
    FlightTerminalAckSnapshot snapshot,
  ) {
    final id = flight['id'];
    final station = flight['stationId'];
    if (id is! String || station is! String) return null;
    return snapshot[(id.toLowerCase(), station.toLowerCase())];
  }

  static FlightData _stampRead(
    FlightData flight,
    FlightTerminalAckSnapshot observed,
  ) {
    final ack = _ackFor(flight, observed);
    if (ack == null) return flight;
    return {...flight, _observedFlightAck: ack.rowVersion};
  }

  static bool _tracksTerminalAcks(FlightFeed feed) =>
      feed == FlightFeed.myWork ||
      feed == FlightFeed.shared ||
      feed == FlightFeed.search;

  FlightData _stampFeedRead(
    FlightFeed feed,
    FlightData item,
    FlightTerminalAckSnapshot observed,
  ) {
    final flight = _itemFlight(feed, item);
    if (flight == null) return item;
    final stamped = _stampRead(flight, observed);
    if (identical(stamped, flight)) return item;
    return feed == FlightFeed.shared ? {...item, 'flight': stamped} : stamped;
  }

  bool _terminalAckChanged(String id, FlightTerminalAckSnapshot observed) {
    final station = _station;
    if (station == null) return false;
    final key = (id.toLowerCase(), station.toLowerCase());
    return observed[key]?.rowVersion != _terminalAcks.snapshot[key]?.rowVersion;
  }

  bool _savedWorkChanged(String id, SavedFlightWorkSnapshot observed) {
    final station = _station;
    if (station == null) return false;
    final key = (id.toLowerCase(), station.toLowerCase());
    return observed[key]?.operationId !=
        _terminalAcks.savedWork[key]?.operationId;
  }

  bool _visibleInFeed(FlightFeed feed, FlightData flight) {
    if (!_visible(flight)) return false;
    if (!_tracksTerminalAcks(feed)) return true;
    final ack = _ackFor(flight, _terminalAcks.snapshot);
    return ack == null ||
        flight[_observedFlightAck] == ack.rowVersion ||
        !ack.excludes(_now());
  }

  bool _matchesDetailAck(FlightData flight) {
    final ack = _ackFor(flight, _terminalAcks.snapshot);
    if (ack == null) return true;
    final version = flight['rowVersion'];
    if (version is! String || version.isEmpty) return false;
    if (version == ack.rowVersion) return !ack.excludes(_now());
    final order = compareFlightRowVersions(version, ack.rowVersion);
    if (order != null) return order > 0;
    // Opaque versions still need a read that observed this ACK.
    return flight[_observedFlightAck] == ack.rowVersion;
  }

  bool canReadCachedDetail(FlightData flight) =>
      _visible(flight, detail: true) && _matchesDetailAck(flight);

  List<FlightData> savedMyWork(String search) {
    final scope = _generation;
    if (scope == null || _disposed || !api.isActive) return const [];
    return [
      for (final entry in _terminalAcks.savedWork.values)
        if (entry.card case final FlightData card
            when entry.stationGeneration == scope &&
                _visibleInFeed(FlightFeed.myWork, card) &&
                _matches(FlightFeed.myWork, card, search))
          card,
    ];
  }

  Future<FlightData?> pendingAdHoc(
    QueuedOperation entry,
    FlightData? body,
  ) async {
    final id = entry.flightId;
    final expected = entry.expectedStationId;
    final customerId = body?['customerId'];
    final isCreation =
        entry.method == 'PUT' && entry.path == '$flightsPath/adhoc/$id';
    final registered =
        entry.adHocPlanningPublished || entry.adHocAmendmentMaterialized;
    if (id == null ||
        expected == null ||
        customerId is! String ||
        !(isCreation || registered)) {
      return null;
    }
    await _initialScope;
    final scope = _generation;
    if (scope == null || _station?.toLowerCase() != expected.toLowerCase()) {
      return null;
    }
    final station = (await api.cached('$flightsPath/adhoc/context'))?.value;
    if (station is! FlightData ||
        (!registered && station['canCreate'] != true) ||
        (station['stationId'] as String?)?.toLowerCase() !=
            expected.toLowerCase()) {
      return null;
    }
    final options = await Catalogs.availableOptions(
      api,
      SharedCatalog.customers,
    );
    final customer = options
        .where(
          (row) =>
              (row['id'] as String?)?.toLowerCase() == customerId.toLowerCase(),
        )
        .firstOrNull;
    final flight = <String, dynamic>{
      ...body!,
      'id': id,
      'stationId': expected,
      'stationIataCode': station['stationIata'],
      'stationName': station['stationName'],
      'stationTimeZoneId': station['stationTimeZoneId'],
      for (final field in [
        'currentStaffMemberId',
        'canSaveArrival',
        'canSaveDeparture',
        'canSaveServices',
        'canSaveTasks',
        'allowedServiceIds',
        'canSaveFlightResources',
      ])
        field: station[field],
      'customerName': customer?['name'],
      'customerIataCode': customer?['iataCode'],
      'isAdHocFlight': true,
      'isMyAdHocFlight': true,
      'hasArrivalSubmission': false,
      'hasDepartureSubmission': false,
      'hasCancellationSubmission': false,
      'hasOpenReturnToRamp': false,
      'visibilityPolicyVersion': 1,
      'lastInteractionAtUtc': entry.createdAt.toIso8601String(),
      'localOnly': true,
    };
    return _generation == scope &&
            visiblePendingAdHoc(FlightFeed.myWork, flight, '')
        ? flight
        : null;
  }

  bool visiblePendingAdHoc(FlightFeed feed, FlightData card, String search) {
    final station = card['stationId'];
    final id = card['id'];
    if (!api.isActive ||
        _station == null ||
        station is! String ||
        _station!.toLowerCase() != station.toLowerCase() ||
        id is! String ||
        _denied.contains(id.toLowerCase()) ||
        card['localOnly'] != true) {
      return false;
    }
    final supportedFeed =
        feed == FlightFeed.myWork ||
        feed ==
            (card['isFlight'] == false
                ? FlightFeed.nonFlights
                : FlightFeed.adHoc);
    return supportedFeed &&
        isFlightVisible(card, _now()) &&
        _matches(feed, card, search);
  }

  List<FlightData> visibleRows(FlightFeed feed, List<FlightData> items) =>
      items.where((item) {
        final flight = _itemFlight(feed, item);
        return flight != null && _visibleInFeed(feed, flight);
      }).toList();

  bool _matches(FlightFeed feed, FlightData flight, String search) {
    final term = search.toLowerCase().trim();
    if (term.isEmpty) return true;
    final number = (flight['flightNumber'] as String? ?? '').toLowerCase();
    if (feed == FlightFeed.search) return number.contains(term);
    final iata = (flight['customerIataCode'] as String? ?? '').toLowerCase();
    final customer = (flight['customerName'] as String? ?? '').toLowerCase();
    return number.contains(term) ||
        customer.contains(term) ||
        flight['id'].toString().toLowerCase() == term ||
        iata.isNotEmpty &&
            number.isNotEmpty &&
            ('$iata-$number'.contains(term) ||
                '$iata$number'.contains(term.replaceAll(RegExp(r'[\s-]'), '')));
  }

  Future<bool> scheduledContains(String id) async {
    await _initialScope;
    final scope = _generation;
    if (scope == null) return false;
    final result = (await api.cached(_scheduledKey(scope)))?.value;
    return _generation == scope &&
        result is List &&
        flightRecords(result).any(
          (flight) =>
              (flight['id'] as String?)?.toLowerCase() == id.toLowerCase() &&
              _visible(flight),
        );
  }

  Future<FlightRead?> cachedDetail(String id) async {
    await _initialScope;
    final scope = _generation;
    if (scope == null) return null;
    final key = id.toLowerCase();
    final [live, complete] = await Future.wait([
      api.cached(flightDetailCacheKey(scope, key)),
      api.cached(flightCompleteCacheKey(scope)),
    ]);
    final receipt = complete?.value;
    final prepared = receipt is FlightData
        ? await _readPreparedDetails(scope, receipt)
        : null;
    if (_generation != scope || _disposed || !api.isActive) return null;
    final downloaded = (prepared?.value as FlightData?)?[key];
    final value =
        downloaded != null &&
            (live == null || !live.savedAt.isAfter(prepared!.savedAt))
        ? downloaded
        : live?.value;
    if (value is! FlightData || !canReadCachedDetail(value)) return null;
    return FlightRead(value, fromCache: true);
  }

  Future<FlightRead> detail(String id) async {
    await _initialScope;
    _requireProfileFlightView();
    final key = id.toLowerCase();
    final scope = _generation;
    final observed = _terminalAcks.snapshot;
    final ticket = ++_ticket;
    _detailTickets[key] = ticket;
    try {
      final result = await api.read('$flightsPath/$id');
      if (result is! FlightData ||
          (result['id'] as String?)?.toLowerCase() != key ||
          !isFlightVisible(result, _now(), detail: true)) {
        throw const OperationsException(
          'Flight details are unavailable.',
          statusCode: 404,
        );
      }
      if (scope != _generation ||
          _detailTickets[key] != ticket ||
          (_station != null && result['stationId'] != _station)) {
        throw const OperationsException(
          'Station access changed. Refresh to continue.',
        );
      }
      final confirmed = _stampRead(result, observed);
      void requireCurrentDetail() {
        if (scope != _generation ||
            _detailTickets[key] != ticket ||
            !_matchesDetailAck(confirmed)) {
          throw const OperationsException(
            'This flight changed. Refresh its details to continue.',
          );
        }
      }

      requireCurrentDetail();
      if (scope != null) {
        await api.cache(flightDetailCacheKey(scope, key), confirmed);
      }
      requireCurrentDetail();
      if (_denied.remove(key)) await _saveScope();
      requireCurrentDetail();
      return FlightRead(confirmed);
    } on OperationsException catch (error) {
      if (error.statusCode == 401) {
        await _revokeScope(ticket);
      } else if ((error.statusCode == 403 || error.statusCode == 404) &&
          scope != null &&
          _generation == scope &&
          _detailTickets[key] == ticket &&
          (error.statusCode == 403 || !_terminalAckChanged(key, observed))) {
        _denied.add(key);
        await _saveDetailRevocations(scope, ticket, [key]);
      }
      rethrow;
    }
  }

  Future<void> synchronize() async {
    await _initialScope;
    _requireProfileFlightView();
    final active = _sync;
    if (active != null) return active;
    final running = _synchronize();
    _sync = running;
    try {
      await running;
    } finally {
      if (identical(_sync, running)) _sync = null;
    }
  }

  Future<void> _synchronize() async {
    final syncObserved = _terminalAcks.snapshot;
    final syncWorkObserved = _terminalAcks.savedWork;
    final stopwatch = Stopwatch()..start();
    final ticket = ++_ticket;
    String? generation;
    var historyTicket = 0;
    FlightTerminalAckSnapshot? historyObserved;
    SavedFlightWorkSnapshot? historyWorkObserved;
    final pages = <String, List<FlightData>>{};
    final byId = <String, FlightData>{};
    for (final feed in FlightFeed.values) {
      final observed = _tracksTerminalAcks(feed)
          ? _terminalAcks.snapshot
          : null;
      if (feed == FlightFeed.myWork) {
        historyTicket = ++_ticket;
        historyObserved = observed;
        historyWorkObserved = _terminalAcks.savedWork;
      }
      final seen = <String, FlightData>{};
      int? total;
      var pageNumber = 1;
      while (true) {
        final body = await _requestPage(
          feed,
          pageNumber,
          '',
          ticket: ticket,
          pageSize: 100,
          offlineIndex: feed == FlightFeed.search,
        );
        final accepted = await _acceptScope(body, ticket);
        generation ??= accepted;
        _verifyGeneration(generation);
        final incoming = body['totalCount'] as int;
        total ??= incoming;
        if (total != incoming) {
          throw const OperationsException(
            'Flight data changed during synchronization. Try again.',
          );
        }
        for (final item in flightRecords(body['items'])) {
          final flight = _itemFlight(feed, item);
          final recordId = item['id'];
          final flightId = flight?['id'];
          if (flight == null ||
              flight['stationId'] != _station ||
              flightId is! String ||
              recordId is! String ||
              seen.containsKey(recordId)) {
            throw const OperationsException(
              'Flight data changed during synchronization. Try again.',
            );
          }
          seen[recordId] = observed == null
              ? item
              : _stampFeedRead(feed, item, observed);
          if (isFlightVisible(flight, _now())) byId[flightId] = flight;
        }
        if (body['hasNextPage'] != true) break;
        pageNumber++;
      }
      if (total != seen.length) {
        throw const OperationsException(
          'Flight data changed during synchronization. Try again.',
        );
      }
      pages[feed.name] = seen.values.toList();
      if (feed == FlightFeed.scheduled) {
        _verifyGeneration(generation);
        await api.cache(_scheduledKey(generation), pages[feed.name]);
      }
    }

    final search =
        <String, FlightData>{
          for (final flight in pages[FlightFeed.scheduled.name]!)
            flight['id'] as String: _stampRead(flight, syncObserved),
          for (final flight in pages[FlightFeed.search.name]!)
            flight['id'] as String: flight,
        }.values.toList()..sort((a, b) {
          final byTime =
              (flightInstant(b['scheduledArrivalUtc']) ?? DateTime(1970))
                  .compareTo(
                    flightInstant(a['scheduledArrivalUtc']) ?? DateTime(1970),
                  );
          return byTime == 0
              ? a['id'].toString().compareTo(b['id'].toString())
              : byTime;
        });
    pages[FlightFeed.search.name] = search;

    final scope = generation!;
    final previous = (await api.cached(flightCompleteCacheKey(scope)))?.value;
    if (previous is FlightData) {
      final absent = {
        for (final feed in FlightFeed.values)
          for (final item in flightRecords(previous[feed.name]))
            if (_itemFlight(feed, item)?['id'] case final String id)
              if (!byId.containsKey(id)) id.toLowerCase(),
      };
      final revoked = <String>[];
      for (final id in absent) {
        // An older offline index cannot revoke newer authorized Search membership.
        if ((_detailTickets[id] ?? 0) > ticket ||
            (_searchFlightTickets[id] ?? 0) > ticket ||
            _terminalAckChanged(id, syncObserved) ||
            _savedWorkChanged(id, syncWorkObserved)) {
          continue;
        }
        _verifyGeneration(scope);
        _detailTickets[id] = ticket;
        _denied.add(id);
        revoked.add(id);
      }
      await _saveDetailRevocations(scope, ticket, revoked);
    }
    final prepared = <String, FlightData>{};
    void requirePreparedDetail(String id, FlightData detail) {
      _verifyGeneration(scope);
      api.requireActive();
      if (_detailTickets[id] != ticket ||
          !_matchesDetailAck(detail) ||
          !isFlightVisible(detail, _now(), detail: true)) {
        throw const OperationsException(
          'Flight details changed during synchronization. Try again.',
        );
      }
    }

    final ids = byId.keys.toList();
    for (var offset = 0; offset < ids.length; offset += 20) {
      final batch = ids.skip(offset).take(20).toList();
      final observed = _terminalAcks.snapshot;
      final observedWork = _terminalAcks.savedWork;
      final result = await api.request(
        'POST',
        '$flightsPath/details/batch',
        body: {'flightIds': batch},
      );
      _verifyGeneration(scope);
      if (result is! FlightData ||
          result['items'] is! List ||
          result['missingFlightIds'] is! List) {
        throw const OperationsException(
          'Offline flight details could not be prepared.',
        );
      }
      final rows = result['items'] as List;
      final missingIds = result['missingFlightIds'] as List;
      final expected = batch.map((id) => id.toLowerCase()).toSet();
      final covered = <String>{};
      bool accepts(Object? id) {
        if (id is! String) return false;
        final key = id.toLowerCase();
        return expected.contains(key) && covered.add(key);
      }

      if (expected.length != batch.length ||
          rows.any((row) => row is! FlightData || !accepts(row['id'])) ||
          missingIds.any((id) => !accepts(id)) ||
          covered.length != expected.length) {
        throw const OperationsException(
          'Offline flight details could not be prepared.',
        );
      }
      final details = rows.cast<FlightData>();
      if (details.any((detail) => detail['stationId'] != _station)) {
        throw const OperationsException(
          'Station access changed. Refresh to continue.',
        );
      }
      // Missing rows revoke offline access only after the whole batch is verified.
      final missing = missingIds.cast<String>().map((id) => id.toLowerCase());
      final revoked = <String>[];
      for (final id in missing) {
        _verifyGeneration(scope);
        if ((_detailTickets[id] ?? 0) <= ticket &&
            !_terminalAckChanged(id, observed) &&
            !_savedWorkChanged(id, observedWork)) {
          _detailTickets[id] = ticket;
          _denied.add(id);
          revoked.add(id);
        }
      }
      final eligible = <String, FlightData>{};
      for (final row in details) {
        _verifyGeneration(scope);
        final detail = _stampRead(row, observed);
        final id = (detail['id'] as String).toLowerCase();
        if ((_detailTickets[id] ?? 0) > ticket) continue;
        if (!_matchesDetailAck(detail)) continue;
        if (_savedWorkChanged(id, observedWork)) continue;
        _detailTickets[id] = ticket;
        if (!isFlightVisible(detail, _now(), detail: true)) {
          _denied.add(id);
          revoked.add(id);
          continue;
        }
        eligible[id] = detail;
      }
      _verifyGeneration(scope);
      // Record access revocations even if preparing an attachment later fails.
      await _saveDetailRevocations(scope, ticket, revoked);
      for (final entry in eligible.entries) {
        for (final item in flightMedia(entry.value)) {
          await _readMedia(
            entry.value['id'] as String,
            scope,
            item,
            () => requirePreparedDetail(entry.key, entry.value),
          );
        }
        prepared[entry.key] = entry.value;
      }
    }

    void requireCurrentPreparation() {
      _verifyGeneration(scope);
      if (!identical(historyObserved, _terminalAcks.snapshot) ||
          (historyObserved!.isNotEmpty &&
              _latestHistoryPageTicket > historyTicket)) {
        throw const OperationsException(
          'My Work changed during synchronization. Try again.',
        );
      }
    }

    final slot =
        previous is FlightData && previous[flightPreparedDetailsSlot] == 0
        ? 1
        : 0;
    final revision = '${DateTime.now().microsecondsSinceEpoch}:$ticket';
    void requirePublication() {
      requireCurrentPreparation();
      for (final entry in prepared.entries) {
        requirePreparedDetail(entry.key, entry.value);
      }
    }

    // The active slot stays readable until the receipt points at the staged data.
    requirePublication();
    await api.cache(flightPreparedDetailsCacheKey(scope, slot), {
      'revision': revision,
      'details': prepared,
    });
    requirePublication();
    await api.cache(flightCompleteCacheKey(scope), {
      ...pages,
      _searchReadOrder: [_searchReadEpoch, ticket],
      _preparationDurationKey: stopwatch.elapsedMicroseconds,
      flightPreparedDetailsSlot: slot,
      flightPreparedDetailsRevision: revision,
    });
    _verifyGeneration(scope);
    _historySnapshotTicket = historyTicket;
    _preparedDetails = null;
    var restoredAccess = false;
    for (final id in prepared.keys) {
      if (_detailTickets[id] == ticket) {
        restoredAccess = _denied.remove(id) || restoredAccess;
      }
    }
    if (restoredAccess) await _saveScope();
    if (_generation == scope && _latestHistoryPageTicket <= historyTicket) {
      await _terminalAcks.retireSavedWork(scope, historyWorkObserved!);
    }
    _changed();
    final customers = <String>{};
    for (final flight in byId.values) {
      if (customers.add(
        '${flight['customerId']}:${flight['customerLogoVersion']}',
      )) {
        await customerLogo(flight);
      }
    }
  }

  Future<FlightMediaBytes> fetchMedia(
    FlightData flight,
    FlightMedia media,
  ) async {
    await _initialScope;
    _requireProfileFlightView();
    final id = flight['id'] as String;
    final scope = _generation;
    final scopeFence = _scopeFence;
    bool canRead() =>
        scope == null ||
        (media.localContent == null
            ? canReadCachedDetail(flight)
            : _visible(flight, detail: true));
    if (!canRead()) {
      throw const OperationsException('This flight is no longer available.');
    }
    return _readMedia(id, scope, media, () {
      api.requireActive();
      _requireProfileFlightView();
      if (_disposed ||
          _generation != scope ||
          _scopeFence != scopeFence ||
          !canRead()) {
        throw const OperationsException(
          'Station access changed. Refresh to continue.',
        );
      }
    });
  }

  Future<FlightMediaBytes> _readMedia(
    String id,
    String? scope,
    FlightMedia media,
    void Function() requireCurrent,
  ) async {
    requireCurrent();
    final localContent = media.localContent;
    if (localContent != null) {
      try {
        final bytes = base64Decode(localContent);
        if (bytes.isNotEmpty && bytes.length <= media.limit) {
          return FlightMediaBytes(bytes, media.contentType);
        }
      } on FormatException {
        // Treat unreadable local bytes as unavailable, like a failed download.
      }
      throw const OperationsException(
        'This flight attachment could not be read.',
      );
    }
    final cacheKey = 'flight-media:$scope:$id:${media.route}:${media.version}';
    final stored = scope == null ? null : (await api.cached(cacheKey))?.value;
    requireCurrent();
    if (stored is String) {
      try {
        return FlightMediaBytes(base64Decode(stored), media.contentType);
      } on FormatException {
        await api.removeCached(cacheKey);
        requireCurrent();
      }
    }
    final response = await api.send(
      'GET',
      '$flightsPath/$id/${media.route}',
      query: {media.versionParameter: media.requestVersion ?? media.version},
    );
    final type = response.headers['content-type']?.split(';').first.trim();
    if (type != media.contentType ||
        response.bodyBytes.isEmpty ||
        response.bodyBytes.length > media.limit) {
      throw const OperationsException(
        'This flight attachment could not be read.',
      );
    }
    requireCurrent();
    if (scope != null) {
      await api.cache(cacheKey, base64Encode(response.bodyBytes));
      requireCurrent();
    }
    return FlightMediaBytes(response.bodyBytes, media.contentType);
  }

  void _verifyGeneration(String scope) {
    if (_generation != scope || _disposed) {
      throw const OperationsException(
        'Station access changed. Refresh to continue.',
      );
    }
  }

  Future<Uint8List?> customerLogo(FlightData flight) async {
    final customer = flight['customerId'];
    final version = flight['customerLogoVersion'];
    if (customer is! String ||
        version is! String ||
        version.isEmpty ||
        version == 'none') {
      return null;
    }
    await _initialScope;
    final scope = _generation;
    if (scope == null || !_visible(flight)) return null;
    final key = 'flight-logo:$scope:$customer:$version';
    return _logos.putIfAbsent(key, () async {
      final cached = (await api.cached(key))?.value;
      if (_generation != scope || _disposed) return null;
      if (cached is String) {
        try {
          return base64Decode(cached);
        } on FormatException {
          await api.removeCached(key);
        }
      }
      try {
        final response = await api.send(
          'GET',
          '$flightsPath/customer-logos/$customer',
          query: {'expectedVersion': version},
        );
        if (_generation != scope || _disposed) return null;
        if (response.headers['etag'] != '"$version"' ||
            response.headers['content-type']?.startsWith('image/') != true ||
            response.bodyBytes.isEmpty ||
            response.bodyBytes.length > 5 * 1024 * 1024) {
          return null;
        }
        await api.cache(key, base64Encode(response.bodyBytes));
        return response.bodyBytes;
      } catch (_) {
        unawaited(Future<void>.microtask(() => _logos.remove(key)));
        return null;
      }
    });
  }
}

bool isFlightTransient(Object error) {
  if (error is IOException ||
      error is http.ClientException ||
      error is TimeoutException) {
    return true;
  }
  if (error is OperationsException) {
    final status = error.statusCode;
    return status == 408 ||
        status == 429 ||
        (status != null && status >= 500) ||
        status == null &&
            error.message == 'Could not reach the Operations server.';
  }
  return false;
}
