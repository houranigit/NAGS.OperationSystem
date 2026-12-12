import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'operations_api.dart';
import 'session.dart';
import 'signalr_channel.dart';

class InboxNotification {
  InboxNotification.fromJson(Map<String, dynamic> json)
    : _json = Map.unmodifiable(json),
      id = _requiredText(json, 'id'),
      kind = _requiredText(json, 'kind'),
      title = _text(json, 'titleEn') ?? '',
      body = _text(json, 'bodyEn') ?? '',
      createdAt = DateTime.parse(_requiredText(json, 'createdAtUtc')).toUtc(),
      readAt = _stamp(json['readAtUtc']),
      isRead = json['isRead'] == true;

  final Map<String, dynamic> _json;
  final String id;
  final String kind;
  final String title;
  final String body;
  final DateTime createdAt;
  final DateTime? readAt;
  final bool isRead;
  late final int _createdAtTicks = _wireTicks(createdAtWire, createdAt);

  String? get flightId => _text(_json['payload'], 'flightId');
  String? get flightNumber => _text(_json['payload'], 'flightNumber');
  String get createdAtWire => _json['createdAtUtc'] as String;

  InboxNotification markRead(DateTime stamp) => InboxNotification.fromJson({
    ..._json,
    'isRead': true,
    'readAtUtc': stamp.toIso8601String(),
  });
}

/// An inbox belongs to one signed-in API scope. Persist the rows, count and
/// acknowledgement together so a crash cannot leave a cleared badge with a
/// lost read intent.
class NotificationsController extends ChangeNotifier {
  NotificationsController(this.api);

  static const _path = '/api/v1/notifications';
  static const _cacheKey = 'notifications.inbox.v1';
  final OperationsApi api;

  final Map<String, InboxNotification> _rows = {};
  String? _readThrough;
  DateTime? _readAt;
  Object? _readVisit;
  final _visitReadStamps = <DateTime>{};
  String? _pendingThrough;
  int? _unread;
  int _page = 0;
  bool _hasNextPage = false;
  bool _loadedCache = false;
  bool _disposed = false;
  Future<void> _tail = Future.value();
  SignalRChannel? _realtime;
  bool _realtimeEnabled = false;
  bool _inboxVisible = false;
  int _realtimeGeneration = 0;
  bool _realtimePending = false;
  bool _realtimeRefreshing = false;
  Timer? _realtimeDelay;

  List<InboxNotification> get items => _rows.values.toList()
    ..sort((a, b) {
      final order = b._createdAtTicks.compareTo(a._createdAtTicks);
      return order == 0 ? b.id.compareTo(a.id) : order;
    });

  int get unreadCount =>
      _unread ?? _rows.values.where((row) => !row.isRead).length;
  bool get hasNextPage => _hasNextPage;
  bool wasReadDuringVisit(Object visit, DateTime? stamp) =>
      identical(_readVisit, visit) && _visitReadStamps.contains(stamp);

  void setInboxVisible(bool visible) => _inboxVisible = visible;

  void setRealtimeEnabled(bool enabled) {
    if (_disposed || enabled == _realtimeEnabled) return;
    _realtimeEnabled = enabled;
    _realtimeGeneration++;
    if (!enabled) {
      _realtimeDelay?.cancel();
      _realtimeDelay = null;
      _realtimePending = false;
      _realtime?.setEnabled(false);
      return;
    }
    final channel = _realtime ??= SignalRChannel(
      connect: api.connectNotificationsHub,
      isActive: () => api.isActive,
      target: 'notification',
      onInvocation: (argument) {
        if (argument is! Map<String, dynamic>) return false;
        // Only the authenticated REST response enters the inbox and cache.
        _scheduleRealtimeRefresh();
        return true;
      },
      onConnect: _scheduleRealtimeRefresh,
    );
    channel.setEnabled(true);
  }

  bool _ownsRealtime(int generation) =>
      !_disposed &&
      _realtimeEnabled &&
      generation == _realtimeGeneration &&
      api.isActive;

