import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoAlertDialog, GlobalCupertinoLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/catalog_channel.dart';
import 'package:operations_system_flutter/data/catalogs.dart';
import 'package:operations_system_flutter/data/notifications.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/operations_queue.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/features/flights/flights_repository.dart';
import 'package:operations_system_flutter/features/work/work_fields.dart';
import 'package:operations_system_flutter/ui/notification_inbox.dart';
import 'package:operations_system_flutter/ui/sync_hub.dart';
import 'package:timezone/data/latest.dart' as tz;

void main() {
  setUpAll(tz.initializeTimeZones);

  testWidgets(
    'Arabic inbox preserves scheduled View and opens settings on iOS',
    (tester) async {
      _compactOffline(tester);
      final api = _OfflineApi();
      final inbox = _InboxFixture(api);
      addTearDown(inbox.dispose);
      String? opened;

      await tester.pumpWidget(
        _app(
          platform: TargetPlatform.iOS,
          child: Scaffold(
            body: NotificationInbox(
              api: api,
              controller: inbox,
              scheduledContains: (id) async => id == 'scheduled',
              onOpenFlight: (id) => opened = id,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('جديد'), findsOneWidget);
      expect(find.text('Flight assignment'), findsOneWidget);
      final view = find.widgetWithText(TextButton, 'عرض');
      expect(view, findsOneWidget);
      await tester.ensureVisible(view);
      await tester.tap(view);
      expect(opened, 'scheduled');

      await tester.tap(find.byTooltip('إعدادات الإشعارات'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('إعدادات الإشعارات'), findsOneWidget);
      expect(find.text('إعدادات إشعارات الجهاز'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Arabic Sync Hub keeps offline work visible and targets its review',
    (tester) async {
      _compactOffline(tester);
      String? reviewed;
      await _openSyncHub(
        tester,
        _QueueFixture(),
        locale: const Locale('ar'),
        onReview: (entry) => reviewed = entry.id,
      );

      expect(find.text('غير متصل بالإنترنت'), findsOneWidget);
      expect(find.text('العمل المحفوظ يتطلب مراجعة'), findsOneWidget);
      final review = find.widgetWithText(TextButton, 'راجع الرحلة');
      await tester.scrollUntilVisible(
        review.hitTestable(),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(review);

      expect(reviewed, 'review');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Sync Hub keeps one entry through both AdHoc sync phases', (
    tester,
  ) async {
    final queue = _QueueFixture()..showGroup();
    final reviewed = <QueuedOperation>[];
    await _openSyncHub(tester, queue, onReview: reviewed.add);

    expect(find.text('Work will sync after the planning record.'), findsOne);
    expect(find.text('AdHoc 886'), findsOne);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(queue.retried, ['first-work']);

    queue.showGroup(published: true, attempted: true);
    await tester.pumpAndSettle();
    expect(find.text('Planning synced. Work is waiting to sync.'), findsOne);
    expect(find.text('AdHoc 886'), findsOne);
    expect(find.text('Discard'), findsNothing);

    queue.showGroup(state: QueuedOperationState.review);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Review the saved planning details first. The work is still saved on this device.',
      ),
      findsOne,
    );
    await tester.tap(find.text('Review saved details'));
    expect(reviewed.single.adHocPlanningPublished, isFalse);

    queue.showGroup(published: true, state: QueuedOperationState.review);
    await tester.pumpAndSettle();
    expect(
      find.text('Planning synced. The saved work needs review.'),
      findsOne,
    );
    expect(find.text('Retry'), findsNothing);
    await tester.tap(find.text('Review saved work'));
    expect(reviewed.map((entry) => entry.id), ['first-work', 'first-work']);
    expect(reviewed.last.adHocPlanningPublished, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Sync Hub reopens eligible AdHoc editors offline on iOS', (
    tester,
  ) async {
    _compactOffline(tester);
    final queue = _QueueFixture()..showGroup(hasWork: false);
    final flights = FlightsRepository(_OfflineAdHocApi());
    final reviewed = <QueuedOperation>[];
    await _openSyncHub(
      tester,
      queue,
      flights: flights,
      platform: TargetPlatform.iOS,
      locale: const Locale('ar'),
      onReview: reviewed.add,
    );

    Future<void> openEditor(String label) async {
      final button = find.widgetWithText(TextButton, label);
      await tester.scrollUntilVisible(
        button.hitTestable(),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(button.hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(WorkFormScaffold), findsOneWidget);
      expect(find.text('QA886'), findsOneWidget);
      expect(tester.takeException(), isNull);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
    }

    expect(find.text('غير متصل بالإنترنت'), findsOneWidget);
    final sync = find.widgetWithText(FilledButton, 'زامن الآن');
    expect(tester.widget<FilledButton>(sync).onPressed, isNull);
    await openEditor('تعديل التفاصيل المحفوظة');
    queue.showGroup(published: true);
    await tester.pumpAndSettle();
    await openEditor('تعديل العمل المحفوظ');

    queue.showGroup(published: true, attempted: true);
    await tester.pumpAndSettle();
    final retry = find.widgetWithText(TextButton, 'أعد المحاولة');
    await tester.scrollUntilVisible(
      retry,
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.widget<TextButton>(retry).onPressed, isNull);
    expect(find.text('تعديل العمل المحفوظ'), findsNothing);
    expect(queue.retried, isEmpty);
    expect(queue.discarded, isEmpty);
    expect(reviewed, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Sync Hub keeps saved AdHoc closed after the station changes', (
    tester,
  ) async {
    final queue = _QueueFixture()..showGroup(hasWork: false);
    final flights = FlightsRepository(
      _OfflineAdHocApi(station: 'other-station'),
    );
    await _openSyncHub(tester, queue, flights: flights);

    await tester.tap(find.widgetWithText(TextButton, 'Edit saved details'));
    await tester.pumpAndSettle();
    expect(find.byType(WorkFormScaffold), findsNothing);
    expect(find.text('Could not open saved work.'), findsOneWidget);
    expect(find.text('AdHoc 886'), findsOneWidget);
    expect(queue.retried, isEmpty);
    expect(queue.discarded, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Sync Hub disables registered work actions after flight access is removed',
    (tester) async {
      final queue = _QueueFixture()
        ..showGroup(published: true, state: QueuedOperationState.review);
      final flights = FlightsRepository(_OfflineAdHocApi());
      final reviewed = <QueuedOperation>[];
      await _openSyncHub(
        tester,
        queue,
        flights: flights,
        onReview: reviewed.add,
      );

      TextButton action(String label) =>
          tester.widget(find.widgetWithText(TextButton, label));
      expect(action('Review saved work').onPressed, isNotNull);

      await flights.applyProfileFlightViewPermission(allowed: false);
      await tester.pumpAndSettle();
      expect(find.text('AdHoc 886'), findsOneWidget);
      expect(action('Review saved work').onPressed, isNull);
      expect(action('Discard').onPressed, isNotNull);

      queue.showGroup(published: true);
      await tester.pumpAndSettle();
      expect(action('Edit saved work').onPressed, isNull);

      queue.showGroup(state: QueuedOperationState.review);
      await tester.pumpAndSettle();
      final planning = find.widgetWithText(TextButton, 'Review saved details');
      expect(tester.widget<TextButton>(planning).onPressed, isNotNull);
      await tester.ensureVisible(planning);
      await tester.tap(planning);
      expect(reviewed.single.adHocPlanningPublished, isFalse);
      expect(queue.discarded, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Arabic Sync Hub separates offline coverage from refresh and queue status',
    (tester) async {
      _compactOffline(tester);
      final api = _OfflinePreparationApi();
      final flights = FlightsRepository(api);
      final register = ValueNotifier('Waiting for first refresh');
      final queue = _QueueFixture();
      await _openSyncHub(
        tester,
        queue,
        platform: TargetPlatform.iOS,
        locale: const Locale('ar'),
        registerStatus: register,
        flights: flights,
      );

      final search = find.widgetWithText(
        ListTile,
        'البحث في رحلات المحطة دون اتصال',
      );
      Finder inSearch(String label) =>
          find.descendant(of: search, matching: find.text(label));
      Future<void> revealSearch() async {
        if (search.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            search,
            100,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await tester.ensureVisible(search);
        await tester.pumpAndSettle();
        expect(search.hitTestable(), findsOneWidget);
      }

      expect(find.text('لم تُجهَّز البيانات للعمل دون اتصال'), findsOneWidget);
      await revealSearch();
      expect(
        inSearch('زامن أثناء الاتصال لتجهيز البحث دون اتصال.'),
        findsOneWidget,
      );

      api.prepared = true;
      flights.cacheRevision.value++;
      await tester.pumpAndSettle();
      expect(inSearch('لا توجد رحلات متاحة دون اتصال'), findsOneWidget);
      final saved = find.text('تتوفر بيانات محفوظة');
      await tester.scrollUntilVisible(saved, -100);
      expect(saved, findsOneWidget);

      final catalogs = tester.widget<SyncHub>(find.byType(SyncHub)).catalogs;
      for (final catalog in SharedCatalog.values) {
        catalogs.statuses[catalog] = CatalogStatus(
          count: 0,
          lastSync: api.savedAt,
        );
      }
      register.value = 'Register refreshed';
      await tester.pumpAndSettle();
      expect(find.text('البيانات محفوظة للاستخدام دون اتصال'), findsOneWidget);
      expect(find.text('العمل المحفوظ يتطلب مراجعة'), findsOneWidget);

      register.value = 'The flight register could not be refreshed.';
      await tester.pumpAndSettle();
      expect(
        find.text('بيانات العمل دون اتصال تحتاج إلى متابعة'),
        findsOneWidget,
      );
      expect(find.text('لا تزال البيانات المحفوظة متاحة.'), findsOneWidget);
      await revealSearch();
      expect(inSearch('لا توجد رحلات متاحة دون اتصال'), findsOneWidget);

      await flights.applyProfileFlightViewPermission(allowed: false);
      await tester.pumpAndSettle();
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      scroll.position.jumpTo(0);
      await tester.pumpAndSettle();
      await revealSearch();
      expect(inSearch('الوصول مرفوض'), findsOneWidget);
      expect(inSearch('لا توجد رحلات متاحة دون اتصال'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Sync Hub distinguishes a waiting return and retries only its predecessor',
    (tester) async {
      final queue = _QueueFixture()..showDependentReturn();
      await _openSyncHub(tester, queue);
      expect(find.text('Waiting for earlier work to sync'), findsOneWidget);
      expect(find.text('Flight 886 Return to ramp'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      await tester.tap(find.text('Retry').hitTestable());
      await tester.pumpAndSettle();
      expect(queue.retried, ['earlier-work']);

      queue.showDependentReturn(earlierNeedsReview: true);
      await tester.pumpAndSettle();
      expect(find.text('Waiting for earlier work to sync'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(find.text('Review flight'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Arabic Sync Hub confirms what grouped discard will remove', (
    tester,
  ) async {
    _compactOffline(tester);
    final queue = _QueueFixture()
      ..showGroup(state: QueuedOperationState.failed);
    await _openSyncHub(
      tester,
      queue,
      platform: TargetPlatform.iOS,
      locale: const Locale('ar'),
    );
    const discard = 'تجاهل';
    await tester.scrollUntilVisible(
      find.text(discard).hitTestable(),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.text('تعذّرت مزامنة التخطيط. العمل ما زال محفوظًا على هذا الجهاز.'),
      findsOne,
    );
    final dialog = find.byType(CupertinoAlertDialog);
    await tester.tap(find.text(discard));
    await tester.pumpAndSettle();
    expect(
      find.text('هل تريد تجاهل تفاصيل التخطيط والعمل المحفوظين؟'),
      findsOne,
    );
    expect(
      find.text(
        'سيؤدي ذلك إلى حذف تفاصيل التخطيط والعمل المحفوظين من هذا الجهاز. تبقى السجلات المسجّلة على الخادم.',
      ),
      findsOne,
    );
    await tester.tap(find.descendant(of: dialog, matching: find.text('إلغاء')));
    await tester.pumpAndSettle();
    expect(queue.discarded, isEmpty);

    queue.showGroup(published: true, state: QueuedOperationState.failed);
    await tester.pumpAndSettle();
    expect(
      find.text('تمت مزامنة التخطيط. تعذّرت مزامنة العمل المحفوظ.'),
      findsOne,
    );
    await Scrollable.ensureVisible(
      tester.element(find.text(discard)),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(discard));
    await tester.pumpAndSettle();
    expect(find.text('هل تريد تجاهل العمل المحفوظ؟'), findsOne);
    expect(
      find.text(
        'سيؤدي ذلك إلى حذف العمل المحفوظ من هذا الجهاز. يبقى السجل المسجّل على الخادم.',
      ),
      findsOne,
    );
    await tester.tap(find.descendant(of: dialog, matching: find.text(discard)));
    await tester.pumpAndSettle();
    expect(queue.discarded, ['first-work']);
    expect(find.text('AdHoc 886'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Arabic Sync Hub discards existing planning at its seen revision',
    (tester) async {
      _compactOffline(tester);
      final queue = _QueueFixture()..showExistingPlanning(revision: 4);
      await _openSyncHub(
        tester,
        queue,
        platform: TargetPlatform.iOS,
        locale: const Locale('ar'),
      );

      const discard = 'تجاهل التخطيط';
      final dialog = find.byType(CupertinoAlertDialog);
      final confirm = find.descendant(of: dialog, matching: find.text(discard));
      await tester.scrollUntilVisible(
        find.text(discard).hitTestable(),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text(discard).hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('هل تريد تجاهل التخطيط المحفوظ؟'), findsOne);
      expect(
        find.text(
          'سيُحذف تعديل التخطيط. يبقى العمل المحفوظ على هذا الجهاز للمزامنة أو المراجعة.',
        ),
        findsOne,
      );

      queue.showExistingPlanning(revision: 5);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(queue.discarded, isEmpty);
      expect(queue.discardedPlanning, [('first-work', 4)]);
      expect(await queue.entries(), hasLength(1));
      expect((await queue.entries()).single.adHocRevision, 5);

      await Scrollable.ensureVisible(
        tester.element(find.text(discard)),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(discard).hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(queue.discarded, isEmpty);
      expect(queue.discardedPlanning, [('first-work', 4), ('first-work', 5)]);
      expect((await queue.entries()).single.label, 'AdHoc 886');
      expect(find.text(discard), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<void> _openSyncHub(
  WidgetTester tester,
  _QueueFixture queue, {
  TargetPlatform platform = TargetPlatform.android,
  Locale locale = const Locale('en'),
  ValueChanged<QueuedOperation>? onReview,
  ValueNotifier<String>? registerStatus,
  FlightsRepository? flights,
}) async {
  final api = flights?.api ?? _OfflineApi();
  final catalogs = Catalogs(api);
  final channel = CatalogChannel(api, onChange: (_) {}, onConnect: () {});
  final register = registerStatus ?? ValueNotifier('Register refreshed');
  addTearDown(queue.dispose);
  addTearDown(catalogs.dispose);
  addTearDown(channel.dispose);
  addTearDown(register.dispose);
  if (flights != null) addTearDown(flights.dispose);
  await tester.pumpWidget(
    _app(
      platform: platform,
      locale: locale,
      child: SyncHub(
        queue: queue,
        catalogs: catalogs,
        channel: channel,
        onSync: () async {},
        onReview: onReview ?? (_) {},
        registerStatus: register,
        flights: flights,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _compactOffline(WidgetTester tester) {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 1.65;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  const channel = MethodChannel('dev.fluttercommunity.plus/connectivity');
  const events = MethodChannel('dev.fluttercommunity.plus/connectivity_status');
  const deviceSettings = MethodChannel('nags.operations/settings');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (_) async => ['none']);
  messenger.setMockMethodCallHandler(events, (_) async => null);
  messenger.setMockMethodCallHandler(deviceSettings, (_) async => 'blocked');
  addTearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(events, null);
    messenger.setMockMethodCallHandler(deviceSettings, null);
  });
}

Widget _app({
  required TargetPlatform platform,
  Locale locale = const Locale('ar'),
  required Widget child,
}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: [locale],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
    ],
    theme: ThemeData(
      platform: platform,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF7E1414),
        brightness: Brightness.dark,
      ),
    ),
    home: child,
  );
}

class _OfflineApi implements OperationsApi {
  @override
  bool get isActive => true;

  @override
  void requireActive() {}

  @override
  Future<CachedResponse?> cached(String key) async => null;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
  }) async => throw const OperationsException('Offline');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _adHocStation = <String, dynamic>{
  'stationId': 'saved-station',
  'stationTimeZoneId': 'America/Chicago',
  'currentStaffMemberId': 'saved-staff',
  'canCreate': true,
  'canSaveFlightResources': true,
};
const _adHocPlanning = <String, dynamic>{
  'customerId': 'fixture-customer',
  'flightNumber': 'QA886',
  'isFlight': false,
};

class _OfflineAdHocApi extends _OfflineApi {
  _OfflineAdHocApi({this.station = 'saved-station'});

  final String station;

  @override
  String get subject => 'saved-owner';

  @override
  Future<void> cache(String key, Object? value) async {}

  @override
  Future<CachedResponse?> cached(String key) async {
    final value = switch (key) {
      'flights-scope:1' => {
        'stationId': station,
        'generation': 'saved-scope',
        'asOfUtc': '2026-12-09T12:00:00Z',
      },
      '$flightsPath/adhoc/context' => _adHocStation,
      _ => null,
    };
    return value == null
        ? null
        : CachedResponse(value, DateTime.utc(2026, 12, 9));
  }

  @override
  Future<Object?> read(String path, {Map<String, String>? query}) async =>
      throw const OperationsException('Offline');
}

class _OfflinePreparationApi extends _OfflineAdHocApi {
  bool prepared = false;
  final savedAt = DateTime.utc(2026, 12, 9);

  @override
  Future<CachedResponse?> cached(String key) async {
    if (key != 'flights-complete:saved-scope' || !prepared) {
      return super.cached(key);
    }
    return CachedResponse({
      for (final feed in FlightFeed.values) feed.name: [],
    }, savedAt);
  }
}

class _InboxFixture extends NotificationsController {
  _InboxFixture(super.api);

  @override
  final items = [
    for (final (id, title) in [
      ('scheduled', 'Flight assignment'),
      ('missing', 'Schedule changed'),
    ])
      InboxNotification.fromJson({
        'id': id,
        'kind': 'StaffAssignedToFlight',
        'titleEn': title,
        'bodyEn': 'Flight 886 from Chicago on the station register.',
        'createdAtUtc': '2026-12-09T11:00:00Z',
        'payload': {'flightId': id, 'flightNumber': '886'},
      }),
  ];

  @override
  Future<void> refresh({bool nextPage = false}) async {}

  @override
  Future<void> refreshUnreadCount() async {}

  @override
  Future<void> acknowledge(
    Iterable<InboxNotification> rendered, {
    Object? visit,
  }) async {}
}

class _QueueFixture extends ChangeNotifier implements OperationsQueue {
  final retried = <String>[];
  final discarded = <String>[];
  final discardedPlanning = <(String, int)>[];

  @override
  bool get syncing => false;

  @override
  String? get storageError => null;

  List<QueuedOperation> _entries = [
    QueuedOperation(
      id: 'review',
      label: 'Flight 886 arrival',
      method: 'POST',
      path: '/fixture',
      createdAt: DateTime.utc(2026, 12, 9),
      flightId: 'scheduled',
      state: QueuedOperationState.review,
    ),
    QueuedOperation(
      id: 'pending',
      label: 'Flight 887 departure',
      method: 'POST',
      path: '/fixture',
      createdAt: DateTime.utc(2026, 12, 9),
    ),
  ];

  void showGroup({
    bool published = false,
    bool attempted = false,
    bool hasWork = true,
    QueuedOperationState state = QueuedOperationState.pending,
  }) {
    _entries = [
      QueuedOperation(
        id: 'first-work',
        label: 'AdHoc 886',
        method: 'PUT',
        path: published
            ? '/api/v1/operations/flights/886/operations-batch'
            : '/api/v1/operations/flights/mobile/adhoc/886',
        flightId: '886',
        expectedStationId: 'saved-station',
        createdAt: DateTime.utc(2026, 12, 9),
        state: state,
        attempted: attempted,
        hasAdHocWork: hasWork,
      ),
    ];
    notifyListeners();
  }

  void showExistingPlanning({required int revision}) {
    _entries = [
      QueuedOperation.fromJson({
        'id': 'first-work',
        'label': 'AdHoc 886',
        'method': 'PUT',
        'path': '/api/v1/operations/flights/mobile/adhoc/886/details',
        'flightId': '886',
        'expectedStationId': 'saved-station',
        'createdAt': '2026-12-09T00:00:00Z',
        'state': 'review',
        'hasAdHocWork': true,
        'adHocAmendmentAlternate': false,
        'existingAdHocPlanning': true,
        'adHocRevision': revision,
      }),
    ];
    notifyListeners();
  }

  void showDependentReturn({bool earlierNeedsReview = false}) {
    _entries = [
      QueuedOperation(
        id: 'earlier-work',
        label: 'Flight 886 work',
        method: 'PUT',
        path: '/api/v1/operations/flights/886/operations-batch',
        flightId: '886',
        createdAt: DateTime.utc(2026, 12, 9),
        state: earlierNeedsReview
            ? QueuedOperationState.review
            : QueuedOperationState.pending,
      ),
      QueuedOperation(
        id: 'later-return',
        label: 'Flight 886 Return to ramp',
        method: 'PUT',
        path: '/api/v1/operations/flights/886/returns-to-ramp/9babc041-e30f-4500-82e8-0f809ce5d10f',
        flightId: '886',
        createdAt: DateTime.utc(2026, 12, 9),
        waitsForOperationId: 'earlier-work',
        requiresReturnTimelineCheck: true,
      ),
    ];
    notifyListeners();
  }

  @override
  Future<List<QueuedOperation>> entries() async => _entries;

  @override
  Future<
    ({
      QueuedOperation entry,
      Map<String, dynamic> planning,
      Map<String, dynamic>? work,
      Object? draft,
      Map<String, dynamic>? acknowledgment,
    })?
  >
  pendingAdHocFor(String id, {bool forEditing = true}) async {
    final entry = _entries.where((entry) => entry.id == id).firstOrNull;
    if (entry == null ||
        (!entry.canEditAdHocPlanning && !entry.canEditAdHocWork)) {
      return null;
    }
    return (
      entry: entry,
      planning: _adHocPlanning,
      work: entry.hasAdHocWork ? <String, dynamic>{} : null,
      draft: null,
      acknowledgment: entry.adHocPlanningPublished
          ? {
              ..._adHocPlanning,
              ..._adHocStation,
              'id': entry.flightId,
              'createdByUserId': 'saved-owner',
              'canEditFlightDetails': true,
              'isAdHocFlight': true,
              'rowVersion': 'AAAAAAAAAAE=',
            }
          : null,
    );
  }

  @override
  Future<void> retry(String id) async => retried.add(id);

  @override
  Future<void> discard(String id) async {
    discarded.add(id);
    _entries.removeWhere((entry) => entry.id == id);
    notifyListeners();
  }

  @override
  Future<void> discardAdHocPlanning(
    String id, {
    required int expectedRevision,
  }) async {
    discardedPlanning.add((id, expectedRevision));
    final current = _entries.single;
    if (current.id != id || current.adHocRevision != expectedRevision) {
      throw const OperationsException(
        'The saved planning changed. Reopen Sync Hub before discarding it.',
      );
    }
    _entries = [
      QueuedOperation(
        id: current.id,
        label: current.label,
        method: 'PUT',
        path: '/api/v1/operations/flights/886/operations-batch',
        flightId: current.flightId,
        createdAt: current.createdAt,
      ),
    ];
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
