import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:operations_system_flutter/data/background_sync.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/session.dart';

final _origin = Uri.https('operations.example.test');
const _auth = '/api/v1/identity/auth/mobile';
String get _storageKey => 'identity.session:$_origin';
String get _employeeScope => operationsOwnerScope(_origin, 'employee');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('sign-in reports an explicit account lockout', () async {
    final session = OperationsSession(
      baseUrl: _origin,
      client: MockClient((request) async {
        expect(request.url.path, '$_auth/login');
        return http.Response('{"code":"Identity.Auth.LockedOut"}', 401);
      }),
    );
    addTearDown(session.dispose);

    await expectLater(
      session.signIn('employee@example.test', 'fixture-password'),
      throwsA(
        isA<OperationsException>()
            .having((error) => error.statusCode, 'statusCode', 401)
            .having(
              (error) => error.message,
              'message',
              'Your account is temporarily locked. Try again later.',
            ),
      ),
    );
    expect(session.isSignedIn, isFalse);
  });

  test(
    'failed secure deletion keeps the session available for sign-out retry',
    () async {
      final storage = _RetryableDeleteStorage();
      var revocations = 0;
      final session = OperationsSession(
        baseUrl: _origin,
        storage: storage,
        client: MockClient((request) async {
          switch (request.url.path) {
            case '$_auth/login':
              return _tokens('original');
            case '$_auth/logout':
              revocations++;
              return http.Response('', 503);
            default:
              fail('Unexpected request to ${request.url.path}');
          }
        }),
      );
      addTearDown(session.dispose);
      await session.signIn('employee@example.test', 'fixture-password');

      await expectLater(session.signOut(), throwsA(isA<OperationsException>()));
      expect(session.isSignedIn, isTrue);
      expect(revocations, 0);

      storage.canDelete = true;
      await session.signOut();
      expect(session.isSignedIn, isFalse);
      expect(revocations, 1);

      final relaunched = OperationsSession(baseUrl: _origin, storage: storage);
      addTearDown(relaunched.dispose);
      await relaunched.restore();
      expect(relaunched.isSignedIn, isFalse);
    },
  );

  test('restores the cached owner after a temporary refresh failure and renews before sending', () async {
    _storeExpiredSession();
    var refreshes = 0;
    final session = OperationsSession(
      baseUrl: _origin,
      client: MockClient((request) async {
        if (request.url.path == '/api/v1/identity/me') {
          return http.Response('{}', 200);
        }
        expect(request.url.path, '$_auth/refresh');
        expect(jsonDecode(request.body), {'refreshToken': 'original-refresh'});
        if (++refreshes == 1) return http.Response('', 503);
        return _tokens('rotated');
      }),
    );
    addTearDown(session.dispose);

    await session.restore();
    expect(session.isSignedIn, isTrue);
    expect(refreshes, 1);
    await session.sendAuthorized(
      session.credentialGeneration,
      'GET',
      '/api/v1/identity/me',
    );
    expect(refreshes, 2);

    final relaunched = OperationsSession(
      baseUrl: _origin,
      client: MockClient((request) async {
        expect(request.url.path, '$_auth/logout');
        expect(jsonDecode(request.body), {'refreshToken': 'rotated-refresh'});
        return http.Response('', 204);
      }),
    );
    addTearDown(relaunched.dispose);
    await relaunched.restore();
    expect(relaunched.isSignedIn, isTrue);
    await relaunched.signOut();
  });

  test(
    'a refresh response arriving after sign-out cannot restore the session',
    () async {
      _storeExpiredSession();
      final refreshStarted = Completer<void>();
      final refreshResponse = Completer<http.Response>();
      final session = OperationsSession(
        baseUrl: _origin,
        client: MockClient((request) async {
          expect(request.url.path, '$_auth/refresh');
          refreshStarted.complete();
          return refreshResponse.future;
        }),
      );
      addTearDown(session.dispose);
      final pending = session.restore();
      await refreshStarted.future;
      expect(session.isSignedIn, isFalse);

      await session.signOut();
      refreshResponse.complete(_tokens('rotated'));
      await pending;

      expect(session.isSignedIn, isFalse);
      final relaunched = OperationsSession(baseUrl: _origin);
      addTearDown(relaunched.dispose);
      await relaunched.restore();
      expect(relaunched.isSignedIn, isFalse);
    },
  );

  test('background restore matches the canonical origin and uses its rotated token', () async {
    const storage = FlutterSecureStorage();
    _storeExpiredSession();
    final requests = <String>[];
    final worker = OperationsSession(
      baseUrl: Uri.parse('$_origin//'),
      client: MockClient((request) async {
        requests.add(request.url.path);
        if (request.url.path == '$_auth/refresh') {
          expect(jsonDecode(request.body), {
            'refreshToken': 'original-refresh',
          });
          return _tokens('rotated');
        }
        expect(
          request.headers['authorization'],
          'Bearer e30.eyJzdWIiOiJlbXBsb3llZSJ9.rotated',
        );
        return http.Response('{}', 200);
      }),
      storage: storage,
    );
    addTearDown(worker.dispose);

    expect(
      operationsOwnerScope(Uri.parse('$_origin//'), 'employee'),
      _employeeScope,
    );
    expect(
      await worker.restoreForBackground(_employeeScope),
      BackgroundSessionRestore.restored,
    );
    expect(worker.origin, _origin);
    expect(worker.subject, 'employee');
    await worker.sendAuthorized(
      worker.credentialGeneration,
      'GET',
      '/health/ready',
    );
    expect(requests, ['$_auth/refresh', '/health/ready']);
    final saved = jsonDecode((await storage.read(key: _storageKey))!);
    expect(saved, containsPair('credentialOrigin', _origin.toString()));
    expect(saved, containsPair('credentialSubject', 'employee'));
  });

  test(
    'background restore leaves other owners and origins untouched',
    () async {
      const storage = FlutterSecureStorage();
      final otherOrigin = Uri.https('other-environment.example.test');
      final cases = [
        (
          _tokens('other', accessExpired: true, subject: 'other-employee').body,
          _employeeScope,
        ),
        (
          _tokens('original', accessExpired: true).body,
          operationsOwnerScope(otherOrigin, 'employee'),
        ),
        (
          _tokens(
            'copied',
            accessExpired: true,
            credentialOrigin: otherOrigin,
          ).body,
          _employeeScope,
        ),
        (
          _tokens(
            'mixed',
            accessExpired: true,
            credentialSubject: 'other-employee',
          ).body,
          _employeeScope,
        ),
      ];
      for (final (stored, scope) in cases) {
        FlutterSecureStorage.setMockInitialValues({_storageKey: stored});
        final worker = OperationsSession(
          baseUrl: _origin,
          client: MockClient(
            (_) async => fail('Wrong owner must not send a request.'),
          ),
          storage: storage,
        );
        addTearDown(worker.dispose);

        expect(
          await worker.restoreForBackground(scope),
          BackgroundSessionRestore.done,
        );
        expect(worker.isSignedIn, isFalse);
        expect(await storage.read(key: _storageKey), stored);
      }
    },
  );

  test(
    'locked secure storage retries; absent credentials finish without network',
    () async {
      final storage = _RetryableReadStorage();
      final worker = OperationsSession(
        baseUrl: _origin,
        client: MockClient((_) async => fail('No credentials are available.')),
        storage: storage,
      );
      addTearDown(worker.dispose);

      expect(
        await worker.restoreForBackground(_employeeScope),
        BackgroundSessionRestore.retry,
      );
      expect(worker.isSignedIn, isFalse);
      storage.locked = false;
      expect(
        await worker.restoreForBackground(_employeeScope),
        BackgroundSessionRestore.done,
      );
      expect(worker.isSignedIn, isFalse);
    },
  );

  test(
    'a consumed refresh waits for the other session without deleting it',
    () async {
      const storage = FlutterSecureStorage();
      _storeExpiredSession();
      final started = Completer<void>();
      final response = Completer<http.Response>();
      final foreground = OperationsSession(
        baseUrl: _origin,
        client: MockClient((request) async {
          expect(request.url.path, '$_auth/refresh');
          started.complete();
          return response.future;
        }),
        storage: storage,
      );
      final worker = OperationsSession(
        baseUrl: _origin,
        client: MockClient((request) async {
          expect(request.url.path, '$_auth/refresh');
          return _consumed();
        }),
        storage: storage,
      );
      addTearDown(foreground.dispose);
      addTearDown(worker.dispose);

      final foregroundRestore = foreground.restore();
      await started.future;
      expect(
        await worker.restoreForBackground(_employeeScope),
        BackgroundSessionRestore.retry,
      );
      expect(worker.isSignedIn, isFalse);
      expect(await storage.read(key: _storageKey), isNotNull);

      final settled = foreground.storageSettled;
      response.complete(_tokens('winner'));
      await settled;
      await foregroundRestore;
      expect(
        await worker.restoreForBackground(_employeeScope),
        BackgroundSessionRestore.restored,
      );
      expect(
        jsonDecode((await storage.read(key: _storageKey))!),
        containsPair('refreshToken', 'winner-refresh'),
      );
    },
  );

  for (final headless in [false, true]) {
    test(
      '${headless ? 'headless' : 'foreground'} lease discards a consumed stored session',
      () async {
        const storage = FlutterSecureStorage();
        const channel = MethodChannel('fixture-credential-lease');
        _storeExpiredSession();
        final calls = <String>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'claim':
              return true;
            case 'nextScope':
              return _employeeScope;
            case 'complete':
              expect(call.arguments, {'outcome': 'done'});
              return true;
            default:
              fail('Unexpected runtime bridge call');
          }
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        var refreshes = 0;
        final session = OperationsSession(
          baseUrl: _origin,
          storage: storage,
          client: MockClient((request) async {
            expect(request.url.path, '$_auth/refresh');
            refreshes++;
            return _consumed();
          }),
        );

        if (headless) {
          await runBackgroundSync(session, channel: channel);
          expect(calls, ['nextScope', 'complete']);
        } else {
          addTearDown(session.dispose);
          await BackgroundSync(session, channel: channel).restoreSession();
          expect(calls, ['claim']);
          await session.restore();
        }
        expect(session.isSignedIn, isFalse);
        expect(refreshes, 1);
        expect(await storage.read(key: _storageKey), isNull);
      },
    );
  }

  test(
    'revoked leased session requires sign-in and keeps private work',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nags-auth-lease',
      );
      addTearDown(() => directory.delete(recursive: true));
      const channel = MethodChannel('fixture-credential-lease');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => true);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      var logins = 0;
      final requests = <String>[];
      final session = OperationsSession(
        baseUrl: _origin,
        client: MockClient((request) async {
          requests.add(request.url.path);
          return switch (request.url.path) {
            '$_auth/login' => _tokens('session-${++logins}'),
            '$_auth/refresh' => _consumed(),
            '/api/v1/identity/me' => http.Response('', 401),
            _ => fail('Unexpected request'),
          };
        }),
      );
      addTearDown(session.dispose);
      await BackgroundSync(session, channel: channel).restoreSession();
      await session.signIn('employee@example.test', 'fixture-password');
      final api = OperationsApi(session, dataDirectory: directory);
      await api.saveDraft('flight-form', {'remarks': 'synthetic fixture'});
      await expectLater(
        api.read('/api/v1/identity/me'),
        throwsA(isA<OperationsException>()),
      );
      expect(session.isSignedIn, isFalse);
      expect(api.isActive, isFalse);
      expect(requests, [
        '$_auth/login',
        '/api/v1/identity/me',
        '$_auth/refresh',
      ]);

      await session.signIn('employee@example.test', 'fixture-password');
      expect(session.isSignedIn, isTrue);
      expect(
        await OperationsApi(
          session,
          dataDirectory: directory,
        ).savedDraft('flight-form'),
        {'remarks': 'synthetic fixture'},
      );
    },
  );

  test(
    'a background refresh cannot replace the account that signed in meanwhile',
    () async {
      const storage = FlutterSecureStorage();
      _storeExpiredSession();
      final started = Completer<void>();
      final response = Completer<http.Response>();
      final worker = OperationsSession(
        baseUrl: _origin,
        client: MockClient((request) async {
          expect(request.url.path, '$_auth/refresh');
          started.complete();
          return response.future;
        }),
        storage: storage,
      );
      final otherAccount = OperationsSession(
        baseUrl: _origin,
        client: MockClient((request) async {
          expect(request.url.path, '$_auth/login');
          return _tokens('new-owner', subject: 'other-employee');
        }),
        storage: storage,
      );
      addTearDown(worker.dispose);
      addTearDown(otherAccount.dispose);

      final restore = worker.restoreForBackground(_employeeScope);
      await started.future;
      final settled = worker.storageSettled;
      await otherAccount.signIn('other@example.test', 'fixture-password');
      response.complete(_tokens('late'));
      await settled;
      expect(await restore, BackgroundSessionRestore.done);
      expect(worker.isSignedIn, isFalse);
      expect(
        jsonDecode((await storage.read(key: _storageKey))!),
        containsPair('credentialSubject', 'other-employee'),
      );
    },
  );

  test(
    'headless HTTP requests verify the persisted owner again before sending',
    () async {
      const storage = FlutterSecureStorage();
      await storage.write(key: _storageKey, value: _tokens('original').body);
      final worker = OperationsSession(
        baseUrl: _origin,
        client: MockClient(
          (_) async => fail('The background owner has changed.'),
        ),
        storage: storage,
      );
      addTearDown(worker.dispose);

      expect(
        await worker.restoreForBackground(_employeeScope),
        BackgroundSessionRestore.restored,
      );
      final other = _tokens('other', subject: 'other-employee').body;
      await storage.write(key: _storageKey, value: other);
      await expectLater(
        worker.sendAuthorized(
          worker.credentialGeneration,
          'PUT',
          '/pending-work',
        ),
        throwsA(
          isA<OperationsException>().having(
            (error) => error.statusCode,
            'statusCode',
            401,
          ),
        ),
      );
      expect(await storage.read(key: _storageKey), other);
      expect(worker.isSignedIn, isFalse);
    },
  );
}