  void _scheduleRealtimeRefresh() {
    final generation = _realtimeGeneration;
    if (!_ownsRealtime(generation)) return;
    _realtimePending = true;
    if (_realtimeRefreshing || _realtimeDelay != null) return;
    _realtimeDelay = Timer(const Duration(milliseconds: 500), () {
      _realtimeDelay = null;
      _realtimePending = false;
      _realtimeRefreshing = true;
      unawaited(_refreshFromRealtime(generation));
    });
  }

  Future<void> _refreshFromRealtime(int generation) async {
    bool current() => _ownsRealtime(generation);
    try {
      await _serialize(() async {
        if (!current()) return;
        if (_inboxVisible) {
          await _refresh(shouldContinue: () => current() && _inboxVisible);
        }
        if (current()) await _refreshUnreadCount(shouldContinue: current);
      });
    } on OperationsException {
      // Reconnect, a new event, or the normal HTTP refresh can recover.
    } finally {
      _realtimeRefreshing = false;
      if (_realtimePending) _scheduleRealtimeRefresh();
    }
  }

  Future<void> restore() => _serialize(_restore);

  Future<void> refreshUnreadCount() => _serialize(_refreshUnreadCount);

  Future<void> _refreshUnreadCount({
    bool Function()? shouldContinue,
    bool retryPending = true,
  }) async {
    await _restore();
    if (shouldContinue?.call() == false) return;
    if (retryPending) await _retryAcknowledgement();
    if (_pendingThrough != null || shouldContinue?.call() == false) return;
    try {
      final response = _object(
        await api.request('GET', '$_path/me/unread-count'),
      );
      if (shouldContinue?.call() == false) return;
      await _save(unread: _count(response, 'count'));
    } on FormatException {
      throw const OperationsException('The unread count could not be read.');
    }
  }

  Future<void> markOpened(String id) => _serialize(() async {
    await _restore();
    if (_disposed || !api.isActive) return;
    await api.request('POST', '$_path/${Uri.encodeComponent(id)}/read');
    if (_disposed || !api.isActive) return;
    final row = _rows[id];
    if (row != null && !row.isRead) {
      await _save(
        rows: {..._rows, id: row.markRead(DateTime.now().toUtc())},
        unread: math.max(0, unreadCount - 1),
      );
    }
    // A device tap can acknowledge an uncached item without visiting the feed.
    await _refreshUnreadCount(
      shouldContinue: () => !_disposed && api.isActive,
      retryPending: false,
    );
  });

  Future<void> refresh({bool nextPage = false}) =>
      _serialize(() => _refresh(nextPage: nextPage));

  Future<void> _refresh({
    bool nextPage = false,
    bool Function()? shouldContinue,
  }) async {
    await _restore();
    if ((nextPage && !_hasNextPage) || shouldContinue?.call() == false) return;
    final page = nextPage ? _page + 1 : 1;
    try {
      final response = _object(
        await api.request(
          'GET',
          '$_path/me',
          query: {'page': '$page', 'pageSize': '20'},
        ),
      );
      if (shouldContinue?.call() == false) return;
      final raw = response['items'];
      if (raw is! List ||
          response['page'] != page ||
          response['hasNextPage'] is! bool) {
        throw const FormatException();
      }
      final received = raw
          .map((row) => InboxNotification.fromJson(_object(row)))
          .toList();
      final hasNext = response['hasNextPage'] == true;
      final firstPageOldest = received.isEmpty
          ? null
          : received.last._createdAtTicks;
      final updated = <String, InboxNotification>{
        // Keep the older cached pages to allow scrolling while offline.
        for (final row in _rows.values)
          if (page > 1 ||
              (hasNext &&
                  firstPageOldest != null &&
                  row._createdAtTicks <= firstPageOldest))
            row.id: row,
      };
      var replayReceipt = false;
      for (final row in received) {
        final saved = _rows[row.id];
        if (!row.isRead && saved?.isRead == true && saved?.readAt != null) {
          updated[row.id] = row.markRead(saved!.readAt!);
        } else {
          final merged = _applyReadWatermark(row);
          replayReceipt = replayReceipt || (!row.isRead && merged.isRead);
          updated[row.id] = merged;
        }
      }
      await _save(
        rows: updated,
        pendingThrough: replayReceipt ? _readThrough : null,
      );
      if (_disposed || !api.isActive) return;
      _page = page;
      _hasNextPage = hasNext;
      _publish();
    } on FormatException {
      throw const OperationsException('The inbox response could not be read.');
    }
  }

