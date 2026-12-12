import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:operations_system_flutter/data/notifications.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/session.dart';

const _notifications = '/api/v1/notifications';
const _first = '2026-12-09T11:00:00.0000001+00:00';
const _second = '2026-12-09T12:00:00.0000001+00:00';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('nags-inbox-test');
  });
  tearDown(() async => directory.delete(recursive: true));

  test(
    'foreground hub hints coalesce and reveal only authorized HTTP rows',
    () async {
      final socket = _NotificationsSocket();
      final releasePage = Completer<void>();
      var pageReads = 0;
      var countReads = 0;
      final session = await _session('realtime-account', (request) async {
        switch (request.url.path) {
          case '$_notifications/me':
            if (++pageReads == 1) await releasePage.future;
            return _page(_item('http-$pageReads', _second, alreadyRead: true));
          case '$_notifications/me/unread-count':
            return _json({'count': ++countReads});
          default:
            fail('Unexpected request after a hub hint');
        }
      });
      final inbox = NotificationsController(
        _RealtimeApi(session, directory, () async => socket),
      );
      addTearDown(inbox.dispose);
      inbox.setRealtimeEnabled(true);
      await _waitFor(() => socket.sent.isNotEmpty);
      expect(socket.sent.first, '{"protocol":"json","version":1}\u001e');
      socket.emit({});
      await _waitFor(() => inbox.unreadCount == 1);
      expect(pageReads, 0);
      expect(inbox.items, isEmpty);

      inbox.setInboxVisible(true);
      for (var index = 0; index < 6; index++) {
        socket.hint();
      }
      await _waitFor(() => pageReads == 1);
      for (var index = 0; index < 6; index++) {
        socket.hint();
      }
      releasePage.complete();
      await _waitFor(() => inbox.items.singleOrNull?.id == 'http-2');
      await _waitFor(() => inbox.unreadCount == 3);
      expect(pageReads, 2);
      expect(countReads, 3);
      expect(inbox.items.single.title, 'Invitation');
    },
  );

  test(
    'going offline fences delayed data and hub reconnect catches up',
    () async {
      final staleSocket = _NotificationsSocket();
      final freshSocket = _NotificationsSocket();
      final reconnectedSocket = _NotificationsSocket();
      final sockets = [staleSocket, freshSocket, reconnectedSocket];
      final stalePage = Completer<http.Response>();
      var connections = 0;
      var pageReads = 0;
      var countReads = 0;
      final session = await _session('realtime-account', (request) async {
        switch (request.url.path) {
          case '$_notifications/me':
            if (++pageReads == 1) return stalePage.future;
            return _page(
              _item('authorized-$pageReads', _second, alreadyRead: true),
            );
          case '$_notifications/me/unread-count':
            countReads++;
            return _json({'count': 0});
          default:
            fail('Unexpected request during hub reconnect');
        }
      });
      final inbox = NotificationsController(
        _RealtimeApi(session, directory, () async => sockets[connections++]),
      );
      addTearDown(inbox.dispose);
      inbox.setInboxVisible(true);
      inbox.setRealtimeEnabled(true);
      await _waitFor(() => staleSocket.sent.isNotEmpty);
      staleSocket.emit({});
      await _waitFor(() => pageReads == 1);
      inbox.setRealtimeEnabled(false);
      stalePage.complete(_page(_item('ignored', _first)));
      await inbox.restore();
      expect(inbox.items, isEmpty);
      expect(staleSocket.readyState, WebSocket.closed);
      expect(countReads, 0);

      inbox.setRealtimeEnabled(true);
      await _waitFor(() => freshSocket.sent.isNotEmpty);
      freshSocket.emit({});
      await _waitFor(() => inbox.items.singleOrNull?.id == 'authorized-2');
      await _waitFor(() => countReads == 1);
      expect(pageReads, 2);
      expect(connections, 2);

      freshSocket.emit({'type': 7});
      await _waitFor(() => reconnectedSocket.sent.isNotEmpty);
      reconnectedSocket.emit({});
      await _waitFor(() => inbox.items.singleOrNull?.id == 'authorized-3');
      await _waitFor(() => countReads == 2);
      await inbox.restore();
      expect(pageReads, 3);
      expect(connections, 3);
    },
  );

  test('a device tap acknowledges only the exact notification', () async {
    const opened = '11111111-2222-4333-8444-555555555555';
    const uncached = '22222222-3333-4444-8555-666666666666';
    final marked = <String>[];
    final session = await _session('account', (request) async {
      switch ((request.method, request.url.path)) {
        case ('GET', '$_notifications/me'):
          return _json({
            'items': [_item(opened, _second), _item('unseen', _first)],
            'page': 1,
            'hasNextPage': false,
          });
        case ('POST', '$_notifications/$opened/read'):
          expect(request.body, isEmpty);
          marked.add(opened);
          return http.Response('', 204);
        case ('POST', '$_notifications/$uncached/read'):
          expect(request.body, isEmpty);
          marked.add(uncached);
          return http.Response('', 204);
        case ('GET', '$_notifications/me/unread-count'):
          return _json({'count': 3 - marked.length});
        default:
          fail('Unexpected request when acknowledging a single device alert');
      }
    });
    final api = OperationsApi(session, dataDirectory: directory);
    final inbox = NotificationsController(api);
    addTearDown(inbox.dispose);
    await inbox.refresh();
    await inbox.refreshUnreadCount();

    await inbox.markOpened(opened);
    expect(inbox.items.map((row) => row.isRead), [true, false]);
    expect(inbox.unreadCount, 2);
    await inbox.markOpened(uncached);
    expect(inbox.items.map((row) => row.isRead), [true, false]);
    expect(inbox.unreadCount, 1);
    expect(marked, [opened, uncached]);

    final saved = await api.cached('notifications.inbox.v1');
    expect(saved?.value, containsPair('readThrough', null));
    expect(saved?.value, containsPair('pendingThrough', null));
  });

  test('restarts offset paging after a message is deleted', () async {
    final remote = [
      for (var index = 0; index < 42; index++)
        _item(
          'message-$index',
          DateTime.utc(
            2026,
            12,
            9,
            12,
          ).subtract(Duration(minutes: index)).toIso8601String(),
        ),
    ];
    final pageReads = <int>[];
    final session = await _session('account', (request) async {
      switch ((request.method, request.url.path)) {
        case ('GET', '$_notifications/me'):
          final page = int.parse(request.url.queryParameters['page']!);
          final size = int.parse(request.url.queryParameters['pageSize']!);
          pageReads.add(page);
          return _json({
            'items': remote.skip((page - 1) * size).take(size).toList(),
            'page': page,
            'hasNextPage': page * size < remote.length,
          });
        case ('POST', '$_notifications/message-0/archive'):
          remote.removeAt(0);
          return http.Response('', 204);
        default:
          fail('Unexpected request during pagination');
      }
    });
    final inbox = NotificationsController(
      OperationsApi(session, dataDirectory: directory),
    );
    addTearDown(inbox.dispose);
    await inbox.refresh();
    await inbox.refresh(nextPage: true);
    expect(inbox.items, hasLength(40));

    await inbox.archive('message-0');
    expect(inbox.items, hasLength(39));
    await inbox.refresh(nextPage: true);
    await inbox.refresh(nextPage: true);
    await inbox.refresh(nextPage: true);

    expect(pageReads, [1, 2, 1, 2, 3]);
    expect(inbox.items.map((row) => row.id), remote.map((row) => row['id']));
    expect(inbox.hasNextPage, isFalse);
  });

  test('an archive permission denial clears saved inbox data', () async {
    final session = await _session('account', (request) async {
      switch ((request.method, request.url.path)) {
        case ('GET', '$_notifications/me'):
          return _page(_item('first', _first));
        case ('POST', '$_notifications/first/archive'):
          return http.Response('', 403);
        default:
          fail('Unexpected request during archive');
      }
    });
    final api = OperationsApi(session, dataDirectory: directory);
    final inbox = NotificationsController(api);
    addTearDown(inbox.dispose);
    await inbox.refresh();
    expect(inbox.items, hasLength(1));
    await expectLater(
      inbox.archive('first'),
      throwsA(
        isA<OperationsException>().having((e) => e.statusCode, 'status', 403),
      ),
    );
    expect(inbox.items, isEmpty);
    expect(inbox.hasNextPage, isFalse);
    expect(inbox.unreadCount, 0);

    final restored = NotificationsController(api);
    addTearDown(restored.dispose);
    await restored.restore();
    expect(restored.items, isEmpty);
  });

  test('does not mark a later 100 ns server tick that was outside the rendered cutoff', () async {
    const newer = '2026-12-09T11:00:00.0000002+00:00';
    final session = await _session('precise-account', (request) async {
      switch (request.url.path) {
        case '$_notifications/me':
          return _json({
            'items': [_item('later', newer), _item('shown', _first)],
            'page': 1,
            'hasNextPage': false,
          });
        case '$_notifications/me/read-inbox':
          expect(jsonDecode(request.body), {'throughCreatedAtUtc': _first});
          return _json({'readAtUtc': '2026-12-09T12:00:00Z', 'unreadCount': 1});
        default:
          fail('Unexpected request during precise cutoff verification');
      }
    });
    final inbox = NotificationsController(
      OperationsApi(session, dataDirectory: directory),
    );
    addTearDown(inbox.dispose);
    await inbox.refresh();
    await inbox.acknowledge([
      inbox.items.singleWhere((row) => row.id == 'shown'),
    ]);
    expect(inbox.items.map((row) => row.id), ['later', 'shown']);
    expect(inbox.items.first.isRead, isFalse);
    expect(inbox.items.last.isRead, isTrue);
  });

  test('persists the visible cutoff offline and retries it after controller restart', () async {
    var offline = false;
    var reads = 0;
    final session = await _session('first-account', (request) async {
      switch (request.url.path) {
        case '$_notifications/me':
          return _page(_item('first', _first));
        case '$_notifications/me/unread-count':
          return _json({'count': 2});
        case '$_notifications/me/read-inbox':
          reads++;
          expect(jsonDecode(request.body), {'throughCreatedAtUtc': _first});
          return offline
              ? http.Response('', 503)
              : _json({'readAtUtc': '2026-12-09T11:30:00Z', 'unreadCount': 1});
        default:
          fail('Unexpected notification request');
      }
    });
    final firstController = NotificationsController(
      OperationsApi(session, dataDirectory: directory),
    );
    await firstController.refresh();
    await firstController.refreshUnreadCount();
    expect(firstController.unreadCount, 2);

    offline = true;
    await firstController.acknowledge(firstController.items);
    expect(firstController.items.single.isRead, isTrue);
    expect(firstController.unreadCount, 1);
    expect(reads, 1);
    firstController.dispose();

    final restored = NotificationsController(
      OperationsApi(session, dataDirectory: directory),
    );
    addTearDown(restored.dispose);
    await restored.restore();
    expect(restored.items.single.isRead, isTrue);
    expect(restored.unreadCount, 1);
    offline = false;
    await restored.refreshUnreadCount();
    expect(reads, 2);
    expect(
      restored.items.single.readAt,
      DateTime.parse('2026-12-09T11:30:00Z'),
    );
  });

  test('does not submit or expose an offline acknowledgement under another account or origin', () async {
    final sessionA = await _session('account-a', (request) async {
      switch (request.url.path) {
        case '$_notifications/me':
          return _page(_item('a-flight', _first));
        case '$_notifications/me/read-inbox':
          return http.Response('', 503);
        case '/api/v1/identity/auth/mobile/logout':
          return http.Response('', 204);
        default:
          fail('Unexpected request for account A');
      }
    });
    final a = NotificationsController(
      OperationsApi(sessionA, dataDirectory: directory),
    );
    addTearDown(a.dispose);
    await a.refresh();
    await a.acknowledge(a.items);
    await sessionA.signOut();

    for (final (subject, domain) in [
      ('account-b', 'operations.example.test'),
      ('account-a', 'another.example.test'),
    ]) {
      final other = await _session(subject, (request) async {
        expect(request.url.path, '$_notifications/me/unread-count');
        return _json({'count': 0});
      }, domain: domain);
      final inbox = NotificationsController(
        OperationsApi(other, dataDirectory: directory),
      );
      addTearDown(inbox.dispose);
      await inbox.restore();
      expect(inbox.items, isEmpty);
      await inbox.refreshUnreadCount();
      expect(inbox.unreadCount, 0);
    }
  });

  test(
    'acknowledges an observed cutoff even when the newest page is already read',
    () async {
      var acknowledged = false;
      final session = await _session('account', (request) async {
        switch (request.url.path) {
          case '$_notifications/me':
            return _page(_item('second', _second, alreadyRead: true));
          case '$_notifications/me/read-inbox':
            expect(jsonDecode(request.body), {'throughCreatedAtUtc': _second});
            acknowledged = true;
            return _json({
              'readAtUtc': '2026-12-09T13:00:00Z',
              'unreadCount': 0,
            });
          default:
            fail('Unexpected request during inbox acknowledgement');
        }
      });
      final inbox = NotificationsController(
        OperationsApi(session, dataDirectory: directory),
      );
      addTearDown(inbox.dispose);
      await inbox.refresh();
      await inbox.acknowledge(inbox.items);
      expect(acknowledged, isTrue);
    },
  );
}

