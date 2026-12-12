import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/remote_notifications.dart';
import 'package:operations_system_flutter/data/session.dart';

const _channel = MethodChannel('test/employee-push');
const _path = '/api/v1/notifications/me';
const _subject = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
const _notificationId = '11111111-2222-4333-8444-555555555555';
const _deviceId = '11111111-3333-4333-8444-555555555555';
const _flight = '11111111-4444-4333-8444-555555555555';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  for (final platform in RemoteNotificationPlatform.values) {
    test(
      '${platform.name} enrolls its Firebase installation only after authorized registration',
      () async {
        final operations = <String>[];
        final api = await _api((request) async {
          final body = jsonDecode(request.body) as Map;
          expect(request.method, 'POST');
          expect(body['token'], 'fixture-fid');
          switch (request.url.path) {
            case '$_path/devices':
              expect(
                body['platform'],
                platform == RemoteNotificationPlatform.ios ? 'Ios' : 'Android',
              );
              expect(body['deviceId'], _deviceId);
              expect(body['appVersion'], '1.0');
              operations.add('registration accepted');
            case '$_path/devices/revoke':
              operations.add('server revoked');
            default:
              fail('Unexpected API endpoint');
          }
          return http.Response('', 204);
        });
        Map<String, String>? tap = {
          'tapId': 'fixture-receipt',
          'notificationId': _notificationId,
          'flightId': _flight,
        };
        final acknowledged = Completer<void>();
        messenger.setMockMethodCallHandler(_channel, (call) async {
          final args = call.arguments as Map;
          expect(args['scope'], api.ownerScope);
          switch (call.method) {
            case 'prepare':
              expect(args['recipient'], _subject);
              expect(args['origin'], api.session.origin.toString());
              return {
                'fid': 'fixture-fid',
                'deviceId': _deviceId,
                'appVersion': '1.0',
              };
            case 'confirm':
              operations.add('native authorized');
              return true;
            case 'peekTap':
              return tap;
            case 'ackTap':
              expect(args['tapId'], 'fixture-receipt');
              operations.add('tap acknowledged');
              tap = null;
              acknowledged.complete();
              return true;
            case 'stop':
              operations.add('native stopped');
              return 'fixture-fid';
            default:
              fail('Unexpected native method');
          }
        });
        final registration = RemoteNotifications(
          api,
          platform: platform,
          channel: _channel,
          open: (tap) async {
            expect(tap, (notificationId: _notificationId, flightId: _flight));
            operations.add('opened');
            return true;
          },
        );
        addTearDown(registration.dispose);
        registration.start();
        await registration.refresh();
        await acknowledged.future;
        await registration.refresh();
        await registration.stop(revoke: true);
        registration.start();
        await registration.refresh();
        expect(operations, [
          'registration accepted',
          'native authorized',
          'opened',
          'tap acknowledged',
          'native stopped',
          'server revoked',
          'registration accepted',
          'native authorized',
        ]);
      },
    );
  }

  test(
    'iOS accepts a retained schedule summary without online enrollment',
    () async {
      final api = await _api(
        (_) async => fail('A retained tap requires no API request'),
      );
      final calls = <String>[];
      messenger.setMockMethodCallHandler(_channel, (call) async {
        calls.add(call.method);
        final args = call.arguments as Map;
        expect(args['scope'], api.ownerScope);
        switch (call.method) {
          case 'peekTap':
            return {
              'tapId': 'synthetic-retained-receipt',
              'notificationId': _notificationId,
            };
          case 'ackTap':
            expect(args['tapId'], 'synthetic-retained-receipt');
            return true;
          default:
            fail('A retained tap requires no preparation or registration');
        }
      });
      final controller = RemoteNotifications(
        api,
        platform: RemoteNotificationPlatform.ios,
        channel: _channel,
        open: (tap) async {
          expect(tap.notificationId, _notificationId);
          expect(tap.flightId, isNull);
          calls.add('opened');
          return true;
        },
      );
      addTearDown(controller.dispose);
      controller.start();
      await controller.openPending();
      expect(calls, ['peekTap', 'opened', 'ackTap']);
    },
  );

  test(
    'retries receipt acknowledgment without opening the tap again',
    () async {
      final api = await _api(
        (_) async => fail('The receipt bridge does not make API requests'),
      );
      var opens = 0;
      var attempts = 0;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        switch (call.method) {
          case 'peekTap':
            return {
              'tapId': 'unacknowledged-receipt',
              'notificationId': _notificationId,
              'flightId': _flight,
            };
          case 'ackTap':
            return ++attempts == 2;
          default:
            fail('Unexpected native method');
        }
      });
      final controller = RemoteNotifications(
        api,
        channel: _channel,
        open: (tap) async {
          expect(tap, (notificationId: _notificationId, flightId: _flight));
          opens++;
          return true;
        },
      );
      addTearDown(controller.dispose);
      controller.start();
      await controller.openPending();
      await controller.openPending();
      expect(opens, 1);
      expect(attempts, 2);
    },
  );

  test(
    'scopes remote display to current account, enabled category and REST row',
    () async {
      final paths = <String>[];
      final posts = <Map<Object?, Object?>>[];
      var previouslyRead = false;
      var preference = false;
      bool? master;
      final api = await _api((request) async {
        final path = request.url.path;
        paths.add(path);
        switch (path) {
          case '$_path/preferences':
            return _json({'enabled': ?master, 'flightAssignments': preference});
          case _path:
            return _json({
              'items': [
                {
                  'id': _notificationId,
                  'kind': 'StaffAssignedToFlight',
                  'createdAtUtc': DateTime.now().toUtc().toIso8601String(),
                  'titleEn': 'Authorized title',
                  'bodyEn': 'Authorized body',
                  'isRead': previouslyRead,
                  'payload': {'flightId': _flight},
                },
              ],
              'hasNextPage': false,
            });
          default:
            fail('Unexpected API endpoint');
        }
      });
      messenger.setMockMethodCallHandler(_channel, (call) async {
        expect(call.method, 'post');
        posts.add(call.arguments as Map<Object?, Object?>);
        return 'done';
      });
      final signal = _signal(api);
      Future<String> deliver(Map<String, Object?> args) =>
          deliverRemoteNotification(
            api,
            args,
            channel: _channel,
            shouldStop: () => false,
          );

      expect(await deliver({...signal, 'scope': 'other workspace'}), 'done');
      expect(paths, isEmpty);
      preference = true;
      expect(await deliver(signal), 'done');
      expect(paths, ['$_path/preferences']);
      expect(posts, isEmpty);

      master = true;
      preference = false;
      expect(await deliver(signal), 'done');
      expect(paths.last, '$_path/preferences');
      expect(posts, isEmpty);

      preference = true;
      await deliver(signal);
      expect(posts.single, {
        'scope': api.ownerScope,
        'id': _notificationId,
        'title': 'Authorized title',
        'body': 'Authorized body',
        'flightId': _flight,
      });
      previouslyRead = true;
      await deliver(signal);
      expect(posts, hasLength(1));
    },
  );

  test('an owner change while delivery loads prevents late display', () async {
    final requestStarted = Completer<void>();
    final response = Completer<http.Response>();
    final api = await _api((request) async {
      expect(request.url.path, '$_path/preferences');
      requestStarted.complete();
      return response.future;
    });
    messenger.setMockMethodCallHandler(
      _channel,
      (_) async => fail('A retired owner cannot post'),
    );
    final delivery = deliverRemoteNotification(
      api,
      _signal(api),
      channel: _channel,
      shouldStop: () => false,
    );
    await requestStarted.future;
    api.retire();
    response.complete(_json({'enabled': true, 'flightAssignments': true}));
    expect(await delivery, 'done');
  });
}

