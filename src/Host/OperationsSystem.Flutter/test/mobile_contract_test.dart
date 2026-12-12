import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:operations_system_flutter/data/session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('completes sign-in with an MFA recovery code', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final session = OperationsSession(
      baseUrl: Uri.https('operations.example.test'),
      client: MockClient((request) async {
        expect(request.headers['authorization'], isNull);
        switch ((request.method, request.url.path)) {
          case ('POST', '/api/v1/identity/auth/mobile/login'):
            expect(jsonDecode(request.body), {
              'email': 'staff@example.test',
              'password': 'fixture-password',
            });
            return _json({
              'mfaRequired': true,
              'mfaToken': 'fixture-challenge',
            });
          case ('POST', '/api/v1/identity/auth/mobile/login/mfa'):
            expect(jsonDecode(request.body), {
              'mfaToken': 'fixture-challenge',
              'code': 'ABCD-EFGH',
            });
            return _json({
              'accessToken': 'e30.eyJzdWIiOiJ0ZXN0LXVzZXIifQ.fixture',
              'accessTokenExpiresAtUtc': '2099-03-08T08:00:00Z',
              'refreshToken': 'fixture-refresh-token',
              'refreshTokenExpiresAtUtc': '2099-03-09T08:00:00Z',
            });
          default:
            fail('Unexpected request: ${request.method} ${request.url.path}');
        }
      }),
    );
    addTearDown(session.dispose);

    await session.signIn(' staff@example.test ', 'fixture-password');
    expect(session.needsCode, isTrue);
    expect(session.isSignedIn, isFalse);

    await session.verifyCode(' ABCD-EFGH ');
    expect(session.isSignedIn, isTrue);
    expect(session.needsCode, isFalse);
  });
}

http.Response _json(Map<String, Object?> data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);
