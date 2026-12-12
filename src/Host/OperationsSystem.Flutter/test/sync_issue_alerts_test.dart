import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/operations_queue.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/data/sync_issue_alerts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'alerts only for newly observed queue issues with preferences verified',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp(
        'nags-sync-alert-test',
      );
      addTearDown(() => directory.delete(recursive: true));
      var preferenceReads = 0;
      var posts = 0;
      var allowed = false;
      final session = OperationsSession(
        baseUrl: Uri.https('operations.example.test'),
        client: MockClient((request) async {
          switch (request.url.path) {
            case '/api/v1/identity/auth/mobile/login':
              return http.Response(
                '{"accessToken":"fixture.eyJzdWIiOiJhY2NvdW50In0.fixture",'
                '"accessTokenExpiresAtUtc":"2099-01-01T00:00:00Z",'
                '"refreshToken":"fixture",'
                '"refreshTokenExpiresAtUtc":"2099-01-02T00:00:00Z"}',
                200,
              );
            case '/api/v1/notifications/me/preferences':
              preferenceReads++;
              return http.Response(
                '{"enabled":true,"syncIssues":$allowed}',
                200,
              );
            case '/api/v1/operations/flights/fixture':
              return http.Response('', 409);
            default:
              fail('Unexpected fixture request');
          }
        }),
      );
      addTearDown(session.dispose);
      await session.signIn('employee@example.test', 'fixture-password');
      final api = OperationsApi(session, dataDirectory: directory);

      const channel = MethodChannel('nags.operations/alerts');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'peekTap') return null;
        if (call.method == 'postSyncIssue') {
          posts++;
          expect((call.arguments as Map)['scope'], hasLength(64));
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final queue = OperationsQueue(api, autoSynchronize: false);
      addTearDown(queue.dispose);
      final alerts = SyncIssueAlerts(
        api: api,
        queue: queue,
        onOpenSyncHub: () => fail('Unexpected alert navigation'),
      );
      Future<void> save(String id) => queue.enqueue(
        id: id,
        label: 'Save work',
        method: 'POST',
        path: '/api/v1/operations/flights/fixture',
        body: const {},
      );

      await alerts.start();
      await save('first');
      await alerts.refresh();
      expect(preferenceReads, 0);
      expect(posts, 0);

      await queue.synchronize();
      expect((await queue.entries()).single.state, QueuedOperationState.review);
      await alerts.refresh();
      expect(preferenceReads, 1);
      expect(posts, 0);

      allowed = true;
      await save('second');
      await queue.synchronize();
      await alerts.refresh();
      expect(preferenceReads, 2);
      expect(posts, 1);
      alerts.dispose();

      final restored = SyncIssueAlerts(
        api: OperationsApi(session, dataDirectory: directory),
        queue: queue,
        onOpenSyncHub: () => fail('Unexpected alert navigation'),
      );
      addTearDown(restored.dispose);
      await restored.start();
      expect(preferenceReads, 2);
      expect(posts, 1);
    },
  );

  test(
    'a pending tap is acknowledged after an eligible handler accepts it',
    () async {
      final api = _TapApi();
      final queue = _EmptyQueue();
      addTearDown(api.session.dispose);
      addTearDown(queue.dispose);
      var ready = false;
      var opened = 0;
      var acknowledgments = 0;
      String? pending = 'legacy';
      final alerts = SyncIssueAlerts(
        api: api,
        queue: queue,
        onOpenSyncHub: () {
          if (!ready) throw FlutterError('Navigator not ready');
          opened++;
        },
      );
      addTearDown(alerts.dispose);
      final channel = _mockAlertsChannel((call) async {
        switch (call.method) {
          case 'peekTap':
            return pending;
          case 'ackTap':
            expect(opened, 1);
            expect((call.arguments as Map)['tapId'], pending);
            if (++acknowledgments == 1) return false;
            pending = null;
            return true;
          default:
            return true;
        }
      });
      addTearDown(channel);

      await alerts.start();
      expect(acknowledgments, 0);
      ready = true;
      await alerts.refresh();
      expect(pending, 'legacy');
      await alerts.refresh();
      expect(pending, isNull);
      expect(opened, 1);
      expect(acknowledgments, 2);
    },
  );

  test('a superseding tap is reopened with its own receipt', () async {
    final api = _TapApi();
    final queue = _EmptyQueue();
    addTearDown(api.session.dispose);
    addTearDown(queue.dispose);
    String? pending = 'first';
    final acknowledgments = <String>[];
    var opened = 0;
    final alerts = SyncIssueAlerts(
      api: api,
      queue: queue,
      onOpenSyncHub: () => opened++,
    );
    addTearDown(alerts.dispose);
    final channel = _mockAlertsChannel((call) async {
      switch (call.method) {
        case 'peekTap':
          return pending;
        case 'ackTap':
          final tapId = (call.arguments as Map)['tapId'] as String;
          acknowledgments.add(tapId);
          if (tapId == 'first') {
            pending = 'second';
            await alerts.refresh();
            return false;
          }
          expect(tapId, pending);
          pending = null;
          return true;
        default:
          return true;
      }
    });
    addTearDown(channel);

    await alerts.start();
    expect(acknowledgments, ['first', 'second']);
    expect(opened, 2);
    expect(pending, isNull);
  });

  test(
    'a late peek cannot open or acknowledge for an inactive account',
    () async {
      final api = _TapApi();
      final queue = _EmptyQueue();
      final peeked = Completer<void>();
      final receipt = Completer<String>();
      addTearDown(api.session.dispose);
      addTearDown(queue.dispose);
      final alerts = SyncIssueAlerts(
        api: api,
        queue: queue,
        onOpenSyncHub: () => fail('An inactive account cannot open a route'),
      );
      addTearDown(alerts.dispose);
      final channel = _mockAlertsChannel((call) async {
        switch (call.method) {
          case 'peekTap':
            peeked.complete();
            return receipt.future;
          case 'ackTap':
            fail('The inactive account must leave the receipt intact');
          default:
            return true;
        }
      });
      addTearDown(channel);

      final starting = alerts.start();
      await peeked.future;
      api.active = false;
      receipt.complete('pending-owner-tap');
      await starting;
    },
  );
}

VoidCallback _mockAlertsChannel(Future<Object?> Function(MethodCall) handler) {
  const channel = MethodChannel('nags.operations/alerts');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, handler);
  return () => messenger.setMockMethodCallHandler(channel, null);
}

class _TapApi implements OperationsApi {
  @override
  final session = OperationsSession(
    baseUrl: Uri.https('operations.example.test'),
  );

  @override
  String get subject => 'fixture-account';

  @override
  String get ownerScope => operationsOwnerScope(session.origin, subject);

  bool active = true;

  @override
  bool get isActive => active;

  @override
  Future<CachedResponse?> cached(String key) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EmptyQueue extends ChangeNotifier implements OperationsQueue {
  @override
  Future<List<QueuedOperation>> entries() async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