Map<String, Object?> _signal(OperationsApi api) => {
  'scope': api.ownerScope,
  'id': _notificationId,
  'kind': 'StaffAssignedToFlight',
  'createdAt': DateTime.now().toUtc().toIso8601String(),
  'expiresAt': DateTime.now()
      .add(const Duration(hours: 1))
      .millisecondsSinceEpoch,
  'title': 'untrusted fixture title',
  'flightId': 'untrusted fixture flight',
};

Future<OperationsApi> _api(
  Future<http.Response> Function(http.Request) respond,
) async {
  final session = OperationsSession(
    baseUrl: Uri.https('station.example.test'),
    client: MockClient((request) async {
      if (request.url.path.endsWith('/mobile/login')) {
        final claims = base64Url.encode(
          utf8.encode(jsonEncode({'sub': _subject})),
        );
        return _json({
          'accessToken': 'header.$claims.signature',
          'accessTokenExpiresAtUtc': '2099-01-01T00:00:00Z',
          'refreshToken': 'fixture-refresh',
          'refreshTokenExpiresAtUtc': '2099-01-02T00:00:00Z',
        });
      }
      return respond(request);
    }),
  );
  addTearDown(session.dispose);
  await session.signIn('employee@example.test', 'fixture-password');
  return OperationsApi(session);
}

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);
