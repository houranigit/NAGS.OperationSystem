import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'operations_api.dart';
import 'session.dart';

enum SharedCatalog {
  customers('customers', 'Customers'),
  aircraft('aircraft-types', 'Aircraft types'),
  services('services', 'Services'),
  tools('tools', 'Tools'),
  materials('materials', 'Materials'),
  support('general-supports', 'General support'),
  ata('ata-chapters', 'ATA chapters'),
  staff('staff-members', 'Station staff');

  const SharedCatalog(this.key, this.label);

  final String key;
  final String label;

  String get cacheKey => 'catalog:$key';
}

class CatalogStatus {
  const CatalogStatus({
    this.count,
    this.lastSync,
    this.duration,
    this.error,
    this.denied = false,
  });

  final int? count;
  final DateTime? lastSync;
  final Duration? duration;
  final String? error;
  final bool denied;
}

class Catalogs extends ChangeNotifier {
  Catalogs(this.api) : _state = _scopes[api] ??= _CatalogScope() {
    _state.addListener(notifyListeners);
  }

  static final _scopes = Expando<_CatalogScope>();
  static const _accessDenied = 'Catalog access is not permitted.';
  final OperationsApi api;
  final _CatalogScope _state;
  Map<SharedCatalog, CatalogStatus> get statuses => _state.statuses;
  bool _disposed = false;

  Future<void> refreshAll() => Future.wait(SharedCatalog.values.map(refresh));

  /// Hydrates Sync Hub from the account's saved catalog snapshots without
  /// starting a request that could replace newer, already published status.
  Future<void> restoreStatuses() => Future.wait(
    SharedCatalog.values.map((catalog) async {
      if (_disposed || !api.isActive || statuses.containsKey(catalog)) return;
      try {
        final saved = await api.cached(catalog.cacheKey);
        if (saved != null && !statuses.containsKey(catalog)) {
          _publish(catalog, _status(catalog, saved));
        }
      } on OperationsException {
        // The owner may have signed out while the cached state was opening.
      }
    }),
  );

  Future<void> refresh(SharedCatalog catalog) {
    if (_disposed || !api.isActive) return Future<void>.value();
    // The workspace and its short-lived pickers share the same authority.
    // Only one response for a catalog can be in flight for that session.
    return _state.refreshes.putIfAbsent(
      catalog,
      () => _refresh(catalog).whenComplete(() {
        _state.refreshes.remove(catalog);
      }),
    );
  }

  Future<void> _refresh(SharedCatalog catalog) async {
    final clock = Stopwatch()..start();
    var savedStatus = const CatalogStatus();
    try {
      final prior = _state.invalidated.contains(catalog)
          ? null
          : await api.cached(catalog.cacheKey);
      savedStatus = prior == null && statuses[catalog]?.denied == true
          ? statuses[catalog]!
          : _status(catalog, prior);
      if (prior != null) _publish(catalog, savedStatus);
      final response = await api.send(
        'GET',
        '/api/v1/masterdata/${catalog.key}/options',
        query: catalog == SharedCatalog.staff
            ? {'currentStationOnly': 'true'}
            : null,
      );
      final station = response.headers['x-staff-station-id']?.trim();
      final previousStation = _station(prior?.value);
      if (catalog == SharedCatalog.staff &&
          previousStation != null &&
          station != null &&
          station.toLowerCase() != previousStation.toLowerCase()) {
        _invalidate(catalog);
        savedStatus = const CatalogStatus();
        await api.removeCached(catalog.cacheKey);
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! List<dynamic> ||
          data.any((item) => item is! Map<String, dynamic>)) {
        throw const FormatException();
      }
      if (catalog == SharedCatalog.staff) {
        if (station == null ||
            station.isEmpty ||
            data.any((item) {
              final rowStation = item['stationId'];
              return rowStation is! String ||
                  rowStation.toLowerCase() != station.toLowerCase();
            })) {
          _invalidate(catalog);
          savedStatus = const CatalogStatus();
          await api.removeCached(catalog.cacheKey);
          throw const FormatException();
        }
      }
      final syncedAt = DateTime.now().toUtc();
      final elapsed = clock.elapsed.inMilliseconds;
      final value = {
        'items': data,
        if (catalog == SharedCatalog.staff) 'stationId': station,
        'lastSuccessUtc': syncedAt.toIso8601String(),
        'durationMs': elapsed,
      };
      _state.invalidated.remove(catalog);
      _state.freshOptions[catalog] = value;
      try {
        await api.cache(catalog.cacheKey, value);
        _publish(catalog, _status(catalog, CachedResponse(value, syncedAt)));
      } on OperationsException {
        _publish(
          catalog,
          _refreshFailure(
            savedStatus.denied ? const CatalogStatus() : savedStatus,
            'Options are available online but could not be stored on this device.',
          ),
        );
      }
    } on OperationsException catch (error) {
      if (!api.isActive) return;
      if (error.statusCode == 403) {
        _invalidate(
          catalog,
          status: const CatalogStatus(error: _accessDenied, denied: true),
        );
        try {
          // Replace the option records, so a restarted app can distinguish an
          // authoritative denial from a catalog it has never synchronized.
          await api.cache(catalog.cacheKey, const {'accessDenied': true});
        } on OperationsException {
          try {
            await api.removeCached(catalog.cacheKey);
          } on OperationsException {
            // The live scope remains revoked if storage is inaccessible.
          }
        }
        return;
      }
      _publish(catalog, _refreshFailure(savedStatus, error.message));
    } on FormatException {
      _publish(
        catalog,
        _refreshFailure(savedStatus, 'The catalog response was unreadable.'),
      );
    } on TypeError {
      _publish(
        catalog,
        _refreshFailure(savedStatus, 'The catalog response was unreadable.'),
      );
    } catch (_) {
      _publish(
        catalog,
        _refreshFailure(savedStatus, 'The catalog could not be refreshed.'),
      );
    }
  }

