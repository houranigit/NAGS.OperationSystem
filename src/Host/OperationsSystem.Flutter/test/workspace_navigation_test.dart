import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoTabBar, GlobalCupertinoLocalizations;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/catalogs.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/ui/notification_inbox.dart';
import 'package:operations_system_flutter/ui/operations_workspace.dart';

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets(
      '$platform offline header identifies only the current station employee',
      (tester) async {
        await _workspace(
          tester,
          api: _HeaderApi(),
          platform: platform,
          width: 320,
          height: 844,
          locale: const Locale('ar'),
          textScaler: const TextScaler.linear(1.7),
        );

        expect(
          find.bySemanticsLabel('فاطمة أحمد الطويل، رقم الموظف A42'),
          findsOneWidget,
        );
        expect(find.text('فني الساحة'), findsOneWidget);
        expect(find.text('Other station'), findsNothing);
        expect(find.text('Other employee'), findsNothing);
        expect(find.byTooltip('الحساب').hitTestable(), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('station changes and roster denial remove previous identity', (
    tester,
  ) async {
    final api = _HeaderApi();
    await _workspace(tester, api: api);
    expect(find.text('فني الساحة'), findsOneWidget);

    api.liveContext = {..._HeaderApi.savedContext, 'stationId': 'station-b'};
    await _resumeWorkspace(tester);
    expect(find.text('فني الساحة'), findsNothing);
    expect(find.text('Account Employee'), findsOneWidget);

    api.liveRoster = [
      {
        'id': 'current-staff',
        'stationId': 'station-b',
        'fullName': 'Transferred Employee',
        'employeeId': 'A42',
        'manpowerTypeName': 'Ramp coordinator',
      },
    ];
    await _resumeWorkspace(tester);
    expect(find.text('Ramp coordinator'), findsOneWidget);

    final eviction = Completer<void>();
    api.rosterDenied = true;
    api.rosterEviction = eviction.future;
    await _resumeWorkspace(tester);
    expect(api.saved[_HeaderApi.staffKey], isNotNull);
    expect(find.text('Ramp coordinator'), findsNothing);
    expect(find.text('Account Employee'), findsOneWidget);
    eviction.complete();
    await tester.pumpAndSettle();
    expect(api.saved[_HeaderApi.staffKey], {'accessDenied': true});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the compact-width iOS dock fits large Arabic labels', (
    tester,
  ) async {
    await _workspace(
      tester,
      platform: TargetPlatform.iOS,
      locale: const Locale('ar'),
      width: 320,
      height: 844,
      bottomViewPadding: 34,
      textScaler: const TextScaler.linear(1.7),
    );
    final dock = find.byType(CupertinoTabBar);
    expect(tester.getSize(dock).height, greaterThan(50 + 34));
    expect(tester.getRect(dock).bottom, 844);
    final label = find.descendant(of: dock, matching: find.text('الوارد'));
    expect(label.hitTestable(), findsOneWidget);
    expect(MediaQuery.textScalerOf(tester.element(label)).scale(10), 17);
    await tester.tap(label);
    await tester.pumpAndSettle();
    expect(tester.widget<CupertinoTabBar>(dock).currentIndex, 4);
    expect(find.text('Message 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('short Arabic Flights keeps categories and search reachable', (
    tester,
  ) async {
    await _workspace(
      tester,
      api: _HeaderApi(),
      locale: const Locale('ar'),
      width: 320,
      textScaler: const TextScaler.linear(1.7),
    );

    final selector = find.byTooltip('فئة الرحلات');
    expect(selector.hitTestable(), findsOneWidget);
    expect(tester.getSize(selector).height, greaterThanOrEqualTo(48));
    await tester.tap(find.text('البحث في الرحلات').hitTestable());
    await tester.pumpAndSettle();
    final search = find.byType(EditableText).hitTestable();
    await tester.enterText(search, 'NG217');
    await tester.pumpAndSettle();

    await tester.tap(selector);
    await tester.pumpAndSettle();
    Finder menuItem(String label) =>
        find.widgetWithText(CheckedPopupMenuItem<int>, label);
    for (final category in ['المجدولة', 'لكل هبوط', 'AdHoc', 'غير جوية']) {
      expect(menuItem(category).hitTestable(), findsOneWidget);
    }
    expect(
      tester.widget<CheckedPopupMenuItem<int>>(menuItem('المجدولة')).checked,
      isTrue,
    );

    // A keyboard or window resize can turn a short layout into a tall one.
    tester.view.physicalSize = const Size(320, 980);
    await tester.pumpAndSettle();
    await tester.tap(menuItem('غير جوية'));
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(search).controller.text, 'NG217');
    expect(
      find.text('أوامر العمل غير المرتبطة برحلات في محطتك'),
      findsOneWidget,
    );

    tester.view.physicalSize = const Size(320, 720);
    await tester.pumpAndSettle();
    expect(selector.hitTestable(), findsOneWidget);
    expect(find.byType(ListView).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('$platform dock follows consumed drags and keeps every tab', (
      tester,
    ) async {
      final ios = platform == TargetPlatform.iOS;
      final bar = find.byType(ios ? CupertinoTabBar : NavigationBar);
      final expandedWidth = ios ? 320.0 : 400.0;
      final nativeInset = ios ? 34.0 : 20.0;
      final compactInset = ios ? 34.0 : 24.0;
      await _workspace(
        tester,
        platform: platform,
        width: expandedWidth,
        bottomPadding: 20,
        bottomViewPadding: ios ? 34 : 22,
        bottomGestureInset: 24,
      );
      await _openInbox(tester, bar);

      final dockShape = find.ancestor(
        of: bar,
        matching: find.byType(ClipRRect),
      );
      final controller = tester.widget<ListView>(_inbox).controller!;
      controller.jumpTo(100);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(bar),
        Size(expandedWidth, (ios ? 50 : 80) + nativeInset),
      );
      expect(tester.getRect(bar).bottom, 720);
      expect(tester.widget<ClipRRect>(dockShape).clipBehavior, Clip.none);

      final drag = await tester.startGesture(tester.getCenter(_inbox));
      await drag.moveBy(const Offset(0, -24));
      await drag.moveBy(const Offset(0, -150));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(tester.getSize(bar).width, inExclusiveRange(248, expandedWidth));
      await tester.pumpAndSettle();
      expect(tester.getSize(bar), Size(248, ios ? 48 : 56));
      expect(tester.getRect(bar).bottom, 720 - compactInset);
      expect(
        tester.widget<ClipRRect>(dockShape).borderRadius,
        BorderRadius.circular(22),
      );
      for (final label in ['Flights', 'Shared', 'Search', 'My Work', 'Inbox']) {
        final tab = find.descendant(
          of: bar,
          matching: find.bySemanticsLabel(RegExp(label)),
        );
        expect(tab, findsOneWidget);
        final semantics = tester.getSemantics(tab);
        expect(semantics.rect.width, greaterThanOrEqualTo(48));
        expect(semantics.rect.height, greaterThanOrEqualTo(48));
        expect(
          semantics.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
          reason: '$label remains actionable in the compact dock',
        );
      }
      await drag.moveBy(const Offset(0, 3));
      await tester.pumpAndSettle();
      expect(tester.getSize(bar).width, 248);
      await drag.moveBy(const Offset(0, 12));
      await tester.pumpAndSettle();
      expect(tester.getSize(bar).width, expandedWidth);
      expect(tester.getRect(bar).bottom, 720);
      await drag.up();
      await tester.pumpAndSettle();

      await tester.drag(_inbox, const Offset(0, -150));
      await tester.pumpAndSettle();
      expect(tester.getSize(bar).width, 248);
      await tester.tap(
        find.descendant(
          of: bar,
          matching: find.bySemanticsLabel(RegExp('My Work')),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(bar).width, expandedWidth);
      if (platform == TargetPlatform.iOS) {
        expect(tester.widget<CupertinoTabBar>(bar).currentIndex, 3);
      } else {
        expect(tester.widget<NavigationBar>(bar).selectedIndex, 3);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Reduce Motion compacts without animating the dock width', (
    tester,
  ) async {
    await _workspace(tester, reduceMotion: true);
    final bar = find.byType(NavigationBar);
    await _openInbox(tester, bar);
    await tester.drag(_inbox, const Offset(0, -120));
    await tester.pump();
    expect(tester.getSize(bar), const Size(248, 56));
    expect(tester.getRect(bar).bottom, 716);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('accessible navigation and wide screens keep steady controls', (
    tester,
  ) async {
    await _workspace(tester, accessibleNavigation: true);
    final bar = find.byType(NavigationBar);
    await _openInbox(tester, bar);
    await tester.drag(_inbox, const Offset(0, -160));
    await tester.pumpAndSettle();
    expect(tester.getSize(bar).width, 400);

    tester.view.physicalSize = const Size(960, 720);
    await tester.pumpAndSettle();
    final rail = find.byType(NavigationRail);
    expect(bar, findsNothing);
    expect(tester.widget<NavigationRail>(rail).selectedIndex, 4);
    await tester.drag(_inbox, const Offset(0, -160));
    await tester.pumpAndSettle();
    expect(rail, findsOneWidget);
    expect(bar, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

final _inbox = find.descendant(
  of: find.byType(NotificationInbox),
  matching: find.byType(ListView),
);

Future<void> _openInbox(WidgetTester tester, Finder bar) async {
  await tester.tap(find.descendant(of: bar, matching: find.text('Inbox')));
  await tester.pumpAndSettle();
  expect(find.text('Message 0'), findsOneWidget);
}

Future<void> _workspace(
  WidgetTester tester, {
  _WorkspaceApi? api,
  TargetPlatform platform = TargetPlatform.android,
  double width = 400,
  double height = 720,
  Locale locale = const Locale('en'),
  TextScaler textScaler = TextScaler.noScaling,
  bool reduceMotion = false,
  bool accessibleNavigation = false,
  double bottomPadding = 0,
  double bottomViewPadding = 0,
  double bottomGestureInset = 0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  tester.view.padding = FakeViewPadding(bottom: bottomPadding);
  tester.view.viewPadding = FakeViewPadding(bottom: bottomViewPadding);
  tester.view.systemGestureInsets = FakeViewPadding(bottom: bottomGestureInset);
  addTearDown(tester.view.reset);
  const connectivity = MethodChannel('dev.fluttercommunity.plus/connectivity');
  const events = MethodChannel('dev.fluttercommunity.plus/connectivity_status');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(connectivity, (_) async => ['none']);
  messenger.setMockMethodCallHandler(events, (_) async => null);
  addTearDown(() {
    messenger.setMockMethodCallHandler(connectivity, null);
    messenger.setMockMethodCallHandler(events, null);
  });
  final workspaceApi = api ?? _WorkspaceApi();
  addTearDown(workspaceApi.session.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: platform),
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          accessibleNavigation: accessibleNavigation,
          disableAnimations: reduceMotion,
          textScaler: textScaler,
        ),
        child: child!,
      ),
      home: OperationsWorkspace(
        api: workspaceApi,
        themeMode: ThemeMode.system,
        onThemeChanged: (_) {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _resumeWorkspace(WidgetTester tester) async {
  for (final state in [AppLifecycleState.paused, AppLifecycleState.resumed]) {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.lifecycle.name,
      const StringCodec().encodeMessage(state.toString()),
      (_) {},
    );
  }
  await tester.pumpAndSettle();
}

class _WorkspaceApi implements OperationsApi {
  @override
  final session = OperationsSession(
    baseUrl: Uri.https('workspace.example'),
    client: MockClient((_) async => http.Response('', 503)),
  );

  @override
  String get subject => 'station-employee';

  @override
  String get ownerScope => operationsOwnerScope(session.origin, subject);

  @override
  bool get isActive => true;

  @override
  void requireActive() {}

  @override
  Future<Directory> queueDirectory() async =>
      throw const OperationsException('No queued work in this fixture.');

  @override
  Future<CachedResponse?> cached(String key) async => null;

  @override
  Future<void> cache(String key, Object? value) async {}

  @override
  Future<Object?> read(String path, {Map<String, String>? query}) =>
      request('GET', path, query: query);

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
  }) async => switch ((method, path)) {
    ('GET', '/api/v1/notifications/me') => {
      'page': 1,
      'hasNextPage': false,
      'items': [
        for (var i = 0; i < 18; i++)
          {
            'id': 'notice-$i',
            'kind': 'FlightAssigned',
            'titleEn': 'Message $i',
            'bodyEn': 'This flight is ready for the next team.',
            'createdAtUtc': DateTime.utc(2026, 12, 9, 14, -i).toIso8601String(),
            'isRead': true,
          },
      ],
    },
    ('GET', '/api/v1/notifications/me/unread-count') => {'count': 0},
    ('POST', '/api/v1/notifications/me/read-inbox') => {
      'readAtUtc': '2026-12-09T15:00:00Z',
      'unreadCount': 0,
    },
    _ => throw const OperationsException('Offline'),
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HeaderApi extends _WorkspaceApi {
  static const contextPath = '/api/v1/operations/flights/mobile/adhoc/context';
  static final staffKey = SharedCatalog.staff.cacheKey;
  static const profilePath = '/api/v1/identity/me';
  static const savedContext = {
    'stationId': 'station-a',
    'stationIata': 'ORD',
    'stationCity': 'Chicago',
    'currentStaffMemberId': 'current-staff',
    'canCreate': true,
  };

  Map<String, Object>? liveContext;
  List<Map<String, Object>>? liveRoster;
  bool rosterDenied = false;
  Future<void>? rosterEviction;

  final saved = <String, Object?>{
    contextPath: savedContext,
    profilePath: {
      'id': 'station-employee',
      'displayName': 'Account Employee',
      'email': 'employee@example.test',
      'userType': 'StationStaff',
    },
    staffKey: {
      'stationId': 'STATION-A',
      'items': [
        {
          'id': 'current-staff',
          'stationId': 'station-b',
          'manpowerTypeName': 'Other station',
        },
        {
          'id': 'other-staff',
          'stationId': 'station-a',
          'manpowerTypeName': 'Other employee',
        },
        {
          'id': 'CURRENT-STAFF',
          'stationId': 'station-a',
          'fullName': 'فاطمة أحمد الطويل',
          'employeeId': ' A42 ',
          'manpowerTypeName': 'فني الساحة',
        },
      ],
    },
  };

  @override
  Future<CachedResponse?> cached(String key) async {
    final value = saved[key];
    return value == null ? null : CachedResponse(value, DateTime.utc(2026));
  }

  @override
  Future<void> cache(String key, Object? value) async {
    if (key == staffKey && value is Map && value['accessDenied'] == true) {
      await rosterEviction;
    }
    saved[key] = value;
  }

  @override
  Future<void> removeCached(String key) async {
    if (key == staffKey) await rosterEviction;
    saved.remove(key);
  }

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
  }) async {
    if (path == contextPath && liveContext != null) return liveContext;
    return super.request(
      method,
      path,
      query: query,
      body: body,
      ifMatch: ifMatch,
    );
  }

  @override
  Future<http.Response> send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
    Map<String, String> headers = const {},
  }) async {
    if (path == '/api/v1/masterdata/staff-members/options') {
      expect(query, {'currentStationOnly': 'true'});
      if (rosterDenied) {
        throw const OperationsException(
          'Staff access denied.',
          statusCode: 403,
        );
      }
      if (liveRoster case final roster?) {
        return http.Response(
          jsonEncode(roster),
          200,
          headers: {'x-staff-station-id': 'station-b'},
        );
      }
    }
    throw const OperationsException('Offline');
  }
}
