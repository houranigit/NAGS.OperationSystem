import 'dart:async';
import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/foundation.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/operations_queue.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/features/flights/flight_card.dart';
import 'package:operations_system_flutter/features/flights/flight_details.dart';
import 'package:operations_system_flutter/features/flights/flight_local_details.dart';
import 'package:operations_system_flutter/features/flights/flight_media.dart';
import 'package:operations_system_flutter/features/flights/flight_visibility.dart';
import 'package:operations_system_flutter/features/flights/flights_repository.dart';
import 'package:operations_system_flutter/features/flights/flights_workspace.dart';
import 'package:timezone/data/latest.dart' as zones;

void main() {
  zones.initializeTimeZones();

  testWidgets('flight details scroll to the first card before lowering', (
    tester,
  ) async {
    final repo = _FlightFixtures(
      saved: {
        ..._overdue,
        'services': [
          for (var index = 0; index < 14; index++)
            {
              'id': 'service-$index',
              'serviceName': 'Turnaround work $index',
              'startUtc': '2026-12-07T13:00:00Z',
            },
        ],
      },
    );
    final connection = ValueNotifier<bool?>(false);
    addTearDown(connection.dispose);
    final semantics = tester.ensureSemantics();
    try {
      await _openDetailFixture(tester, repo, connection);
      final handle = find.byKey(const ValueKey('flight-details-sheet-handle'));
      final sheet = find.byType(DraggableScrollableSheet);
      final size = tester.widget<DraggableScrollableSheet>(sheet).controller!;
      final body = find.descendant(
        of: sheet,
        matching: find.byType(CustomScrollView),
      );
      final scroll = tester.widget<CustomScrollView>(body).controller!;
      expect(size.size, closeTo(.79, .01));
      expect(find.bySemanticsLabel('Expand flight details'), findsOneWidget);

      await tester.tap(handle);
      await tester.pumpAndSettle();
      expect(size.size, closeTo(.98, .01));
      expect(find.bySemanticsLabel('Collapse flight details'), findsOneWidget);

      scroll.jumpTo(300);
      await tester.pumpAndSettle();
      await tester.flingFrom(
        tester.getCenter(body),
        const Offset(0, 100),
        2200,
      );
      await tester.pumpAndSettle();
      expect(scroll.offset, closeTo(0, 1));
      expect(size.size, closeTo(.98, .01));

      await tester.drag(handle, const Offset(0, 154));
      await tester.pumpAndSettle();
      expect(size.size, closeTo(.79, .01));
      expect(find.bySemanticsLabel('Expand flight details'), findsOneWidget);

      await tester.drag(handle, const Offset(0, 300));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(find.text('Open fixture'), findsOneWidget);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('reversing a flight details drag keeps the original anchor', (
    tester,
  ) async {
    final repo = _FlightFixtures(saved: _overdue);
    final connection = ValueNotifier<bool?>(false);
    addTearDown(connection.dispose);
    await _openDetailFixture(tester, repo, connection);
    final handle = find.byKey(const ValueKey('flight-details-sheet-handle'));
    final sheet = find.byType(DraggableScrollableSheet);
    final size = tester.widget<DraggableScrollableSheet>(sheet).controller!;

    for (final openSize in [.79, .98]) {
      if (openSize == .98) {
        await tester.tap(handle);
        await tester.pumpAndSettle();
      }
      expect(size.size, closeTo(openSize, .01));

      final drag = await tester.startGesture(tester.getCenter(handle));
      await drag.moveBy(const Offset(0, 32));
      await tester.pump();
      await drag.moveBy(Offset(0, size.sizeToPixels(.70)));
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
      expect(size.size, closeTo(.40, .01));

      await drag.moveBy(const Offset(0, -28));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
      expect(size.size, closeTo(openSize, .01));
    }
  });

  testWidgets(
    'actuals favor the exact saved report and keep all cancellations',
    (tester) async {
      final repo = _FlightFixtures(
        saved: {
          ..._overdue,
          'stationId': 'fixture-station',
          'currentStaffMemberId': 'own-staff',
          'aircraftTypeId': 'planned-aircraft',
          'aircraftTypeModel': '787-9',
          'hasArrivalSubmission': true,
          'hasCancellationSubmission': true,
          'arrivalSubmissions': [
            {
              'id': 'own-arrival',
              'ata': '2026-12-07T13:03:00Z',
              'aircraftTypeModel': 'A320',
              'aircraftTailNumber': 'EX-OWN',
              'submittedByEmployee': {'staffMemberId': 'own-staff'},
            },
            {
              'id': 'other-arrival',
              'ata': '2026-12-07T13:13:00Z',
              'aircraftTypeId': 'older-aircraft',
              'aircraftTypeModel': '757-200',
              'aircraftTailNumber': 'EX-OLD',
              'receivedByEmployee': {'fullName': 'Ramp Receiver'},
              'submittedByEmployee': {'staffMemberId': 'other-staff'},
              'createdByDisplayName': 'Original Submitter',
              'createdAtUtc': '2026-12-07T13:21:00Z',
            },
          ],
          'cancellationSubmissions': [
            {
              'cancellationType': 'Planned',
              'submittedByEmployee': {'fullName': 'Station Supervisor'},
            },
            {
              'cancellationType': 'Unplanned',
              'submittedByEmployee': {'fullName': 'Ramp Supervisor'},
            },
          ],
        },
      );
      final connection = ValueNotifier<bool?>(false);
      addTearDown(connection.dispose);
      await _openDetailFixture(
        tester,
        repo,
        connection,
        queue: _FlightQueueFixture(
          [
            QueuedOperation(
              id: 'local-arrival',
              method: 'PUT',
              path:
                  '/api/v1/operations/flights/flight-fixture/operations-batch',
              label: 'Arrival correction',
              flightId: 'flight-fixture',
              expectedStationId: 'fixture-station',
              createdAt: DateTime.utc(2026, 12, 7, 13, 45),
              state: QueuedOperationState.review,
            ),
          ],
          {
            'arrival': {
              'targetSubmissionId': 'OTHER-ARRIVAL',
              'ata': '2026-12-07T13:42:00Z',
              'aircraftTypeId': 'planned-aircraft',
              'aircraftTailNumber': 'EX-NEW',
            },
          },
        ),
      );
      await tester.scrollUntilVisible(find.text('Arrival aircraft'), 145);
      final summary = find.byWidget(
        tester
            .element(find.text('Actual details'))
            .findAncestorWidgetOfExactType<Material>()!,
      );
      for (final value in [
        '07:42',
        '787-9',
        'EX-NEW',
        'Ramp Receiver',
        'Original Submitter',
        '07:21',
        'Needs review',
        'Station Supervisor',
        'Ramp Supervisor',
      ]) {
        expect(
          find.descendant(of: summary, matching: find.textContaining(value)),
          findsOneWidget,
        );
      }
      for (final type in ['Planned', 'Unplanned']) {
        expect(
          find.descendant(of: summary, matching: find.text(type)),
          findsOneWidget,
        );
      }
      expect(find.text('EX-OWN'), findsNothing);
      expect(find.text('757-200'), findsNothing);
    },
  );

  testWidgets('open flight details refresh in place and revoke stale reads', (
    tester,
  ) async {
    final first = {
      ..._overdue,
      'isFlight': true,
      'rowVersion': 'AAAAAAAAAAE=',
      'canSaveArrival': true,
      'canShare': true,
      'plannedServices': [
        {'name': 'Ramp support'},
      ],
    };
    final requests = <Completer<FlightRead>>[];
    var allowed = true;
    final repo = _FlightFixtures(
      saved: first,
      cachedAccess: (_) => allowed,
      liveDetail: () {
        final request = Completer<FlightRead>();
        requests.add(request);
        return request.future;
      },
    );
    final connection = ValueNotifier<bool?>(false);
    final retry = ValueNotifier(0);
    addTearDown(connection.dispose);
    addTearDown(retry.dispose);
    await _openDetailFixture(tester, repo, connection, refreshDetails: retry);
    expect(requests, isEmpty);
    const cachedLabel = 'Showing saved details. Connect to check for updates.';
    expect(find.text(cachedLabel), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Open flight'), findsOneWidget);
    final share = find.widgetWithText(TextButton, 'Share flight');
    expect(tester.widget<TextButton>(share).onPressed, isNull);

    connection.value = true;
    await tester.pump();
    expect(requests, hasLength(1));
    expect(find.widgetWithText(FilledButton, 'Open flight'), findsOneWidget);
    requests.single.completeError(
      const OperationsException('Flight reads unavailable.', statusCode: 503),
    );
    await tester.pumpAndSettle();
    expect(find.text(cachedLabel), findsOneWidget);

    retry.value++;
    await tester.pump();
    final approved = {
      ...first,
      'rowVersion': 'AAAAAAAAAAI=',
      'approvalStatus': 'Approved',
      'approvedByDisplayName': 'Avery Jones',
      'approvedAtUtc': '2026-12-07T15:00:00Z',
      'canShare': false,
    };
    requests.last.complete(FlightRead(approved));
    await tester.pumpAndSettle();
    expect(find.text(cachedLabel), findsNothing);
    expect(find.textContaining('Avery Jones'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Open flight'), findsNothing);
    expect(share, findsNothing);

    final planning = find.text('Planned services (1)');
    await tester.scrollUntilVisible(planning, 160);
    await tester.tap(planning);
    await tester.pumpAndSettle();
    final planningPosition = tester.getTopLeft(planning);
    final prepared = {
      ...approved,
      'rowVersion': 'AAAAAAAAAAM=',
      'plannedServices': [
        {'name': 'Ramp inspection'},
      ],
    };
    repo.saved = prepared;
    repo.cacheRevision.value++;
    await tester.pumpAndSettle();
    expect(requests, hasLength(2));
    expect(tester.getTopLeft(planning), planningPosition);
    expect(find.text('Ramp inspection'), findsOneWidget);

    unawaited(
      showDialog<void>(
        context: tester.element(planning),
        builder: (context) => AlertDialog(
          title: const Text('Open dialog'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    retry.value++;
    await tester.pumpAndSettle();
    expect(requests, hasLength(2));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(requests, hasLength(3));

    await tester.pump();
    allowed = false;
    repo.cacheRevision.value++;
    await tester.pumpAndSettle();
    requests.last.complete(FlightRead({...prepared, 'flightNumber': 'LATE'}));
    await tester.pumpAndSettle();
    expect(find.text('This flight is no longer available.'), findsOneWidget);
    expect(find.text('LATE'), findsNothing);
    expect(find.text('Ramp inspection'), findsNothing);
  });

  testWidgets('offline detail without a download loads on reconnect', (
    tester,
  ) async {
    const flight = {
      ..._overdue,
      'isFlight': true,
      'rowVersion': 'AAAAAAAAAAE=',
      'canSaveArrival': true,
    };
    var liveReads = 0;
    late final _FlightFixtures repo;
    repo = _FlightFixtures(
      liveDetail: () async {
        liveReads++;
        repo.saved = flight;
        return const FlightRead(flight);
      },
    );
    final connection = ValueNotifier<bool?>(false);
    addTearDown(connection.dispose);
    await _openDetailFixture(tester, repo, connection);

    final reconnect = find.text(
      'No saved details for this flight. Reconnect to load them.',
    );
    expect(reconnect, findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    expect(find.text('NG1053'), findsNothing);
    expect(liveReads, 0);

    connection.value = true;
    await tester.pumpAndSettle();
    expect(reconnect, findsNothing);
    expect(find.text('NG1053'), findsOneWidget);
    expect(liveReads, 1);

    connection.value = false;
    await tester.pumpAndSettle();
    expect(find.text('NG1053'), findsOneWidget);
    expect(
      find.text('Showing saved details. Connect to check for updates.'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsNothing);
    expect(liveReads, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an open offline flight expires after the rolling cutoff', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 8, 3);
    final repo = _FlightFixtures(
      saved: {
        ..._overdue,
        'departureSubmissions': [
          {'atd': '2026-12-07T15:00:00Z'},
        ],
      },
      cachedAccess: (flight) => isFlightVisible(flight, now, detail: true),
    );
    final connection = ValueNotifier<bool?>(false);
    addTearDown(connection.dispose);
    await _openDetailFixture(tester, repo, connection);
    expect(find.text('NG1053'), findsOneWidget);
    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('NG1053'), findsNothing);
    expect(find.text('This flight is no longer available.'), findsOneWidget);
  });

  testWidgets('a new logo version immediately hides the previous logo', (
    tester,
  ) async {
    final replacement = Completer<Uint8List?>();
    final repo = _FlightFixtures(
      logos: {
        'current': Future.value(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAE0lEQVR4nGOQVDX48OE1AxADWQAtCAZzJv+/6gAAAABJRU5ErkJggg==',
          ),
        ),
        'replacement': replacement.future,
      },
    );
    addTearDown(repo.cacheRevision.dispose);
    Future<void> show(String version) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FlightCard(
            flight: {
              ..._overdue,
              'customerId': 'airline',
              'customerLogoVersion': version,
            },
            repository: repo,
            now: DateTime.utc(2026, 12, 10),
          ),
        ),
      ),
    );
    await show('current');
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    await show('replacement');
    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.flight_outlined), findsOneWidget);
    replacement.complete(null);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.flight_outlined), findsOneWidget);
  });

  testWidgets(
    'old arrivals keep the dated station-local schedule at large text',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repo = _FlightFixtures();
      addTearDown(repo.cacheRevision.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xff7e1414),
              brightness: Brightness.dark,
            ),
          ),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 600),
                textScaler: TextScaler.linear(1.6),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: FlightCard(
                  flight: _overdue,
                  repository: repo,
                  now: DateTime.utc(2026, 12, 10),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Awaiting ATA'), findsOneWidget);
      expect(find.text('06:15'), findsOneWidget);
      expect(find.text('08:00'), findsOneWidget);
      expect(find.textContaining('hr'), findsNothing);
    },
  );

  testWidgets('approval lock remains distinct from report and sync status', (
    tester,
  ) async {
    const viewport = Size(320, 640);
    await tester.binding.setSurfaceSize(viewport);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repo = _FlightFixtures();
    addTearDown(repo.cacheRevision.dispose);

    for (final (locale, lockLabel, conflictLabel, reviewLabel) in [
      (
        const Locale('en'),
        'Flight approved and locked',
        'Conflict',
        'Needs review',
      ),
      (const Locale('ar'), 'الرحلة معتمدة ومقفلة', 'تعارض', 'بحاجة إلى مراجعة'),
    ]) {
      final rtl = locale.languageCode == 'ar';
      for (final approval in ['Approved', 'PendingRtr', 'NotApproved', null]) {
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            supportedLocales: const [Locale('en'), Locale('ar')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            theme: ThemeData(
              brightness: rtl ? Brightness.dark : Brightness.light,
            ),
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(
                  size: viewport,
                  textScaler: TextScaler.linear(rtl ? 1.6 : 1),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: FlightCard(
                    flight: {
                      ..._overdue,
                      'flightNumber': 'NG221',
                      'hasArrivalSubmission': true,
                      'hasCancellationSubmission': true,
                      'approvalStatus': ?approval,
                    },
                    repository: repo,
                    now: DateTime.utc(2026, 12, 10),
                    pendingNotice: 'Needs review',
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text(conflictLabel), findsOneWidget);
        expect(find.text(reviewLabel), findsOneWidget);
        final locked = approval == 'Approved' || approval == 'PendingRtr';
        final lock = find.byIcon(Icons.lock_outline);
        expect(lock, locked ? findsOneWidget : findsNothing);
        expect(
          find.bySemanticsLabel(RegExp(lockLabel)),
          locked ? findsOneWidget : findsNothing,
        );
        if (locked) {
          final number = tester.getCenter(find.text('NG221'));
          final icon = tester.getCenter(lock);
          expect(icon.dx, rtl ? lessThan(number.dx) : greaterThan(number.dx));
        }
      }
    }
  });

  testWidgets('flight details attribute only complete authorized approvals', (
    tester,
  ) async {
    const viewport = Size(320, 640);
    await tester.binding.setSurfaceSize(viewport);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final queue = _FlightQueueFixture();
    addTearDown(queue.dispose);
    final approval = <String, dynamic>{
      ..._overdue,
      'approvalStatus': 'Approved',
      'approvedByDisplayName': 'Demo Reviewer',
      'approvedAtUtc': '2026-12-11T02:15:00Z',
    };
    final preview = {...approval, 'approvedByDisplayName': 'List Reviewer'};
    final cases = <(Locale, FlightData?, String?)>[
      (
        const Locale('en'),
        approval,
        'This flight was approved by Demo Reviewer on',
      ),
      (
        const Locale('ar'),
        {...approval, 'approvalStatus': 'PendingRtr'},
        'اعتمد هذه الرحلة Demo Reviewer في',
      ),
      (const Locale('en'), {...approval, 'approvalStatus': 'Unlocked'}, null),
      (const Locale('en'), {...approval, 'approvedByDisplayName': '  '}, null),
      (
        const Locale('en'),
        {...approval, 'approvedAtUtc': '2026-12-11T02:15:00'},
        null,
      ),
      (const Locale('en'), {...approval, 'stationTimeZoneId': null}, null),
      (const Locale('en'), null, null),
    ];

    for (final (locale, saved, prefix) in cases) {
      final repo = _FlightFixtures(saved: saved);
      addTearDown(repo.cacheRevision.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showFlightDetails(
                  context,
                  id: _overdue['id'] as String,
                  repository: repo,
                  queue: queue,
                  canInvite: false,
                  preview: preview,
                ),
                child: const Text('Open detail'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open detail'));
      await tester.pumpAndSettle();

      expect(
        tester.takeException(),
        isNull,
        reason: '$locale ${saved?['approvalStatus']}',
      );
      expect(find.textContaining('List Reviewer'), findsNothing);
      if (prefix == null) {
        if (saved != null) {
          await tester.drag(
            find.byType(CustomScrollView),
            const Offset(0, -120),
          );
          await tester.pumpAndSettle();
        }
        expect(
          find.textContaining('This flight was approved by'),
          findsNothing,
        );
      } else {
        final note = find.textContaining(prefix);
        await tester.scrollUntilVisible(note, 110);
        await Scrollable.ensureVisible(tester.element(note), alignment: .55);
        await tester.pumpAndSettle();
        expect(note.hitTestable(), findsOneWidget);
        final text = tester.widget<Text>(note).data;
        expect(text, contains(RegExp('20:15|٢٠:١٥')));
        if (locale.languageCode == 'en') {
          expect(text, '$prefix Thu, Dec 10 · 20:15.');
        }
      }
      await tester.tap(
        find.byTooltip(
          locale.languageCode == 'ar' ? 'إغلاق التفاصيل' : 'Close details',
        ),
      );
      await tester.pumpAndSettle();
    }
  });

  testWidgets('Arabic AdHoc details attribute creation in the station zone', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const recorded = {
      ..._overdue,
      'isAdHocFlight': true,
      'rowVersion': 'AAAAAAAAAAE=',
      'createdByDisplayName': 'Dina Ahmed',
      'createdAtUtc': '2026-12-11T02:15:00Z',
      'updatedAtUtc': '2026-12-11T17:35:00Z',
    };
    var allowed = true;
    final repo = _FlightFixtures(saved: recorded, cachedAccess: (_) => allowed);
    final queue = _FlightQueueFixture();
    final connection = ValueNotifier<bool?>(false);
    addTearDown(repo.cacheRevision.dispose);
    addTearDown(queue.dispose);
    addTearDown(connection.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showFlightDetails(
                context,
                id: recorded['id'] as String,
                repository: repo,
                queue: queue,
                canInvite: false,
                connection: connection,
                preview: {...recorded, 'createdByDisplayName': 'Preview name'},
              ),
              child: const Text('Open AdHoc'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open AdHoc'));
    await tester.pumpAndSettle();
    final attribution = find.textContaining('أنشأ Dina Ahmed السجل في');
    await tester.scrollUntilVisible(attribution.hitTestable(), 120);
    final message = tester.widget<Text>(attribution).data;
    expect(message, contains(RegExp('20:15|٢٠:١٥')));
    expect(message, isNot(contains(RegExp('11:35|١١:٣٥'))));
    expect(find.textContaining('Preview name'), findsNothing);

    repo.saved = {...recorded, 'createdAtUtc': '2026-12-11T02:15:00'};
    repo.cacheRevision.value++;
    await tester.pumpAndSettle();
    expect(attribution, findsNothing);
    final creatorOnly = find.text('أنشأ Dina Ahmed السجل.');
    expect(creatorOnly, findsOneWidget);

    allowed = false;
    repo.cacheRevision.value++;
    await tester.pumpAndSettle();
    expect(creatorOnly, findsNothing);
    expect(find.textContaining('Preview name'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('return work fits a narrow Arabic detail sheet in dark mode', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const occurrenceId = 'f8a83f26-17bc-49bb-8d6f-5463b671ad35';
    const taskId = '79586078-9d56-4f89-8c08-4ba74b215e66';
    const returnArrival = '2026-12-07T15:00:00Z';
    const taskStart = '2026-12-07T15:05:00Z';
    final flight = {
      ..._overdue,
      'stationId': 'station',
      'isFlight': true,
      'hasDepartureSubmission': true,
      'hasOpenReturnToRamp': true,
      'departureSubmissions': [
        {'atd': '2026-12-07T14:00:00Z'},
      ],
      'returnToRamps': [
        {
          'id': occurrenceId,
          'sequence': 1,
          'isOpen': true,
          'arrivedAtUtc': returnArrival,
          'receivedByFullName': 'فاطمة حسام',
          'tasks': [
            {
              'id': taskId,
              'taskType': 1,
              'ataChapterId': '9156e13e-f674-4a8a-a57f-ccc903f9c5ec',
              'ataChapterCode': '27',
              'ataChapterTitle': 'فحص معدات التحكم بالطائرة بعد العودة',
              'startUtc': taskStart,
              'createdByDisplayName': 'سليم محمود',
              'performers': [
                {'staffMemberId': 'a787d1ce-7a21-423b-9af8-44583a08f756'},
                {'staffMemberId': 'A787D1CE-7A21-423B-9AF8-44583A08F756'},
                {'staffMemberId': 'c55c77ec-cdd2-4c64-93f9-1163dc4b6790'},
              ],
            },
          ],
        },
      ],
    };
    final repo = _FlightFixtures(saved: flight);
    final operations = <QueuedOperation>[];
    final queue = _FlightQueueFixture(operations, {
      'arrival': {'arrivedAtUtc': returnArrival},
      'services': [],
      'tasks': [
        {
          'recordId': taskId,
          'input': {
            'taskType': 1,
            'ataChapterId': '473212c4-724e-4271-92e9-01bff87ce729',
            'startUtc': taskStart,
          },
        },
      ],
    });
    final connection = ValueNotifier<bool?>(false);
    addTearDown(repo.cacheRevision.dispose);
    addTearDown(queue.dispose);
    addTearDown(connection.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showFlightDetails(
                context,
                id: flight['id'] as String,
                repository: repo,
                queue: queue,
                canInvite: false,
                connection: connection,
              ),
              child: const Text('Open fixture'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open fixture'));
    await tester.pumpAndSettle();

    final title = find.textContaining(RegExp(r'^العودة إلى الساحة [1١]$'));
    final open = find.text('مفتوحة');
    await tester.scrollUntilVisible(title, 120);
    await tester.pumpAndSettle();
    final returnCard = find.byWidget(
      tester.element(title).findAncestorWidgetOfExactType<Material>()!,
    );
    expect(find.descendant(of: returnCard, matching: open), findsOneWidget);
    final taskTitle = find.textContaining(
      'فحص معدات التحكم بالطائرة بعد العودة',
    );
    await tester.scrollUntilVisible(taskTitle, 100);
    expect(find.text('مهمة بسيطة'), findsOneWidget);
    expect(
      find.descendant(of: returnCard, matching: taskTitle),
      findsOneWidget,
    );
    expect(find.textContaining(RegExp(r'الموظفون · [2٢]')), findsOneWidget);
    expect(find.textContaining('سليم محمود'), findsOneWidget);
    expect(find.textContaining('Recorded by'), findsNothing);
    expect(find.textContaining('Started'), findsNothing);
    expect(Directionality.of(tester.element(taskTitle)), TextDirection.rtl);

    const flightId = 'flight-fixture';
    operations.add(
      QueuedOperation(
        id: 'saved-return',
        flightId: flightId,
        expectedStationId: 'station',
        label: 'Saved return',
        method: 'PUT',
        path:
            '/api/v1/operations/flights/$flightId/returns-to-ramp/$occurrenceId',
        createdAt: DateTime.utc(2026, 12, 7, 15, 6),
      ),
    );
    queue.notifyRevision();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('مهمة بسيطة'), 100);
    final currentCard = find.byWidget(
      tester.element(title).findAncestorWidgetOfExactType<Material>()!,
    );
    expect(
      find.descendant(
        of: currentCard,
        matching: find.text('محفوظ على هذا الجهاز'),
      ),
      findsOneWidget,
    );
    expect(taskTitle, findsNothing);
    expect(find.textContaining('فصل ATA'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('flight search does not reduce the width of the category rail', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repo = _FlightFixtures();
    final queue = _FlightQueueFixture();
    addTearDown(repo.cacheRevision.dispose);
    addTearDown(queue.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FlightsWorkspace(
            repository: repo,
            queue: queue,
            destination: FlightsDestination.flights,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final last = tester.getRect(find.text('Non-Flights'));
    expect(last.left, greaterThanOrEqualTo(0));
    expect(last.right, lessThanOrEqualTo(375));
    expect(find.text('Search flights'), findsOneWidget);
    await tester.tap(find.text('Non-Flights'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(repo.requested, contains(FlightFeed.nonFlights));
  });

  testWidgets('all flight categories remain reachable at large Arabic text', (
    tester,
  ) async {
    const viewport = Size(320, 640);
    await tester.binding.setSurfaceSize(viewport);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repo = _FlightFixtures();
    final queue = _FlightQueueFixture();
    addTearDown(repo.cacheRevision.dispose);
    addTearDown(queue.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(
              size: viewport,
              textScaler: TextScaler.linear(1.6),
            ),
            child: FlightsWorkspace(
              repository: repo,
              queue: queue,
              destination: FlightsDestination.flights,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final category in ['المجدولة', 'لكل هبوط', 'AdHoc', 'غير جوية']) {
      final bounds = tester.getRect(find.text(category));
      expect(bounds.left, greaterThanOrEqualTo(0));
      expect(bounds.right, lessThanOrEqualTo(viewport.width));
    }
    await tester.tap(find.text('غير جوية'));
    await tester.pumpAndSettle();
    expect(repo.requested, contains(FlightFeed.nonFlights));
    expect(
      find.text('أوامر العمل غير المرتبطة برحلات في محطتك'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('My Work shows the station-local last recorded activity', (
    tester,
  ) async {
    final repo = _FlightFixtures(
      feeds: {
        FlightFeed.myWork: [
          {..._overdue, 'lastInteractionAtUtc': '2026-12-07T16:35:00Z'},
        ],
      },
    );
    final queue = _FlightQueueFixture();
    addTearDown(repo.cacheRevision.dispose);
    addTearDown(queue.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FlightsWorkspace(
            repository: repo,
            queue: queue,
            destination: FlightsDestination.myWork,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Your saved operations, most recent first'),
      findsOneWidget,
    );
    expect(find.textContaining('Last activity'), findsOneWidget);
    expect(find.textContaining('10:35'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'My Work merges a retained save once and uses its original activity',
    (tester) async {
      final repo = _FlightFixtures(
        feeds: {
          FlightFeed.myWork: [
            {..._overdue, 'lastInteractionAtUtc': '2026-12-07T15:00:00Z'},
          ],
        },
        retainedWork: [
          {
            ..._overdue,
            'lastInteractionAtUtc': '2026-12-07T16:35:00Z',
            'hasArrivalSubmission': true,
            'arrivalAircraftTypeModel': '737-800',
            'activeWorkCount': 0,
            'completedWorkCount': 0,
          },
        ],
      );
      final queue = _FlightQueueFixture();
      addTearDown(repo.cacheRevision.dispose);
      addTearDown(queue.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FlightsWorkspace(
              repository: repo,
              queue: queue,
              destination: FlightsDestination.myWork,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Last activity'), findsOneWidget);
      expect(find.textContaining('10:35'), findsOneWidget);
      expect(find.textContaining('09:00'), findsNothing);
      expect(find.text('On ground'), findsOneWidget);
      expect(find.textContaining('737-800'), findsOneWidget);
      expect(find.text('No services or tasks recorded'), findsOneWidget);
    },
  );

  testWidgets(
    'flight feeds read saved pages offline and refresh on reconnect',
    (tester) async {
      final connection = ValueNotifier<bool?>(false);
      var reachable = false;
      final flightReads = <int>[];
      final savedReads = <int>[];
      final repo = _FlightFixtures(
        cachedFeedPage: (feed, page, search) async {
          savedReads.add(page);
          return switch (page) {
            1 => FlightPage([_overdue], hasNext: true, fromCache: true),
            2 => FlightPage(
              [
                {..._overdue, 'id': 'saved-two', 'flightNumber': 'NG1054'},
              ],
              hasNext: true,
              fromCache: true,
            ),
            _ => null,
          };
        },
        liveFeedPage: (feed, page, search) async {
          flightReads.add(page);
          if (!reachable) {
            throw const OperationsException(
              'The station register timed out.',
              statusCode: 503,
            );
          }
          return FlightPage([
            {..._overdue, 'flightNumber': 'NG2053'},
          ], hasNext: false);
        },
      );
      final queue = _FlightQueueFixture();
      addTearDown(connection.dispose);
      addTearDown(repo.cacheRevision.dispose);
      addTearDown(queue.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FlightsWorkspace(
              repository: repo,
              queue: queue,
              destination: FlightsDestination.myWork,
              connection: connection,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('NG1053'), findsOneWidget);
      expect(find.text('Showing saved data'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      final more = find.text('Load more');
      await tester.tap(more.hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('NG1054'), findsOneWidget);
      await tester.ensureVisible(more);
      await tester.tap(more.hitTestable());
      await tester.pumpAndSettle();
      expect(more, findsNothing);
      expect(savedReads, [1, 2, 3]);
      expect(flightReads, isEmpty);

      connection.value = true;
      await tester.pumpAndSettle();
      expect(flightReads, [1]);
      expect(find.text('NG1053'), findsOneWidget);
      expect(find.text('Showing saved data. Refresh failed.'), findsOneWidget);
      reachable = true;
      await tester.tap(find.text('Retry').hitTestable());
      await tester.pumpAndSettle();
      expect(flightReads, [1, 1]);
      expect(find.text('NG2053'), findsOneWidget);
      expect(find.text('NG1054'), findsNothing);
      expect(find.text('Retry'), findsNothing);
    },
  );

  testWidgets('a station transfer restarts all retained flight feeds', (
    tester,
  ) async {
    final reads = <(String?, FlightFeed, int)>[];
    final firstPage = Completer<FlightPage>();
    late final _FlightFixtures repo;
    FlightPage flights(String number, {bool hasNext = false}) => FlightPage([
      {..._overdue, 'id': number, 'flightNumber': number},
    ], hasNext: hasNext);
    repo = _FlightFixtures(
      liveFeedPage: (feed, page, search) async {
        final station = repo.stationGeneration;
        reads.add((station, feed, page));
        if ((station, feed, page) == ('first-a', FlightFeed.scheduled, 2)) {
          repo.stationGeneration = 'station-b';
          repo.cacheRevision.value++;
          return flights('BB202');
        }
        return switch ((station, feed, page)) {
          ('first-a', FlightFeed.myWork, 1) => flights('AA101'),
          ('first-a', FlightFeed.scheduled, 1) => flights(
            'AA201',
            hasNext: true,
          ),
          ('station-b', FlightFeed.scheduled, 1) => firstPage.future,
          ('station-b', FlightFeed.myWork, 1) => flights('BB101'),
          ('second-a', FlightFeed.myWork, 1) => flights('AA102'),
          _ => throw StateError('Unexpected flight request'),
        };
      },
    )..stationGeneration = 'first-a';
    final queue = _FlightQueueFixture();
    addTearDown(repo.cacheRevision.dispose);
    addTearDown(queue.dispose);
    Future<void> open(FlightsDestination destination) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FlightsWorkspace(
            repository: repo,
            queue: queue,
            destination: destination,
          ),
        ),
      ),
    );

    await open(FlightsDestination.myWork);
    await tester.pumpAndSettle();
    expect(find.text('AA101'), findsOneWidget);
    await open(FlightsDestination.flights);
    await tester.pumpAndSettle();
    expect(find.text('AA201'), findsOneWidget);
    await tester.tap(find.text('Load more').hitTestable());
    await tester.pump();
    expect(reads, contains(('station-b', FlightFeed.scheduled, 1)));
    expect(find.text('AA201'), findsNothing);
    expect(find.text('BB202'), findsNothing);
    firstPage.complete(flights('BB201'));
    await tester.pumpAndSettle();
    expect(find.text('BB201'), findsOneWidget);
    expect(find.text('BB202'), findsNothing);

    await open(FlightsDestination.myWork);
    await tester.pumpAndSettle();
    expect(reads, contains(('station-b', FlightFeed.myWork, 1)));
    expect(find.text('AA101'), findsNothing);
    expect(find.text('BB101'), findsOneWidget);
    repo.stationGeneration = 'second-a';
    repo.cacheRevision.value++;
    await tester.pumpAndSettle();
    expect(find.text('AA101'), findsNothing);
    expect(find.text('AA102'), findsOneWidget);
    expect(find.text('BB101'), findsNothing);
  });

  testWidgets(
    'offline Search explains missing downloads at large Arabic text',
    (tester) async {
      const viewport = Size(320, 568);
      await tester.binding.setSurfaceSize(viewport);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final connection = ValueNotifier<bool?>(false);
      final repo = _FlightFixtures();
      final queue = _FlightQueueFixture();
      addTearDown(connection.dispose);
      addTearDown(repo.cacheRevision.dispose);
      addTearDown(queue.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                size: viewport,
                textScaler: TextScaler.linear(2),
              ),
              child: FlightsWorkspace(
                repository: repo,
                queue: queue,
                destination: FlightsDestination.search,
                connection: connection,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('لا توجد نتائج محفوظة في هذا العرض'), findsOneWidget);
      final input = find.byType(EditableText).hitTestable();
      await tester.enterText(input, 'NG999');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(
        find.text('لا توجد نتائج محفوظة لهذا البحث').hitTestable(),
        findsOneWidget,
      );
      expect(find.text('إعادة المحاولة'), findsNothing);
      expect(repo.requested, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a shared post shows its author, scope and expandable message', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final message = List.filled(
      8,
      'Ramp notes for the next team: confirm the gate before handling.',
    ).join(' ');
    final repo = _FlightFixtures(
      feeds: {
        FlightFeed.shared: [
          {
            'id': 'post-fixture',
            'authorFullName': 'Station Employee',
            'stationName': 'Chicago',
            'isStationWide': true,
            'message': message,
            'flight': _overdue,
          },
        ],
      },
    );
    final queue = _FlightQueueFixture();
    addTearDown(repo.cacheRevision.dispose);
    addTearDown(queue.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FlightsWorkspace(
            repository: repo,
            queue: queue,
            destination: FlightsDestination.shared,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Station Employee'), findsOneWidget);
    expect(find.text('Shared with Chicago staff'), findsOneWidget);
    expect(tester.widget<Text>(find.text(message)).maxLines, 4);
    await tester.tap(find.text('See more'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(message)).maxLines, isNull);
    expect(find.text('See less'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved flight details keep local work available during outage', (
    tester,
  ) async {
    const viewport = Size(320, 640);
    await tester.binding.setSurfaceSize(viewport);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repo = _FlightFixtures(
      saved: {
        ..._overdue,
        'rowVersion': 'AQIDBAUGBwg=',
        'stationIata': 'ORD',
        'currentStaffMemberId': 'staff-fixture',
        'canSaveArrival': true,
        'canShare': true,
        'plannedServices': [
          {'name': 'Towbar assistance'},
        ],
        'assignedEmployees': [
          {'fullName': 'Ramp Employee'},
        ],
        'departureSubmissions': [
          {
            'id': 'completed-departure',
            'atd': '2026-12-07T14:00:00Z',
            'hasSignature': true,
            'signatureVersion': 'fixture-opaque-version',
            'updatedAtUtc': '2026-12-07T14:01:00Z',
          },
        ],
        'services': [
          {
            'id': 'closed-service',
            'serviceName': 'Closed ramp handover',
            'startUtc': '2026-12-07T12:30:00Z',
            'endUtc': '2026-12-07T13:00:00Z',
            'attachments': [
              {
                'id': 'handover-image',
                'fileName': 'handover.png',
                'contentType': 'image/png',
                'uploadedAtUtc': '2026-12-07T12:45:00Z',
              },
            ],
          },
        ],
      },
    );
    final queue = _FlightQueueFixture();
    addTearDown(repo.cacheRevision.dispose);
    addTearDown(queue.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showFlightDetails(
                context,
                id: _overdue['id'] as String,
                repository: repo,
                queue: queue,
                canInvite: false,
              ),
              child: const Text('Show detail'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Show detail'));
    await tester.pumpAndSettle();

    expect(find.text('Flight details'), findsOneWidget);
    expect(
      find.text('Showing saved details. Connect to check for updates.'),
      findsOneWidget,
    );
    final open = find.ancestor(
      of: find.text('Open flight'),
      matching: find.bySubtype<FilledButton>(),
    );
    await tester.scrollUntilVisible(open, 100);
    expect(tester.widget<FilledButton>(open).enabled, isTrue);
    final export = find.ancestor(
      of: find.text('Export Work Order'),
      matching: find.bySubtype<TextButton>(),
    );
    expect(tester.widget<TextButton>(export).enabled, isFalse);
    expect(find.text('Invite'), findsNothing);
    await _openPreview(tester, 'Customer signature');
    for (final (title, value) in [
      ('Closed work (1)', 'Closed ramp handover'),
      ('Planned services (1)', 'Towbar assistance'),
      ('Assigned employees (1)', 'Ramp Employee'),
    ]) {
      final disclosure = find.text(title);
      await tester.scrollUntilVisible(disclosure, 80);
      await Scrollable.ensureVisible(tester.element(disclosure), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(disclosure);
      await tester.pumpAndSettle();
      expect(find.text(value), findsOneWidget);
      if (title == 'Closed work (1)') {
        await _openPreview(tester, 'handover.png');
      }
      expect(tester.takeException(), isNull);
    }
    expect(repo.mediaReads, ['Customer signature', 'handover.png']);

    await tester.tap(find.byTooltip('Close details'));
    await tester.pumpAndSettle();
    expect(find.text('Flight details'), findsNothing);
  });

  testWidgets(
    'pending non-flight details stay read-only and respect station scope',
    (tester) async {
      const draft = <String, dynamic>{
        'id': 'local-job',
        'stationId': 'station',
        'stationIataCode': 'ORD',
        'isFlight': false,
        'customerName': 'Station support',
        'localOnly': true,
      };
      final entry = QueuedOperation(
        id: 'local-queue-entry',
        label: 'Create non-flight work order',
        method: 'PUT',
        path: '$flightsPath/adhoc/local-job',
        createdAt: DateTime.utc(2026, 12, 10),
        flightId: 'local-job',
        expectedStationId: 'station',
      );
      final repo = _FlightFixtures(
        pendingStation: 'station',
        pendingFlight: draft,
      );
      final queue = _FlightQueueFixture([entry]);
      addTearDown(repo.cacheRevision.dispose);
      addTearDown(queue.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PendingAdHocDetails(
              repository: repo,
              queue: queue,
              flight: draft,
              entry: entry,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Saved work order details'), findsOneWidget);
      expect(find.text('Station support'), findsOneWidget);
      expect(find.text('Saved on this device'), findsOneWidget);
      expect(find.text('Planning is waiting to sync.'), findsOneWidget);
      expect(find.text('STA'), findsNothing);
      expect(find.bySubtype<FilledButton>(), findsNothing);

      repo.pendingFlight = {...draft, 'customerName': 'New station vendor'};
      queue.notifyRevision();
      await tester.pumpAndSettle();
      expect(find.text('New station vendor'), findsOneWidget);
      expect(find.text('Station support'), findsNothing);

      repo.pendingStation = 'another-station';
      repo.cacheRevision.value++;
      await tester.pumpAndSettle();
      expect(
        find.text('This saved change is no longer available.'),
        findsOneWidget,
      );
      expect(find.text('Station support'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'saved work stays visible while planning and work sync separately',
    (tester) async {
      const flight = <String, dynamic>{
        'id': 'local-job',
        'stationId': 'station',
        'stationIataCode': 'ORD',
        'isFlight': false,
        'customerName': 'Station support',
        'localOnly': true,
        'currentStaffMemberId': 'employee',
        'canSaveFlightResources': true,
      };
      final repo = _FlightFixtures(
        pendingStation: 'station',
        pendingFlight: flight,
      );
      addTearDown(repo.cacheRevision.dispose);
      final planning = QueuedOperation(
        id: 'local-queue-entry',
        label: 'New work order',
        method: 'PUT',
        path: '$flightsPath/adhoc/local-job',
        createdAt: DateTime.utc(2026, 12, 10),
        flightId: 'local-job',
        expectedStationId: 'station',
        hasAdHocWork: true,
      );
      final entries = [planning];
      final queue = _FlightQueueFixture(entries, const {
        'tools': [
          {'resourceId': 'towbar', 'quantity': '2'},
        ],
      });
      addTearDown(queue.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PendingAdHocDetails(
              repository: repo,
              queue: queue,
              flight: flight,
              entry: planning,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Saved work'), findsOneWidget);
      expect(find.text('Tools'), findsOneWidget);
      expect(
        find.text('Work will sync after the planning record.'),
        findsOneWidget,
      );
      expect(find.text('Add first work'), findsNothing);
      expect(find.text('Edit saved work'), findsOneWidget);

      entries[0] = QueuedOperation.fromJson({
        ...planning.toJson(),
        'path': '/api/v1/operations/flights/local-job/operations-batch',
      });
      queue.notifyRevision();
      await tester.pumpAndSettle();
      expect(
        find.text('Planning synced. Work is waiting to sync.'),
        findsOneWidget,
      );
      expect(find.text('Tools'), findsOneWidget);
      expect(find.text('Edit saved work'), findsOneWidget);

      entries[0] = QueuedOperation.fromJson({
        ...entries.single.toJson(),
        'attempted': true,
      });
      queue.notifyRevision();
      await tester.pumpAndSettle();
      expect(find.text('Edit saved work'), findsNothing);
      expect(find.text('Tools'), findsOneWidget);
      expect(
        find.text('Waiting for the server to confirm the work.'),
        findsOneWidget,
      );

      repo.pendingStation = 'another-station';
      repo.cacheRevision.value++;
      await tester.pumpAndSettle();
      expect(find.text('Tools'), findsNothing);
      expect(
        find.text('This saved change is no longer available.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'registered details only offer editing before saved work is sent',
    (tester) async {
      final flight = {
        ..._overdue,
        'id': 'registered-job',
        'stationId': 'station',
        'rowVersion': 'AAAAAABCAAI=',
        'isFlight': false,
        'isAdHocFlight': true,
        'currentStaffMemberId': 'employee',
        'customerName': 'Registered support',
        'canSaveFlightResources': true,
      };
      final repo = _FlightFixtures(saved: flight);
      addTearDown(repo.cacheRevision.dispose);
      final entries = [
        QueuedOperation(
          id: 'local-queue-entry',
          label: 'New work order',
          method: 'PUT',
          path: '/api/v1/operations/flights/registered-job/operations-batch',
          createdAt: DateTime.utc(2026, 12, 10),
          flightId: 'registered-job',
          expectedStationId: 'station',
          hasAdHocWork: true,
          ifMatch: 'AAAAAABCAAI=',
        ),
      ];
      final queue = _FlightQueueFixture(entries, const {});
      addTearDown(queue.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showFlightDetails(
                  context,
                  id: 'registered-job',
                  repository: repo,
                  queue: queue,
                  canInvite: false,
                ),
                child: const Text('Open fixture'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open fixture'));
      await tester.pumpAndSettle();
      expect(find.text('Edit saved work'), findsOneWidget);

      entries[0] = QueuedOperation.fromJson({
        ...entries.single.toJson(),
        'attempted': true,
      });
      queue.notifyRevision();
      await tester.pumpAndSettle();
      expect(find.text('Edit saved work'), findsNothing);
      expect(find.text('Open work order'), findsOneWidget);

      entries[0] = QueuedOperation.fromJson({
        ...entries.single.toJson(),
        'expectedStationId': 'another-station',
      });
      queue.notifyRevision();
      await tester.pumpAndSettle();
      expect(find.text('Saved on this device'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _openPreview(WidgetTester tester, String label) async {
  final button = find.widgetWithText(TextButton, label);
  await tester.scrollUntilVisible(button, 80);
  await Scrollable.ensureVisible(tester.element(button), alignment: .5);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
  final image = find.descendant(
    of: find.byType(InteractiveViewer),
    matching: find.byType(Image),
  );
  expect(image, findsOneWidget);
  expect(tester.widget<Image>(image).image, isA<MemoryImage>());
  await tester.tap(find.widgetWithText(TextButton, 'Close'));
  await tester.pumpAndSettle();
}

Future<void> _openDetailFixture(
  WidgetTester tester,
  _FlightFixtures repo,
  ValueNotifier<bool?> connection, {
  Listenable? refreshDetails,
  _FlightQueueFixture? queue,
}) async {
  final fixtureQueue = queue ?? _FlightQueueFixture();
  addTearDown(fixtureQueue.dispose);
  addTearDown(repo.cacheRevision.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showFlightDetails(
              context,
              id: _overdue['id'] as String,
              repository: repo,
              queue: fixtureQueue,
              canInvite: false,
              connection: connection,
              refreshDetails: refreshDetails,
            ),
            child: const Text('Open fixture'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open fixture'));
  await tester.pumpAndSettle();
}

const _overdue = <String, dynamic>{
  'id': 'flight-fixture',
  'flightNumber': 'NG1053',
  'customerName': 'A long airline customer name for handling documentation',
  'stationTimeZoneId': 'America/Chicago',
  'scheduledArrivalUtc': '2026-12-07T12:15:00Z',
  'scheduledDepartureUtc': '2026-12-07T14:00:00Z',
  'hasArrivalSubmission': false,
  'hasDepartureSubmission': false,
  'hasCancellationSubmission': false,
};

class _FlightFixtures extends Fake implements FlightsRepository {
  @override
  bool get isFlightViewDenied => false;

  _FlightFixtures({
    this.feeds = const {},
    this.retainedWork = const [],
    this.logos = const {},
    this.saved,
    this.pendingStation,
    this.pendingFlight,
    this.cachedAccess,
    this.liveDetail,
    this.cachedFeedPage,
    this.liveFeedPage,
  });

  @override
  final cacheRevision = ValueNotifier(0);
  @override
  String? stationGeneration;
  final requested = <FlightFeed>[];
  final Map<FlightFeed, List<FlightData>> feeds;
  final List<FlightData> retainedWork;
  final Map<String, Future<Uint8List?>> logos;
  FlightData? saved;
  final bool Function(FlightData)? cachedAccess;
  final Future<FlightRead> Function()? liveDetail;
  final Future<FlightPage?> Function(FlightFeed, int, String)? cachedFeedPage;
  final Future<FlightPage> Function(FlightFeed, int, String)? liveFeedPage;
  String? pendingStation;
  FlightData? pendingFlight;
  final mediaReads = <String>[];

  @override
  Future<FlightPage?> cachedPage(
    FlightFeed feed,
    int page,
    String search,
  ) async => cachedFeedPage?.call(feed, page, search);

  @override
  Future<FlightPage> page(FlightFeed feed, int page, String search) async {
    requested.add(feed);
    if (liveFeedPage case final read?) return read(feed, page, search);
    return FlightPage(feeds[feed] ?? const [], hasNext: false);
  }

  @override
  Future<FlightRead?> cachedDetail(String id) async {
    final flight = saved;
    return flight != null && canReadCachedDetail(flight)
        ? FlightRead(flight, fromCache: true)
        : null;
  }

  @override
  bool canReadCachedDetail(FlightData flight) =>
      saved != null && (cachedAccess?.call(flight) ?? true);

  @override
  Future<FlightRead> detail(String id) async {
    if (liveDetail case final read?) return read();
    throw const OperationsException('Could not reach the Operations server.');
  }

  @override
  List<FlightData> visibleRows(FlightFeed feed, List<FlightData> items) =>
      items;

  @override
  List<FlightData> savedMyWork(String search) => retainedWork;

  @override
  Future<Uint8List?> customerLogo(FlightData flight) async =>
      await logos[flight['customerLogoVersion']];

  @override
  bool visiblePendingAdHoc(FlightFeed feed, FlightData card, String search) =>
      pendingStation != null && pendingStation == card['stationId'];

  @override
  Future<FlightData?> pendingAdHoc(
    QueuedOperation entry,
    FlightData? body,
  ) async => pendingFlight;

  @override
  Future<FlightMediaBytes> fetchMedia(
    FlightData flight,
    FlightMedia media,
  ) async {
    mediaReads.add(media.name);
    return FlightMediaBytes(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFElEQVR4nGOQVNb9n6Ih958BxgAAMb0GIw11JEEAAAAASUVORK5CYII=',
      ),
      'image/png',
    );
  }
}

class _FlightQueueFixture extends ChangeNotifier implements OperationsQueue {
  _FlightQueueFixture([this.operations = const [], this.workBody]);

  final List<QueuedOperation> operations;
  final FlightData? workBody;

  @override
  final acknowledged = ValueNotifier(0);

  @override
  Future<List<QueuedOperation>> entries() async => operations;

  @override
  Future<Object?> bodyFor(String id) async => workBody;

  @override
  Future<Object?> adHocWorkBodyFor(String id) async => workBody;

  @override
  Future<
    ({
      QueuedOperation entry,
      FlightData planning,
      FlightData? work,
      Object? draft,
      FlightData? acknowledgment,
    })?
  >
  pendingAdHocFor(String id, {bool forEditing = true}) async {
    final entry = operations.where((saved) => saved.id == id).firstOrNull;
    if (entry == null || forEditing && !entry.canEditAdHocWork) return null;
    return (
      entry: entry,
      planning: <String, dynamic>{},
      work: workBody,
      draft: null,
      acknowledgment: null,
    );
  }

  void notifyRevision() => notifyListeners();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  void dispose() {
    acknowledged.dispose();
    super.dispose();
  }
}