  Future<void> acknowledge(
    Iterable<InboxNotification> rendered, {
    Object? visit,
  }) {
    final visible = rendered.toList();
    return _serialize(() async {
      await _restore();
      InboxNotification? latest;
      for (final row in visible) {
        if (latest == null || row._createdAtTicks > latest._createdAtTicks) {
          latest = row;
        }
      }
      if (latest == null) return;
      final cutoff = latest._createdAtTicks;
      final previous = _readThrough;
      if (previous != null && cutoff <= _wireTicks(previous)) return;
      final changed = _rows.values
          .where((row) => !row.isRead && row._createdAtTicks <= cutoff)
          .toList();
      final stamp = DateTime.now().toUtc();
      await _save(
        rows: {
          ..._rows,
          for (final row in changed) row.id: row.markRead(stamp),
        },
        unread: math.max(0, unreadCount - changed.length),
        readThrough: latest.createdAtWire,
        readAt: stamp,
        readVisit: visit,
        pendingThrough: latest.createdAtWire,
      );
      await _retryAcknowledgement();
    });
  }

  Future<void> archive(String id) => _serialize(() async {
    final row = _rows[id];
    if (row == null) return;
    await api.request('POST', '$_path/${Uri.encodeComponent(id)}/archive');
    // Removing a message shifts the server's offset pages. Resume loading
    // from the first page to recover messages that crossed a page boundary.
    _page = 0;
    await _save(
      rows: {..._rows}..remove(id),
      unread: math.max(0, unreadCount - (row.isRead ? 0 : 1)),
    );
  });

  Future<void> archiveAll() => _serialize(() async {
    await api.request('POST', '$_path/me/archive-all');
    await _save(rows: {}, unread: 0);
    _page = 0;
    _hasNextPage = false;
    _publish();
  });

  InboxNotification _applyReadWatermark(InboxNotification row) {
    final through = _readThrough;
    final readAt = _readAt;
    if (row.isRead ||
        through == null ||
        readAt == null ||
        row._createdAtTicks > _wireTicks(through)) {
      return row;
    }
    return row.markRead(readAt);
  }

  Future<void> _retryAcknowledgement() async {
    final pending = _pendingThrough;
    if (pending == null) return;
    try {
      final receipt = _object(
        await api.request(
          'POST',
          '$_path/me/read-inbox',
          body: {'throughCreatedAtUtc': pending},
        ),
      );
      final serverStamp = _stamp(receipt['readAtUtc']);
      final localStamp = _readAt;
      if (serverStamp == null) throw const FormatException();
      await _save(
        rows: {
          for (final row in _rows.values)
            row.id: row.readAt == localStamp && row.isRead
                ? row.markRead(serverStamp)
                : row,
        },
        unread: _count(receipt, 'unreadCount'),
        readAt: serverStamp,
        clearPending: true,
      );
    } on FormatException {
      // An incomplete receipt does not acknowledge the stored intent.
    } on OperationsException catch (failure) {
      if (failure.statusCode == 401 || failure.statusCode == 403) rethrow;
      // Pending reads retry during the next foreground check or inbox visit.
    }
  }

  Future<void> _discardIfDenied(OperationsException failure) async {
    if (failure.statusCode != 401 && failure.statusCode != 403) return;
    _rows.clear();
    _readThrough = null;
    _readAt = null;
    _readVisit = null;
    _visitReadStamps.clear();
    _pendingThrough = null;
    _unread = null;
    _hasNextPage = false;
    _page = 0;
    _publish();
    if (api.isActive) await api.removeCached(_cacheKey);
  }

