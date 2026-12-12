import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/ui/android_notification_permission_prompt.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const settings = MethodChannel('nags.operations/settings');

  setUp(() => messenger.setMockMethodCallHandler(settings, null));
  tearDown(() => messenger.setMockMethodCallHandler(settings, null));

  testWidgets('Allow uses the Account notification permission request', (
    tester,
  ) async {
    final api = _WorkspaceApi();
    addTearDown(api.session.dispose);
    final calls = <String>[];
    messenger.setMockMethodCallHandler(settings, (call) async {
      calls.add(call.method);
      if (call.method == 'shouldOfferNotificationPermission') {
        expect(call.arguments, {
          'origin': 'https://operations.example',
          'scope': api.ownerScope,
        });
      }
      return true;
    });

    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();
    expect(find.text('Workspace'), findsOneWidget);
    expect(find.text('Allow flight alerts'), findsOneWidget);

    await tester.tap(find.text('Allow'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(calls, [
      'shouldOfferNotificationPermission',
      'requestNotificationPermission',
    ]);
  });

  testWidgets('Not now remembers the choice without requesting permission', (
    tester,
  ) async {
    final api = _WorkspaceApi();
    addTearDown(api.session.dispose);
    var dismissed = false;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(settings, (call) async {
      calls.add(call.method);
      if (call.method == 'dismissNotificationPermissionOffer') {
        dismissed = true;
        return true;
      }
      return !dismissed;
    });

    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.65;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(_app(api, locale: const Locale('ar')));
    await tester.pumpAndSettle();
    expect(find.text('السماح بتنبيهات الرحلات'), findsOneWidget);
    expect(find.text('سماح').hitTestable(), findsOneWidget);
    await tester.tap(find.text('لاحقًا').hitTestable());
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Workspace'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(calls, [
      'shouldOfferNotificationPermission',
      'dismissNotificationPermissionOffer',
      'shouldOfferNotificationPermission',
    ]);
  });

  testWidgets('an alert opened during eligibility keeps the foreground', (
    tester,
  ) async {
    final api = _WorkspaceApi();
    addTearDown(api.session.dispose);
    final eligible = Completer<bool>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(settings, (call) {
      calls.add(call.method);
      return eligible.future;
    });

    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();
    final navigator = Navigator.of(tester.element(find.text('Workspace')));
    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Assigned flight')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    eligible.complete(true);
    await tester.pumpAndSettle();

    expect(find.text('Assigned flight'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(calls, ['shouldOfferNotificationPermission']);
  });

  testWidgets('a retired session never opens a late permission offer', (
    tester,
  ) async {
    final api = _WorkspaceApi();
    addTearDown(api.session.dispose);
    final eligible = Completer<bool>();
    messenger.setMockMethodCallHandler(settings, (_) => eligible.future);

    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();
    api.isActive = false;
    eligible.complete(true);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

Widget _app(_WorkspaceApi api, {Locale locale = const Locale('en')}) =>
    MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: AndroidNotificationPermissionPrompt(
        api: api,
        child: const Scaffold(body: Text('Workspace')),
      ),
    );

class _WorkspaceApi implements OperationsApi {
  @override
  final session = OperationsSession(
    baseUrl: Uri.parse('https://operations.example'),
  );

  @override
  final ownerScope = '0123456789abcdef' * 4;

  @override
  bool isActive = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
