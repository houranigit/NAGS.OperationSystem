import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:operations_system_flutter/data/background_sync.dart';
import 'package:operations_system_flutter/data/flight_lifecycle_ack.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/operations_queue.dart';
import 'package:operations_system_flutter/data/session.dart';

const _storageChannel = MethodChannel('nags.operations/storage');
const _alertsChannel = MethodChannel('nags.operations/alerts');
const _origin = 'station.test';
const _subject = 'station-employee';
const _version = 'AAAAAAAAAAE=';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late Directory directory;
  late OperationsSession session;
  late OperationsQueue queue;
  BackgroundOutbox? registration;
  late List<http.Request> uploads;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nags-background-');
    FlutterSecureStorage.setMockInitialValues({});
    registration = null;
    uploads = [];
    session = _session((request) async {
      uploads.add(request);
      return _acknowledge();
    });
    await session.signIn('station@example.test', 'fixture');
    queue = OperationsQueue(
      OperationsApi(session, dataDirectory: directory),
      autoSynchronize: false,
      onSaved: () async => registration?.reconcileSaved(),
    );
    messenger.setMockMethodCallHandler(_storageChannel, (_) async {
      return directory.path;
    });
  });

  tearDown(() async {
    backgroundSyncChannel.setMethodCallHandler(null);
    messenger.setMockMethodCallHandler(backgroundSyncChannel, null);
    messenger.setMockMethodCallHandler(_storageChannel, null);
    messenger.setMockMethodCallHandler(_alertsChannel, null);
    queue.dispose();
    session.dispose();
    await directory.delete(recursive: true);
  });

  Future<Object?> platformCall(String name, [Object? arguments]) async {
    final answer = Completer<ByteData?>();
    final codec = backgroundSyncChannel.codec;
    await messenger.handlePlatformMessage(
      backgroundSyncChannel.name,
      codec.encodeMethodCall(MethodCall(name, arguments)),
      answer.complete,
    );
    return codec.decodeEnvelope((await answer.future)!);
  }

  test(
    'reconciles each durable save and drains only the claimed outbox',
    () async {
      final commands = <String>[];
      final claim = Completer<bool>();
      final schedule = Completer<bool>();
      final scope = queue.api.ownerScope;
      messenger.setMockMethodCallHandler(backgroundSyncChannel, (call) async {
        if (call.method == 'claim') {
          commands.add(call.method);
          return claim.future;
        }
        expect(call.arguments, {'scope': scope});
        commands.add(call.method);
        if (call.method == 'schedule') return schedule.future;
        return true;
      });
      final bridge = BackgroundSync(session);
      final first = bridge.claim();
      expect(identical(bridge.claim(), first), isTrue);
      expect(await platformCall('drain', {'scope': scope}), 'retry');
      claim.complete(true);
      await first;
      final outbox = bridge.attach(queue);
      registration = outbox;
      addTearDown(() => bridge.detach(outbox));
      await _until(() => commands.length == 2);
      var confirmed = false;
      final save = _save(queue, 'first').then((_) => confirmed = true);
      await _until(() => commands.length == 3);
      expect((await queue.entries()).single.id, 'first');
      expect(confirmed, isFalse);
      schedule.complete(true);
      await save;
      await _save(queue, 'second');
      await _until(() => commands.length == 4);

      final otherScope = operationsOwnerScope(
        Uri.https(_origin),
        'someone else',
      );
      expect(await platformCall('drain', {'scope': otherScope}), 'done');
      expect(uploads, isEmpty);
      expect(await platformCall('drain', {'scope': scope}), 'done');
      await _until(() => commands.length == 5);
      expect(commands, ['claim', 'cancel', 'schedule', 'schedule', 'cancel']);
      expect(uploads.map((item) => item.body), [
        '{"saved":"first"}',
        '{"saved":"second"}',
      ]);
      expect(uploads.map((item) => item.headers['if-match']), [
        '"$_version"',
        '"$_version"',
      ]);
      expect(await queue.entries(), isEmpty);
      expect(await platformCall('quiesce'), isTrue);
      expect(await platformCall('drain', {'scope': scope}), 'retry');
      await expectLater(
        _save(queue, 'after-retirement'),
        throwsA(isA<OperationsException>()),
      );
    },
  );

  test(
    'a rejected scheduler request leaves the save eligible for retry',
    () async {
      var schedulerAvailable = false;
      var rejected = false;
      var scheduled = false;
      messenger.setMockMethodCallHandler(backgroundSyncChannel, (call) async {
        if (call.method != 'schedule') return true;
        if (!schedulerAvailable) rejected = true;
        if (schedulerAvailable) scheduled = true;
        return schedulerAvailable;
      });
      final bridge = BackgroundSync(session);
      await bridge.claim();
      final outbox = bridge.attach(queue);
      registration = outbox;
      addTearDown(() => bridge.detach(outbox));

      await _save(queue, 'retained');
      expect(rejected, isTrue);
      expect((await queue.entries()).single.id, 'retained');

      schedulerAvailable = true;
      await outbox.reconcileSaved();
      expect(scheduled, isTrue);
    },
  );

  test(
    'an expiring headless task commits its reply before leaving work to retry',
    () async {
      await _save(queue, 'one');
      await _save(queue, 'two');
      final results = <String>[];
      messenger.setMockMethodCallHandler(backgroundSyncChannel, (call) async {
        if (call.method == 'nextScope') return queue.api.ownerScope;
        expect(call.method, 'complete');
        results.add(call.arguments['outcome'] as String);
        return true;
      });

      await runBackgroundSync(
        _session((request) async {
          uploads.add(request);
          expect(await platformCall('requestStop'), isTrue);
          return _acknowledge();
        }),
      );
      expect(results, ['retry']);
      expect((await queue.entries()).single.id, 'two');

      await runBackgroundSync(
        _session((request) async {
          uploads.add(request);
          return _acknowledge();
        }),
      );
      expect(results, ['retry', 'done']);
      expect(uploads.map((item) => item.body), [
        '{"saved":"one"}',
        '{"saved":"two"}',
      ]);
      expect(await queue.entries(), isEmpty);
    },
  );

  test(
    'a headless write leaves lifecycle evidence when the outbox is drained',
    () async {
      await _save(queue, 'one');
      messenger.setMockMethodCallHandler(backgroundSyncChannel, (call) async {
        if (call.method == 'nextScope') return queue.api.ownerScope;
        expect(call.method, 'complete');
        expect(call.arguments, {'outcome': 'done'});
        return true;
      });
      await runBackgroundSync(
        _session(
          (_) async => http.Response(
            jsonEncode({
              'id': 'one',
              'stationId': 'fixture-station',
              'stationTimeZoneId': 'America/Chicago',
              'rowVersion': 'AAAAAAAAAAI=',
              'isFlight': true,
              'isAutoClosed': false,
              'scheduledArrivalUtc': '2026-12-10T14:00:00Z',
              'scheduledDepartureUtc': '2026-12-10T15:00:00Z',
              'hasCancellationSubmission': false,
              'arrivalSubmissions': [
                {'ata': '2026-12-10T14:00:00Z'},
              ],
              'departureSubmissions': [
                {'atd': '2026-12-10T15:00:00Z'},
              ],
              'cancellationSubmissions': [],
              'returnToRamps': [],
            }),
            200,
          ),
        ),
      );
      expect(await queue.entries(), isEmpty);
      final acknowledgments = FlightTerminalAcks.of(queue.api);
      await acknowledgments.ready;
      final stored = acknowledgments.snapshot[('one', 'fixture-station')];
      expect(stored?.rowVersion, 'AAAAAAAAAAI=');
      expect(stored?.excludes(DateTime.utc(2026, 12, 11, 3)), isFalse);
      expect(stored?.excludes(DateTime.utc(2026, 12, 11, 3, 1)), isTrue);
    },
  );

  test(
    'a background acknowledgment for a different flight keeps the request',
    () async {
      await _save(queue, 'one');
      messenger.setMockMethodCallHandler(backgroundSyncChannel, (call) async {
        if (call.method == 'nextScope') return queue.api.ownerScope;
        expect(call.method, 'complete');
        expect(call.arguments, {'outcome': 'retry'});
        return true;
      });
      await runBackgroundSync(
        _session((_) async {
          return http.Response(
            '{"id":"another-flight","rowVersion":"$_version"}',
            200,
          );
        }),
      );
      final entry = (await queue.entries()).single;
      expect(entry.id, 'one');
      expect(entry.attempted, isTrue);
      expect(entry.state, QueuedOperationState.pending);
    },
  );

  test(
    'a headless review alert retries denied delivery and deduplicates success',
    () async {
      await _save(queue, 'one');
      await _save(queue, 'two');
      var permitted = false;
      var posted = 0;
      var preferences = 0;
      messenger.setMockMethodCallHandler(backgroundSyncChannel, (call) async {
        if (call.method == 'nextScope') return queue.api.ownerScope;
        expect(call.method, 'complete');
        expect(call.arguments, {'outcome': 'retry'});
        return true;
      });
      messenger.setMockMethodCallHandler(_alertsChannel, (call) async {
        expect(call.method, 'postSyncIssue');
        expect(call.arguments['scope'], queue.api.ownerScope);
        expect(call.arguments['title'], isNotEmpty);
        posted++;
        return permitted;
      });

      Future<void> run() => runBackgroundSync(
        _session((request) async {
          if (request.url.path == '/api/v1/notifications/me/preferences') {
            preferences++;
            return http.Response('{"enabled":true,"syncIssues":true}', 200);
          }
          return request.url.path.contains('/one/')
              ? http.Response('{"title":"Review this work"}', 409)
              : http.Response('', 503);
        }),
      );

      await run();
      expect(posted, 1);
      permitted = true;
      await run();
      expect(posted, 2);
      await run();
      expect(posted, 2);
      expect(preferences, 2);
      expect((await queue.entries()).map((entry) => entry.state), [
        QueuedOperationState.review,
        QueuedOperationState.pending,
      ]);
    },
  );
}

OperationsSession _session(
  Future<http.Response> Function(http.Request) upload,
) {
  final claims = base64UrlEncode(utf8.encode(jsonEncode({'sub': _subject})));
  return OperationsSession(
    baseUrl: Uri.https(_origin),
    client: MockClient((request) {
      if (request.url.path.endsWith('/login')) {
        return Future.value(
          http.Response(
            jsonEncode({
              'accessToken': 'fixture.$claims.signature',
              'refreshToken': 'fixture-refresh',
              'accessTokenExpiresAtUtc': '2099-01-01T00:00:00Z',
              'refreshTokenExpiresAtUtc': '2099-02-01T00:00:00Z',
            }),
            200,
          ),
        );
      }
      return upload(request);
    }),
  );
}

http.Response _acknowledge() =>
    http.Response('{"rowVersion":"$_version"}', 200);

Future<void> _save(OperationsQueue queue, String id) => queue.enqueue(
  id: id,
  label: 'Scheduled flight work',
  method: 'PUT',
  path: '/api/v1/operations/flights/$id/operations-batch',
  flightId: id,
  ifMatch: _version,
  body: {'saved': id},
);

Future<void> _until(bool Function() condition) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue);
}