class _RealtimeApi extends OperationsApi {
  _RealtimeApi(super.session, Directory directory, this._connect)
    : super(dataDirectory: directory);

  final Future<WebSocket> Function() _connect;

  @override
  Future<WebSocket> connectNotificationsHub() => _connect();
}

class _NotificationsSocket implements WebSocket {
  final _frames = StreamController<dynamic>();
  final sent = <String>[];

  @override
  int get readyState => _frames.isClosed ? WebSocket.closed : WebSocket.open;

  void emit(Map<String, Object?> payload) =>
      _frames.add('${jsonEncode(payload)}\u001e');

  void hint() => emit({
    'type': 1,
    'target': 'notification',
    'arguments': [
      {'id': 'socket-only', 'titleEn': 'Socket text'},
    ],
  });

  @override
  void add(dynamic data) => sent.add(data as String);

  @override
  Stream<dynamic> timeout(
    Duration timeLimit, {
    void Function(EventSink<dynamic>)? onTimeout,
  }) => _frames.stream.timeout(timeLimit, onTimeout: onTimeout);

  @override
  Future<void> close([int? code, String? reason]) async {
    unawaited(_frames.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _waitFor(bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 4));
  while (!ready()) {
    if (DateTime.now().isAfter(deadline)) fail('Inbox did not update in time.');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<OperationsSession> _session(
  String subject,
  Future<http.Response> Function(http.Request) answer, {
  String domain = 'operations.example.test',
}) async {
  final session = OperationsSession(
    baseUrl: Uri.https(domain),
    client: MockClient((request) async {
      if (request.url.path == '/api/v1/identity/auth/mobile/login') {
        final claims = base64Url.encode(
          utf8.encode(jsonEncode({'sub': subject})),
        );
        return _json({
          'accessToken': 'header.$claims.signature',
          'accessTokenExpiresAtUtc': '2099-01-01T00:00:00Z',
          'refreshToken': 'fixture-refresh',
          'refreshTokenExpiresAtUtc': '2099-01-02T00:00:00Z',
        });
      }
      return answer(request);
    }),
  );
  addTearDown(session.dispose);
  await session.signIn('employee@example.test', 'fixture-password');
  return session;
}

http.Response _page(Map<String, Object?> row) => _json({
  'items': [row],
  'page': 1,
  'hasNextPage': false,
});

Map<String, Object?> _item(
  String id,
  String created, {
  bool alreadyRead = false,
}) => {
  'id': id,
  'kind': 'EmployeeInvitedToFlight',
  'titleEn': 'Invitation',
  'bodyEn': 'You have been invited.',
  'createdAtUtc': created,
  'isRead': alreadyRead,
};

http.Response _json(Map<String, dynamic> value) => http.Response(
  jsonEncode(value),
  200,
  headers: {'content-type': 'application/json'},
);