  Future<List<Map<String, dynamic>>> options(SharedCatalog catalog) =>
      availableOptions(api, catalog);

  /// Provides the current session's eligible choices without a network read.
  static Future<List<Map<String, dynamic>>> availableOptions(
    OperationsApi api,
    SharedCatalog catalog,
  ) async => _catalogRows(await _optionsData(api, catalog));

  Future<List<Map<String, dynamic>>> stationStaff(String stationId) async {
    final data = await _optionsData(api, SharedCatalog.staff);
    if (_station(data)?.toLowerCase() != stationId.toLowerCase()) {
      return [];
    }
    return _catalogRows(data);
  }

  void _invalidate(
    SharedCatalog catalog, {
    CatalogStatus status = const CatalogStatus(),
  }) {
    _state.freshOptions.remove(catalog);
    _state.invalidated.add(catalog);
    _publish(catalog, status);
  }

  static Future<Object?> _optionsData(
    OperationsApi api,
    SharedCatalog catalog,
  ) async {
    api.requireActive();
    final state = _scopes[api];
    if (state?.invalidated.contains(catalog) == true) return null;
    if (state?.freshOptions[catalog] case final data?) return data;
    final cached = await api.cached(catalog.cacheKey);
    api.requireActive();
    final current = _scopes[api];
    if (current?.invalidated.contains(catalog) == true) return null;
    return current?.freshOptions[catalog] ?? cached?.value;
  }

  String? _station(Object? value) => switch (value) {
    {'stationId': final String station} => station,
    _ => null,
  };

  CatalogStatus _status(SharedCatalog catalog, CachedResponse? saved) {
    final value = saved?.value;
    if (value is Map<String, dynamic> && value['accessDenied'] == true) {
      return const CatalogStatus(error: _accessDenied, denied: true);
    }
    if (_catalogItems(value) == null ||
        (catalog == SharedCatalog.staff &&
            _station(value)?.trim().isNotEmpty != true)) {
      return const CatalogStatus();
    }
    final elapsed = value is Map<String, dynamic> ? value['durationMs'] : null;
    final stamp = value is Map<String, dynamic>
        ? value['lastSuccessUtc']
        : null;
    return CatalogStatus(
      count: _catalogRows(value).length,
      lastSync:
          (stamp is String ? DateTime.tryParse(stamp) : null) ?? saved?.savedAt,
      duration: elapsed is int && elapsed >= 0
          ? Duration(milliseconds: elapsed)
          : null,
    );
  }

  CatalogStatus _refreshFailure(CatalogStatus saved, String error) =>
      saved.denied
      ? saved
      : CatalogStatus(
          count: saved.count,
          lastSync: saved.lastSync,
          duration: saved.duration,
          error: error,
        );

  void _publish(SharedCatalog catalog, CatalogStatus status) {
    if (api.isActive) _state.publish(catalog, status);
  }

  @override
  void dispose() {
    _disposed = true;
    _state.removeListener(notifyListeners);
    super.dispose();
  }
}

/// Reads the same options from an older list, a station-scoped snapshot, or a
/// snapshot with sync metadata. A denial never exposes options.
List<Map<String, dynamic>> _catalogRows(Object? value) =>
    _catalogItems(value)?.whereType<Map<String, dynamic>>().toList() ??
    const [];

List<dynamic>? _catalogItems(Object? value) => switch (value) {
  {'accessDenied': true} => null,
  {'items': final List<dynamic> items} => items,
  final List<dynamic> items => items,
  _ => null,
};

class _CatalogScope extends ChangeNotifier {
  final statuses = <SharedCatalog, CatalogStatus>{};
  final refreshes = <SharedCatalog, Future<void>>{};
  final freshOptions = <SharedCatalog, Object>{};
  final invalidated = <SharedCatalog>{};

  void publish(SharedCatalog catalog, CatalogStatus status) {
    statuses[catalog] = status;
    notifyListeners();
  }
}
