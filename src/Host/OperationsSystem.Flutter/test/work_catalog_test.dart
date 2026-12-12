import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/catalogs.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/features/work/work_fields.dart';
import 'package:operations_system_flutter/features/work/work_rules.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const customer = {
    'id': 'fixture-customer',
    'name': 'Example Airlines',
    'iataCode': 'XX',
  };

  Future<OperationsApi> connect({
    required FutureOr<http.Response> Function(http.Request) reply,
    SharedCatalog catalog = SharedCatalog.customers,
  }) async {
    FlutterSecureStorage.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp(
      'nags-work-catalog-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final session = OperationsSession(
      baseUrl: Uri.https('operations.example.test'),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/login')) {
          return http.Response(
            jsonEncode({
              'accessToken': 'e30.eyJzdWIiOiJlbXBsb3llZSJ9.fixture',
              'accessTokenExpiresAtUtc': '2099-01-01T00:00:00Z',
              'refreshToken': 'fixture-refresh',
              'refreshTokenExpiresAtUtc': '2099-01-02T00:00:00Z',
            }),
            200,
          );
        }
        expect(request.url.path, '/api/v1/masterdata/${catalog.key}/options');
        return reply(request);
      }),
    );
    addTearDown(session.dispose);
    await session.signIn('staff@example.test', 'fixture-password');
    return OperationsApi(session, dataDirectory: directory);
  }

  test(
    'a verified customer response can open the picker when cache writing fails',
    () async {
      final api = await connect(
        reply: (_) => http.Response(jsonEncode([customer]), 200),
      );
      final owner = (await api.queueDirectory()).parent;
      await owner.create(recursive: true);
      await File('${owner.path}/cache').writeAsString('storage obstruction');
      final rows = await WorkCatalogs(api, null).options('customers');
      expect(rows, [customer]);
    },
  );

  test(
    'a denied customer refresh retracts previously cached options',
    () async {
      final api = await connect(reply: (_) => http.Response('', 403));
      await api.cache('catalog:customers', [customer]);
      await expectLater(
        WorkCatalogs(api, null).options('customers'),
        throwsA(
          isA<OperationsException>().having(
            (error) => error.statusCode,
            'status',
            403,
          ),
        ),
      );
      expect((await api.cached('catalog:customers'))?.value, {
        'accessDenied': true,
      });
      final restored = Catalogs(
        OperationsApi(api.session, dataDirectory: api.dataDirectory),
      );
      addTearDown(restored.dispose);
      expect(await restored.options(SharedCatalog.customers), isEmpty);
      await restored.restoreStatuses();
      expect(restored.statuses[SharedCatalog.customers]?.denied, isTrue);
      expect(restored.statuses[SharedCatalog.customers]?.lastSync, isNull);
    },
  );

  test(
    'offline restore preserves catalog success, duration and denial',
    () async {
      const key = SharedCatalog.customers;
      var requests = 0;
      var status = 200;
      final api = await connect(
        reply: (_) {
          requests++;
          return http.Response(
            status == 200 ? jsonEncode([customer]) : '',
            status,
          );
        },
      );
      final live = Catalogs(api);
      addTearDown(live.dispose);
      Future<Catalogs> restore() async {
        final restarted = Catalogs(
          OperationsApi(api.session, dataDirectory: api.dataDirectory),
        );
        addTearDown(restarted.dispose);
        final before = requests;
        await restarted.restoreStatuses();
        expect(requests, before);
        return restarted;
      }

      await live.refresh(key);
      final original = live.statuses[key]!;
      expect(original.count, 1);
      expect(original.duration, isNotNull);
      final saved = await restore();
      expect(await saved.options(key), [customer]);
      status = 503;
      await saved.refresh(key);
      expect(saved.statuses[key]?.count, original.count);
      expect(saved.statuses[key]?.lastSync, original.lastSync);
      expect(saved.statuses[key]?.duration, original.duration);
      expect(saved.statuses[key]?.error, isNotNull);

      status = 403;
      await live.refresh(key);
      final denied = await restore();
      status = 503;
      await denied.refresh(key);
      expect(await denied.options(key), isEmpty);
      expect(denied.statuses[key]?.denied, isTrue);
      expect(denied.statuses[key]?.count, isNull);
      expect(denied.statuses[key]?.lastSync, isNull);
      status = 200;
      await denied.refresh(key);
      expect(denied.statuses[key]?.denied, isFalse);
      expect(await denied.options(key), [customer]);
    },
  );

  test('pickers share current station authority with the workspace', () async {
    const roster = SharedCatalog.staff;
    const staffA = {'id': 'staff-a', 'stationId': 'station-a'};
    const staffB = {'id': 'staff-b', 'stationId': 'station-b'};
    final pending = Completer<http.Response>();
    var requests = 0;
    var response = pending.future;
    final api = await connect(
      catalog: roster,
      reply: (request) {
        requests++;
        expect(request.url.queryParameters['currentStationOnly'], 'true');
        return response;
      },
    );
    final workspace = Catalogs(api);
    final picker = Catalogs(api);
    addTearDown(workspace.dispose);
    addTearDown(picker.dispose);

    await api.cache(roster.cacheKey, [staffA]);
    await workspace.restoreStatuses();
    expect(workspace.statuses[roster]?.lastSync, isNull);
    expect(await picker.stationStaff('station-a'), isEmpty);

    await api.cache(roster.cacheKey, {
      'stationId': 'station-a',
      'items': [staffA],
    });
    final inFlight = workspace.refresh(roster);
    expect(picker.refresh(roster), same(inFlight));
    expect(await picker.stationStaff('station-a'), [staffA]);
    pending.complete(
      http.Response(
        jsonEncode([staffA]),
        200,
        headers: {'x-staff-station-id': 'station-b'},
      ),
    );
    await inFlight;
    expect(requests, 1);
    expect(await workspace.stationStaff('station-a'), isEmpty);
    expect(await picker.stationStaff('station-b'), isEmpty);
    expect(workspace.statuses[roster]?.lastSync, isNull);

    response = Future.value(
      http.Response(
        jsonEncode([staffB]),
        200,
        headers: {'x-staff-station-id': 'station-b'},
      ),
    );
    await picker.refresh(roster);
    expect(await workspace.stationStaff('station-a'), isEmpty);
    expect(await workspace.stationStaff('station-b'), [staffB]);

    response = Future.value(http.Response('', 403));
    await picker.refresh(roster);
    expect(await workspace.stationStaff('station-b'), isEmpty);
    expect(workspace.statuses[roster]?.denied, isTrue);
  });

  testWidgets('dragging the index jumps without selecting a customer', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final catalog = await tester.runAsync(
      () async => _CatalogRows(
        await connect(reply: (_) => throw StateError('Unexpected request')),
        _namedRows(['Alpha', 'Midway', 'Zulu']),
      ),
    );
    WorkJson? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: Scaffold(
          body: WorkOptionRow(
            label: 'Customer',
            catalog: 'customers',
            catalogs: catalog!,
            currentName: 'Alpha 00',
            selected: '0-0',
            onChanged: (choice) => picked = choice,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Alpha 00'));
    await tester.pumpAndSettle();

    final selected = find.byKey(const ValueKey('work-option:0-0'));
    final destination = find
        .byKey(const ValueKey('work-option:2-0'))
        .hitTestable();
    expect(tester.widget<ListTile>(selected).selected, isTrue);
    expect(destination, findsNothing);

    final rail = tester.getRect(
      find.byKey(const ValueKey('work-catalog-index')),
    );
    final drag = await tester.startGesture(
      Offset(rail.center.dx, rail.top + 3),
    );
    await tester.pump();
    await drag.moveTo(Offset(rail.center.dx, rail.bottom - 3));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();

    expect(picked, isNull);
    expect(destination, findsOneWidget);
    await tester.tap(destination);
    await tester.pumpAndSettle();
    expect(picked?['id'], '2-0');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Arabic large-text section menu retains scope and search', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final rows = _namedRows(['أول شركة', 'حساب شركة', 'مطار شركة', 'وجهة']);
    final catalog = await tester.runAsync(
      () async => _CatalogRows(
        await connect(reply: (_) => throw StateError('Unexpected request')),
        rows,
      ),
    );
    WorkJson? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS),
        locale: const Locale('ar'),
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: const [Locale('ar')],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.75)),
          child: child!,
        ),
        home: Scaffold(
          body: WorkOptionRow(
            label: 'Customer',
            catalog: 'customers',
            catalogs: catalog!,
            currentName: 'أول شركة 00',
            selected: '0-0',
            allowedIds: {
              for (final row in rows)
                if (!(row['id'] as String).startsWith('1-'))
                  row['id'] as String,
            },
            onChanged: (choice) => picked = choice,
          ),
        ),
      ),
    );
    await tester.tap(find.text('أول شركة 00'));
    await tester.pumpAndSettle();

    final jump = find.byTooltip('انتقل إلى قسم');
    expect(jump, findsOneWidget);
    expect(Directionality.of(tester.element(jump)), TextDirection.rtl);
    expect(find.byKey(const ValueKey('work-catalog-index')), findsNothing);

    final search = find.descendant(
      of: find.byKey(const ValueKey('work-catalog-search')),
      matching: find.byType(EditableText),
    );
    await tester.enterText(search, 'شركة');
    await tester.pumpAndSettle();
    await tester.tap(jump);
    await tester.pumpAndSettle();

    final menu = find.byKey(const ValueKey('work-catalog-sections'));
    Finder section(String name) =>
        find.descendant(of: menu, matching: find.text(name));
    expect(section('ح'), findsNothing);
    expect(section('و'), findsNothing);
    await tester.tap(section('م'));
    await tester.pumpAndSettle();

    expect(tester.widget<EditableText>(search).controller.text, 'شركة');
    expect(picked, isNull);
    final destination = find.byKey(const ValueKey('work-option:2-0'));
    expect(destination.hitTestable(), findsOneWidget);
    expect(tester.widget<ListTile>(destination).selected, isFalse);
    expect(tester.takeException(), isNull);
  });
}

List<WorkJson> _namedRows(List<String> groups) => [
  for (final (index, title) in groups.indexed)
    for (var row = 0; row < 20; row++)
      {
        'id': '$index-$row',
        'name':
            '$title ${row.toString().padLeft(2, '0')}'
            '${row.isOdd ? ' Long customer name for a wrapping picker row' : ''}',
      },
];

class _CatalogRows extends WorkCatalogs {
  _CatalogRows(OperationsApi api, this.rows) : super(api, null);

  final List<WorkJson> rows;

  @override
  Future<List<WorkJson>> options(
    String catalog, {
    ValueChanged<List<WorkJson>>? onVisible,
  }) async => rows;
}
