import 'dart:async';

import 'package:flutter/services.dart';

import 'operations_api.dart';
import 'operations_queue.dart';
import 'remote_notifications.dart';
import 'session.dart';
import 'sync_issue_alerts.dart';

const backgroundSyncChannel = MethodChannel('nags.operations/background-sync');
final _scopeFormat = RegExp(r'^[a-f0-9]{64}$');

/// Uses the workspace's existing outbox and session whenever its engine owns
/// the native lease. Otherwise the OS can start the headless entry point.
class BackgroundSync {
  BackgroundSync(this.session, {this.channel = backgroundSyncChannel});

  final OperationsSession session;
  final MethodChannel channel;
  BackgroundOutbox? _outbox;
  Future<void>? _claim;
  Future<String>? _remoteDelivery;
  bool _retiring = false;
  bool _sessionRestored = false;

  Future<void> claim() =>
      _claim ??= _claimEngine().onError<Object>((error, stack) {
        _claim = null;
        Error.throwWithStackTrace(error, stack);
      });

  Future<void> _claimEngine() async {
    channel.setMethodCallHandler(_handle);
    try {
      if (await channel.invokeMethod<bool>('claim') == true) {
        session.confirmCredentialStorageLease();
        return;
      }
    } on PlatformException {
      // The startup screen offers a retry if native ownership is unavailable.
    } on MissingPluginException {
      // A mobile build must have the lease bridge before reading the session.
    }
    throw const OperationsException('Could not prepare synchronization.');
  }

  Future<void> restoreSession() async {
    await claim();
    await session.restore();
    _sessionRestored = true;
  }

  BackgroundOutbox attach(OperationsQueue queue) {
    _outbox?.dispose();
    if (_retiring) queue.api.retire();
    final outbox = BackgroundOutbox._(queue, channel);
    _outbox = outbox;
    outbox.reconcile();
    return outbox;
  }

  void detach(BackgroundOutbox outbox) {
    outbox.dispose();
    if (identical(_outbox, outbox)) _outbox = null;
  }

  Future<Object> _handle(MethodCall call) async {
    if (call.method == 'quiesce') {
      _retiring = true;
      final outbox = _outbox;
      final queue = outbox?.queue;
      queue?.api.retire();
      await queue?.storageSettled;
      await queue?.api.storageSettled;
      await outbox?._publishing;
      await _remoteDelivery;
      await session.storageSettled;
      return true;
    }
    if (call.method != 'drain' && call.method != 'remoteNotification') {
      throw MissingPluginException();
    }
    if (_retiring) return 'retry';
    final arguments = call.arguments;
    final scope = arguments is Map ? arguments['scope'] : null;
    if (scope is! String || !_scopeFormat.hasMatch(scope)) return 'done';
    final outbox = _outbox;
    if (outbox == null) {
      return _sessionRestored && !session.isSignedIn ? 'done' : 'retry';
    }
    if (outbox.scope != scope) return 'done';
    if (call.method == 'remoteNotification') {
      final delivery = deliverRemoteNotification(
        outbox.queue.api,
        arguments,
        shouldStop: () => _retiring,
      );
      _remoteDelivery = delivery;
      try {
        return await delivery;
      } finally {
        if (identical(_remoteDelivery, delivery)) _remoteDelivery = null;
      }
    }
    return _drainOutbox(outbox.queue);
  }
}

class BackgroundOutbox {
  BackgroundOutbox._(this.queue, this._channel) : scope = queue.api.ownerScope {
    queue.addListener(reconcile);
  }

  final OperationsQueue queue;
  final String scope;
  final MethodChannel _channel;
  Future<void>? _publishing;
  ({bool pending, int revision})? _published;
  bool _dirty = false;
  bool _closed = false;

  void reconcile() {
    if (_closed || !queue.api.isActive) return;
    _dirty = true;
    _publishing ??= _publish().whenComplete(() {
      _publishing = null;
      if (_dirty) reconcile();
    });
  }

  Future<void> reconcileSaved() async {
    reconcile();
    await _publishing;
  }

  Future<void> _publish() async {
    while (_dirty && !_closed && queue.api.isActive) {
      _dirty = false;
      final revision = queue.saveRevision;
      late final bool pending;
      try {
        pending = await _hasPending(queue);
      } catch (_) {
        // An unreadable outbox may still contain scheduled work.
        continue;
      }
      if (_closed || !queue.api.isActive) break;
      if (_published?.pending == pending &&
          (!pending || _published?.revision == revision)) {
        continue;
      }
      if (await _request(pending ? 'schedule' : 'cancel')) {
        _published = (pending: pending, revision: revision);
      }
    }
    _dirty = false;
  }

  Future<bool> _request(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method, {'scope': scope}) ==
          true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> cancel() async {
    await _publishing;
    await _request('cancel');
    _published = null;
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    queue.removeListener(reconcile);
  }
}

Future<void> runBackgroundSync(
  OperationsSession? session, {
  MethodChannel channel = backgroundSyncChannel,
}) async {
  var stopping = false;
  final elapsed = Stopwatch()..start();
  bool shouldStop() =>
      stopping || elapsed.elapsed >= const Duration(seconds: 45);
  channel.setMethodCallHandler((call) async {
    if (call.method != 'requestStop') throw MissingPluginException();
    stopping = true;
    return true;
  });

  var outcome = 'retry';
  OperationsQueue? queue;
  try {
    final scope = await channel.invokeMethod<String>('nextScope');
    if (scope == null || !_scopeFormat.hasMatch(scope) || session == null) {
      outcome = 'done';
    } else if (!shouldStop()) {
      session.confirmCredentialStorageLease();
      switch (await session.restoreForBackground(scope)) {
        case BackgroundSessionRestore.done:
          outcome = 'done';
        case BackgroundSessionRestore.retry:
          break;
        case BackgroundSessionRestore.restored:
          queue = OperationsQueue(
            OperationsApi(session),
            autoSynchronize: false,
          );
          outcome = await _drainOutbox(queue, shouldStop: shouldStop);
          if (queue.storageError == null) {
            await SyncIssueAlerts.checkBackground(
              queue,
              shouldStop: shouldStop,
            );
          }
      }
    }
  } catch (_) {
    // A future OS attempt can recover a transient channel or storage failure.
  } finally {
    await queue?.storageSettled;
    await queue?.api.storageSettled;
    await session?.storageSettled;
    queue?.dispose();
    session?.dispose();
    try {
      await channel.invokeMethod<bool>('complete', {'outcome': outcome});
    } finally {
      channel.setMethodCallHandler(null);
    }
  }
}

Future<bool> _hasPending(OperationsQueue queue) async =>
    (await queue.entries()).any((entry) => entry.canSynchronize);

Future<String> _drainOutbox(
  OperationsQueue queue, {
  bool Function()? shouldStop,
}) async {
  try {
    if (!queue.api.isActive) return 'retry';
    await queue.synchronize(shouldStop: shouldStop);
    return queue.storageError != null || await _hasPending(queue)
        ? 'retry'
        : 'done';
  } catch (_) {
    return 'retry';
  }
}
