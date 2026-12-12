import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';

import 'account.dart';
import 'operations_api.dart';
import 'session.dart';

const remoteNotificationsChannel = MethodChannel(
  'nags.operations/remote-notifications',
);
const _background = MethodChannel('nags.operations/background-sync');
const _notifications = '/api/v1/notifications';
final _guid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
const _categories = {
  'StaffAssignedToFlight': NotificationPreference.flightAssignments,
  'EmployeeInvitedToFlight': NotificationPreference.flightInvitations,
  'FlightScheduleUpdated': NotificationPreference.scheduleChanges,
  'FlightSubmissionUpdated': NotificationPreference.colleagueEdits,
  'FlightReminder': NotificationPreference.flightReminders,
  'FlightSharedWithEmployee': NotificationPreference.directShares,
  'FlightSharedWithStation': NotificationPreference.stationShares,
};

enum RemoteNotificationPlatform {
  android('Android'),
  ios('Ios');

  const RemoteNotificationPlatform(this.apiValue);
  final String apiValue;
}

typedef RemoteNotificationTap = ({String notificationId, String? flightId});

/// Owns the authenticated FID registration and accepts scoped device taps.
class RemoteNotifications {
  RemoteNotifications(
    this.api, {
    required this.open,
    this.platform = RemoteNotificationPlatform.android,
    this._channel = remoteNotificationsChannel,
  }) : _credentialGeneration = api.session.credentialGeneration;

  static RemoteNotifications? _owner;
  final OperationsApi api;
  final Future<bool> Function(RemoteNotificationTap tap) open;
  final RemoteNotificationPlatform platform;
  final MethodChannel _channel;
  final int _credentialGeneration;
  Future<void>? _refreshing;
  Future<Object?>? _registrationWrite;
  bool _refreshAgain = false;
  bool _enabled = false;
  bool _disposed = false;
  int _activation = 0;
  bool _opening = false;
  bool _tapAgain = false;
  String? _registered;
  String? _attempted;
  String? _openedTap;

  bool get _active =>
      _enabled && !_disposed && identical(_owner, this) && api.isActive;

