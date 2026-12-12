import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/main.dart';

void main() {
  testWidgets('an app without an API address shows its configuration state', (
    tester,
  ) async {
    await tester.pumpWidget(const OperationsApp(session: null));
    expect(find.text('Server configuration required'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
  });

  testWidgets(
    'sign-in stays reachable with large Arabic text and the keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      tester.platformDispatcher.localesTestValue = const [Locale('ar')];
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      FlutterSecureStorage.setMockInitialValues({});
      final session = OperationsSession(
        baseUrl: Uri.https('operations.example.test'),
        client: MockClient(
          (_) async => fail('Unexpected authentication request'),
        ),
      );
      addTearDown(session.dispose);

      await tester.pumpWidget(OperationsApp(session: session));
      await tester.pumpAndSettle();
      expect(find.byType(TextFormField), findsNWidgets(2));
      final submit = find.widgetWithText(FilledButton, 'تسجيل الدخول');
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();

      expect(submit.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'password relock notice survives rejected credentials until MFA succeeds',
    (tester) async {
      const notice =
          'Password updated. Sign in again with your new password. Your saved work is still on this device.';
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      FlutterSecureStorage.setMockInitialValues({});
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const connectivityStatus = MethodChannel(
        'dev.fluttercommunity.plus/connectivity_status',
      );
      messenger.setMockMethodCallHandler(connectivityStatus, (_) async => null);
      addTearDown(
        () => messenger.setMockMethodCallHandler(connectivityStatus, null),
      );

      http.Response json(Map<String, Object?> body) => http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
      final credentials = {
        'accessToken':
            'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJwcmV2aWV3LXN0YWZmIn0.fixture',
        'accessTokenExpiresAtUtc': '2099-01-01T00:00:00Z',
        'refreshToken': 'fixture-refresh-token',
        'refreshTokenExpiresAtUtc': '2099-02-01T00:00:00Z',
      };
      final session = OperationsSession(
        baseUrl: Uri.https('operations.example.test'),
        client: MockClient((request) async {
          switch (request.url.path) {
            case '/api/v1/identity/auth/mobile/login':
              return switch (jsonDecode(request.body)['password']) {
                'original-fixture-password' => json(credentials),
                'new-fixture-password' => json({
                  'mfaRequired': true,
                  'mfaToken': 'fixture-challenge',
                }),
                _ => http.Response('', 401),
              };
            case '/api/v1/identity/auth/mobile/login/mfa':
              final body = jsonDecode(request.body);
              expect(body['mfaToken'], 'fixture-challenge');
              return body['code'] == 'ABCD-EFGH'
                  ? json(credentials)
                  : http.Response('', 401);
            case '/api/v1/identity/auth/mobile/logout':
              return http.Response('', 204);
            default:
              return http.Response('{}', 403);
          }
        }),
      );
      addTearDown(session.dispose);
      await session.signIn(
        'employee@example.test',
        'original-fixture-password',
      );
      final originalGeneration = session.credentialGeneration;
      await tester.pumpWidget(OperationsApp(session: session));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Account'), findsOneWidget);

      await session.requireSignInAfterPasswordChange(
        expectedGeneration: originalGeneration,
      );
      await tester.pumpAndSettle();
      expect(find.text(notice), findsOneWidget);
      tester.platformDispatcher.localesTestValue = const [Locale('ar')];
      await tester.pumpAndSettle();
      expect(
        find.text(
          'تم تحديث كلمة المرور. سجّل الدخول مجددًا بكلمة المرور الجديدة. لا يزال عملك محفوظًا على هذا الجهاز.',
        ),
        findsOneWidget,
      );
      tester.platformDispatcher.localesTestValue = const [Locale('en')];
      await tester.pumpAndSettle();

      Future<void> submit(String field, String value) async {
        await tester.enterText(find.byKey(ValueKey(field)), value);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }

      await tester.enterText(
        find.byKey(const ValueKey('email')),
        'employee@example.test',
      );
      await submit('password', 'wrong-fixture-password');
      expect(find.text('The email or password is incorrect.'), findsOneWidget);
      expect(find.text(notice), findsOneWidget);

      await submit('password', 'new-fixture-password');
      expect(find.text('Verify your sign-in'), findsOneWidget);
      expect(find.textContaining(notice), findsOneWidget);
      await submit('mfa-code', 'wrong-fixture-code');
      expect(
        find.text('Check the code or start sign-in again.'),
        findsOneWidget,
      );
      expect(find.textContaining(notice), findsOneWidget);

      await submit('mfa-code', 'ABCD-EFGH');
      await session.requireSignInAfterPasswordChange(
        expectedGeneration: originalGeneration,
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Account'), findsOneWidget);
      expect(session.passwordChanged, isFalse);
      await session.signOut();
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
      expect(find.textContaining(notice), findsNothing);
    },
  );

  testWidgets(
    'employee sign-in opens the workspace and account sign-out returns to sign-in',
    (tester) async {
      const password = "fixture--'password'";
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      FlutterSecureStorage.setMockInitialValues({});
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const connectivityStatus = MethodChannel(
        'dev.fluttercommunity.plus/connectivity_status',
      );
      messenger.setMockMethodCallHandler(connectivityStatus, (_) async => null);
      addTearDown(
        () => messenger.setMockMethodCallHandler(connectivityStatus, null),
      );
      final session = OperationsSession(
        baseUrl: Uri.https('operations.example.test'),
        client: MockClient((request) async {
          if (request.url.path == '/api/v1/identity/auth/mobile/login') {
            expect(jsonDecode(request.body)['password'], password);
          } else if (request.url.path ==
              '/api/v1/identity/auth/mobile/logout') {
            return http.Response('', 204);
          } else {
            return http.Response('{}', 403);
          }
          final response = {
            'accessToken':
                'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJwcmV2aWV3LXN0YWZmIn0.fixture',
            'accessTokenExpiresAtUtc': '2099-01-01T00:00:00Z',
            'refreshToken': 'fixture-refresh-token',
            'refreshTokenExpiresAtUtc': '2099-02-01T00:00:00Z',
          };
          return http.Response(
            jsonEncode(response),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(session.dispose);

      await tester.pumpWidget(OperationsApp(session: session));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('email')),
        'employee@example.test',
      );
      await tester.tap(find.byTooltip('Show password'));
      await tester.pump();
      final passwordField = find.byKey(const ValueKey('password'));
      final editor = tester.widget<EditableText>(
        find.descendant(of: passwordField, matching: find.byType(EditableText)),
      );
      expect(editor.smartDashesType, SmartDashesType.disabled);
      expect(editor.smartQuotesType, SmartQuotesType.disabled);
      await tester.enterText(passwordField, password);
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Account'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      await tester.tap(find.byTooltip('Account'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      final managePassword = find.text('Manage password');
      await tester.ensureVisible(managePassword);
      await tester.tap(managePassword.hitTestable());
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      expect(fields, findsNWidgets(3));
      for (var index = 0; index < 3; index++) {
        final field = fields.at(index);
        final reveal = find.descendant(
          of: field,
          matching: find.byTooltip('Show password'),
        );
        await tester.ensureVisible(reveal);
        await tester.tap(reveal);
        await tester.pump();
        final editor = tester.widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        );
        expect(editor.obscureText, isFalse);
        expect(editor.smartDashesType, SmartDashesType.disabled);
        expect(editor.smartQuotesType, SmartQuotesType.disabled);
      }
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      await tester.ensureVisible(find.text('Sign out'));
      await tester.tap(find.text('Sign out'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.widgetWithText(AlertDialog, 'Sign out?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await session.signOut();
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
    },
  );
}