  Future<void> _restore() async {
    if (_loadedCache) return;
    try {
      final payload = (await api.cached(_cacheKey))?.value;
      if (payload == null) return;
      final snapshot = _object(payload);
      final rows = (snapshot['items'] as List).map(
        (item) => InboxNotification.fromJson(_object(item)),
      );
      final savedRows = {for (final row in rows) row.id: row};
      _unread = snapshot['unread'] as int?;
      final watermark = snapshot['readThrough'];
      _readThrough = watermark is String && _stamp(watermark) != null
          ? watermark
          : null;
      _readAt = _stamp(snapshot['readAt']);
      _pendingThrough = snapshot['pendingThrough'] as String?;
      _rows.addAll(savedRows);
      _publish();
    } on FormatException {
      await api.removeCached(_cacheKey);
    } on TypeError {
      await api.removeCached(_cacheKey);
    } finally {
      _loadedCache = true;
    }
  }

  Future<void> _save({
    Map<String, InboxNotification>? rows,
    int? unread,
    String? readThrough,
    DateTime? readAt,
    Object? readVisit,
    String? pendingThrough,
    bool clearPending = false,
  }) async {
    final nextRows = rows ?? _rows;
    final nextUnread = unread ?? _unread;
    final nextThrough = readThrough ?? _readThrough;
    final nextReadAt = readAt ?? _readAt;
    final nextPending = clearPending ? null : pendingThrough ?? _pendingThrough;
    await api.cache(_cacheKey, {
      'items': nextRows.values.map((row) => row._json).toList(),
      'unread': nextUnread,
      'readThrough': nextThrough,
      'readAt': nextReadAt?.toIso8601String(),
      'pendingThrough': nextPending,
    });
    if (_disposed || !api.isActive) return;
    if (rows != null) {
      _rows
        ..clear()
        ..addAll(rows);
    }
    _unread = nextUnread;
    _readThrough = nextThrough;
    _readAt = nextReadAt;
    if (readThrough != null && !identical(_readVisit, readVisit)) {
      _readVisit = readVisit;
      _visitReadStamps.clear();
    }
    // Older pages can arrive with a stamp from an earlier cutoff in this visit.
    if (_readVisit != null && readAt != null) _visitReadStamps.add(readAt);
    _pendingThrough = nextPending;
    _publish();
  }

  Future<void> _serialize(Future<void> Function() operation) {
    final result = _tail.then((_) async {
      if (_disposed || !api.isActive) return;
      try {
        await operation();
      } on OperationsException catch (failure) {
        await _discardIfDenied(failure);
        rethrow;
      }
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  void _publish() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    setRealtimeEnabled(false);
    _realtime?.dispose();
    _disposed = true;
    _readVisit = null;
    _visitReadStamps.clear();
    super.dispose();
  }
}

String _requiredText(Map<String, dynamic> values, String key) =>
    _text(values, key) ?? (throw const FormatException());

String? _text(Object? values, String key) {
  final value = values is Map ? values[key] : null;
  return value is String && value.trim().isNotEmpty ? value : null;
}

Map<String, dynamic> _object(Object? value) =>
    value is Map<String, dynamic> ? value : throw const FormatException();

int _count(Map<String, dynamic> value, String key) {
  final count = value[key];
  if (count is! int || count < 0) throw const FormatException();
  return count;
}

DateTime? _stamp(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toUtc() : null;

final _seventhDigit = RegExp(r'[Tt ]\d{2}:\d{2}:\d{2}[.,]\d{6}(\d)');

// DateTimeOffset can represent 100 ns ticks. Keep the seventh fractional digit
// when deciding which loaded notifications are within a read cutoff.
int _wireTicks(String wire, [DateTime? parsed]) =>
    (parsed ?? DateTime.parse(wire)).microsecondsSinceEpoch * 10 +
    (int.tryParse(_seventhDigit.firstMatch(wire)?.group(1) ?? '') ?? 0);