  void start() {
    if (_disposed || _enabled) return;
    _enabled = true;
    _activation++;
    _owner = this;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'registrationChanged') await refresh();
      if (call.method == 'remoteTapped') await openPending();
    });
  }

  Future<void> refresh() async {
    if (!_active) return;
    final pending = _refreshing;
    if (pending != null) {
      _refreshAgain = true;
      return pending;
    }
    final refresh = _refreshRegistration(_activation);
    _refreshing = refresh;
    try {
      await refresh;
    } finally {
      if (identical(_refreshing, refresh)) _refreshing = null;
    }
  }

  Future<void> _refreshRegistration(int generation) async {
    bool current() => _active && generation == _activation;
    do {
      _refreshAgain = false;
      try {
        final registration = await _invoke<Map<Object?, Object?>>('prepare', {
          'origin': api.session.origin.toString(),
          'recipient': api.subject,
        });
        if (!current() || registration == null) return;
        final fid = registration['fid'];
        final deviceId = registration['deviceId'];
        if (fid is String &&
            fid.isNotEmpty &&
            fid != _registered &&
            deviceId is String &&
            _guid.hasMatch(deviceId)) {
          _attempted = fid;
          final write = api.request(
            'POST',
            '$_notifications/me/devices',
            body: {
              'token': fid,
              'platform': platform.apiValue,
              'deviceId': deviceId,
              'locale': PlatformDispatcher.instance.locale.toLanguageTag(),
              'appVersion': registration['appVersion'],
            },
          );
          _registrationWrite = write;
          try {
            await write;
          } finally {
            if (identical(_registrationWrite, write)) _registrationWrite = null;
          }
          if (current() &&
              await _invoke<bool>('confirm', {'fid': fid}) == true &&
              current()) {
            _registered = fid;
          }
        }
      } on OperationsException {
        // A foreground, reconnect or periodic refresh can retry enrollment.
      }
      if (current()) unawaited(openPending());
    } while (_refreshAgain && current());
  }

  Future<void> openPending() async {
    if (!_active) return;
    if (_opening) {
      _tapAgain = true;
      return;
    }
    _opening = true;
    final generation = _activation;
    bool current() => _active && generation == _activation;
    try {
      do {
        _tapAgain = false;
        final tap = await _invoke<Map<Object?, Object?>>('peekTap');
        if (!current() || tap == null || tap['tapId'] is! String) continue;
        final tapId = tap['tapId']! as String;
        final notificationId = _tapGuid(tap['notificationId']);
        if (_openedTap != tapId && notificationId != null) {
          if (!await open((
                notificationId: notificationId,
                flightId: _tapGuid(tap['flightId']),
              )) ||
              !current()) {
            continue;
          }
          _openedTap = tapId;
        }
        if (current()) await _invoke<bool>('ackTap', {'tapId': tapId});
      } while (_tapAgain && current());
    } finally {
      _opening = false;
    }
  }

  /// Fences native delivery before waiting for an already-sent registration.
  Future<void> stop({required bool revoke}) async {
    if (!_enabled) return;
    _enabled = false;
    _activation++;
    _refreshing = null;
    final sentRegistration = _registrationWrite;
    final registered = _registered;
    final attempted = _attempted;
    _registered = null;
    _attempted = null;
    final stored = await _invoke<String>('stop', {'unregister': true});
    try {
      await sentRegistration;
    } on OperationsException {
      // An unknown registration outcome is still eligible for revocation.
    }
    final destinations = {registered, attempted, stored}.nonNulls;
    if (destinations.isNotEmpty && revoke && api.isActive) {
      try {
        await Future.wait([
          for (final fid in destinations)
            api.request(
              'POST',
              '$_notifications/me/devices/revoke',
              body: {'token': fid},
            ),
        ]).timeout(const Duration(seconds: 3));
      } on OperationsException {
        // Native ownership was removed before the best-effort server revoke.
      } on TimeoutException {
        // Leave sign-out available during a network outage.
      }
    }
  }

  Future<T?> _invoke<T>(
    String method, [
    Map<String, Object?> args = const {},
  ]) => _platform<T>(_channel, method, {'scope': api.ownerScope, ...args});

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (api.session.credentialGeneration != _credentialGeneration) {
      unawaited(stop(revoke: false));
    }
    if (identical(_owner, this)) {
      _owner = null;
      _channel.setMethodCallHandler(null);
    }
  }
}

String? _tapGuid(Object? value) {
  final id = value is String ? value.toLowerCase() : null;
  return id != null && _guid.hasMatch(id) ? id : null;
}

