import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/catalog_channel.dart';
import 'package:operations_system_flutter/data/catalogs.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/operations_queue.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/features/flights/flight_details.dart';
import 'package:operations_system_flutter/features/flights/flight_media.dart';
import 'package:operations_system_flutter/features/flights/flight_visibility.dart';
import 'package:operations_system_flutter/features/flights/flights_repository.dart';
import 'package:operations_system_flutter/features/work/work_record_editor.dart';
import 'package:operations_system_flutter/ui/sync_hub.dart';
import 'package:operations_system_flutter/ui/workspace_theme.dart';
import 'package:timezone/data/latest.dart' as zones;

const _screenshots = bool.fromEnvironment('SMOKE_SCREENSHOTS');

// Run twice on a disposable app with --no-uninstall. Stop the app between runs
// so the second invocation uses a new process and the same private directory.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  zones.initializeTimeZones();

  testWidgets('complete flight preparation survives a private offline restart', (
    tester,
  ) async {
    final privatePath = await const MethodChannel('nags.operations/storage')
        .invokeMethod<String>('privateDirectory');
    expect(privatePath, isNotEmpty);
    final device = Directory('$privatePath/flight-preparation-fixture');
    await device.create(recursive: true);
    final launchFile = File('${device.path}/previous-process.json');
    final restarting = await launchFile.exists();
    final fixture = _Fixture()..offline = restarting;
    final owner = _FixtureSession('fixture-owner', fixture);
    final api = OperationsApi(owner, dataDirectory: device);
    final repository = FlightsRepository(api, now: () => _now);
    addTearDown(owner.dispose);
    addTearDown(repository.dispose);

    if (!restarting) {
      await repository.synchronize();
      expect(fixture.scheduledPages, [1, 2]);
      expect(fixture.batch, [
        'departure',
        'scheduled-next',
        'ramp',
        'ad-hoc',
        'ground-work',
        'search',
      ]);
      expect(fixture.mediaQueries, _mediaVersions);
    }

    final receipt = await repository.preparationStatus();
    expect(receipt.isReady, isTrue);
    expect(receipt.duration, isNotNull);
    expect(receipt.registerCount, 5);
    expect(receipt.counts, const {
      FlightFeed.scheduled: 2,
      FlightFeed.perLanding: 1,
      FlightFeed.adHoc: 1,
      FlightFeed.nonFlights: 1,
      FlightFeed.shared: 1,
      FlightFeed.search: 3,
      FlightFeed.myWork: 1,
    });
    await _showReceipt(
      tester,
      repository,
      restarting: restarting,
      capture: () async {
        if (!_screenshots) return;
        if (Platform.isAndroid) {
          await binding.convertFlutterSurfaceToImage();
          await tester.pump(const Duration(milliseconds: 350));
        }
        final name = restarting
            ? 'offline-search-saved'
            : 'offline-search-ready';
        final bytes = await binding.takeScreenshot(name);
        await File('$privatePath/design-$name.png')
            .writeAsBytes(bytes, flush: true);
      },
    );

    if (!restarting) {
      await launchFile.writeAsString(
        jsonEncode({
          'pid': pid,
          'preparedAt': receipt.preparedAt!.toIso8601String(),
        }),
        flush: true,
      );
      // Allow the device command to distinguish preparation from cold proof.
      debugPrint(
        'Preparation fixture: complete register, receipt, and media downloaded',
      );
    } else {
      final previous =
          jsonDecode(await launchFile.readAsString()) as FlightData;
      expect(pid, isNot(previous['pid']));
      expect(receipt.preparedAt!.toIso8601String(), previous['preparedAt']);
      for (final id in ['departure', 'ramp']) {
        final detail = await repository.cachedDetail(id);
        expect(detail?.fromCache, isTrue);
        for (final media in flightMedia(detail!.data)) {
          expect((await repository.fetchMedia(detail.data, media)).bytes, _png);
        }
      }
      await _showSavedSignature(tester, repository);
      expect(fixture.mediaQueries, isEmpty);
      await _showPreparedEditorMedia(tester, repository);
      expect(fixture.mediaQueries, isEmpty);

      final otherOwner = _FixtureSession('fixture-other-owner', fixture);
      addTearDown(otherOwner.dispose);
      final separateAccount = FlightsRepository(
        OperationsApi(otherOwner, dataDirectory: device),
        now: () => _now,
      );
      addTearDown(separateAccount.dispose);
      expect((await separateAccount.preparationStatus()).isReady, isFalse);
      expect(
        await separateAccount.cachedPage(FlightFeed.scheduled, 1, ''),
        isNull,
      );
      expect(await separateAccount.cachedDetail('departure'), isNull);

      final oldDetail = (await repository.cachedDetail('departure'))!.data;
      fixture
        ..offline = false
        ..station = 'fixture-transferred-station';
      expect(
        (await repository.page(FlightFeed.scheduled, 1, '')).items,
        isEmpty,
      );
      expect((await repository.preparationStatus()).isReady, isFalse);
      expect(await repository.cachedDetail('departure'), isNull);
      await expectLater(
        repository.fetchMedia(oldDetail, flightMedia(oldDetail).first),
        throwsA(isA<OperationsException>()),
      );
      expect(fixture.mediaQueries, isEmpty);
      debugPrint(
        'Preparation fixture: cold receipt and media retained; account and station fences passed',
      );
    }

    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('reference data restores compact diagnostics offline', (
    tester,
  ) async {
    final privatePath = await const MethodChannel('nags.operations/storage')
        .invokeMethod<String>('privateDirectory');
    expect(privatePath, isNotEmpty);
    final device = await Directory(privatePath!).createTemp('catalog-status-');
    addTearDown(() => device.delete(recursive: true));
    final fixture = _Fixture()
      ..catalogRows['customers'] = [
        {'id': 'customer-1', 'name': 'Example Airlines'},
        {'id': 'customer-2', 'name': 'Sample Cargo'},
      ]
      ..deniedCatalogs.add('staff-members');

    Catalogs newCatalogs() {
      final owner = _FixtureSession('fixture-catalog-owner', fixture);
      final catalogs = Catalogs(OperationsApi(owner, dataDirectory: device));
      addTearDown(owner.dispose);
      addTearDown(catalogs.dispose);
      return catalogs;
    }

    final live = newCatalogs();
    await live.refresh(SharedCatalog.customers);
    await live.refresh(SharedCatalog.staff);
    final received = live.statuses[SharedCatalog.customers]!;
    expect(received.count, 2);
    expect(received.lastSync, isNotNull);
    expect(received.duration, isNotNull);
    expect(live.statuses[SharedCatalog.staff]?.denied, isTrue);
    fixture.offline = true;

    _mockPreparationConnection(online: false);
    final restored = newCatalogs();
    final queue = OperationsQueue(restored.api, autoSynchronize: false);
    final channel = CatalogChannel(
      restored.api,
      onChange: (_) {},
      onConnect: () {},
    );
    final register = ValueNotifier('Waiting for first refresh');
    addTearDown(queue.dispose);
    addTearDown(channel.dispose);
    addTearDown(register.dispose);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: operationsWorkspaceTheme(
          ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF7E1414),
            ),
          ),
        ),
        home: SyncHub(
          queue: queue,
          catalogs: restored,
          channel: channel,
          onSync: () async => fail('Sync now must be disabled offline.'),
          onReview: (_) => fail('This fixture has no saved writes.'),
          registerStatus: register,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Offline'), findsOneWidget);
    final customers = find.widgetWithText(ExpansionTile, 'Customers');
    final staff = find.widgetWithText(ExpansionTile, 'Station staff');
    await _scrollTo(tester, customers);
    Finder inTile(Finder tile, Finder child) =>
        find.descendant(of: tile, matching: child);
    final count = inTile(customers, find.text('2 records'));
    expect(count, findsNothing);
    expect(
      inTile(customers, find.textContaining('Last synced')),
      findsOneWidget,
    );
    expect(
      restored.statuses[SharedCatalog.customers]?.lastSync,
      received.lastSync,
    );
    expect(
      restored.statuses[SharedCatalog.customers]?.duration,
      received.duration,
    );

    if (_screenshots && Platform.isAndroid) {
      await binding.convertFlutterSurfaceToImage();
      await tester.pump(const Duration(milliseconds: 350));
    }
    Future<void> capture(String name) async {
      if (!_screenshots) return;
      final bytes = await binding.takeScreenshot(name);
      await File('$privatePath/design-$name.png')
          .writeAsBytes(bytes, flush: true);
    }

    final customerHeader = inTile(customers, find.text('Customers'));
    await tester.tap(customerHeader);
    await tester.pumpAndSettle();
    expect(count, findsOneWidget);
    expect(
      inTile(customers, find.textContaining('Last sync duration')),
      findsOneWidget,
    );
    await capture('sync-reference-customers-offline');
    await tester.tap(customerHeader);
    await tester.pumpAndSettle();
    expect(count, findsNothing);

    await _scrollTo(tester, staff);
    expect(inTile(staff, find.text('Access denied')), findsOneWidget);
    expect(
      inTile(staff, find.text('Catalog access is not permitted.')),
      findsOneWidget,
    );
    expect(inTile(staff, find.textContaining('records')), findsNothing);
    expect(await restored.stationStaff(_station), isEmpty);
    expect(fixture.catalogReads, ['customers', 'staff-members']);
    await capture('sync-reference-denied-offline');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<void> _showReceipt(
  WidgetTester tester,
  FlightsRepository repository, {
  required bool restarting,
  required Future<void> Function() capture,
}) async {
  final queue = OperationsQueue(repository.api, autoSynchronize: false);
  final catalogs = Catalogs(repository.api);
  final channel = CatalogChannel(
    repository.api,
    onChange: (_) {},
    onConnect: () {},
  );
  final register = ValueNotifier('Register refreshed');
  addTearDown(queue.dispose);
  addTearDown(catalogs.dispose);
  addTearDown(channel.dispose);
  addTearDown(register.dispose);
  _mockPreparationConnection(online: !restarting);
  if (restarting) {
    await catalogs.restoreStatuses();
  } else {
    await catalogs.refreshAll();
  }
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: operationsWorkspaceTheme(
        ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF7E1414)),
        ),
      ),
      home: SyncHub(
        queue: queue,
        catalogs: catalogs,
        channel: channel,
        onSync: repository.synchronize,
        onReview: (_) =>
            fail('The preparation fixture contains no saved writes.'),
        registerStatus: register,
        flights: repository,
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.text('No saved changes to send'), findsOneWidget);
  expect(find.text('Data saved for offline use'), findsOneWidget);
  expect(
    find.text(restarting ? 'Offline' : 'Network available'),
    findsOneWidget,
  );
  final sync = find.widgetWithText(FilledButton, 'Sync now');
  expect(tester.widget<FilledButton>(sync).onPressed == null, restarting);
  final search = find.widgetWithText(ListTile, 'Offline station search');
  final searchCount = find.descendant(of: search, matching: find.text('3'));
  if (search.hitTestable().evaluate().isEmpty) await _scrollTo(tester, search);
  expect(searchCount, findsOneWidget);
  await capture();
  final tile = find.widgetWithText(ExpansionTile, 'Flight register');
  await _scrollTo(tester, tile);
  final preparedAt = find.textContaining('Prepared on this device');
  expect(preparedAt, findsOneWidget);
  expect(find.textContaining('5 register flights saved'), findsOneWidget);
  String preparedStamp() => tester
      .widget<Text>(preparedAt)
      .data!
      .split('\n')
      .singleWhere((line) => line.startsWith('Prepared on this device'));
  final savedAtText = preparedStamp();
  register.value = 'The flight register could not be refreshed.';
  await tester.pumpAndSettle();
  expect(preparedStamp(), savedAtText);
  expect(searchCount, findsOneWidget);
  final attention = find.text('Offline data needs attention');
  await _scrollTo(tester, attention, delta: -160);
  expect(find.text('Saved data is still available.'), findsOneWidget);
  await _scrollTo(tester, tile);
  await tester.tap(tile.hitTestable());
  await tester.pumpAndSettle();
  await _scrollTo(tester, find.widgetWithText(ListTile, 'My Work'));
  expect(find.widgetWithText(ListTile, 'Search'), findsNothing);
  await tester.pumpWidget(const SizedBox.shrink());
}

