import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/ui/account_screen.dart';

const _connectivityEvents = MethodChannel(
  'dev.fluttercommunity.plus/connectivity_status',
);
const _offlineNotice = 'Connect to refresh your profile.';

void main() {
  testWidgets('saved profile refreshes when connectivity returns', (
    tester,
  ) async {
    final api = _ProfileApi();
    await _openProfile(tester, api, online: false);
    await tester.pumpAndSettle();

    expect(find.text('Saved Employee'), findsOneWidget);
    expect(find.text(_offlineNotice), findsOneWidget);
    expect(api.requests, 0);

    await _emitConnectivity(tester, 'wifi');
    await tester.pumpAndSettle();

    expect(find.text('Current Employee'), findsOneWidget);
    expect(find.text(_offlineNotice), findsNothing);
    expect(api.requests, 1);
  });

  testWidgets('reconnect during a failed request still reloads the profile', (
    tester,
  ) async {
    final interrupted = Completer<Object?>();
    final api = _ProfileApi()..nextResponse = interrupted.future;
    await _openProfile(tester, api, online: true);
    expect(api.requests, 1);

    await _emitConnectivity(tester, 'none');
    await _emitConnectivity(tester, 'wifi');
    expect(api.requests, 1);
    interrupted.completeError(const OperationsException('Connection lost.'));
    await tester.pumpAndSettle();

    expect(find.text('Current Employee'), findsOneWidget);
    expect(find.textContaining('Connection lost.'), findsNothing);
    expect(api.requests, 2);
  });

  testWidgets('an access denial after reconnect clears the saved profile', (
    tester,
  ) async {
    final api = _ProfileApi();
    await _openProfile(tester, api, online: false);
    await tester.pumpAndSettle();
    expect(find.text('Saved Employee'), findsOneWidget);

    final denied = Completer<Object?>();
    api.nextResponse = denied.future;
    await _emitConnectivity(tester, 'wifi');
    denied.completeError(
      const OperationsException('Profile access denied.', statusCode: 403),
    );
    await tester.pumpAndSettle();
    expect(find.text('Saved Employee'), findsNothing);
    expect(find.text('Profile access denied.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(api.savedProfile, isNull);

    await _emitConnectivity(tester, 'none');
    await tester.pumpAndSettle();
    expect(find.text(_offlineNotice), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('Arabic password confirmation label wraps at large text sizes', (
    tester,
  ) async {
    const confirmation = 'تأكيد كلمة المرور الجديدة';
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(340, 900);
    addTearDown(tester.view.reset);
    await _openProfile(
      tester,
      _ProfileApi(),
      online: true,
      locale: const Locale('ar'),
    );
    await tester.pumpAndSettle();
    final manage = find.text('إدارة كلمة المرور');
    await tester.ensureVisible(manage);
    await tester.tap(manage);
    await tester.pumpAndSettle();

    final field = find.byType(TextField).last;
    expect(tester.widget<TextField>(field).decoration?.labelText, confirmation);

    tester.platformDispatcher.textScaleFactorTestValue = 2.35;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final label = find.text(confirmation);
    await tester.scrollUntilVisible(
      label,
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final text = find.descendant(of: label, matching: find.byType(RichText));
    expect(
      tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
      isFalse,
    );
    expect(
      tester.getBottomLeft(label).dy,
      lessThan(tester.getTopLeft(field).dy),
    );

    final edit = find.descendant(
      of: field,
      matching: find.byType(EditableText),
    );
    final editSemantics = tester.getSemantics(edit).getSemanticsData();
    expect(editSemantics.flagsCollection.isTextField, isTrue);
    expect(editSemantics.flagsCollection.isObscured, isTrue);
    expect(editSemantics.label, confirmation);

    final show = find.descendant(
      of: field,
      matching: find.byTooltip('إظهار كلمة المرور'),
    );
    expect(tester.getCenter(show).dx, lessThan(tester.getCenter(field).dx));
    expect(tester.getSize(show).width, greaterThanOrEqualTo(44));
    expect(tester.getSize(show).height, greaterThanOrEqualTo(44));
    await tester.ensureVisible(show);
    await tester.tap(show);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(edit).obscureText, isFalse);
    expect(tester.getSemantics(edit).label, confirmation);
  });
}

Future<void> _openProfile(
  WidgetTester tester,
  _ProfileApi api, {
  required bool online,
  Locale locale = const Locale('en'),
}) async {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_connectivityEvents, (_) async => null);
  addTearDown(
    () => messenger.setMockMethodCallHandler(_connectivityEvents, null),
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: AccountScreen(
        api: api,
        online: online,
        onSync: () {},
        onSignOut: () async {},
        onPasswordChanged: () async {},
        themeMode: ThemeMode.system,
        onThemeChanged: (_) {},
      ),
    ),
  );
  await tester.pump();
}

Future<void> _emitConnectivity(WidgetTester tester, String result) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _connectivityEvents.name,
    const StandardMethodCodec().encodeSuccessEnvelope([result]),
    (_) {},
  );
  await tester.pump();
}

class _ProfileApi extends Fake implements OperationsApi {
  static const _profilePath = '/api/v1/identity/me';

  @override
  String get subject => 'profile-employee';

  @override
  bool get isActive => true;

  int requests = 0;
  Object? savedProfile = _profile('Saved Employee');
  Future<Object?>? nextResponse;

  @override
  Future<CachedResponse?> cached(String key) async {
    expect(key, _profilePath);
    final saved = savedProfile;
    return saved == null ? null : CachedResponse(saved, DateTime.utc(2026));
  }

  @override
  Future<void> cache(String key, Object? value) async {
    if (key == _profilePath) savedProfile = value;
  }

  @override
  Future<void> removeCached(String key) async {
    if (key == _profilePath) savedProfile = null;
  }

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
  }) async {
    expect((method, path), ('GET', _profilePath));
    requests++;
    final scripted = nextResponse;
    nextResponse = null;
    if (scripted != null) return scripted;
    return _profile('Current Employee');
  }

  static Map<String, Object?> _profile(String name) => {
    'id': 'profile-employee',
    'displayName': name,
    'email': 'profile@example.test',
    'userType': 'Employee',
    'permissions': <String>[],
  };
}