/// Uses the authenticated Notifications APIs to verify the hint and read its
/// current display text. FCM arguments never enter the Inbox cache or UI.
Future<String> deliverRemoteNotification(
  OperationsApi api,
  Object? argument, {
  required bool Function() shouldStop,
  MethodChannel channel = remoteNotificationsChannel,
}) async {
  if (argument is! Map ||
      argument['scope'] != api.ownerScope ||
      argument['id'] is! String ||
      argument['createdAt'] is! String ||
      argument['expiresAt'] is! int) {
    return 'done';
  }
  final id = argument['id'] as String;
  final kind = argument['kind'];
  final category = _categories[kind];
  final createdAt = DateTime.tryParse(argument['createdAt'] as String);
  final expiresAt = argument['expiresAt'] as int;
  if (!_guid.hasMatch(id) || category == null || createdAt == null) {
    return 'done';
  }
  bool expired() => DateTime.now().millisecondsSinceEpoch >= expiresAt;
  if (expired() || !api.isActive) return 'done';
  if (shouldStop()) return 'retry';

  try {
    final raw = await api.read('$_notifications/me/preferences');
    if (raw is! Map ||
        raw[NotificationPreference.enabled.name] != true ||
        raw[category.name] != true) {
      return 'done';
    }
    Map<String, dynamic>? message;
    // Stop once the list reaches older records. A bounded lookup keeps a burst
    // of pushes from occupying the native account lease indefinitely.
    for (var page = 1; page <= 4; page++) {
      if (shouldStop()) return 'retry';
      if (!api.isActive || expired()) return 'done';
      final response = await api.read(
        '$_notifications/me',
        query: {'page': '$page', 'pageSize': '100'},
      );
      if (response is! Map || response['items'] is! List) return 'retry';
      final rows = (response['items'] as List)
          .whereType<Map<String, dynamic>>();
      message = rows.where((row) => row['id'] == id).firstOrNull;
      final oldestTime = rows.lastOrNull?['createdAtUtc'];
      final oldest = oldestTime is String
          ? DateTime.tryParse(oldestTime)
          : null;
      if (message != null ||
          response['hasNextPage'] != true ||
          (oldest != null && oldest.isBefore(createdAt))) {
        break;
      }
    }
    if (message == null ||
        message['kind'] != kind ||
        message['isRead'] == true) {
      return 'done';
    }
    if (shouldStop()) return 'retry';
    if (!api.isActive || expired()) return 'done';
    final arabic = PlatformDispatcher.instance.locale.languageCode == 'ar';
    String? text(String key) {
      final localized = message![arabic ? '${key}Ar' : '${key}En'];
      if (localized is String && localized.trim().isNotEmpty) return localized;
      final english = message['${key}En'];
      return english is String ? english : null;
    }

    final payload = message['payload'];
    if (kind == 'FlightReminder') {
      final arrival = payload is Map ? payload['scheduledArrivalUtc'] : null;
      final stamp = arrival is String ? DateTime.tryParse(arrival) : null;
      if (stamp == null || !DateTime.now().isBefore(stamp)) return 'done';
    }
    final outcome = await _platform<String>(channel, 'post', {
      'scope': api.ownerScope,
      'id': id,
      'title': text('title'),
      'body': text('body'),
      'flightId': payload is Map ? payload['flightId'] : null,
    });
    return (outcome != 'done' || shouldStop()) && !expired() ? 'retry' : 'done';
  } on OperationsException catch (failure) {
    return api.isActive &&
            !expired() &&
            (failure.statusCode == null ||
                failure.statusCode == 429 ||
                failure.statusCode! >= 500)
        ? 'retry'
        : 'done';
  }
}

Future<void> runRemoteNotification(OperationsSession? session) async {
  var stopped = false;
  _background.setMethodCallHandler((call) async {
    if (call.method != 'requestStop') throw MissingPluginException();
    stopped = true;
    return true;
  });
  var outcome = 'retry';
  try {
    final scope = await _background.invokeMethod<String>('nextScope');
    final signal = await _background.invokeMethod<Object?>('nextRemote');
    if (stopped) return;
    if (session == null || scope == null || signal is! Map) {
      outcome = 'done';
      return;
    }
    session.confirmCredentialStorageLease();
    switch (await session.restoreForBackground(scope)) {
      case BackgroundSessionRestore.done:
        outcome = 'done';
      case BackgroundSessionRestore.retry:
        break;
      case BackgroundSessionRestore.restored:
        outcome = await deliverRemoteNotification(
          OperationsApi(session),
          signal,
          shouldStop: () => stopped,
        );
    }
  } on Exception {
    // The platform can retry when the lease and network are available again.
  } finally {
    await session?.storageSettled;
    session?.dispose();
    _background.setMethodCallHandler(null);
    await _background.invokeMethod<bool>('complete', {'outcome': outcome});
  }
}

Future<T?> _platform<T>(
  MethodChannel channel,
  String method,
  Map<String, Object?> args,
) async {
  try {
    return await channel.invokeMethod<T>(method, args);
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

RemoteNotificationPlatform? get remoteNotificationPlatform {
  if (Platform.isAndroid) return RemoteNotificationPlatform.android;
  if (Platform.isIOS) return RemoteNotificationPlatform.ios;
  return null;
}
