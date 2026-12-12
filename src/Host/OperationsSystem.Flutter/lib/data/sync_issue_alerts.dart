import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'account.dart';
import 'operations_api.dart';
import 'operations_queue.dart';
import 'session.dart';

/// Emits a grouped device alert for newly observed queue issues. The shell
/// retains ownership of the queue, session and route used after a tap.
class SyncIssueAlerts {
  SyncIssueAlerts({
    required this.api,
    required this.queue,
    required this.onOpenSyncHub,
  });

  static const _channel = MethodChannel('nags.operations/alerts');
  static const _seenKey = 'notifications.sync-issues.v1';
  static SyncIssueAlerts? _channelOwner;

  final OperationsApi api;
  final OperationsQueue queue;
  final VoidCallback onOpenSyncHub;
  Timer? _debounce;
  Future<void>? _checking;
  bool _checkAgain = false;
  bool _started = false;
  bool _disposed = false;
  bool _tapReady = false;
  bool _openingTap = false;
  bool _tapCheckAgain = false;
  String? _acceptedTap;

  bool get _active => _started && !_disposed && api.isActive;
  bool get _canHandleTap =>
      _active && _tapReady && identical(_channelOwner, this);

  /// A cold worker may report queue issues without opening or owning a route.
  static Future<void> checkBackground(
    OperationsQueue queue, {
    required bool Function() shouldStop,
  }) async {
    try {
      await _check(queue.api, queue, () => queue.api.isActive && !shouldStop());
    } on Exception {
      // Foreground synchronization can check preferences and delivery again.
    }
  }

  Future<void> start() async {
    if (_disposed || _started) return;
    _started = true;
    queue.addListener(_onQueueChanged);
    _channelOwner = this;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'syncIssueTapped') await _openPending();
    });
    _tapReady = await _platform('activate');
    await refresh();
  }

  Future<void> refresh() async {
    if (!_active) return;
    await _openPending();
    if (!_active) return;
    final checking = _checking;
    if (checking != null) {
      _checkAgain = true;
      return checking;
    }
    final work = _checkUntilCurrent();
    _checking = work;
    try {
      await work;
    } finally {
      if (identical(_checking, work)) _checking = null;
    }
  }

  Future<void> _checkUntilCurrent() async {
    do {
      _checkAgain = false;
      try {
        if (await _check(api, queue, () => _active)) _checkAgain = true;
      } on OperationsException {
        // On reconnect, foreground or the next queue change, verify again.
      }
    } while (_checkAgain && _active);
  }

  static Future<bool> _check(
    OperationsApi api,
    OperationsQueue queue,
    bool Function() isActive,
  ) async {
    if (!isActive()) return false;
    final issues = await _fingerprints(queue);
    final stored = (await api.cached(_seenKey))?.value;
    final seen = stored is List
        ? stored.whereType<String>().toSet()
        : <String>{};
    if (!isActive() || setEquals(issues, seen)) return false;
    if (issues.difference(seen).isEmpty) {
      await api.cache(_seenKey, issues.toList());
      if (issues.isEmpty && isActive()) {
        await _invokeFor<bool>(api.ownerScope, 'dismissAlert');
      }
      return false;
    }

    final values = await AccountRepository(api).refreshPreferences();
    if (!isActive()) return false;
    final current = await _fingerprints(queue);
    if (!isActive()) return false;
    if (!setEquals(issues, current)) return true;
    if (!values[NotificationPreference.enabled] ||
        !values[NotificationPreference.syncIssues]) {
      await api.cache(_seenKey, issues.toList());
      return false;
    }

    final arabic = PlatformDispatcher.instance.locale.languageCode == 'ar';
    // A stable platform notification replaces the previous alert for this owner.
    final posted = await _invokeFor<bool>(api.ownerScope, 'postSyncIssue', {
      'title': arabic
          ? 'عمل محفوظ يحتاج إلى انتباهك'
          : 'Saved work needs attention',
      'message': arabic
          ? 'افتح مركز المزامنة لمراجعة عملك.'
          : 'Open Sync Hub to review your work.',
    });
    if (posted == true && api.isActive) {
      await api.cache(_seenKey, issues.toList());
    }
    return false;
  }

  static Future<Set<String>> _fingerprints(OperationsQueue queue) async => {
    for (final entry in await queue.entries())
      if (entry.state != QueuedOperationState.pending || entry.error != null)
        privateKey(
          jsonEncode([entry.id, entry.state.name, entry.error != null]),
        ),
  };

  void _onQueueChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 750), () {
      unawaited(refresh());
    });
  }

  Future<void> _openPending() async {
    if (!_canHandleTap) return;
    if (_openingTap) {
      _tapCheckAgain = true;
      return;
    }
    _openingTap = true;
    try {
      do {
        _tapCheckAgain = false;
        final tapId = await _invoke<String>('peekTap');
        if (!_canHandleTap) return;
        if (tapId == null) continue;
        if (_acceptedTap != tapId) {
          try {
            onOpenSyncHub();
            _acceptedTap = tapId;
          } on FlutterError {
            // The navigator can be unavailable during shell restoration.
            // Keep the receipt until the workspace can accept it.
            return;
          }
        }
        if (_canHandleTap) await _platform('ackTap', {'tapId': tapId});
      } while (_tapCheckAgain && _canHandleTap);
    } finally {
      _openingTap = false;
    }
  }

  Future<bool> _platform(
    String method, [
    Map<String, Object?> values = const {},
  ]) async => await _invoke<bool>(method, values) ?? false;

  Future<T?> _invoke<T>(
    String method, [
    Map<String, Object?> values = const {},
  ]) => _invokeFor<T>(api.ownerScope, method, values);

  static Future<T?> _invokeFor<T>(
    String scope,
    String method, [
    Map<String, Object?> values = const {},
  ]) async {
    try {
      return await _channel.invokeMethod<T>(method, {
        'scope': scope,
        ...values,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> clear() async {
    await _platform('clear');
  }

  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    if (_started) {
      queue.removeListener(_onQueueChanged);
      if (identical(_channelOwner, this)) {
        _channelOwner = null;
        _channel.setMethodCallHandler(null);
        unawaited(_platform('deactivate'));
      }
    }
  }
}