void _storeExpiredSession() {
  FlutterSecureStorage.setMockInitialValues({
    _storageKey: _tokens('original', accessExpired: true).body,
  });
}

http.Response _consumed() =>
    http.Response('{"code":"Identity.Auth.RefreshTokenConsumed"}', 401);

http.Response _tokens(
  String version, {
  bool accessExpired = false,
  String subject = 'employee',
  Uri? credentialOrigin,
  String? credentialSubject,
}) {
  final claims = base64Url
      .encode(utf8.encode(jsonEncode({'sub': subject})))
      .replaceAll('=', '');
  return http.Response(
    jsonEncode({
      'accessToken': 'e30.$claims.$version',
      'accessTokenExpiresAtUtc': accessExpired
          ? '2000-01-01T00:00:00Z'
          : '2099-01-01T00:00:00Z',
      'refreshToken': '$version-refresh',
      'refreshTokenExpiresAtUtc': '2099-01-02T00:00:00Z',
      if (credentialOrigin != null)
        'credentialOrigin': credentialOrigin.toString(),
      'credentialSubject': ?credentialSubject,
    }),
    200,
  );
}

class _RetryableReadStorage extends FlutterSecureStorage {
  bool locked = true;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (locked) throw PlatformException(code: 'locked');
    return super.read(key: key);
  }
}

class _RetryableDeleteStorage extends FlutterSecureStorage {
  bool canDelete = false;

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (!canDelete) throw PlatformException(code: 'temporary-storage-failure');
    return super.delete(key: key);
  }
}