void _mockPreparationConnection({required bool online}) {
  const connectivity = MethodChannel('dev.fluttercommunity.plus/connectivity');
  const events = MethodChannel('dev.fluttercommunity.plus/connectivity_status');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    connectivity,
    (_) async => [online ? 'wifi' : 'none'],
  );
  messenger.setMockMethodCallHandler(events, (_) async => null);
  addTearDown(() {
    messenger.setMockMethodCallHandler(connectivity, null);
    messenger.setMockMethodCallHandler(events, null);
  });
}

Future<void> _showSavedSignature(
  WidgetTester tester,
  FlightsRepository repository,
) async {
  final queue = OperationsQueue(repository.api, autoSynchronize: false);
  addTearDown(queue.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            onPressed: () => showFlightDetails(
              context,
              id: 'departure',
              repository: repository,
              queue: queue,
              canInvite: false,
            ),
            child: const Text('Open prepared flight'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open prepared flight'));
  await tester.pumpAndSettle();
  expect(find.textContaining('Showing saved details'), findsOneWidget);
  final signature = find.text('Customer signature');
  await _scrollTo(tester, signature);
  await tester.tap(signature.hitTestable());
  await tester.pumpAndSettle();
  final viewer = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(Image),
  );
  expect(viewer, findsOneWidget);
  expect(find.text('Could not open the image.'), findsNothing);
  await tester.pumpWidget(const SizedBox.shrink());
}

Future<void> _showPreparedEditorMedia(
  WidgetTester tester,
  FlightsRepository repository,
) async {
  final queue = OperationsQueue(repository.api, autoSynchronize: false);
  addTearDown(queue.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            onPressed: () => showFlightDetails(
              context,
              id: 'ramp',
              repository: repository,
              queue: queue,
              canInvite: false,
            ),
            child: const Text('Open prepared return'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open prepared return'));
  await tester.pumpAndSettle();
  final open = find.text('Open flight');
  await _scrollTo(tester, open);
  await tester.tap(open.hitTestable());
  await tester.pumpAndSettle();
  final ramp = find.text('Return 1');
  await _scrollTo(tester, ramp);
  await tester.tap(ramp.hitTestable());
  await tester.pumpAndSettle();
  final signature = find.widgetWithText(ListTile, 'Customer signature');
  await _scrollTo(tester, signature);
  final signatureImage = find.descendant(
    of: signature,
    matching: find.byType(Image),
  );
  expect(tester.widget<Image>(signatureImage).image, isA<MemoryImage>());
  expect(
    (tester.widget<Image>(signatureImage).image as MemoryImage).bytes,
    _png,
  );

  final task = find.text('Major task');
  await _scrollTo(tester, task, delta: -160);
  await tester.tap(task.hitTestable());
  await tester.pumpAndSettle();
  expect(find.byType(WorkRecordEditor), findsOneWidget);
  const file = 'Synthetic work photo.png';
  final attachment = find.text(file);
  await _scrollTo(tester, attachment);
  await tester.tap(attachment.hitTestable());
  await tester.pumpAndSettle();

  final preview = find.descendant(
    of: find.byType(InteractiveViewer),
    matching: find.byType(Image),
  );
  expect(preview, findsOneWidget);
  expect((tester.widget<Image>(preview).image as MemoryImage).bytes, _png);
  expect(find.text('This preview is unavailable.'), findsNothing);
  expect(await queue.entries(), isEmpty);
  await tester.pumpWidget(const SizedBox.shrink());
}

Future<void> _scrollTo(
  WidgetTester tester,
  Finder target, {
  double delta = 160,
}) async {
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      delta,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
}

const _station = 'fixture-station';
final _now = DateTime.utc(2026, 12, 10, 16);
const _updated = '2026-12-10T15:35:00.1234567Z';
const _uploaded = '2026-12-10T15:04:00.1234567Z';
const _opaqueSignature = 'fixture-png-version';
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAE0lEQVR4nGOQVDX48OE1AxADWQAtCAZzJv+/6gAAAABJRU5ErkJggg==',
);
const _mediaVersions = {
  '$flightsPath/departure/departure-signatures/initial': {
    'expectedUpdatedAt': _updated,
  },
  '$flightsPath/ramp/returns-to-ramp/return-1/signature': {
    'expectedUpdatedAt': _updated,
  },
  '$flightsPath/ramp/tasks/ramp-task/attachments/evidence': {
    'expectedUploadedAt': _uploaded,
  },
};

class _Fixture {
  bool offline = false;
  String station = _station;
  final scheduledPages = <int>[];
  final batch = <String>[];
  final mediaQueries = <String, Map<String, String>>{};
  final catalogReads = <String>[];
  final deniedCatalogs = <String>{};
  final catalogRows = <String, List<FlightData>>{};

  http.Response respond(
    String method,
    String path,
    Map<String, String> query,
    String? body,
  ) {
    if (_mediaVersions.containsKey(path)) {
      if (method != 'GET') throw StateError('Expected a media GET');
      mediaQueries[path] = query;
      if (!offline) {
        return http.Response.bytes(
          _png,
          200,
          headers: {'content-type': 'image/png'},
        );
      }
    }
    if (path.startsWith('/api/v1/masterdata/') && path.endsWith('/options')) {
      expect(method, 'GET');
      final catalog = path.split('/')[4];
      catalogReads.add(catalog);
      if (offline) return http.Response('', 503);
      if (deniedCatalogs.contains(catalog)) return http.Response('', 403);
      return http.Response(
        jsonEncode(catalogRows[catalog] ?? const []),
        200,
        headers: {'x-staff-station-id': station},
      );
    }
    if (offline) return http.Response('', 503);

    if (path == '$flightsPath/details/batch') {
      if (method != 'POST') throw StateError('Expected a details batch POST');
      final ids = ((jsonDecode(body!) as FlightData)['flightIds'] as List)
          .cast<String>();
      batch.addAll(ids);
      return _json({
        'items': [for (final id in ids) _detail(id)],
        'missingFlightIds': [],
      });
    }
    expect(method, 'GET');
    final page = int.parse(query['page']!);
    final category = query['category'];
    if (category == 'MyFlights') scheduledPages.add(page);
    final rows = station != _station
        ? const <FlightData>[]
        : switch ((path, category, page)) {
            (flightsPath, 'MyFlights', 1) => [_card('departure')],
            (flightsPath, 'MyFlights', 2) => [_card('scheduled-next')],
            (flightsPath, 'PerLanding', 1) => [_card('ramp')],
            (flightsPath, 'AdHoc', 1) => [_card('ad-hoc')],
            (flightsPath, 'NonFlights', 1) => [_card('ground-work')],
            ('$flightsPath/search/offline', null, 1) => [_card('search')],
            ('$flightsPath/shares', null, 1) => [
              {'id': 'share', 'flight': _card('departure')},
            ],
            ('$flightsPath/history', null, 1) => [
              {..._card('departure'), 'lastInteractionAtUtc': _updated},
            ],
            _ => fail('Unexpected preparation route $path'),
          };
    final paginated = station == _station && category == 'MyFlights';
    return _json({
      'page': page,
      'hasNextPage': paginated && page == 1,
      'totalCount': paginated ? 2 : rows.length,
      'items': rows,
      'stationId': station,
      'asOfUtc': _now.toIso8601String(),
      'windowStartUtc': _now
          .subtract(const Duration(hours: 12))
          .toIso8601String(),
      'windowEndUtc': _now.add(const Duration(hours: 12)).toIso8601String(),
    });
  }

  static http.Response _json(Object value) =>
      http.Response(jsonEncode(value), 200);

  static FlightData _card(String id) {
    final completed = id == 'departure' || id == 'ramp';
    return {
      'id': id,
      'stationId': _station,
      'stationTimeZoneId': 'America/Chicago',
      'isFlight': id != 'ground-work',
      'flightNumber': id == 'departure' ? 'NG221' : id,
      'scheduledArrivalUtc': '2026-12-10T14:00:00Z',
      'scheduledDepartureUtc': '2026-12-10T15:00:00Z',
      'visibilityPolicyVersion': 1,
      'hasArrivalSubmission': completed,
      'hasDepartureSubmission': completed,
      'hasCancellationSubmission': false,
      'hasOpenReturnToRamp': false,
      if (completed) 'latestDepartureAtUtc': '2026-12-10T15:00:00Z',
    };
  }

  static FlightData _detail(String id) => {
    ..._card(id),
    if (id == 'departure' || id == 'ramp') ...{
      'arrivalSubmissions': [
        {'ata': '2026-12-10T14:00:00Z'},
      ],
      'departureSubmissions': [
        {
          'id': 'initial',
          'atd': '2026-12-10T15:00:00Z',
          if (id == 'departure') ...{
            'hasSignature': true,
            'signatureVersion': _opaqueSignature,
            'updatedAtUtc': _updated,
          },
        },
      ],
    },
    if (id == 'ramp')
      'returnToRamps': [
        {
          'id': 'return-1',
          'sequence': 1,
          'canEdit': true,
          'arrivedAtUtc': '2026-12-10T15:15:00Z',
          'departedAtUtc': '2026-12-10T15:30:00Z',
          'hasSignature': true,
          'updatedAtUtc': _updated,
          'tasks': [
            {
              'id': 'ramp-task',
              'canEdit': true,
              'taskType': 0,
              'startUtc': '2026-12-10T15:17:00Z',
              'endUtc': '2026-12-10T15:23:00Z',
              'attachments': [
                {
                  'id': 'evidence',
                  'fileName': 'Synthetic work photo.png',
                  'kind': 0,
                  'contentType': 'image/png',
                  'uploadedAtUtc': _uploaded,
                },
              ],
            },
          ],
        },
      ],
    if (id == 'ramp') ...{
      'rowVersion': 'AAAAAAAAAAE=',
      'currentStaffMemberId': 'fixture-staff',
      'canSaveReturnsToRamp': true,
    },
  };
}

class _FixtureSession extends OperationsSession {
  _FixtureSession(this.subject, this.fixture)
    : super(
        baseUrl: Uri.https('offline-preparation.example.test'),
        client: MockClient(
          (_) async =>
              fail('External networking is forbidden in this fixture.'),
        ),
      );

  @override
  final String subject;
  final _Fixture fixture;

  @override
  Future<http.Response> sendAuthorized(
    int generation,
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, String> headers = const {},
    String? body,
  }) async => fixture.respond(method, path, query ?? const {}, body);
}
