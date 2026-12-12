import 'dart:async';
import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart'
    show
        CupertinoDatePicker,
        CupertinoDialogAction,
        GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/operations_queue.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/features/flights/flights_repository.dart';
import 'package:operations_system_flutter/features/work/flight_work.dart';
import 'package:operations_system_flutter/features/work/work_fields.dart';
import 'package:operations_system_flutter/features/work/work_record_editor.dart';
import 'package:operations_system_flutter/features/work/work_rules.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

void main() {
  setUpAll(tz.initializeTimeZones);

  testWidgets(
    'work counts jump to each started entry in a compact Arabic form',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 680);
      addTearDown(tester.view.reset);
      final api = _AdHocUiApi();
      final queue = _AdHocUiQueue(api);
      addTearDown(queue.dispose);
      await _openAdHoc(
        tester,
        (context) => showFlightWork(
          context,
          api: api,
          queue: queue,
          flight: {
            ..._adHocGrants,
            'id': 'fixture-flight',
            'flightNumber': 'NG201',
            'rowVersion': 'AAAAAABCAAE=',
            'arrivalSubmissions': [
              {
                ..._oldArrival,
                'id': 'recorded-arrival',
                'aircraftTypeModel': '737-800',
                'remarks': 'Existing arrival notes',
              },
            ],
            'services': [
              {
                'id': 'inspection',
                'serviceName': 'Safety inspection',
                'startUtc': '2026-12-10T16:30:00Z',
                'canEdit': true,
              },
              {
                'id': 'handover',
                'serviceName': 'Gate handover',
                'startUtc': '2026-12-10T16:40:00Z',
                'canEdit': true,
              },
              {'id': 'planned', 'serviceName': 'Planned fueling'},
            ],
            'tasks': [
              {
                'id': 'completed',
                'taskType': 1,
                'startUtc': '2026-12-10T16:30:00Z',
                'endUtc': '2026-12-10T16:45:00Z',
                'canEdit': true,
              },
            ],
          },
        ),
        locale: const Locale('ar'),
        textScale: 1.8,
        platform: TargetPlatform.android,
      );

      final active = find.byTooltip('انتقل إلى العمل الجاري');
      final complete = find.byTooltip('انتقل إلى العمل المكتمل');
      final localizations = MaterialLocalizations.of(tester.element(active));
      expect(
        find.text('${localizations.formatDecimal(2)} قيد العمل'),
        findsOne,
      );
      expect(find.text('${localizations.formatDecimal(1)} مكتمل'), findsOne);
      final first = find.text('Safety inspection');
      final second = find.text('Gate handover');
      expect(first.hitTestable(), findsNothing);

      Future<void> jump(Finder shortcut, Finder target) async {
        await tester.ensureVisible(shortcut);
        await tester.pumpAndSettle();
        await tester.tap(shortcut.hitTestable());
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOne);
        final highlight = Theme.of(tester.element(target))
            .colorScheme
            .primaryContainer;
        expect(
          find.ancestor(
            of: target,
            matching: find.byWidgetPredicate(
              (widget) => widget is Material && widget.color == highlight,
            ),
          ),
          findsOne,
        );
      }

      await jump(active, first);
      await jump(active, second);
      await jump(active, first);
      await jump(
        complete,
        find.text(workLabel(tester.element(active), 'Minor task')),
      );
      expect(queue.creations, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(milliseconds: 1500));
    },
  );

  testWidgets('generated photo labels keep original attachment filenames', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.reset);
    const first =
        'image_picker_11111111-2222-4333-8444-555555555555-4321-000000012345ABCD.png';
    const second =
        'image_picker_55555555-4444-4333-8222-111111111111-4321-000000012345ABCE.png';
    const named = 'image_picker_ramp.png';
    const android = '11111111-2222-4333-8444-555555555555123456789.jpg';
    const png =
        'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFElEQVR4nGOQVDX48OE1AxADWQAtCAZzJv+/6gAAAABJRU5ErkJggg==';
    final api = _AdHocUiApi();
    WorkJson? result;

    await _openAdHoc(
      tester,
      (context) async {
        result = await openWorkPage<WorkJson>(
          context,
          WorkRecordEditor(
            record: {
              'id': 'task',
              'taskType': 0,
              'attachments': [
                for (final name in [first, named, second, android])
                  {
                    'id': name,
                    'fileName': name,
                    'kind': 0,
                    'contentType': name.endsWith('.png')
                        ? 'image/png'
                        : 'image/jpeg',
                    if (name.endsWith('.png')) 'content': png,
                  },
              ],
            },
            flight: const {'id': 'flight'},
            catalogs: WorkCatalogs(api, null),
            station: tz.UTC,
            task: true,
            arrival: null,
            departure: null,
          ),
        );
      },
      locale: const Locale('ar'),
      textScale: 1.6,
    );
    final editor = find.byType(WorkRecordEditor);
    final labels = MaterialLocalizations.of(tester.element(editor));
    final firstTitle = 'صورة ${labels.formatDecimal(1)}';
    final secondTitle = 'صورة ${labels.formatDecimal(2)}';
    final list = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text(firstTitle).hitTestable(),
      140,
      scrollable: list,
    );
    expect(find.widgetWithText(ListTile, firstTitle), findsOneWidget);
    expect(find.byTooltip('إزالة $firstTitle'), findsOneWidget);
    expect(find.text(named), findsOneWidget);
    expect(find.byTooltip('إزالة $named'), findsOneWidget);

    final secondPhoto = find.text(secondTitle).hitTestable();
    await tester.scrollUntilVisible(secondPhoto, 120, scrollable: list);
    expect(find.text(first), findsNothing);
    expect(find.text(second), findsNothing);
    await tester.tap(secondPhoto);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, secondTitle), findsOneWidget);
    expect(tester.widget<Image>(find.byType(Image)).semanticLabel, secondTitle);
    await tester.tap(find.byType(BackButton).hitTestable());
    await tester.pumpAndSettle();

    final namedAndroid = find.text(android).hitTestable();
    await tester.scrollUntilVisible(namedAndroid, 100, scrollable: list);
    expect(find.byTooltip('إزالة $android'), findsOneWidget);
    await tester.tap(find.text('تم').hitTestable());
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    final wire = workRecordInput(
      result!,
      task: true,
      preserveAttachments: true,
    );
    expect(workRows(wire['attachments']).map((item) => item['fileName']), [
      first,
      named,
      second,
      android,
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic attachment choices remain reachable on a short screen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final session = await _signedInFixture();

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        theme: ThemeData(platform: TargetPlatform.android, useMaterial3: true),
        home: WorkRecordEditor(
          record: const {'id': 'task', 'taskType': 0},
          flight: const {'id': 'flight', 'currentStaffMemberId': 'worker'},
          catalogs: WorkCatalogs(OperationsApi(session), null),
          station: tz.UTC,
          task: true,
          arrival: null,
          departure: null,
        ),
      ),
    );

    final add = find.text('إضافة مرفق').hitTestable();
    await tester.scrollUntilVisible(
      add,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('خيارات المرفق'), findsOneWidget);

    final sheetScroll = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(Scrollable),
    );
    for (final label in [
      'التقاط صورة',
      'اختيار صورة',
      'تسجيل ملاحظة صوتية',
      'اختيار ملف',
    ]) {
      final choice = find.widgetWithText(ListTile, label).hitTestable();
      await tester.scrollUntilVisible(choice, 50, scrollable: sheetScroll);
      expect(choice, findsOneWidget);
      expect(tester.getSize(choice).height, greaterThanOrEqualTo(48));
    }
  });

  testWidgets('compact Arabic arrival keeps validation beside each field', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 660);
    addTearDown(tester.view.reset);
    final api = _AdHocUiApi();
    final queue = _AdHocUiQueue(api);
    addTearDown(queue.dispose);
    await _openAdHoc(
      tester,
      (context) => showFlightWork(
        context,
        api: api,
        queue: queue,
        flight: {
          ..._adHocGrants,
          'id': 'fixture-flight',
          'flightNumber': 'NG201',
          'rowVersion': 'AAAAAABCAAE=',
          'arrivalSubmissions': [],
        },
      ),
      locale: const Locale('ar'),
      textScale: 2,
    );
    await _workTap(tester, find.text('تسجيل الوصول الفعلي'));
    final date = find.byType(DatePickerDialog);
    final labels = MaterialLocalizations.of(tester.element(date));
    await tester.tap(find.text(labels.okButtonLabel).hitTestable());
    await tester.pumpAndSettle();
    final clock = find.widgetWithText(AlertDialog, 'توقيت المحطة');
    expect(clock, findsOneWidget);
    final hour = find
        .descendant(of: clock, matching: find.byType(EditableText))
        .first;
    for (final input in ['٢٤', '0x17']) {
      await tester.enterText(hour, input);
      await tester.tap(find.text('تم').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('أدخل ساعة من ٠ إلى ٢٣.'), findsOneWidget);
    }
    await tester.enterText(hour, '٢٣');
    await tester.tap(find.text('تم').hitTestable());
    await tester.pumpAndSettle();
    expect(clock, findsNothing);
    await tester.tap(find.text('حفظ').hitTestable());
    await tester.pumpAndSettle();

    final missingAircraft = find.text('اختر نوع الطائرة.');
    final missingTail = find.text('أدخل رقم تسجيل الطائرة.');
    expect(missingAircraft.hitTestable(), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(WorkOptionRow),
        matching: missingAircraft,
      ),
      findsOneWidget,
    );
    final tailField = find.widgetWithText(WorkTextRow, 'رقم ذيل الطائرة');
    final tailInput = find.descendant(
      of: tailField,
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(tailInput);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: tailField, matching: missingTail),
      findsOneWidget,
    );
    await tester.enterText(tailInput, 'EX-821');
    await tester.pumpAndSettle();
    expect(missingTail, findsNothing);
    expect(missingAircraft, findsOneWidget);
    expect(queue.creations, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final (task, platform, locale) in [
    (true, TargetPlatform.android, const Locale('ar')),
    (false, TargetPlatform.iOS, const Locale('en')),
  ]) {
    testWidgets('completion reveals an offscreen work End on $platform', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 520);
      addTearDown(tester.view.reset);
      final arabic = locale.languageCode == 'ar';
      final api = _AdHocUiApi();
      WorkJson? result;
      const start = '2026-12-10T15:00:00.000Z';
      const end = '2026-12-10T16:00:00.000Z';
      const employee = 'fixture-worker';
      await _openAdHoc(
        tester,
        (context) async {
          result = await openWorkPage<WorkJson>(
            context,
            WorkRecordEditor(
              record: {
                'id': 'fixture-record',
                '_recorded': true,
                'canCloseOnly': true,
                'startUtc': start,
                'notes': 'Keep recorded remarks',
                if (task)
                  'taskType': 0
                else ...{
                  'serviceId': 'fixture-service',
                  'serviceName': 'Ramp inspection',
                },
                'performers': [
                  {
                    'id': 'period',
                    'staffMemberId': employee,
                    'startUtc': start,
                  },
                ],
                'attachments': [
                  for (var i = 0; i < 5; i++)
                    {'id': 'attachment-$i', 'kind': 0, 'fileName': 'Photo $i'},
                ],
              },
              flight: const {'currentStaffMemberId': employee},
              catalogs: WorkCatalogs(api, null),
              station: tz.UTC,
              task: task,
              arrival: DateTime.utc(2026, 12, 10, 14),
              departure: null,
            ),
          );
        },
        platform: platform,
        locale: locale,
        textScale: 2,
      );
      final list = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Photo 4').hitTestable(),
        160,
        scrollable: list,
      );
      final endField = find.widgetWithText(
        WorkDateRow,
        arabic ? 'الانتهاء' : 'End',
      );
      expect(endField.hitTestable(), findsNothing);
      final done = find.text(arabic ? 'تم' : 'Done').hitTestable();
      await tester.tap(done);
      await tester.pumpAndSettle();

      final missingEnd = find.text(
        arabic
            ? 'اختر وقت الانتهاء لإكمال هذا العمل.'
            : 'Choose an end time to complete this work.',
      );
      final blockedEnd = find.text(
        arabic ? 'أغلق فترات الموظفين أولاً' : 'Close staff periods first',
      );
      expect(blockedEnd.hitTestable(), findsOneWidget);
      expect(endField.hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: endField, matching: blockedEnd),
        findsOneWidget,
      );
      expect(tester.widget<WorkDateRow>(endField).onChanged, isNull);
      expect(missingEnd, findsNothing);
      expect(
        find
            .byType(WorkNotice)
            .evaluate()
            .any((item) => (item.widget as WorkNotice).error),
        isFalse,
      );
      expect(result, isNull);

      final performerEnd = find.widgetWithText(
        WorkDateRow,
        arabic ? 'نهاية عمل الموظف' : 'Performer end',
      );
      await tester.scrollUntilVisible(performerEnd, 120, scrollable: list);
      tester.widget<WorkDateRow>(performerEnd).onChanged!(end);
      await tester.pumpAndSettle();
      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(blockedEnd, findsNothing);
      expect(missingEnd.hitTestable(), findsOneWidget);
      expect(result, isNull);
      tester.widget<WorkDateRow>(endField).onChanged!(end);
      await tester.pumpAndSettle();
      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(result?['endUtc'], end);
      expect(result?['notes'], 'Keep recorded remarks');
      expect(workRows(result?['performers']).single['endUtc'], end);
      expect(tester.takeException(), isNull);
    });
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets(
      'cancellation errors stay in the form on $platform at large text',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 740);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final session = await _signedInFixture();
        final api = OperationsApi(session);
        final queue = _EmptyWorkQueue(api);
        addTearDown(queue.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(platform: platform),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.6)),
              child: child!,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => showFlightCancellation(
                      context,
                      api: api,
                      queue: queue,
                      flight: {
                        'id': 'aaaaaaaa-1111-2222-3333-bbbbbbbbbbbb',
                        'flightNumber': 'NG201',
                        'currentStaffMemberId':
                            'aaaaaaaa-1111-2222-3333-cccccccccccc',
                        'canSaveCancellation': true,
                        'stationTimeZoneId': 'America/Chicago',
                        'rowVersion': 'AAAAAABCAAE=',
                        'approvalStatus': 'Unlocked',
                        'approvedByDisplayName': 'Previous Reviewer',
                        'approvedAtUtc': '2026-12-11T02:15:00Z',
                      },
                    ),
                    child: const Text('Open cancellation'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open cancellation'));
        await tester.pumpAndSettle();
        expect(find.text('Flight cancellation'), findsOneWidget);
        expect(find.textContaining('Previous Reviewer'), findsNothing);
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.text('Choose the cancellation time.'), findsOneWidget);
        expect(find.text('NG201'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('approved work shows station-local attribution on $platform', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final requests = <Uri>[];
      final session = await _signedInFixture(
        reply: (request) {
          requests.add(request.url);
          return http.Response('', 503);
        },
      );
      final api = OperationsApi(session);
      final queue = _EmptyWorkQueue(api);
      addTearDown(queue.dispose);
      final flight = <String, dynamic>{
        'id': 'fixture-flight',
        'flightNumber': 'NG201',
        'stationTimeZoneId': 'America/Chicago',
        'rowVersion': 'AAAAAABCAAE=',
        'currentStaffMemberId': 'fixture-employee',
        'canSaveCancellation': true,
        'canSaveReturnsToRamp': true,
        'approvalStatus': platform == TargetPlatform.iOS
            ? 'PendingRtr'
            : 'Approved',
        'approvedByDisplayName': 'Demo Reviewer',
        'approvedAtUtc': '2026-12-11T02:15:00Z',
        'departureSubmissions': [
          {'id': 'recorded-departure', 'atd': '2026-12-11T01:30:00Z'},
        ],
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: platform),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () => showFlightCancellation(
                      context,
                      api: api,
                      queue: queue,
                      flight: flight,
                    ),
                    child: const Text('Open cancellation'),
                  ),
                  TextButton(
                    onPressed: () => showFlightWork(
                      context,
                      api: api,
                      queue: queue,
                      flight: flight,
                    ),
                    child: const Text('Open flight work'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open cancellation'));
      await tester.pumpAndSettle();
      expect(find.text('Flight cancellation'), findsNothing);

      await tester.tap(find.text('Open flight work'));
      await tester.pumpAndSettle();
      expect(find.text('Flight operations'), findsOneWidget);
      expect(
        find.text(
          'This flight was approved by Demo Reviewer on Thu, Dec 10 · 20:15.',
        ),
        findsOneWidget,
      );
      final form = tester.widget<WorkFormScaffold>(
        find.byType(WorkFormScaffold),
      );
      expect(form.onSubmit, isNull);
      final addReturn = find.text('Add return to ramp');
      await tester.scrollUntilVisible(addReturn, 140);
      await Scrollable.ensureVisible(tester.element(addReturn), alignment: .65);
      await tester.pumpAndSettle();
      expect(addReturn.hitTestable(), findsOneWidget);
      expect(requests, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'task edits and performer validation survive the editor on $platform',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 740);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final session = await _signedInFixture();
        final api = OperationsApi(session);
        final station = tz.getLocation('America/Chicago');
        const staff = '00000000-0000-0000-0000-000000000001';
        const start = '2026-12-10T15:00:00.000Z';
        Map<String, dynamic>? result;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(platform: platform),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.6)),
              child: child!,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    result = await openWorkPage<Map<String, dynamic>>(
                      context,
                      WorkRecordEditor(
                        record: const {
                          'id': 'local-task',
                          'taskType': 0,
                          'startUtc': start,
                          'notes': 'Retain existing remarks',
                        },
                        flight: const {'currentStaffMemberId': staff},
                        catalogs: WorkCatalogs(api, null),
                        station: station,
                        task: true,
                        arrival: DateTime.utc(2026, 12, 10, 14),
                        departure: null,
                      ),
                    );
                  },
                  child: const Text('Open task'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open task'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Minor'));
        await tester.pumpAndSettle();
        expect(find.text('Minor task'), findsOneWidget);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(find.text('Choose at least one performer.'), findsOneWidget);

        final addPerformer = find.text('Add performer');
        await tester.scrollUntilVisible(
          addPerformer.hitTestable(),
          190,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await tester.tap(addPerformer.hitTestable());
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        expect(result?['taskType'], 1);
        expect(result?['notes'], 'Retain existing remarks');
        expect(result?['performers'], [containsPair('staffMemberId', staff)]);
        expect((result?['performers'] as List).single['startUtc'], start);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'one AdHoc Save stages planning and first arrival and departure',
    (tester) async {
      final api = _AdHocUiApi();
      final queue = _AdHocUiQueue(api);
      addTearDown(queue.dispose);
      await _openAdHoc(
        tester,
        (context) => showAdHocWork(context, api: api, queue: queue),
      );

      await _chooseAdHocCustomer(tester);
      await tester.enterText(
        find.descendant(
          of: find.widgetWithText(WorkTextRow, 'Flight number'),
          matching: find.byType(EditableText),
        ),
        'ng321',
      );
      await _workTap(tester, find.text('Record actual arrival'));
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await _workTap(tester, find.text('Aircraft'));
      await tester.tap(find.text('Boeing 737'));
      await tester.pumpAndSettle();
      await _workTap(tester, find.text('Tail number'));
      await tester.enterText(
        find.descendant(
          of: find.widgetWithText(WorkTextRow, 'Tail number'),
          matching: find.byType(EditableText),
        ),
        'n321test',
      );
      await _workTap(tester, find.text('Record actual departure'));
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(queue.creations, isEmpty);
      expect(queue.updates, isEmpty);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final created = queue.creations.single;
      expect(created.expectedStation, _adHocGrants['stationId']);
      expect(created.ifMatch, isNull);
      expect(
        created.path,
        '/api/v1/operations/flights/mobile/adhoc/${created.flight}',
      );
      expect(created.planning, containsPair('flightNumber', 'NG321'));
      expect(
        created.work?['arrival'],
        containsPair('aircraftTailNumber', 'N321TEST'),
      );
      expect(
        created.work?['arrival'],
        containsPair('aircraftTypeId', 'fixture-aircraft'),
      );
      expect(
        created.work?['departure'],
        containsPair('atd', created.planning?['scheduledDepartureUtc']),
      );
      expect(find.text('Work saved on this device.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('an existing AdHoc flight saves changed planning with arrival', (
    tester,
  ) async {
    final api = _AdHocUiApi();
    final queue = _AdHocUiQueue(api);
    addTearDown(queue.dispose);
    final scheduled = DateTime.now().toUtc();
    final baseline = {
      ..._pendingRegistration,
      'isFlight': true,
      'flightNumber': 'NG301',
      'scheduledArrivalUtc': scheduled.toIso8601String(),
      'scheduledDepartureUtc': scheduled
          .add(const Duration(hours: 1))
          .toIso8601String(),
    };
    await _openAdHoc(
      tester,
      (context) =>
          showFlightWork(context, api: api, queue: queue, flight: baseline),
    );

    expect(find.text('Flight operations'), findsOneWidget);
    expect(find.text('Is flight'), findsNothing);
    expect(find.text('Edit flight details'), findsNothing);
    await tester.enterText(_workInput('Flight number'), 'NG302');
    await _workTap(tester, find.text('Record actual arrival'));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await _workTap(tester, find.text('Aircraft'));
    await tester.tap(find.text('Boeing 737'));
    await tester.pumpAndSettle();
    await _workTap(tester, find.text('Tail number'));
    await tester.enterText(_workInput('Tail number'), 'n302test');
    expect(queue.creations, isEmpty);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final staged = queue.creations.single;
    expect(
      staged.path,
      '/api/v1/operations/flights/mobile/adhoc/fixture-flight/details',
    );
    expect(staged.expectedStation, baseline['stationId']);
    expect(staged.ifMatch, baseline['rowVersion']);
    expect(queue.capturedAdHocPlanningBaseline, same(baseline));
    expect(staged.planning, containsPair('flightNumber', 'NG302'));
    expect(
      staged.work?['arrival'],
      containsPair('aircraftTailNumber', 'N302TEST'),
    );
    expect(find.text('Work saved on this device.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (scenario, changePlanning) in [
    ('planning-only edits do not submit empty work', true),
    (
      'first work uses the normal batch when planning returns to its original values',
      false,
    ),
  ]) {
    testWidgets('existing AdHoc $scenario', (tester) async {
      final api = _AdHocUiApi();
      final queue = _AdHocUiQueue(api);
      addTearDown(queue.dispose);
      await _openAdHoc(
        tester,
        (context) => showFlightWork(
          context,
          api: api,
          queue: queue,
          flight: _pendingRegistration,
        ),
      );
      expect(find.text('Work order'), findsOneWidget);
      expect(find.text('Is flight'), findsNothing);
      await tester.enterText(_workInput('Flight number'), 'RAMP7');
      if (!changePlanning) {
        await tester.enterText(_workInput('Flight number'), '');
        await _workTap(tester, find.text('Submit work order without entries'));
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final staged = queue.creations.single;
      if (changePlanning) {
        expect(staged.path, endsWith('/fixture-flight/details'));
        expect(staged.planning, containsPair('flightNumber', 'RAMP7'));
        expect(staged.work, isNull);
        expect(queue.capturedAdHocPlanningBaseline, same(_pendingRegistration));
      } else {
        expect(staged.path, endsWith('/fixture-flight/operations-batch'));
        expect(staged.ifMatch, '"${_pendingRegistration['rowVersion']}"');
        expect(staged.planning, isEmpty);
        expect(queue.capturedAdHocPlanningBaseline, isNull);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('performer search distinguishes employees with the same name', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.reset);
    const staff = '00000000-0000-0000-0000-000000000001';
    const coordinator = '00000000-0000-0000-0000-000000000002';
    const station = 'fixture-station';
    const name = 'عمر حسن';
    const start = '2026-12-10T15:00:00Z';
    final api = _AdHocUiApi()
      ..staffOptions = const [
        {
          'id': staff,
          'stationId': station,
          'fullName': name,
          'employeeId': 'R501',
          'manpowerTypeName': 'مشرف الساحة',
        },
        {
          'id': coordinator,
          'stationId': station,
          'fullName': name,
          'employeeId': 'R502',
          'manpowerTypeName': 'منسق الساحة',
        },
      ];
    WorkJson? draft;
    await _openAdHoc(
      tester,
      (context) async {
        draft = await openWorkPage<WorkJson>(
          context,
          WorkRecordEditor(
            record: const {
              'id': 'local-task',
              'taskType': 0,
              'startUtc': start,
              'performers': [
                {
                  'id': 'local-performer',
                  'staffMemberId': staff,
                  'fullName': name,
                  'startUtc': start,
                },
              ],
            },
            flight: const {'currentStaffMemberId': staff},
            catalogs: WorkCatalogs(api, station),
            station: tz.getLocation('America/Chicago'),
            task: true,
            arrival: DateTime.utc(2026, 12, 10, 14),
            departure: null,
          ),
        );
      },
      locale: const Locale('ar'),
      textScale: 1.75,
    );

    final selector = find.widgetWithText(WorkOptionRow, 'الموظف');
    await tester.scrollUntilVisible(
      selector.hitTestable(),
      160,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(selector.hitTestable());
    await tester.pumpAndSettle();
    final supervisor = find.byKey(const ValueKey('work-option:$staff'));
    final coordinatorOption = find.byKey(
      const ValueKey('work-option:$coordinator'),
    );
    expect(find.text(name), findsNWidgets(2));
    expect(find.text('R501 · مشرف الساحة'), findsOneWidget);
    expect(find.text('R502 · منسق الساحة'), findsOneWidget);
    expect(tester.widget<ListTile>(supervisor).selected, isTrue);

    final search = find.descendant(
      of: find.byKey(const ValueKey('work-catalog-search')),
      matching: find.byType(EditableText),
    );
    await tester.enterText(search, 'r501');
    await tester.pumpAndSettle();
    expect(supervisor, findsOneWidget);
    expect(coordinatorOption, findsNothing);

    await tester.enterText(search, 'منسق');
    await tester.pumpAndSettle();
    expect(supervisor, findsNothing);
    await tester.tap(coordinatorOption.hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('تم').hitTestable());
    await tester.pumpAndSettle();

    final performer = workRows(draft?['performers']).single;
    expect(performer['staffMemberId'], coordinator);
    expect(performer['startUtc'], start);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a blank Non-Flight Save stages planning only by default', (
    tester,
  ) async {
    final api = _AdHocUiApi();
    final queue = _AdHocUiQueue(api);
    addTearDown(queue.dispose);
    await _openAdHoc(
      tester,
      (context) => showAdHocWork(context, api: api, queue: queue),
    );

    await tester.tap(find.text('Is flight'));
    await tester.pumpAndSettle();
    await _chooseAdHocCustomer(tester);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final created = queue.creations.single;
    expect(created.planning, {
      'customerId': 'fixture-customer',
      'flightNumber': null,
      'scheduledArrivalUtc': null,
      'scheduledDepartureUtc': null,
      'isFlight': false,
    });
    expect(created.work, isNull);
    expect(find.text('AdHoc details saved on this device.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('first work can attach to frozen pending Non-Flight planning', (
    tester,
  ) async {
    final api = _AdHocUiApi();
    final operation = _pendingAdHoc(attempted: true);
    final queue = _AdHocUiQueue(api)..retainedEntry = operation;
    addTearDown(queue.dispose);
    const flight = _pendingAdHocFlight;
    expect(canOpenPendingAdHocWork(operation, flight), isTrue);
    expect(
      canOpenPendingAdHocWork(operation, {...flight, 'stationId': 'wrong'}),
      isFalse,
    );
    await _openAdHoc(
      tester,
      (context) => showPendingAdHocWork(
        context,
        api: api,
        queue: queue,
        flight: flight,
        entry: operation,
      ),
    );

    expect(
      find.text('The flight type is fixed once registration starts.'),
      findsOneWidget,
    );
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
      isNull,
    );
    final submit = find.text('Submit work order without entries');
    await _workTap(tester, submit);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(queue.creations, isEmpty);
    expect(queue.updates.single.id, operation.id);
    expect(queue.updates.single.revision, operation.adHocRevision);
    expect(queue.updates.single.planning, isNull);
    expect(queue.updates.single.work, isEmpty);
    expect(find.text('Work saved on this device.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unattempted planning edits keep the same creation and revision',
    (tester) async {
      final api = _AdHocUiApi();
      final entry = _pendingAdHoc();
      final queue = _AdHocUiQueue(api)..retainedEntry = entry;
      addTearDown(queue.dispose);
      await _openPendingAdHoc(tester, api, queue);
      expect(find.text('Edit saved details'), findsOneWidget);
      await _enterWorkText(tester, 'Flight number', 'ng552');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(queue.creations, isEmpty);
      expect(queue.updates.single.id, entry.id);
      expect(queue.updates.single.revision, entry.adHocRevision);
      expect(
        queue.updates.single.planning,
        containsPair('flightNumber', 'NG552'),
      );
      expect(queue.updates.single.work, isNull);
      expect(find.text('AdHoc details saved on this device.'), findsOneWidget);
    },
  );

  for (final alreadyAmended in [false, true]) {
    testWidgets(
      'attempted AdHoc planning stays editable (${alreadyAmended ? 'reopened amendment' : 'original save'})',
      (tester) async {
        final api = _AdHocUiApi();
        final entry = _pendingAdHoc(attempted: true, amended: alreadyAmended);
        final queue = _AdHocUiQueue(api)..retainedEntry = entry;
        addTearDown(queue.dispose);
        await _openPendingAdHoc(tester, api, queue);
        expect(find.text('Edit saved details'), findsOneWidget);
        expect(
          tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
          isNull,
        );
        await _enterWorkText(tester, 'Flight number', 'ng552');
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(queue.creations, isEmpty);
        expect(queue.updates.single.id, entry.id);
        expect(queue.updates.single.revision, entry.adHocRevision);
        expect(
          queue.updates.single.planning,
          containsPair('flightNumber', 'NG552'),
        );
        expect(queue.updates.single.work, isNull);
      },
    );
  }

  testWidgets('one pending AdHoc save stages amended planning and first work', (
    tester,
  ) async {
    final api = _AdHocUiApi();
    final entry = _pendingAdHoc(attempted: true, amended: true);
    final queue = _AdHocUiQueue(api)..retainedEntry = entry;
    addTearDown(queue.dispose);
    await _openPendingAdHoc(tester, api, queue);

    expect(find.text('Edit saved details'), findsOneWidget);
    await _enterWorkText(tester, 'Flight number', 'ng552');
    await _workTap(tester, find.text('Submit work order without entries'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(queue.creations, isEmpty);
    expect(queue.updates.single.id, entry.id);
    expect(queue.updates.single.revision, entry.adHocRevision);
    expect(
      queue.updates.single.planning,
      containsPair('flightNumber', 'NG552'),
    );
    expect(queue.updates.single.work, isEmpty);
    expect(queue.updates.single.draft, isNotNull);
  });

  testWidgets('work edit restores the tool and keeps planning locked', (
    tester,
  ) async {
    final api = _AdHocUiApi();
    final queue = _AdHocUiQueue(api)
      ..retainedEntry = _pendingAdHoc(
        attempted: true,
        hasWork: true,
        amended: true,
      )
      ..retainedWork = _pendingTool;
    addTearDown(queue.dispose);
    await _openPendingAdHoc(tester, api, queue);
    expect(find.text('Edit saved work'), findsOneWidget);
    expect(find.text('Submit work order without entries'), findsNothing);
    expect(
      find.text('Planning is locked after first work is saved.'),
      findsOneWidget,
    );
    await _workTap(tester, find.text('Apron tug'));
    final quantity = _workInput('Quantity');
    expect(tester.widget<EditableText>(quantity).controller.text, '2');
    await tester.enterText(quantity, '3');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(queue.creations, isEmpty);
    expect(queue.updates.single.planning, isNull);
    expect(queue.updates.single.clear, isFalse);
    final tool = workRows(queue.updates.single.work?['tools']).single;
    expect(tool, containsPair('id', 'saved-tool'));
    expect(tool, containsPair('quantity', '3'));
    expect(tool.containsKey('name'), isFalse);
  });

  testWidgets(
    'registered offline work can clear an explicit empty submission',
    (tester) async {
      final api = _AdHocUiApi()
        ..freshContext = Future.value({..._adHocGrants, 'canCreate': false})
        ..registrationUnavailable = true;
      final entry = _pendingAdHoc(hasWork: true, registered: true);
      final queue = _AdHocUiQueue(api)
        ..retainedEntry = entry
        ..retainedWork = const {}
        ..registration = _pendingRegistration
        ..retainedDraft = {
          'tasks': [
            {
              'id': 'unstarted-task',
              'taskType': 0,
              'notes': 'Kept on this device',
            },
          ],
        };
      addTearDown(queue.dispose);
      await _openPendingAdHoc(tester, api, queue, flight: _pendingRegistration);
      final emptyWork = find.text('Submit work order without entries');
      final checkbox = find.widgetWithText(
        CheckboxListTile,
        'Submit work order without entries',
      );
      await _workTap(tester, emptyWork);
      expect(tester.widget<CheckboxListTile>(checkbox).value, isFalse);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(queue.updates.single.id, entry.id);
      expect(queue.updates.single.planning, isNull);
      expect(queue.updates.single.work, isNull);
      expect(queue.updates.single.clear, isTrue);
      expect(
        workRows(asWorkJson(queue.updates.single.draft?.value)?['tasks'])
            .single['id'],
        'unstarted-task',
      );
      expect(
        find.text('First work removed from the saved changes.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'an unsent task attachment can be removed without losing its task',
    (tester) async {
      const at = '2026-12-10T15:00:00Z';
      final api = _AdHocUiApi()
        ..freshContext = Future.value({..._adHocGrants, 'canSaveTasks': true});
      final queue = _AdHocUiQueue(api)
        ..retainedEntry = _pendingAdHoc(hasWork: true)
        ..retainedWork = {
          'taskChanges': [
            {
              'recordId': 'saved-task',
              'input': {
                'taskType': 0,
                'startUtc': at,
                'performers': [
                  {
                    'id': 'saved-performer',
                    'staffMemberId': 'fixture-staff',
                    'startUtc': at,
                  },
                ],
                'attachments': [
                  {
                    'id': 'saved-attachment',
                    'kind': 2,
                    'fileName': 'clearance.pdf',
                    'contentType': 'application/pdf',
                    'content': base64Encode(utf8.encode('%PDF-1.4 fixture')),
                  },
                ],
              },
            },
          ],
        };
      addTearDown(queue.dispose);
      await _openPendingAdHoc(tester, api, queue);
      await _workTap(tester, find.text('Major task'));
      await _workTap(tester, find.byTooltip('Remove clearance.pdf'));
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final task = workRows(queue.updates.single.work?['taskChanges']).single;
      expect(task['recordId'], 'saved-task');
      expect(asWorkJson(task['input'])?['attachments'], isEmpty);
      expect(queue.updates.single.clear, isFalse);
    },
  );

  testWidgets('a stale editor keeps typed planning when its revision changes', (
    tester,
  ) async {
    final api = _AdHocUiApi();
    final queue = _AdHocUiQueue(api)
      ..retainedEntry = _pendingAdHoc()
      ..updateFailure = const OperationsException(
        'This saved AdHoc changed. Reopen the current flight before saving again.',
      );
    addTearDown(queue.dispose);
    await _openPendingAdHoc(tester, api, queue);
    await _enterWorkText(tester, 'Flight number', 'ng552');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(queue.updates, isEmpty);
    expect(find.text('Edit saved details'), findsOneWidget);
    expect(
      tester.widget<EditableText>(_workInput('Flight number')).controller.text,
      'ng552',
    );
    expect(find.text(queue.updateFailure!.message), findsOneWidget);
  });

  testWidgets(
    'ordinary work stays closed while a registered planning amendment waits',
    (tester) async {
      final api = _AdHocUiApi();
      final entry = QueuedOperation(
        id: 'pending-creation',
        flightId: 'fixture-flight',
        label: 'Ramp Airlines',
        method: 'PUT',
        path: '/api/v1/operations/flights/mobile/adhoc/fixture-flight/details',
        createdAt: DateTime.utc(2026, 12, 10),
        expectedStationId: _adHocGrants['stationId'] as String,
        attempted: true,
        adHocAmendmentAlternate: false,
      );
      final queue = _AdHocUiQueue(api)..retainedEntry = entry;
      addTearDown(queue.dispose);
      expect(flightCanOpenWork(_pendingRegistration, queue), isTrue);
      expect(
        flightCanOpenWork(_pendingRegistration, queue, pending: entry),
        isFalse,
      );
      await _openAdHoc(
        tester,
        (context) => showFlightWork(
          context,
          api: api,
          queue: queue,
          flight: _pendingRegistration,
        ),
      );
      expect(
        find.text(
          'Open the saved AdHoc details to check the planning and first work.',
        ),
        findsOneWidget,
      );
      expect(find.text('Open work order'), findsNothing);
      expect(queue.updates, isEmpty);
    },
  );

  testWidgets(
    'combined planning review shows retained work without replacing it',
    (tester) async {
      final api = _AdHocUiApi()
        ..reviewCatalogs = const {
          'catalog:materials': {
            'accessDenied': true,
            'items': [
              {'id': 'unavailable-material', 'name': 'Restricted material'},
            ],
          },
        };
      final entry = _pendingAdHoc(
        attempted: true,
        hasWork: true,
        amended: true,
        state: QueuedOperationState.review,
      );
      final queue = _AdHocUiQueue(api)
        ..retainedEntry = entry
        ..retainedPlanning = {..._pendingPlanning, 'flightNumber': 'NG552'}
        ..retainedWork = const {
          ..._pendingTool,
          'materials': [
            {
              'resourceId': 'unavailable-material',
              'startUtc': '2026-12-10T17:05:00Z',
              'endUtc': '2026-12-10T17:35:00Z',
            },
          ],
        };
      addTearDown(queue.dispose);
      await _openAdHoc(
        tester,
        (context) =>
            reviewFlightWork(context, api: api, queue: queue, entry: entry),
      );

      expect(find.text('Review saved AdHoc'), findsOneWidget);
      expect(find.text('NG552'), findsOneWidget);
      expect(find.text('Tools'), findsOneWidget);
      expect(find.text('Apron tug'), findsOneWidget);
      expect(find.text('Quantity · 2'), findsOneWidget);
      expect(find.text('Materials'), findsOneWidget);
      expect(find.text('Recorded resource'), findsOneWidget);
      expect(find.text('Restricted material'), findsNothing);
      expect(find.textContaining(RegExp(r'^Start · .*11:05$')), findsOneWidget);
      expect(find.textContaining(RegExp(r'^End · .*11:35$')), findsOneWidget);
      expect(find.text('Save'), findsNothing);
      expect(queue.updates, isEmpty);
      expect(queue.creations, isEmpty);
    },
  );

  testWidgets(
    'combined planning review summarizes saved flight actuals and work',
    (tester) async {
      final api = _AdHocUiApi()
        ..reviewCatalogs = const {
          'catalog:aircraft-types': {
            'items': [
              {
                'id': 'fixture-aircraft',
                'manufacturer': 'Boeing',
                'model': '737',
              },
            ],
            'lastSuccessUtc': '2026-12-10T14:00:00Z',
            'durationMs': 7,
          },
          'catalog:customers': {
            'items': [
              {'id': 'fixture-customer', 'name': 'Review customer'},
            ],
            'lastSuccessUtc': '2026-12-10T14:00:00Z',
            'durationMs': 7,
          },
          'catalog:services': [
            {'id': 'fixture-service', 'name': 'Gate inspection'},
          ],
        };
      final entry = _pendingAdHoc(
        attempted: true,
        hasWork: true,
        amended: true,
        state: QueuedOperationState.review,
      );
      final queue = _AdHocUiQueue(api)
        ..retainedEntry = entry
        ..retainedPlanning = const {
          'isFlight': true,
          'customerId': 'fixture-customer',
          'flightNumber': 'NG552',
        }
        ..retainedWork = const {
          'arrival': {
            'ata': '2026-12-10T15:15:00Z',
            'aircraftTypeId': 'fixture-aircraft',
            'aircraftTailNumber': 'EX-552',
            'customerWorkReferenceNumber': 'RAMP-42',
            'remarks': 'Parked at gate 12',
          },
          'departure': {
            'atd': '2026-12-10T16:15:00Z',
            'remarks': 'Released to crew',
            'signatureContent': 'private-test-signature',
          },
          'serviceChanges': [
            {
              'input': {
                'serviceId': 'fixture-service',
                'startUtc': '2026-12-10T15:20:00Z',
                'endUtc': '2026-12-10T15:40:00Z',
              },
            },
          ],
          'taskChanges': [
            {
              'input': {
                'taskType': 1,
                'customerReferenceNumber': 'JOB-9',
                'startUtc': '2026-12-10T15:45:00Z',
                'attachments': [
                  {'content': 'private-test-attachment'},
                ],
              },
            },
          ],
        };
      addTearDown(queue.dispose);
      await _openAdHoc(
        tester,
        (context) =>
            reviewFlightWork(context, api: api, queue: queue, entry: entry),
      );

      ListTile tile(String label) =>
          tester.widget(find.widgetWithText(ListTile, label));
      String summary(String label) => (tile(label).subtitle as Text).data!;
      expect(summary('Customer'), 'Review customer');
      expect(
        summary('Arrival'),
        contains('09:15 · Boeing 737 · EX-552 · RAMP-42 · Parked at gate 12'),
      );
      expect(
        summary('Departure'),
        contains('10:15 · Released to crew · Saved customer signature'),
      );
      expect(
        summary('Services'),
        allOf(
          contains('Gate inspection'),
          contains('09:20'),
          contains('09:40'),
        ),
      );
      expect((tile('Services').trailing as Text).data, '1');
      expect(summary('Tasks'), contains('Minor task · JOB-9'));
      expect(summary('Tasks'), contains('09:45'));
      expect((tile('Tasks').trailing as Text).data, '1');
      expect(find.textContaining('private-test'), findsNothing);
      expect(queue.resumedPlanning, isEmpty);
      expect(queue.creations, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'saved review preserves resource quantities at narrow Arabic layout',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 680);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _AdHocUiApi();
      final entry = _pendingAdHoc(
        attempted: true,
        hasWork: true,
        amended: true,
        state: QueuedOperationState.review,
      );
      final queue = _AdHocUiQueue(api)
        ..retainedEntry = entry
        ..retainedWork = const {
          'tools': [
            {
              'resourceId': 'missing-tool',
              'name': 'معدات دعم أرضي طويلة الاسم عند المراجعة',
              'quantity': '12.50',
            },
          ],
        };
      addTearDown(queue.dispose);
      await _openAdHoc(
        tester,
        (context) =>
            reviewFlightWork(context, api: api, queue: queue, entry: entry),
        locale: const Locale('ar'),
        textScale: 1.6,
      );

      final quantity = find.text('الكمية · 12.50');
      expect(quantity, findsOneWidget);
      await tester.ensureVisible(quantity);
      await tester.pumpAndSettle();
      expect(Directionality.of(tester.element(quantity)), TextDirection.rtl);
      expect(
        find.text('معدات دعم أرضي طويلة الاسم عند المراجعة'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final canKeep in [true, false]) {
    testWidgets(
      'grouped planning review ${canKeep ? 'resumes the displayed version' : 'stays read-only when blocked'}',
      (tester) async {
        final api = _AdHocUiApi();
        final entry = _pendingAdHoc(
          attempted: true,
          hasWork: true,
          amended: true,
          correction: true,
          state: QueuedOperationState.review,
        );
        final queue = _AdHocUiQueue(api)
          ..retainedEntry = entry
          ..registration = _pendingRegistration
          ..retainedPlanning = {..._pendingPlanning, 'flightNumber': 'NG552'}
          ..retainedWork = _pendingTool
          ..planningReview = (
            detail: {
              ..._pendingRegistration,
              'flightNumber': 'NG101',
              'rowVersion': 'AAAAAAAAAAM=',
            },
            canKeepSavedPlanning: canKeep,
            alreadyCurrent: false,
            comparison: null,
          );
        addTearDown(queue.dispose);
        await _openAdHoc(
          tester,
          (context) =>
              reviewFlightWork(context, api: api, queue: queue, entry: entry),
        );

        expect(find.text('Recorded planning'), findsOneWidget);
        expect(find.text('NG101'), findsOneWidget);
        expect(find.text('NG552'), findsOneWidget);
        final keep = find.text('Keep saved planning');
        if (canKeep) {
          await tester.tap(keep);
          await tester.pumpAndSettle();
          expect(queue.resumedPlanning, [
            (entry.id, entry.adHocRevision, 'AAAAAAAAAAM='),
          ]);
          expect(
            find.text('Saved planning and first work are waiting to sync.'),
            findsOneWidget,
          );
        } else {
          expect(keep, findsNothing);
          expect(queue.resumedPlanning, isEmpty);
        }
        expect(queue.creations, isEmpty);
      },
    );
  }

  testWidgets('materialized planning review is usable in large Arabic text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 710);
    addTearDown(tester.view.reset);
    final api = _AdHocUiApi();
    final entry = _pendingAdHoc(
      attempted: true,
      hasWork: true,
      amended: true,
      correction: true,
      state: QueuedOperationState.review,
    );
    const original = {
      ..._pendingRegistration,
      'flightNumber': 'NG101',
      'createdByDisplayName': 'Dina Ahmed',
      'createdAtUtc': '2026-12-10T12:00:00Z',
    };
    final saved = {
      ..._pendingPlanning,
      'flightNumber': 'NG552',
      'customerId': 'saved customer',
    };
    final recorded = {
      ...original,
      'flightNumber': 'NG701',
      'scheduledDepartureUtc': '2026-12-10T17:00:00Z',
      'rowVersion': 'AAAAAAAAAAM=',
    };
    final queue = _AdHocUiQueue(api)
      ..retainedEntry = entry
      ..registration = original
      ..retainedPlanning = saved
      ..retainedWork = _pendingTool
      ..planningReview = (
        detail: recorded,
        canKeepSavedPlanning: true,
        alreadyCurrent: false,
        comparison: AdHocPlanningComparison.fromPlans(
          original: original,
          saved: saved,
          recorded: recorded,
          work: _pendingTool,
        ),
      );
    addTearDown(queue.dispose);
    await _openAdHoc(
      tester,
      (context) =>
          reviewFlightWork(context, api: api, queue: queue, entry: entry),
      locale: const Locale('ar'),
      textScale: 1.8,
    );

    expect(find.textContaining('Dina Ahmed'), findsOneWidget);
    expect(find.text('مقارنة التخطيط'), findsOneWidget);
    final confirm = find.widgetWithText(
      FilledButton,
      'تأكيد التخطيط والعمل الأول',
    );
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    final selected = find.textContaining('saved customer');
    await tester.ensureVisible(selected);
    await tester.pumpAndSettle();
    expect(find.textContaining('Ramp Airlines'), findsOneWidget);
    final recordedNumber = find.widgetWithText(RadioListTile<bool>, 'NG701');
    await _workTap(tester, recordedNumber);
    expect(
      Directionality.of(tester.element(recordedNumber)),
      TextDirection.rtl,
    );
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(queue.resumedPlanning, [
      (entry.id, entry.adHocRevision, 'AAAAAAAAAAM='),
    ]);
    expect(queue.resumedPlanningChoices, {
      AdHocPlanningField.flightNumber: false,
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('a changed registered flight blocks an offline editor', (
    tester,
  ) async {
    final api = _AdHocUiApi()
      ..liveRegistration = {
        ..._pendingRegistration,
        'rowVersion': 'AQIDBAUGBwg=',
      };
    final queue = _AdHocUiQueue(api)
      ..retainedEntry = _pendingAdHoc(hasWork: true, registered: true)
      ..retainedWork = _pendingTool
      ..registration = _pendingRegistration;
    addTearDown(queue.dispose);
    await _openPendingAdHoc(tester, api, queue, flight: _pendingRegistration);

    expect(
      find.text(
        'The registered flight changed online. Reopen it from Flights to check the saved work.',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Save'))
          .onPressed,
      isNull,
    );
    expect(queue.updates, isEmpty);
  });

  for (final (legacy, changesAgain) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    testWidgets(
      'reviewed actuals ${legacy
          ? 'require explicit legacy choices'
          : changesAgain
          ? 'stop when the shown version changes'
          : 'keep inherited live values'}',
      (tester) async {
        final api = _AdHocUiApi()..liveRegistration = _actualReviewFlight;
        final entry = QueuedOperation(
          id: 'actuals-review',
          flightId: 'fixture-flight',
          label: 'Flight actuals',
          method: 'PUT',
          path: '/api/v1/operations/flights/fixture-flight/operations-batch',
          createdAt: DateTime.utc(2026, 12, 10),
          state: QueuedOperationState.review,
          actualsReviewBase: legacy
              ? null
              : const {
                  'flightId': 'fixture-flight',
                  'stationId': 'fixture-station',
                  'staffMemberId': 'fixture-staff',
                  'rowVersion': 'AAAAAABCAAE=',
                  'arrival': _oldArrival,
                  'departure': _oldDeparture,
                },
        );
        final queue = _AdHocUiQueue(api)
          ..retainedEntry = entry
          ..retainedActuals = {
            'arrival': {
              ..._oldArrival,
              'remarks': 'Local arrival',
              'acknowledgeConflictingSubmission': true,
            },
            'departure': {..._oldDeparture, 'remarks': 'Local departure'},
          };
        addTearDown(queue.dispose);
        await _openAdHoc(
          tester,
          (context) =>
              reviewFlightWork(context, api: api, queue: queue, entry: entry),
        );
        final save = find.widgetWithText(TextButton, 'Save');
        expect(save, findsOneWidget);
        if (legacy) {
          expect(tester.widget<TextButton>(save).onPressed, isNull);
          await _workTap(tester, find.text('Keep recorded arrival'));
          expect(tester.widget<TextButton>(save).onPressed, isNull);
          await _workTap(tester, find.text('Use saved departure'));
        } else {
          expect(find.text('Use saved arrival'), findsNothing);
        }

        await tester.tap(save);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(queue.creations, isEmpty);
        if (changesAgain) {
          api.liveRegistration = {
            ..._actualReviewFlight,
            'rowVersion': 'AAAAAAAAAAU=',
          };
        }
        await tester.tap(find.text('Save reviewed changes'));
        await tester.pumpAndSettle();
        expect(api.verifiedActualReads, 2);
        if (changesAgain) {
          expect(
            find.text(
              'The recorded actuals changed. Reopen this review before saving.',
            ),
            findsOneWidget,
          );
          expect(queue.creations, isEmpty);
          return;
        }
        final sent = queue.creations.single;
        expect(sent.ifMatch, '"AAAAAAAAAAM="');
        expect(queue.replacedReview, entry.id);
        final body = sent.planning!;
        if (legacy) {
          expect(body.containsKey('arrival'), isFalse);
        } else {
          expect(body['arrival'], {
            ..._oldArrival,
            'ata': '2026-12-10T15:15:00Z',
            'aircraftTailNumber': 'N200',
            'customerWorkReferenceNumber': 'CURRENT',
            'remarks': 'Local arrival',
          });
        }
        expect(body['departure'], {
          ..._oldDeparture,
          'atd': legacy ? _oldDeparture['atd'] : '2026-12-10T16:15:00Z',
          'remarks': 'Local departure',
        });
        expect(
          queue.capturedActualsBase,
          containsPair('rowVersion', 'AAAAAAAAAAM='),
        );
        expect(
          asWorkJson(queue.capturedActualsBase?['departure']),
          containsPair('atd', '2026-12-10T16:15:00Z'),
        );
      },
    );
  }

  testWidgets(
    'offline actuals show both authorized sources and refresh into live Review',
    (tester) async {
      final fixture = await _offlineActualReviewFixture();
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      fixture.api.failureStatus = 503;
      await _openAdHoc(tester, fixture.open);

      expect(find.text('Offline comparison'), findsOneWidget);
      expect(find.text('Last downloaded values'), findsWidgets);
      expect(find.textContaining('Downloaded arrival'), findsOneWidget);
      expect(find.text('Saved on this device'), findsWidgets);
      expect(find.textContaining('SAVED-REF'), findsOneWidget);
      expect(find.text('Save'), findsNothing);
      expect(find.text('Discard saved change'), findsNothing);
      expect(fixture.queue.creations, isEmpty);

      await tester.tap(find.text('Refresh'));
      await tester.pumpAndSettle();
      expect(
        find.text('Could not refresh this flight. Try again when connected.'),
        findsOneWidget,
      );
      expect(fixture.queue.creations, isEmpty);

      fixture.api.failureStatus = null;
      fixture.api.liveRegistration = _downloadableActualFlight;
      await tester.tap(find.text('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text('Offline comparison'), findsNothing);
      expect(find.text('Compare saved changes'), findsOneWidget);
      final contrast = find.textContaining('Proposed ·');
      expect(contrast, findsWidgets);
      expect(
        tester.widgetList<Text>(contrast).first.data,
        allOf(contains('Current arrival'), contains('SAVED-REF')),
      );
      expect(fixture.queue.creations, isEmpty);
      expect((await fixture.queue.entries()).single.id, 'offline-actuals');
    },
  );

  for (final (name, status, hasDownload, legacy, staff) in [
    ('cache miss', 503, false, false, 'fixture-staff'),
    ('legacy save', 503, true, true, 'fixture-staff'),
    ('staff mismatch', 503, true, false, 'other-staff'),
    ('access denied', 403, true, false, 'fixture-staff'),
  ]) {
    testWidgets('offline actuals stay unavailable after $name', (tester) async {
      final fixture = await _offlineActualReviewFixture(
        hasDownload: hasDownload,
        legacy: legacy,
        staff: staff,
      );
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      fixture.api.failureStatus = status;
      await _openAdHoc(tester, fixture.open);

      expect(find.text('Offline comparison'), findsNothing);
      expect(find.textContaining('Downloaded arrival'), findsNothing);
      expect(find.textContaining('SAVED-REF'), findsNothing);
      expect(find.text('Save'), findsNothing);
      expect(fixture.queue.creations, isEmpty);
      expect((await fixture.queue.entries()).single.id, 'offline-actuals');
      if (status == 403) {
        expect(await fixture.flights.cachedDetail('fixture-flight'), isNull);
      }
    });
  }

  testWidgets(
    'downloaded review stages both reports at the downloaded version',
    (tester) async {
      final fixture = await _offlineActualReviewFixture();
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      fixture.api.failureStatus = 503;
      await _openAdHoc(tester, fixture.open);
      await _workTap(tester, find.text('Review downloaded work'));
      expect(find.textContaining('Last downloaded values ·'), findsWidgets);
      final package = find.descendant(
        of: find.widgetWithText(WorkTextRow, 'Work package number'),
        matching: find.byType(EditableText),
      );
      await _workTap(tester, package);
      await tester.enterText(package, 'OFFLINE-REF');
      await tester.pump();
      await tester.tap(find.text('Save').hitTestable());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(fixture.queue.creations, isEmpty);
      final detailRequests = fixture.api.detailRequests;
      await tester.tap(find.text('Save on this device').hitTestable());
      await tester.pumpAndSettle();
      expect(fixture.api.detailRequests, detailRequests);
      final saved = fixture.queue.creations.single;
      expect(saved.ifMatch, '"${_downloadableActualFlight['rowVersion']}"');
      expect(fixture.queue.replacedReview, 'offline-actuals');
      expect(
        saved.planning!['arrival'],
        containsPair('customerWorkReferenceNumber', 'OFFLINE-REF'),
      );
      expect(
        saved.planning!['arrival'],
        containsPair('remarks', 'Downloaded arrival'),
      );
      expect(
        saved.planning!['departure'],
        containsPair('remarks', 'Saved departure'),
      );
    },
  );

  testWidgets('downloaded editor removes values if flight access is revoked', (
    tester,
  ) async {
    final fixture = await _offlineActualReviewFixture();
    addTearDown(fixture.flights.dispose);
    addTearDown(fixture.queue.dispose);
    fixture.api.failureStatus = 503;
    await _openAdHoc(tester, fixture.open);
    await _workTap(tester, find.text('Review downloaded work'));
    expect(find.textContaining('Downloaded arrival'), findsWidgets);
    fixture.api.failureStatus = 403;
    await expectLater(
      fixture.flights.detail('fixture-flight'),
      throwsA(isA<OperationsException>()),
    );
    await tester.pumpAndSettle();
    expect(find.text('This flight is no longer available.'), findsOneWidget);
    expect(find.textContaining('Downloaded arrival'), findsNothing);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Save'))
          .onPressed,
      isNull,
    );
    expect(fixture.queue.creations, isEmpty);
  });

  testWidgets('direct live review locks and closes Save after view denial', (
    tester,
  ) async {
    final fixture = await _offlineActualReviewFixture();
    addTearDown(fixture.flights.dispose);
    addTearDown(fixture.queue.dispose);
    await _openAdHoc(tester, fixture.open, nestedNavigator: true);

    expect(find.textContaining('Downloaded arrival'), findsWidgets);
    final initialSave = tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'Save'))
        .onPressed!;
    await tester.tap(find.text('Save').hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Save reviewed changes?'), findsOneWidget);
    final detailRequests = fixture.api.detailRequests;

    await fixture.flights.applyProfileFlightViewPermission(allowed: false);
    await tester.pumpAndSettle();
    expect(find.text('Save reviewed changes?'), findsNothing);
    expect(find.text('This flight is no longer available.'), findsOneWidget);
    expect(find.textContaining('Downloaded arrival'), findsNothing);
    expect(find.textContaining('SAVED-REF'), findsNothing);

    await fixture.flights.applyProfileFlightViewPermission(allowed: true);
    initialSave();
    await tester.pumpAndSettle();
    expect(find.text('This flight is no longer available.'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Save'))
          .onPressed,
      isNull,
    );
    expect(fixture.api.detailRequests, detailRequests);
    expect(fixture.queue.creations, isEmpty);
    expect((await fixture.queue.entries()).single.id, 'offline-actuals');
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('view denial closes the work time picker on $platform', (
      tester,
    ) async {
      final fixture = await _offlineActualReviewFixture();
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      await _openAdHoc(
        tester,
        fixture.open,
        nestedNavigator: true,
        platform: platform,
      );

      await _workTap(
        tester,
        find.widgetWithText(WorkDateRow, 'Actual arrival'),
      );
      final picker = platform == TargetPlatform.android
          ? find.byType(DatePickerDialog)
          : find.byType(CupertinoDatePicker);
      expect(picker, findsOneWidget);

      await fixture.flights.applyProfileFlightViewPermission(allowed: false);
      await tester.pumpAndSettle();
      expect(picker, findsNothing);
      expect(find.text('This flight is no longer available.'), findsOneWidget);
    });
  }

  testWidgets('downloaded Save asks for a new review after a newer download', (
    tester,
  ) async {
    final fixture = await _offlineActualReviewFixture();
    addTearDown(fixture.flights.dispose);
    addTearDown(fixture.queue.dispose);
    fixture.api.failureStatus = 503;
    await _openAdHoc(tester, fixture.open);
    await _workTap(tester, find.text('Review downloaded work'));
    await tester.tap(find.text('Save').hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    fixture.api.failureStatus = null;
    fixture.api.liveRegistration = {
      ..._downloadableActualFlight,
      'rowVersion': 'AAAAAABCAAU=',
    };
    await fixture.flights.detail('fixture-flight');
    await tester.tap(find.text('Save on this device').hitTestable());
    await tester.pumpAndSettle();
    expect(
      find.text(
        'The downloaded flight changed. Reopen this review before saving.',
      ),
      findsOneWidget,
    );
    expect(fixture.queue.creations, isEmpty);
    expect((await fixture.queue.entries()).single.id, 'offline-actuals');
  });

  testWidgets('offline actuals clear the comparison if Refresh is denied', (
    tester,
  ) async {
    final fixture = await _offlineActualReviewFixture();
    addTearDown(fixture.flights.dispose);
    addTearDown(fixture.queue.dispose);
    fixture.api.failureStatus = 503;
    await _openAdHoc(tester, fixture.open);
    expect(find.textContaining('Downloaded arrival'), findsOneWidget);

    fixture.api.failureStatus = 404;
    await tester.tap(find.text('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('This flight is no longer available.'), findsOneWidget);
    expect(find.textContaining('Downloaded arrival'), findsNothing);
    expect(find.textContaining('SAVED-REF'), findsNothing);
    expect(fixture.queue.creations, isEmpty);
    expect((await fixture.queue.entries()).single.id, 'offline-actuals');
  });

  for (final downloaded in [false, true]) {
    testWidgets(
      downloaded
          ? 'downloaded Non-Flight resource review edits the recorded list'
          : 'direct Non-Flight resource review edits the recorded list',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 680);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fixture = _resourceReviewFixture(
          saved: {
            ..._savedToolReview,
            'materials': <WorkJson>[],
            'generalSupports': null,
          },
        );
        addTearDown(fixture.flights.dispose);
        addTearDown(fixture.queue.dispose);
        if (downloaded) {
          await fixture.flights.detail('fixture-flight');
          fixture.api.failureStatus = 503;
        }
        await _openAdHoc(tester, fixture.open, textScale: 1.3);
        if (downloaded) {
          await _workTap(tester, find.text('Review downloaded work'));
        }
        final save = find.widgetWithText(TextButton, 'Save');
        final tools = find.widgetWithText(WorkSection, 'Compare tools');
        final edit = find.descendant(
          of: tools,
          matching: find.text('Edit recorded list'),
        );
        expect(tester.widget<TextButton>(save).onPressed, isNull);
        await _workTap(tester, edit);
        expect(
          find.text(
            downloaded ? 'Last downloaded resources' : 'Recorded resources',
          ),
          findsOneWidget,
        );
        expect(find.text('Saved resources'), findsOneWidget);
        expect(find.text('Quantity · 2'), findsOneWidget);
        expect(find.text('Remarks · Saved note'), findsOneWidget);
        expect(find.text('Remarks · Recorded note'), findsOneWidget);
        expect(tester.widget<TextButton>(save).onPressed, isNull);

        final editor = find.byWidgetPredicate(
          (widget) => widget is WorkResourcesSection && widget.kind == 'tools',
        );
        await _workTap(
          tester,
          find.descendant(of: editor, matching: find.text('Recorded tug')),
        );
        final quantity = find.descendant(
          of: find.widgetWithText(WorkTextRow, 'Quantity'),
          matching: find.byType(EditableText),
        );
        expect(tester.widget<EditableText>(quantity).controller.text, '5');
        await tester.enterText(quantity, '6');
        await tester.tap(find.text('Done').hitTestable());
        await tester.pumpAndSettle();
        final materials = find.widgetWithText(WorkSection, 'Compare materials');
        await _workTap(
          tester,
          find.descendant(
            of: materials,
            matching: find.text('Keep recorded list'),
          ),
        );
        await tester.tap(save);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(fixture.queue.creations, isEmpty);
        final confirm = find.widgetWithText(
          CupertinoDialogAction,
          downloaded ? 'Save on this device' : 'Save reviewed changes',
        );
        await tester.ensureVisible(confirm);
        await tester.pump();
        await tester.tap(confirm.hitTestable());
        await tester.pumpAndSettle();

        final sent = fixture.queue.creations.single;
        expect(sent.ifMatch, '"AAAAAAAAAAM="');
        expect(sent.planning!.keys, ['tools']);
        final [tug, cart] = workRows(sent.planning!['tools']);
        expect(tug['quantity'], '6');
        expect(tug['notes'], 'Recorded note');
        expect(cart, normalizedResource(_newerRecordedTool));
        expect(fixture.queue.replacedReview, 'resource-review');
        expect(fixture.queue.reviewedRecordReplacement, isTrue);
        expect(fixture.api.verifiedActualReads, downloaded ? 1 : 2);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final (condition, changed, notice) in [
    ('the recorded rows are deliberately removed', <String, dynamic>{}, null),
    (
      'the version changes',
      {'rowVersion': 'AAAAAAAAAAU='},
      'The recorded work changed. Reopen this review before saving.',
    ),
    (
      'resource permission is lost',
      {'canSaveFlightResources': false},
      'Your current permissions do not allow this saved change.',
    ),
    (
      'the current list is missing',
      {'tools': null},
      'The recorded work changed. Reopen this review before saving.',
    ),
  ]) {
    testWidgets('resource-only reviewed Save when $condition', (tester) async {
      final fixture = _resourceReviewFixture();
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      await _openAdHoc(tester, fixture.open);
      await _workTap(tester, find.text('Edit recorded list'));
      // Deliberate deletion still submits an explicit empty collection.
      await _workTap(tester, find.byTooltip('Remove Recorded tug'));
      await _workTap(tester, find.byTooltip('Remove Concurrent cart'));
      await tester.tap(find.text('Save').hitTestable());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      fixture.api.liveRegistration = {..._resourceReviewFlight, ...changed};
      await tester.tap(find.text('Save reviewed changes').hitTestable());
      await tester.pumpAndSettle();
      expect(fixture.api.verifiedActualReads, 2);
      if (notice == null) {
        expect(fixture.queue.creations.single.planning, {
          'tools': <WorkJson>[],
        });
        expect(fixture.queue.reviewedRecordReplacement, isTrue);
      } else {
        expect(find.text(notice), findsOneWidget);
        expect(fixture.queue.creations, isEmpty);
        expect((await fixture.queue.entries()).single.id, 'resource-review');
      }
    });
  }

  testWidgets(
    'resource review requires a complete recorded collection online or offline',
    (tester) async {
      final fixture = _resourceReviewFixture();
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      fixture.api.liveRegistration = {
        ..._resourceReviewFlight,
        'tools': [
          _recordedTool,
          {..._newerRecordedTool, 'id': 'tool-row'},
        ],
      };
      await fixture.flights.detail('fixture-flight');
      fixture.api.failureStatus = 503;
      await _openAdHoc(tester, fixture.open);
      expect(find.text('Offline comparison'), findsOneWidget);
      expect(find.text('Review downloaded work'), findsNothing);
      expect(find.text('Compare saved changes'), findsNothing);
      fixture.api.failureStatus = null;
      await _workTap(tester, find.text('Refresh'));
      expect(find.text('Compare saved changes'), findsNothing);
      expect(fixture.queue.creations, isEmpty);
    },
  );

  testWidgets('keeping recorded resources preserves the saved task change', (
    tester,
  ) async {
    const task = {
      'id': 'task-row',
      'taskType': 0,
      'startUtc': '2026-12-10T15:30:00Z',
      'notes': 'Recorded task note',
      'canEdit': true,
      'performers': [
        {
          'id': 'performer-row',
          'staffMemberId': 'fixture-staff',
          'startUtc': '2026-12-10T15:30:00Z',
        },
      ],
      'tools': <WorkJson>[],
      'materials': <WorkJson>[],
      'generalSupports': <WorkJson>[],
      'attachments': <WorkJson>[],
    };
    final proposed = {
      ...workRecordInput(task, task: true),
      'notes': 'Saved task note',
    };
    final fixture = _resourceReviewFixture(
      saved: {
        ..._savedToolReview,
        'taskChanges': [
          {'recordId': 'task-row', 'input': proposed},
        ],
      },
      initial: {
        ..._resourceReviewFlight,
        'canSaveTasks': true,
        'tasks': [task],
      },
    );
    addTearDown(fixture.flights.dispose);
    addTearDown(fixture.queue.dispose);
    await _openAdHoc(tester, fixture.open);
    await _workTap(tester, find.text('Keep recorded list'));
    await tester.tap(find.text('Save').hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('Save reviewed changes').hitTestable());
    await tester.pumpAndSettle();
    final sent = fixture.queue.creations.single;
    expect(sent.ifMatch, '"AAAAAAAAAAM="');
    expect(sent.planning, {
      'taskChanges': [
        {'recordId': 'task-row', 'input': proposed},
      ],
    });
    expect(fixture.api.verifiedActualReads, 2);
  });

  for (final submitted in [false, true]) {
    testWidgets(
      'explicitly empty Non-Flight review ${submitted ? 'holds when the order is submitted before confirmation' : 'can submit a still-unsubmitted work order'}',
      (tester) async {
        final fixture = _resourceReviewFixture(
          saved: submitted ? const {} : const {'tools': null},
          initial: {
            ..._resourceReviewFlight,
            'nonFlightWorkOrderSubmittedAtUtc': null,
            'tools': <WorkJson>[],
            'materials': <WorkJson>[],
            'generalSupports': <WorkJson>[],
          },
        );
        addTearDown(fixture.flights.dispose);
        addTearDown(fixture.queue.dispose);
        await _openAdHoc(tester, fixture.open);
        expect(
          find.text('This save submits the work order without adding entries.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Save').hitTestable());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        if (submitted) fixture.api.liveRegistration = _resourceReviewFlight;
        await tester.tap(find.text('Save reviewed changes').hitTestable());
        await tester.pumpAndSettle();
        expect(fixture.api.verifiedActualReads, 2);
        if (submitted) {
          expect(fixture.queue.creations, isEmpty);
          expect(
            find.text(
              'Your current permissions do not allow this saved change.',
            ),
            findsOneWidget,
          );
        } else {
          expect(fixture.queue.creations.single.planning, isEmpty);
          expect(fixture.queue.reviewedRecordReplacement, isTrue);
        }
      },
    );
  }

  testWidgets('a live station change blocks work opened from cached grants', (
    tester,
  ) async {
    final response = Completer<Object?>();
    final api = _AdHocUiApi()..freshContext = response.future;
    final queue = _AdHocUiQueue(api);
    addTearDown(queue.dispose);
    await _openAdHoc(
      tester,
      (context) => showAdHocWork(context, api: api, queue: queue),
    );
    expect(find.text('ORD'), findsOneWidget);
    expect(find.text('Record actual arrival'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('Choose a customer and enter the flight number, STA and STD.'),
      findsOneWidget,
    );

    response.complete({
      ..._adHocGrants,
      'stationId': 'changed',
      'stationIata': 'MDW',
    });
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Your station or employee details changed. Reopen this form to continue.',
      ),
      findsOneWidget,
    );
    expect(find.text('MDW'), findsNothing);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Save'))
          .onPressed,
      isNull,
    );
    expect(queue.creations, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a new return uses the queued departure time and keeps its dependency',
    (tester) async {
      final queue = _AdHocUiQueue(_ActualReviewCacheApi());
      addTearDown(queue.dispose);
      final flight = _beforeNewReturnFlight;
      final pending = {
        'departure': {..._oldDeparture, 'atd': '2026-12-10T17:30:00Z'},
      };
      queue
        ..retainedActuals = pending
        ..retainedEntry = QueuedOperation(
          id: 'earlier-work',
          flightId: 'fixture-flight',
          label: 'Earlier work',
          method: 'PUT',
          path: '/api/v1/operations/flights/fixture-flight/operations-batch',
          createdAt: DateTime.utc(2026, 12, 10),
          ifMatch: '"AAAAAAAAAAE="',
          actualsReviewBase: _queuedDepartureScope,
        );
      await _openAdHoc(
        tester,
        (context) => showFlightWork(
          context,
          api: queue.api,
          queue: queue,
          flight: flight,
        ),
      );
      await _workTap(tester, find.text('Add return to ramp'));
      await _workTap(tester, find.text('Record actual arrival'));
      tester
          .widget<CupertinoDatePicker>(find.byType(CupertinoDatePicker))
          .onDateTimeChanged(DateTime(2026, 12, 10, 11, 20));
      await _workTap(tester, find.text('Done'));
      await _workTap(tester, find.text('Save'));
      expect(
        find.text('Arrival must follow the flight’s departure.'),
        findsOneWidget,
      );
      expect(queue.creations, isEmpty);

      final arrival = tester.widget<WorkDateRow>(
        find.byType(WorkDateRow).first,
      );
      arrival.onChanged!('2026-12-10T17:45:00Z');
      await tester.pumpAndSettle();
      await _workTap(tester, find.text('Save'));
      expect(queue.capturedReturnPredecessor, 'earlier-work');
      expect(queue.capturedReturnCreation?.lastSequence, 0);
      expect(queue.creations.single.ifMatch, '"AAAAAAAAAAE="');
      expect(
        queue.creations.single.planning?['arrival'],
        containsPair('arrivedAtUtc', '2026-12-10T17:45:00Z'),
      );
    },
  );

  testWidgets('a saved closed return can precede a distinct new occurrence', (
    tester,
  ) async {
    final queue = _AdHocUiQueue(_ActualReviewCacheApi());
    addTearDown(queue.dispose);
    final flight = _beforeNewReturnFlight;
    queue
      ..retainedActuals = {
        'arrival': {'arrivedAtUtc': _pastReturn['arrivedAtUtc']},
        'departure': {'departedAtUtc': _pastReturn['departedAtUtc']},
        'services': <WorkJson>[],
        'tasks': <WorkJson>[],
      }
      ..retainedEntry = QueuedOperation(
        id: 'earlier-return',
        flightId: 'fixture-flight',
        label: 'Earlier return',
        method: 'PUT',
        path:
            '/api/v1/operations/flights/fixture-flight/returns-to-ramp/$_pastReturnId',
        createdAt: DateTime.utc(2026, 12, 10),
        ifMatch: '"AAAAAAAAAAE="',
        returnToRampCreation: ReturnToRampCreation.fromDetail(
          flight,
          _pastReturnId,
        ),
      );
    final projection = await flightWorkProjection(flight, queue);
    expect(flight['lastReturnToRampSequence'], 0);
    expect(projection.flight['lastReturnToRampSequence'], 1);
    expect(projection.waitsForOperationId, 'earlier-return');
    final partial = await flightWorkProjection({
      ...flight,
      'lastReturnToRampSequence': 1,
    }, queue);
    expect(partial.returnTimeline, isNull);
    expect(partial.waitsForOperationId, isNull);

    await _openAdHoc(
      tester,
      (context) =>
          showFlightWork(context, api: queue.api, queue: queue, flight: flight),
    );
    await _workTap(tester, find.text('Add return to ramp'));
    await _workTap(tester, find.text('Record actual arrival'));
    tester
        .widget<CupertinoDatePicker>(find.byType(CupertinoDatePicker))
        .onDateTimeChanged(DateTime(2026, 12, 10, 11, 45));
    await _workTap(tester, find.text('Done'));
    await _workTap(tester, find.text('Save'));
    expect(queue.capturedReturnPredecessor, 'earlier-return');
    expect(queue.capturedReturnCreation?.lastSequence, 1);
    expect(queue.creations.single.path, isNot(contains(_pastReturnId)));
  });

  testWidgets(
    'pending departure cannot supply the recorded departure prerequisite',
    (tester) async {
      final queue = _AdHocUiQueue(_ActualReviewCacheApi());
      addTearDown(queue.dispose);
      final flight = {
        ..._beforeNewReturnFlight,
        'departureSubmissions': <WorkJson>[],
      };
      final pending = {'departure': _oldDeparture};
      queue
        ..retainedActuals = pending
        ..retainedEntry = QueuedOperation(
          id: 'earlier-work',
          flightId: 'fixture-flight',
          label: 'Earlier work',
          method: 'PUT',
          path: '/api/v1/operations/flights/fixture-flight/operations-batch',
          createdAt: DateTime.utc(2026, 12, 10),
          ifMatch: '"AAAAAAAAAAE="',
          actualsReviewBase: _queuedDepartureScope,
        );
      await _openAdHoc(
        tester,
        (context) => showFlightWork(
          context,
          api: queue.api,
          queue: queue,
          flight: flight,
        ),
      );
      expect(find.text('Add return to ramp'), findsNothing);
    },
  );

  testWidgets(
    'arrival editor can restore its recorded aircraft missing from the catalog',
    (tester) async {
      const recorded = 'recorded-aircraft';
      const model = 'McDonnell Douglas MD-11';
      final queue = _AdHocUiQueue(_AdHocUiApi());
      addTearDown(queue.dispose);
      final flight = {
        ..._actualReviewFlight,
        'arrivalSubmissions': [
          {
            ..._oldArrival,
            'id': 'arrival-row',
            'aircraftTypeId': recorded,
            'aircraftTypeModel': model,
            'submittedByEmployee': {'staffMemberId': 'fixture-staff'},
          },
        ],
        'departureSubmissions': <WorkJson>[],
      };
      await _openAdHoc(
        tester,
        (context) => showFlightWork(
          context,
          api: queue.api,
          queue: queue,
          flight: flight,
        ),
      );
      await _workTap(tester, find.text('Update arrival details'));
      final aircraft = find.widgetWithText(WorkOptionRow, 'Aircraft');
      final aircraftLabel = find.descendant(
        of: aircraft,
        matching: find.text('Aircraft'),
      );
      final savedOption = find.byKey(const ValueKey('work-option:$recorded'));
      final activeOption = find.byKey(
        const ValueKey('work-option:fixture-aircraft'),
      );

      expect(tester.widget<WorkOptionRow>(aircraft).selected, recorded);
      await tester.ensureVisible(aircraftLabel);
      await tester.pumpAndSettle();
      await tester.tap(aircraftLabel);
      await tester.pumpAndSettle();
      expect(find.text('Saved aircraft'), findsOneWidget);
      expect(tester.widget<ListTile>(savedOption).selected, isTrue);
      await tester.tap(activeOption);
      await tester.pumpAndSettle();

      final updated = tester.widget<WorkOptionRow>(aircraft);
      expect(updated.selected, 'fixture-aircraft');
      expect(updated.currentName, 'Boeing 737');
      await tester.ensureVisible(aircraftLabel);
      await tester.pumpAndSettle();
      await tester.tap(aircraftLabel);
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(activeOption).selected, isTrue);
      final search = find.descendant(
        of: find.byKey(const ValueKey('work-catalog-search')),
        matching: find.byType(EditableText),
      );
      await tester.enterText(search, 'MD-11');
      await tester.pumpAndSettle();
      expect(activeOption, findsNothing);
      expect(find.text(model), findsOneWidget);
      await tester.tap(savedOption);
      await tester.pumpAndSettle();

      final restored = tester.widget<WorkOptionRow>(aircraft);
      expect(restored.selected, recorded);
      expect(restored.currentName, model);
      expect(tester.takeException(), isNull);
    },
  );

  for (final attempted in [false, true]) {
    testWidgets(
      'saved ordinary work preserves other changes while editing actuals (attempted=$attempted)',
      (tester) async {
        const service = {
          'id': 'recorded-service',
          'serviceId': 'towing',
          'serviceName': 'Recorded towing',
          'startUtc': '2026-12-10T15:20:00Z',
          'endUtc': '2026-12-10T15:25:00Z',
          'performers': <WorkJson>[],
          'attachments': <WorkJson>[],
          'canEdit': true,
          'canDelete': true,
        };
        final task = {
          ..._returnTask,
          'id': 'draft-task-id',
          'startUtc': '2026-12-10T15:25:00Z',
          'endUtc': '2026-12-10T15:40:00Z',
          'performers': [
            {
              'id': 'ramp-performer',
              'staffMemberId': 'fixture-staff',
              'startUtc': '2026-12-10T15:25:00Z',
              'endUtc': '2026-12-10T15:40:00Z',
            },
          ],
          'attachments': [
            {
              'id': 'queued-local-media',
              'kind': 2,
              'fileName': 'saved.pdf',
              'contentType': 'application/pdf',
              'content': 'Zml4dHVyZQ==',
            },
          ],
        };
        final flight = {
          ..._actualReviewFlight,
          'services': [service],
          'tasks': <WorkJson>[],
        };
        final retained = {
          'arrival': {..._oldArrival, 'remarks': 'Saved arrival remarks'},
          'serviceChanges': [
            {'recordId': service['id'], 'input': null},
          ],
          'taskChanges': [
            {
              'recordId': task['id'],
              'input': workRecordInput(
                task,
                task: true,
                preserveAttachments: true,
              ),
            },
          ],
        };
        final queue = _AdHocUiQueue(_ActualReviewCacheApi());
        addTearDown(queue.dispose);
        queue
          ..retainedActuals = retained
          ..retainedEntry = _pendingBatchForEditor(
            flight,
            attempted: attempted,
            actuals: {..._scopeOfBatch(flight), 'arrival': _oldArrival},
            records: queue.captureRecordReviewBase(flight, retained),
          );
        await _openAdHoc(
          tester,
          (context) => showFlightWork(
            context,
            api: queue.api,
            queue: queue,
            flight: flight,
          ),
        );
        final remarks = _pendingReturnRemarks();
        expect(
          tester.widget<TextField>(remarks).controller!.text,
          'Saved arrival remarks',
        );
        if (attempted) {
          expect(
            find.text('Earlier save will retry before these edits'),
            findsOneWidget,
          );
        }
        await tester.ensureVisible(remarks);
        await tester.enterText(remarks, 'Old arrival');
        await tester.pump();
        final removal = find.text(
          'A service is saved for removal.',
          findRichText: true,
        );
        await tester.scrollUntilVisible(
          removal,
          100,
          scrollable: find.byType(Scrollable).first,
        );
        expect(removal, findsOneWidget);
        expect(find.text('Recorded towing'), findsNothing);
        await _workTap(tester, find.text('Save'));
        final (id, revision, desired, actuals, records) =
            queue.batchUpdates.single;
        expect(id, 'pending-batch');
        expect(revision, 4);
        expect(desired['arrival'], _oldArrival);
        expect(desired['serviceChanges'], retained['serviceChanges']);
        expect(desired['taskChanges'], retained['taskChanges']);
        expect(actuals?['arrival'], _oldArrival);
        expect(
          asWorkJson(records?['taskChanges']),
          containsPair('draft-task-id', null),
        );
        expect(queue.creations, isEmpty);
      },
    );
  }

  testWidgets(
    'a frozen pending arrival cannot be removed while its outcome is unknown',
    (tester) async {
      final flight = {
        ..._actualReviewFlight,
        'arrivalSubmissions': <WorkJson>[],
      };
      final queue = _AdHocUiQueue(_ActualReviewCacheApi());
      addTearDown(queue.dispose);
      queue
        ..retainedEntry = _pendingBatchForEditor(
          flight,
          attempted: true,
          actuals: {..._scopeOfBatch(flight), 'arrival': null},
        )
        ..retainedActuals = {
          'arrival': {..._oldArrival}..remove('targetSubmissionId'),
        };
      await _openAdHoc(
        tester,
        (context) => showFlightWork(
          context,
          api: queue.api,
          queue: queue,
          flight: flight,
        ),
      );
      expect(find.text('Remove unsaved arrival'), findsNothing);
      expect(
        tester.widget<TextField>(_pendingReturnRemarks()).controller!.text,
        'Old arrival',
      );
    },
  );

  testWidgets(
    'a saved Non-Flight resource list reopens and keeps sibling intent',
    (tester) async {
      final flight = _resourceReviewFlight;
      final queue = _AdHocUiQueue(_ActualReviewCacheApi());
      addTearDown(queue.dispose);
      const retained = {..._savedToolReview, 'materials': <WorkJson>[]};
      queue
        ..retainedEntry = _pendingBatchForEditor(
          flight,
          records: {
            ..._scopeOfBatch(flight),
            'batchResources': {
              'tools': [
                {..._recordedTool, 'quantity': '8'},
              ],
            },
          },
        )
        ..retainedActuals = retained;
      await _openAdHoc(
        tester,
        (context) => showFlightWork(
          context,
          api: queue.api,
          queue: queue,
          flight: flight,
        ),
      );
      final editor = find.byWidgetPredicate(
        (widget) => widget is WorkResourcesSection && widget.kind == 'tools',
      );
      await _workTap(
        tester,
        find.descendant(of: editor, matching: find.text('Apron tug')),
      );
      final quantity = find.descendant(
        of: find.widgetWithText(WorkTextRow, 'Quantity'),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(quantity).controller.text, '2');
      await tester.enterText(quantity, '6');
      await _workTap(tester, find.text('Done'));
      await _workTap(tester, find.text('Save'));
      final (_, _, desired, _, base) = queue.batchUpdates.single;
      expect(workRows(desired['tools']).single['quantity'], '6');
      expect(desired['materials'], isEmpty);
      expect(desired.containsKey('generalSupports'), isFalse);
      final resources = asWorkJson(base?['batchResources']);
      expect(workRows(resources?['tools']).single['quantity'], '8');
      expect(workRows(resources?['materials']).single['id'], 'material-row');
    },
  );

  testWidgets('removing a staged-only task leaves an empty Flight batch', (
    tester,
  ) async {
    final flight = {
      ..._actualReviewFlight,
      'canSaveTasks': true,
      'tasks': <WorkJson>[],
    };
    final queue = _AdHocUiQueue(_ActualReviewCacheApi());
    addTearDown(queue.dispose);
    final retained = {
      'taskChanges': [
        {
          'recordId': _returnTask['id'],
          'input': workRecordInput(_returnTask, task: true),
        },
      ],
    };
    queue
      ..retainedEntry = _pendingBatchForEditor(
        flight,
        records: queue.captureRecordReviewBase(flight, retained),
      )
      ..retainedActuals = retained;
    await _openAdHoc(
      tester,
      (context) =>
          showFlightWork(context, api: queue.api, queue: queue, flight: flight),
    );
    await _workTap(tester, find.byTooltip('Remove task'));
    await _workTap(tester, find.text('Save'));
    expect(queue.batchUpdates.single.$3, isEmpty);
    expect(queue.creations, isEmpty);
  });

  testWidgets(
    'a pending editor requires the reviewed version before adding another actual',
    (tester) async {
      final flight = _actualReviewFlight;
      final queue = _AdHocUiQueue(_ActualReviewCacheApi());
      addTearDown(queue.dispose);
      queue
        ..retainedEntry = _pendingBatchForEditor(
          {...flight, 'rowVersion': 'AAAAAAAAAAE='},
          attempted: true,
          actuals: {..._queuedDepartureScope, 'arrival': _oldArrival},
        )
        ..retainedActuals = {'arrival': _oldArrival};
      await _openAdHoc(
        tester,
        (context) => showFlightWork(
          context,
          api: queue.api,
          queue: queue,
          flight: flight,
        ),
      );
      await _workTap(tester, find.text('Update departure details'));
      final remarks = find.descendant(
        of: find.widgetWithText(WorkTextRow, 'Departure remarks'),
        matching: find.byType(EditableText),
      );
      await tester.ensureVisible(remarks);
      await tester.enterText(remarks, 'Local departure entry');
      await tester.pump();
      await _workTap(tester, find.text('Save'));
      expect(
        find.text('Sync the earlier save or review it before adding work.'),
        findsOneWidget,
      );
      expect(
        tester.widget<EditableText>(remarks).controller.text,
        'Local departure entry',
      );
      expect(queue.batchUpdates, isEmpty);
    },
  );

  for (final (description, attempted, waiting, expectedStatus) in [
    ('unsent', false, false, 'Saved on this device · awaiting sync'),
    ('waiting', false, true, 'Waiting for earlier work to sync'),
    ('attempted', true, false, 'Earlier save will retry before these edits'),
  ]) {
    testWidgets(
      'reopens the $description saved return without generating a new Save',
      (tester) async {
        final queue = _AdHocUiQueue(_ActualReviewCacheApi());
        addTearDown(queue.dispose);
        final flight = _beforeNewReturnFlight;
        queue
          ..retainedEntry = _pendingReturnForEditor(
            flight,
            attempted: attempted,
            waiting: waiting,
          )
          ..retainedActuals = _savedNewReturn;
        if (waiting) queue.earlierEntries.add(_earlierReturnBatchForEditor());
        await _openAdHoc(
          tester,
          (context) => showFlightWork(
            context,
            api: queue.api,
            queue: queue,
            flight: flight,
          ),
        );
        await _workTap(tester, find.widgetWithText(ListTile, 'Return 1'));
        expect(find.text('Return to ramp'), findsOneWidget);
        expect(find.text(expectedStatus), findsOneWidget);
        final remarks = _pendingReturnRemarks();
        expect(
          tester.widget<TextField>(remarks).controller!.text,
          'Saved new return',
        );
        await tester.ensureVisible(remarks);
        await tester.enterText(remarks, 'Edited pending return');
        await tester.pump();
        await _workTap(tester, find.text('Save'));

        final (id, revision, input, draft) = queue.returnUpdates.single;
        expect(id, 'pending-return');
        expect(revision, 2);
        expect(
          input['arrival'],
          containsPair('remarks', 'Edited pending return'),
        );
        final task = workRows(input['tasks']).single;
        expect(task['recordId'], 'saved-return-task');
        expect(
          workRows(asWorkJson(task['input'])?['attachments']).single,
          containsPair('content', 'Zml4dHVyZQ=='),
        );
        expect(draft.key, contains(_returnReviewId));
        expect(queue.creations, isEmpty);
      },
    );
  }

  testWidgets('a pending return edit does not overwrite a newer revision', (
    tester,
  ) async {
    final queue = _AdHocUiQueue(_ActualReviewCacheApi());
    addTearDown(queue.dispose);
    final flight = _beforeNewReturnFlight;
    queue
      ..retainedEntry = _pendingReturnForEditor(flight, attempted: true)
      ..retainedActuals = _savedNewReturn;
    await _openAdHoc(
      tester,
      (context) =>
          showFlightWork(context, api: queue.api, queue: queue, flight: flight),
    );
    await _workTap(tester, find.widgetWithText(ListTile, 'Return 1'));
    final remarks = _pendingReturnRemarks();
    await tester.ensureVisible(remarks);
    await tester.enterText(remarks, 'Still open in this editor');
    await tester.pump();
    queue.retainedEntry = _pendingReturnForEditor(
      flight,
      attempted: true,
      revision: 3,
    );
    await _workTap(tester, find.text('Save'));
    expect(
      find.text(
        'The saved return changed. Reopen the flight before editing it.',
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<TextField>(remarks).controller!.text,
      'Still open in this editor',
    );
    expect(queue.returnUpdates, isEmpty);
  });

  testWidgets('a saved existing return restores intentional removals', (
    tester,
  ) async {
    final queue = _AdHocUiQueue(_ActualReviewCacheApi());
    addTearDown(queue.dispose);
    final recorded = {
      ..._recordedReturn,
      'isOpen': false,
      'canEdit': true,
      'hasSignature': false,
    };
    final flight = {
      ..._beforeNewReturnFlight,
      'lastReturnToRampSequence': 1,
      'returnToRamps': [recorded],
    };
    queue
      ..retainedEntry = QueuedOperation(
        id: 'pending-return',
        flightId: 'fixture-flight',
        label: 'Return',
        method: 'PUT',
        path: _returnReviewPath,
        createdAt: DateTime.utc(2026, 12, 10),
        ifMatch: '"AAAAAAAAAAE="',
        attempted: true,
        returnToRampReviewBase: queue.captureReturnToRampReviewBase(
          flight,
          _returnReviewId,
        ),
      )
      ..retainedActuals = {
        'arrival': {
          'arrivedAtUtc': recorded['arrivedAtUtc'],
          'remarks': 'Saved reopening',
        },
        'departure': null,
        'services': <WorkJson>[],
        'tasks': <WorkJson>[],
      };
    await _openAdHoc(
      tester,
      (context) =>
          showFlightWork(context, api: queue.api, queue: queue, flight: flight),
    );
    await _workTap(tester, find.widgetWithText(ListTile, 'Return 1'));
    expect(queue.retainedEntry?.returnToRampReviewBase, isNotNull);
    expect(find.text('Return to ramp'), findsOneWidget);
    expect(find.text('Actual departure'), findsNothing);
    expect(find.text('Major task'), findsNothing);
    final remarks = _pendingReturnRemarks();
    await tester.ensureVisible(remarks);
    await tester.enterText(remarks, 'Keep this return open');
    await tester.pump();
    await _workTap(tester, find.text('Save'));
    final (_, _, desired, _) = queue.returnUpdates.single;
    expect(desired['departure'], isNull);
    expect(desired['tasks'], isEmpty);
  });

  testWidgets(
    'a pending closure cannot be reopened across a later saved return',
    (tester) async {
      final queue = _AdHocUiQueue(_ActualReviewCacheApi());
      addTearDown(queue.dispose);
      final flight = _beforeNewReturnFlight;
      final earlier = {..._recordedReturn, 'isOpen': false};
      queue
        ..retainedEntry = _pendingReturnForEditor(flight)
        ..retainedActuals = {
          'arrival': {'arrivedAtUtc': earlier['arrivedAtUtc']},
          'departure': {'departedAtUtc': earlier['departedAtUtc']},
          'services': <WorkJson>[],
          'tasks': [
            {
              'recordId': _returnTask['id'],
              'input': workRecordInput(_returnTask, task: true),
            },
          ],
        }
        ..laterEntries.add(
          QueuedOperation(
            id: 'next-return',
            flightId: 'fixture-flight',
            label: 'Next return',
            method: 'PUT',
            path:
                '/api/v1/operations/flights/fixture-flight/returns-to-ramp/$_pastReturnId',
            createdAt: DateTime.utc(2026, 12, 10),
            ifMatch: '"AAAAAAAAAAE="',
            waitsForOperationId: 'pending-return',
            returnToRampCreation: ReturnToRampCreation.fromDetail({
              ...flight,
              'lastReturnToRampSequence': 1,
              'returnToRamps': [earlier],
            }, _pastReturnId),
          ),
        );
      await _openAdHoc(
        tester,
        (context) => showFlightWork(
          context,
          api: queue.api,
          queue: queue,
          flight: flight,
        ),
      );
      await _workTap(tester, find.widgetWithText(ListTile, 'Return 1'));
      await _workTap(tester, find.text('Remove return departure'));
      await _workTap(tester, find.text('Save'));
      expect(
        find.text('Departure must precede the next return to ramp.'),
        findsOneWidget,
      );
      expect(queue.returnUpdates, isEmpty);
    },
  );

  testWidgets('reviewed Return to Ramp starts from the current occurrence', (
    tester,
  ) async {
    final fixture = _returnReviewFixture();
    addTearDown(fixture.flights.dispose);
    addTearDown(fixture.queue.dispose);
    await _openAdHoc(tester, fixture.open);
    expect(find.text('Compare saved return to ramp'), findsOneWidget);
    expect(find.text('Recorded return'), findsOneWidget);
    expect(find.text('Saved return'), findsOneWidget);
    expect(find.textContaining('Saved arrival remark'), findsOneWidget);
    expect(find.textContaining('Recorded arrival remark'), findsWidgets);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Save'))
          .onPressed,
      isNull,
    );
    await _editReturnArrivalRemarks(tester);
    expect(fixture.queue.creations, isEmpty);
    await tester.tap(find.text('Save reviewed changes').hitTestable());
    await tester.pumpAndSettle();

    final sent = fixture.queue.creations.single;
    expect(sent.path, _returnReviewPath);
    expect(sent.ifMatch, '"AAAAAAAAAAM="');
    expect(fixture.queue.replacedReview, 'return-review');
    expect(fixture.api.verifiedActualReads, 2);
    expect(sent.planning!['arrival'], {
      'arrivedAtUtc': _recordedReturn['arrivedAtUtc'],
      'remarks': 'Manually reviewed arrival',
    });
    expect(sent.planning!['departure'], {
      'departedAtUtc': _recordedReturn['departedAtUtc'],
      'remarks': 'Recorded departure remark',
    });
    expect(sent.planning!['services'], isEmpty);
    final task = workRows(sent.planning!['tasks']).single;
    expect(task['recordId'], _returnTask['id']);
    expect(asWorkJson(task['input'])?['notes'], 'Concurrent task note');
    expect(tester.takeException(), isNull);
  });

  for (final (name, returned) in <(String, Object?)>[
    ('the occurrence is missing', <WorkJson>[]),
    ('the collection is missing', null),
    ('the occurrence ID is duplicated', [_recordedReturn, _recordedReturn]),
    (
      'the current work lists are incomplete',
      [
        {..._recordedReturn, 'tasks': null},
      ],
    ),
  ]) {
    testWidgets('Return to Ramp review stays held when $name', (tester) async {
      final fixture = _returnReviewFixture(
        initial: {..._returnReviewFlight, 'returnToRamps': returned},
      );
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      await _openAdHoc(tester, fixture.open);
      expect(find.text('Compare saved return to ramp'), findsNothing);
      expect(
        find.text(
          'The recorded return could not be verified. Your saved input remains in Sync Hub.',
        ),
        findsOneWidget,
      );
      expect(fixture.queue.creations, isEmpty);
      expect((await fixture.queue.entries()).single.id, 'return-review');
    });
  }

  for (final (name, changed, message) in [
    (
      'the version changed',
      {'rowVersion': 'AAAAAAAAAAU='},
      'The recorded return changed. Reopen this review before saving.',
    ),
    (
      'the employee changed',
      {'currentStaffMemberId': 'different-staff'},
      'The recorded return changed. Reopen this review before saving.',
    ),
    (
      'the target went missing',
      {'returnToRamps': <WorkJson>[]},
      'The recorded return changed. Reopen this review before saving.',
    ),
    (
      'the return became locked',
      {'approvalStatus': 'Approved', 'approvedReturnToRampSequence': 1},
      'Your current flight status does not allow this return-to-ramp change.',
    ),
  ]) {
    testWidgets('reviewed Return to Ramp Save stops when $name', (
      tester,
    ) async {
      final fixture = _returnReviewFixture();
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      await _openAdHoc(tester, fixture.open);
      await _editReturnArrivalRemarks(tester);
      fixture.api.liveRegistration = {..._returnReviewFlight, ...changed};
      await tester.tap(find.text('Save reviewed changes').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      expect(fixture.api.verifiedActualReads, 2);
      expect(fixture.queue.creations, isEmpty);
      expect((await fixture.queue.entries()).single.id, 'return-review');
    });
  }

  testWidgets(
    'cached Return to Ramp review needs original occurrence provenance',
    (tester) async {
      final fixture = _returnReviewFixture();
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      await fixture.flights.detail('fixture-flight');
      fixture.api.failureStatus = 503;
      await _openAdHoc(tester, fixture.open);
      expect(find.text('Compare saved return to ramp'), findsNothing);
      expect(find.textContaining('Saved arrival remark'), findsNothing);
      expect(fixture.queue.creations, isEmpty);
    },
  );

  testWidgets(
    'a downloaded return review saves the exact occurrence and version',
    (tester) async {
      final fixture = _returnReviewFixture(trusted: true);
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      await fixture.flights.detail('fixture-flight');
      fixture.api.failureStatus = 503;
      await _openAdHoc(tester, fixture.open);
      await _workTap(tester, find.text('Review downloaded work'));
      expect(find.text('Last downloaded return'), findsOneWidget);
      await _workTap(tester, find.text('Keep recorded values for conflicts'));
      await _editReturnArrivalRemarks(tester);
      final requests = fixture.api.detailRequests;
      await tester.tap(find.text('Save on this device').hitTestable());
      await tester.pumpAndSettle();
      expect(fixture.api.detailRequests, requests);
      final sent = fixture.queue.creations.single;
      expect(sent.path, _returnReviewPath);
      expect(sent.ifMatch, '"AAAAAAAAAAM="');
      expect(fixture.queue.reviewedActualReplacement, isFalse);
      expect(fixture.queue.replacedReview, 'return-review');
      expect(
        fixture.queue.capturedReturnReviewBase?['staffMemberId'],
        'fixture-staff',
      );
      expect(
        workRows(sent.planning!['tasks']).single['recordId'],
        _returnTask['id'],
      );
      expect(
        sent.planning!['arrival'],
        containsPair('remarks', 'Manually reviewed arrival'),
      );
    },
  );

  testWidgets(
    'return review keeps the recorded close and work when applying saved remarks',
    (tester) async {
      final fixture = _returnReviewFixture(trusted: true);
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      await _openAdHoc(tester, fixture.open);
      final save = find.widgetWithText(TextButton, 'Save');
      expect(tester.widget<TextButton>(save).onPressed, isNull);
      await _workTap(tester, find.text('Use saved values for conflicts'));
      await tester.tap(save.hitTestable());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Save reviewed changes').hitTestable());
      await tester.pumpAndSettle();
      final body = fixture.queue.creations.single.planning!;
      expect(body['arrival'], {
        'arrivedAtUtc': _recordedReturn['arrivedAtUtc'],
        'remarks': 'Saved arrival remark',
      });
      expect(
        body['departure'],
        containsPair('departedAtUtc', _recordedReturn['departedAtUtc']),
      );
      expect(workRows(body['tasks']).single['recordId'], _returnTask['id']);
    },
  );

  for (final waitingReturn in [false, true]) {
    testWidgets(
      waitingReturn
          ? 'an unsent dependent return can review against the fresh timeline'
          : 'new Return to Ramp conflict can recover the same absent occurrence',
      (tester) async {
        final fixture = _newReturnReviewFixture(afterDependency: waitingReturn);
        addTearDown(fixture.flights.dispose);
        addTearDown(fixture.queue.dispose);
        await _openAdHoc(tester, fixture.open);
        expect(find.text('Review saved new return to ramp'), findsOneWidget);
        expect(find.text('Recorded return'), findsNothing);
        expect(find.textContaining('Saved new return'), findsWidgets);

        await tester.tap(find.text('Save').hitTestable());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(fixture.queue.creations, isEmpty);
        await tester.tap(find.text('Save reviewed changes').hitTestable());
        await tester.pumpAndSettle();

        final sent = fixture.queue.creations.single;
        expect(sent.path, _returnReviewPath);
        expect(sent.ifMatch, '"AAAAAAAAAAM="');
        expect(
          fixture.queue.capturedReturnCreation?.occurrenceId,
          _returnReviewId,
        );
        expect(fixture.queue.capturedReturnCreation?.lastSequence, 1);
        expect(fixture.queue.replacedReview, 'return-review');
        expect(fixture.queue.capturedReturnPredecessor, isNull);
        expect(fixture.api.verifiedActualReads, 2);
        expect(sent.planning!['arrival'], _savedNewReturn['arrival']);
        expect(sent.planning!['services'], isEmpty);
        final task = workRows(sent.planning!['tasks']).single;
        expect(task['recordId'], 'saved-return-task');
        final input = asWorkJson(task['input'])!;
        expect(input['notes'], 'Saved work note');
        expect(
          workRows(input['attachments']).single,
          containsPair('content', 'Zml4dHVyZQ=='),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final (name, changed) in [
    (
      'the ID is already recorded',
      {
        'returnToRamps': [_recordedReturn],
      },
    ),
    ('the latest return is missing', {'returnToRamps': <WorkJson>[]}),
    ('another employee is linked', {'currentStaffMemberId': 'other-staff'}),
    ('the actor loses add permission', {'canSaveReturnsToRamp': false}),
  ]) {
    testWidgets('new Return to Ramp recovery remains held when $name', (
      tester,
    ) async {
      final fixture = _newReturnReviewFixture(
        initial: {..._newReturnReviewFlight, ...changed},
      );
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      await _openAdHoc(tester, fixture.open);
      expect(find.text('Review saved new return to ramp'), findsNothing);
      expect(find.text('Compare saved return to ramp'), findsNothing);
      expect(
        find.text(
          'This new return could not be verified for submission. Its input remains in Sync Hub.',
        ),
        findsOneWidget,
      );
      expect(fixture.queue.creations, isEmpty);
    });
  }

  testWidgets(
    'an unsent dependent return stays visible offline and needs a fresh review',
    (tester) async {
      final fixture = _newReturnReviewFixture(afterDependency: true);
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      await fixture.flights.detail('fixture-flight');
      fixture.api.failureStatus = 503;
      await _openAdHoc(tester, fixture.open);
      expect(find.text('Offline comparison'), findsOneWidget);
      expect(find.textContaining('Saved new return'), findsOneWidget);
      expect(find.text('Review downloaded work'), findsNothing);
      expect(fixture.queue.creations, isEmpty);

      fixture.api.failureStatus = null;
      await _workTap(tester, find.text('Refresh'));
      expect(find.text('Review saved new return to ramp'), findsOneWidget);
    },
  );

  testWidgets(
    'new Return to Ramp recovery rechecks if a return opens before confirmation',
    (tester) async {
      final fixture = _newReturnReviewFixture();
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      await _openAdHoc(tester, fixture.open);
      await tester.tap(find.text('Save').hitTestable());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      fixture.api.liveRegistration = {
        ..._newReturnReviewFlight,
        'returnToRamps': [
          {..._pastReturn, 'isOpen': true, 'departedAtUtc': null},
        ],
      };
      await tester.tap(find.text('Save reviewed changes').hitTestable());
      await tester.pumpAndSettle();
      expect(
        find.text(
          'The return-to-ramp timeline or access changed. Reopen this review before saving.',
        ),
        findsOneWidget,
      );
      expect(fixture.queue.creations, isEmpty);
      expect(
        (await fixture.queue.entries()).single.returnToRampCreation,
        isNotNull,
      );
    },
  );

  testWidgets(
    'new Return to Ramp recovery validates the latest departure boundary',
    (tester) async {
      final fixture = _newReturnReviewFixture(
        initial: {
          ..._newReturnReviewFlight,
          'returnToRamps': [
            {..._pastReturn, 'departedAtUtc': '2026-12-10T17:46:00Z'},
          ],
        },
      );
      addTearDown(fixture.flights.dispose);
      addTearDown(fixture.queue.dispose);
      await _openAdHoc(tester, fixture.open);
      expect(find.text('Review saved new return to ramp'), findsOneWidget);
      await tester.tap(find.text('Save').hitTestable());
      await tester.pumpAndSettle();
      expect(
        find.text('Arrival must follow all earlier returns to ramp.'),
        findsOneWidget,
      );
      expect(find.text('Save reviewed changes'), findsNothing);
      expect(fixture.queue.creations, isEmpty);
    },
  );

  testWidgets('new Return to Ramp recovery rechecks the saved service grant', (
    tester,
  ) async {
    const service = {
      'recordId': 'saved-service',
      'input': {
        'serviceId': 'allowed-service',
        'startUtc': '2026-12-10T17:50:00Z',
        'performers': [
          {
            'id': 'service-performer',
            'staffMemberId': 'fixture-staff',
            'startUtc': '2026-12-10T17:50:00Z',
          },
        ],
        'attachments': <WorkJson>[],
      },
    };
    final fixture = _newReturnReviewFixture(
      initial: {
        ..._newReturnReviewFlight,
        'allowedServiceIds': ['allowed-service'],
      },
      saved: {
        ..._savedNewReturn,
        'services': [service],
      },
    );
    addTearDown(fixture.flights.dispose);
    addTearDown(fixture.queue.dispose);
    await _openAdHoc(tester, fixture.open);
    await tester.tap(find.text('Save').hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    fixture.api.liveRegistration = {
      ..._newReturnReviewFlight,
      'allowedServiceIds': <String>[],
    };
    await tester.tap(find.text('Save reviewed changes').hitTestable());
    await tester.pumpAndSettle();
    expect(
      find.text(
        'A saved service is no longer allowed for this return to ramp.',
      ),
      findsOneWidget,
    );
    expect(fixture.queue.creations, isEmpty);
    expect(fixture.api.verifiedActualReads, 2);
  });

  testWidgets('work editor requests a recorded signature by report timestamp', (
    tester,
  ) async {
    const updatedAt = '2026-12-10T15:06:00.000Z';
    final requests = <Uri>[];
    final session = await _signedInFixture(
      reply: (request) {
        requests.add(request.url);
        return http.Response('', 204);
      },
    );
    final api = OperationsApi(session);
    final queue = _EmptyWorkQueue(api);
    addTearDown(queue.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showFlightWork(
                context,
                api: api,
                queue: queue,
                flight: const {
                  'id': 'fixture-flight',
                  'flightNumber': 'NG201',
                  'stationTimeZoneId': 'America/Chicago',
                  'rowVersion': 'AAAAAABCAAE=',
                  'canSaveServices': true,
                  'departureSubmissions': [
                    {
                      'id': 'recorded-departure',
                      'atd': '2026-12-10T15:03:00.000Z',
                      'updatedAtUtc': updatedAt,
                      'createdAtUtc': '2026-12-10T15:04:00.000Z',
                      'signatureVersion': 'opaque-signature-version',
                      'hasSignature': true,
                    },
                  ],
                },
              ),
              child: const Text('Open flight work'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open flight work'));
    await tester.pumpAndSettle();

    expect(
      requests.single.path,
      '/api/v1/operations/flights/mobile/fixture-flight/departure-signatures/recorded-departure',
    );
    expect(requests.single.queryParameters, {'expectedUpdatedAt': updatedAt});
    expect(tester.takeException(), isNull);
  });

  testWidgets('a compact Arabic form renders the grouped resource error', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: const [Locale('ar')],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: WorkFormScaffold(
          title: 'Flight operations',
          onSubmit: null,
          body: WorkFormBody(
            error: 'Tools: Choose a resource.',
            children: [
              WorkSection(
                'Tools',
                children: [WorkTextRow(label: 'Remarks', onChanged: (_) {})],
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final notice = find.text('الأدوات · اختر موردًا.');
    expect(notice, findsOneWidget);
    expect(Directionality.of(tester.element(notice)), TextDirection.rtl);
    expect(find.text('ملاحظات'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

const _recordedTool = {
  'id': 'tool-row',
  'resourceId': 'fixture-tool',
  'name': 'Recorded tug',
  'calculationType': 0,
  'quantity': 5,
  'notes': 'Recorded note',
};
const _newerRecordedTool = {
  'id': 'cart-row',
  'resourceId': 'cart-catalog',
  'name': 'Concurrent cart',
  'calculationType': 0,
  'quantity': '8',
};
const _savedToolReview = {
  'tools': [
    {
      'id': 'tool-row',
      'resourceId': 'fixture-tool',
      'quantity': '2',
      'notes': 'Saved note',
    },
  ],
};
const _resourceReviewFlight = {
  ..._adHocGrants,
  'id': 'fixture-flight',
  'isFlight': false,
  'rowVersion': 'AAAAAAAAAAM=',
  'customerName': 'Non-Flight work',
  'nonFlightWorkOrderSubmittedAtUtc': '2026-12-10T16:30:00Z',
  'tools': [_recordedTool, _newerRecordedTool],
  'materials': [
    {
      'id': 'material-row',
      'resourceId': 'material-catalog',
      'name': 'Recorded material',
      'calculationType': 0,
      'quantity': '4',
    },
  ],
  'generalSupports': [
    {
      'id': 'support-row',
      'resourceId': 'support-catalog',
      'name': 'Recorded support',
      'calculationType': 0,
      'quantity': '3',
    },
  ],
};

({
  _ActualReviewCacheApi api,
  FlightsRepository flights,
  _AdHocUiQueue queue,
  Future<void> Function(BuildContext) open,
})
_resourceReviewFixture({
  WorkJson saved = _savedToolReview,
  WorkJson initial = _resourceReviewFlight,
}) {
  final api = _ActualReviewCacheApi()..liveRegistration = initial;
  final flights = FlightsRepository(
    api,
    now: () => DateTime.utc(2026, 12, 10, 18),
  );
  final queue = _AdHocUiQueue(api)..retainedActuals = saved;
  final entry = QueuedOperation(
    id: 'resource-review',
    flightId: 'fixture-flight',
    label: 'Non-Flight resources',
    method: 'PUT',
    path: '/api/v1/operations/flights/fixture-flight/operations-batch',
    createdAt: DateTime.utc(2026, 12, 10),
    state: QueuedOperationState.review,
    recordReviewBase: queue.captureRecordReviewBase(initial, saved),
  );
  queue.retainedEntry = entry;
  return (
    api: api,
    flights: flights,
    queue: queue,
    open: (context) => reviewFlightWork(
      context,
      api: api,
      queue: queue,
      entry: entry,
      flights: flights,
    ),
  );
}

final _downloadableActualFlight = {
  ..._actualReviewFlight,
  'scheduledArrivalUtc': '2026-12-10T14:30:00Z',
  'scheduledDepartureUtc': '2026-12-10T16:30:00Z',
};

const _returnReviewId = 'e111ad12-84c4-4a91-8367-2c9b36c1f6aa';
const _returnReviewPath =
    '/api/v1/operations/flights/fixture-flight/returns-to-ramp/$_returnReviewId';
const _returnTask = {
  'id': 'task-row',
  'taskType': 0,
  'startUtc': '2026-12-10T17:10:00Z',
  'endUtc': '2026-12-10T17:20:00Z',
  'notes': 'Concurrent task note',
  'performers': [
    {
      'id': 'staff-row',
      'staffMemberId': 'fixture-staff',
      'startUtc': '2026-12-10T17:10:00Z',
      'endUtc': '2026-12-10T17:20:00Z',
    },
  ],
  'attachments': <WorkJson>[],
  'tools': <WorkJson>[],
  'materials': <WorkJson>[],
  'generalSupports': <WorkJson>[],
};
const _recordedReturn = {
  'id': _returnReviewId,
  'sequence': 1,
  'isOpen': false,
  'canEdit': true,
  'arrivedAtUtc': '2026-12-10T17:05:00Z',
  'arrivalRemarks': 'Recorded arrival remark',
  'departedAtUtc': '2026-12-10T17:25:00Z',
  'departureRemarks': 'Recorded departure remark',
  'services': <WorkJson>[],
  'tasks': [_returnTask],
};
final _returnReviewFlight = {
  ..._downloadableActualFlight,
  'canSaveReturnsToRamp': true,
  'returnToRamps': [_recordedReturn],
};

({
  _ActualReviewCacheApi api,
  FlightsRepository flights,
  _AdHocUiQueue queue,
  Future<void> Function(BuildContext) open,
})
_returnReviewFixture({
  WorkJson? initial,
  WorkJson? saved,
  ReturnToRampCreation? creation,
  bool trusted = false,
  bool afterDependency = false,
}) {
  final api = _ActualReviewCacheApi()
    ..liveRegistration = initial ?? _returnReviewFlight;
  final flights = FlightsRepository(
    api,
    now: () => DateTime.utc(2026, 12, 10, 18),
  );
  final queue = _AdHocUiQueue(api);
  final entry = QueuedOperation(
    id: 'return-review',
    flightId: 'fixture-flight',
    label: 'Return to ramp',
    method: 'PUT',
    path: _returnReviewPath,
    createdAt: DateTime.utc(2026, 12, 10),
    state: QueuedOperationState.review,
    attempted: !afterDependency,
    requiresReturnTimelineCheck: afterDependency,
    returnToRampCreation: creation,
    returnToRampReviewBase: trusted
        ? queue.captureReturnToRampReviewBase({
            ..._returnReviewFlight,
            'rowVersion': 'AAAAAAAAAAI=',
            'returnToRamps': [
              {
                ..._recordedReturn,
                'arrivedAtUtc': '2026-12-10T17:00:00Z',
                'arrivalRemarks': 'Arrival before the local edit',
                'departureRemarks': null,
                'departedAtUtc': null,
                'isOpen': true,
                'tasks': <WorkJson>[],
              },
            ],
          }, _returnReviewId)
        : null,
  );
  queue
    ..retainedEntry = entry
    ..retainedActuals =
        saved ??
        {
          'arrival': {
            'arrivedAtUtc': '2026-12-10T17:00:00Z',
            'remarks': 'Saved arrival remark',
          },
          'services': <WorkJson>[],
          'tasks': <WorkJson>[],
        };
  return (
    api: api,
    flights: flights,
    queue: queue,
    open: (context) => reviewFlightWork(
      context,
      api: api,
      queue: queue,
      entry: entry,
      flights: flights,
    ),
  );
}

const _pastReturnId = 'b733dd5f-577b-4a74-a945-cc0a07010622';
QueuedOperation _pendingReturnForEditor(
  WorkJson flight, {
  bool attempted = false,
  bool waiting = false,
  int revision = 2,
}) => QueuedOperation(
  id: 'pending-return',
  flightId: 'fixture-flight',
  label: 'Earlier return',
  method: 'PUT',
  path: _returnReviewPath,
  createdAt: DateTime.utc(2026, 12, 10),
  ifMatch: '"AAAAAAAAAAE="',
  attempted: attempted,
  returnRevision: revision,
  waitsForOperationId: waiting ? 'earlier-return-batch' : null,
  requiresReturnTimelineCheck: waiting,
  returnToRampCreation: ReturnToRampCreation.fromDetail(
    flight,
    _returnReviewId,
  ),
);

QueuedOperation _earlierReturnBatchForEditor() => QueuedOperation(
  id: 'earlier-return-batch',
  flightId: 'fixture-flight',
  label: 'Earlier work',
  method: 'PUT',
  path: '/api/v1/operations/flights/fixture-flight/operations-batch',
  createdAt: DateTime.utc(2026, 12, 10),
  ifMatch: '"AAAAAAAAAAE="',
  actualsReviewBase: _queuedDepartureScope,
);

Finder _pendingReturnRemarks() => find.descendant(
  of: find.widgetWithText(WorkTextRow, 'Arrival remarks'),
  matching: find.byType(TextField),
);

final _pastReturn = {..._recordedReturn, 'id': _pastReturnId};
final _beforeNewReturnFlight = {
  ..._returnReviewFlight,
  'rowVersion': 'AAAAAAAAAAE=',
  'hasCancellationSubmission': false,
  'returnToRamps': <WorkJson>[],
  'lastReturnToRampSequence': 0,
};
final _newReturnReviewFlight = {
  ..._beforeNewReturnFlight,
  'rowVersion': 'AAAAAAAAAAM=',
  'returnToRamps': [_pastReturn],
  'lastReturnToRampSequence': 1,
};
const _savedNewReturn = {
  'arrival': {
    'arrivedAtUtc': '2026-12-10T17:45:00Z',
    'remarks': 'Saved new return',
  },
  'services': <WorkJson>[],
  'tasks': [
    {
      'recordId': 'saved-return-task',
      'input': {
        'taskType': 0,
        'startUtc': '2026-12-10T17:50:00Z',
        'notes': 'Saved work note',
        'performers': [
          {
            'id': 'saved-performer',
            'staffMemberId': 'fixture-staff',
            'startUtc': '2026-12-10T17:50:00Z',
          },
        ],
        'tools': <WorkJson>[],
        'materials': <WorkJson>[],
        'generalSupports': <WorkJson>[],
        'attachments': [
          {
            'id': 'saved-file',
            'kind': 1,
            'fileName': 'saved.pdf',
            'contentType': 'application/pdf',
            'content': 'Zml4dHVyZQ==',
          },
        ],
      },
    },
  ],
};

({
  _ActualReviewCacheApi api,
  FlightsRepository flights,
  _AdHocUiQueue queue,
  Future<void> Function(BuildContext) open,
})
_newReturnReviewFixture({
  WorkJson? initial,
  WorkJson? saved,
  bool afterDependency = false,
}) => _returnReviewFixture(
  initial: initial ?? _newReturnReviewFlight,
  saved: saved ?? _savedNewReturn,
  afterDependency: afterDependency,
  creation: ReturnToRampCreation.fromDetail(
    _beforeNewReturnFlight,
    _returnReviewId,
  )!,
);

Future<void> _editReturnArrivalRemarks(WidgetTester tester) async {
  await _workTap(tester, find.text('Update arrival details'));
  final remark = find.descendant(
    of: find.widgetWithText(WorkTextRow, 'Arrival remarks'),
    matching: find.byType(EditableText),
  );
  expect(
    tester.widget<EditableText>(remark).controller.text,
    'Recorded arrival remark',
  );
  await tester.enterText(remark, 'Manually reviewed arrival');
  await tester.pump();
  await tester.tap(find.text('Save').hitTestable());
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

Future<
  ({
    _ActualReviewCacheApi api,
    FlightsRepository flights,
    _AdHocUiQueue queue,
    Future<void> Function(BuildContext) open,
  })
>
_offlineActualReviewFixture({
  bool hasDownload = true,
  bool legacy = false,
  String staff = 'fixture-staff',
}) async {
  final entry = QueuedOperation(
    id: 'offline-actuals',
    flightId: 'fixture-flight',
    label: 'Flight actuals',
    method: 'PUT',
    path: '/api/v1/operations/flights/fixture-flight/operations-batch',
    createdAt: DateTime.utc(2026, 12, 10),
    state: QueuedOperationState.review,
    actualsReviewBase: legacy
        ? null
        : {
            'flightId': 'fixture-flight',
            'stationId': 'fixture-station',
            'staffMemberId': staff,
            'rowVersion': 'AAAAAABCAAE=',
            'arrival': _oldArrival,
            'departure': _oldDeparture,
          },
  );
  final api = _ActualReviewCacheApi();
  final flights = FlightsRepository(
    api,
    now: () => DateTime.utc(2026, 12, 10, 18),
  );
  if (hasDownload) {
    await flights.detail('fixture-flight');
  }
  final queue = _AdHocUiQueue(api)
    ..retainedEntry = entry
    ..retainedActuals = {
      'arrival': {..._oldArrival, 'customerWorkReferenceNumber': 'SAVED-REF'},
      'departure': {..._oldDeparture, 'remarks': 'Saved departure'},
    };
  return (
    api: api,
    queue: queue,
    flights: flights,
    open: (context) => reviewFlightWork(
      context,
      api: api,
      queue: queue,
      entry: entry,
      flights: flights,
    ),
  );
}

class _ActualReviewCacheApi extends _AdHocUiApi {
  _ActualReviewCacheApi() {
    liveRegistration = {
      ..._downloadableActualFlight,
      'arrivalSubmissions': [
        {
          ...workRows(_downloadableActualFlight['arrivalSubmissions']).single,
          'remarks': 'Downloaded arrival',
        },
      ],
    };
  }

  int? failureStatus;
  int detailRequests = 0;
  final _cache = <String, Object?>{
    'flights-scope:1': {
      'stationId': 'fixture-station',
      'generation': 'station-scope',
      'asOfUtc': '2026-12-10T18:00:00Z',
    },
  };

  @override
  Future<CachedResponse?> cached(String key) async => _cache.containsKey(key)
      ? CachedResponse(_cache[key], DateTime.utc(2026, 12, 10, 18))
      : super.cached(key);

  @override
  Future<Object?> read(String path, {Map<String, String>? query}) async {
    if (path == '$flightsPath/fixture-flight') {
      detailRequests++;
      if (failureStatus != null) {
        throw OperationsException(
          'Flight request failed.',
          statusCode: failureStatus,
        );
      }
    }
    return super.read(path, query: query);
  }

  @override
  Future<void> cache(String key, Object? value) async => _cache[key] = value;

  @override
  Future<void> removeCached(String key) async => _cache.remove(key);
}

Future<void> _openAdHoc(
  WidgetTester tester,
  Future<void> Function(BuildContext) open, {
  Locale? locale,
  double? textScale,
  TargetPlatform platform = TargetPlatform.iOS,
  bool nestedNavigator = false,
}) async {
  final home = Builder(
    builder: (context) => Scaffold(
      body: TextButton(
        onPressed: () => open(context),
        child: const Text('Open AdHoc editor'),
      ),
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: platform),
      locale: locale,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en'), Locale('ar')],
      builder: textScale == null
          ? null
          : (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
      home: nestedNavigator
          ? Navigator(
              onGenerateRoute: (_) =>
                  MaterialPageRoute<void>(builder: (_) => home),
            )
          : home,
    ),
  );
  await tester.tap(find.text('Open AdHoc editor'));
  await tester.pumpAndSettle();
}

Future<void> _chooseAdHocCustomer(WidgetTester tester) async {
  await tester.tap(find.text('Customer'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Ramp Airlines'));
  await tester.pumpAndSettle();
}

Future<void> _openPendingAdHoc(
  WidgetTester tester,
  _AdHocUiApi api,
  _AdHocUiQueue queue, {
  WorkJson flight = _pendingAdHocFlight,
}) => _openAdHoc(
  tester,
  (context) => showPendingAdHocWork(
    context,
    api: api,
    queue: queue,
    entry: queue.retainedEntry!,
    flight: flight,
  ),
);

Finder _workInput(String label) => find.descendant(
  of: find.widgetWithText(WorkTextRow, label),
  matching: find.byType(EditableText),
);

Future<void> _enterWorkText(
  WidgetTester tester,
  String label,
  String value,
) async {
  await tester.enterText(_workInput(label), value);
  await tester.pumpAndSettle();
}

Future<void> _workTap(WidgetTester tester, Finder control) async {
  await tester.scrollUntilVisible(
    control.hitTestable(),
    160,
    scrollable: find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.tap(control.hitTestable());
  await tester.pumpAndSettle();
}

const _adHocGrants = {
  'stationId': 'fixture-station',
  'stationIata': 'ORD',
  'stationTimeZoneId': 'America/Chicago',
  'currentStaffMemberId': 'fixture-staff',
  'canCreate': true,
  'canSaveArrival': true,
  'canSaveDeparture': true,
  'canSaveFlightResources': true,
  'canSaveTasks': false,
  'canSaveServices': false,
  'allowedServiceIds': <String>[],
};

const _pendingPlanning = {'customerId': 'fixture-customer', 'isFlight': false};
const _pendingAdHocFlight = {
  ..._adHocGrants,
  ..._pendingPlanning,
  'id': 'fixture-flight',
  'customerName': 'Ramp Airlines',
};
const _pendingRegistration = {
  ..._pendingAdHocFlight,
  'isAdHocFlight': true,
  'createdByUserId': 'fixture-owner',
  'canEditFlightDetails': true,
  'rowVersion': 'AAAAAABCAAE=',
};
const _oldArrival = {
  'ata': '2026-12-10T15:00:00Z',
  'aircraftTypeId': 'fixture-aircraft',
  'aircraftTailNumber': 'N100',
  'customerWorkReferenceNumber': 'OLD',
  'remarks': 'Old arrival',
  'targetSubmissionId': 'arrival-row',
};
const _oldDeparture = {
  'atd': '2026-12-10T16:00:00Z',
  'remarks': 'Old departure',
  'targetSubmissionId': 'departure-row',
};
const _queuedDepartureScope = {
  'flightId': 'fixture-flight',
  'stationId': 'fixture-station',
  'staffMemberId': 'fixture-staff',
  'rowVersion': 'AAAAAAAAAAE=',
};

WorkJson _scopeOfBatch(WorkJson flight) => {
  'flightId': flight['id'],
  'stationId': flight['stationId'],
  'staffMemberId': flight['currentStaffMemberId'],
  'rowVersion': flight['rowVersion'],
};

QueuedOperation _pendingBatchForEditor(
  WorkJson flight, {
  bool attempted = false,
  WorkJson? actuals,
  WorkJson? records,
}) => QueuedOperation(
  id: 'pending-batch',
  flightId: 'fixture-flight',
  label: 'Pending work',
  method: 'PUT',
  path: '/api/v1/operations/flights/fixture-flight/operations-batch',
  createdAt: DateTime.utc(2026, 12, 10),
  ifMatch: '"${flight['rowVersion']}"',
  attempted: attempted,
  batchRevision: 4,
  batchIsFlight: flight['isFlight'] != false,
  actualsReviewBase: actuals,
  recordReviewBase: records,
);
final _actualReviewFlight = {
  ..._adHocGrants,
  'id': 'fixture-flight',
  'isFlight': true,
  'rowVersion': 'AAAAAAAAAAM=',
  'flightNumber': 'NG552',
  'arrivalSubmissions': [
    {
      ..._oldArrival,
      'id': 'arrival-row',
      'ata': '2026-12-10T15:15:00Z',
      'aircraftTailNumber': 'N200',
      'customerWorkReferenceNumber': 'CURRENT',
      'remarks': 'Current arrival',
      'submittedByEmployee': {'staffMemberId': 'fixture-staff'},
    },
  ],
  'departureSubmissions': [
    {
      ..._oldDeparture,
      'id': 'departure-row',
      'atd': '2026-12-10T16:15:00Z',
      'remarks': 'Current departure',
      'hasSignature': true,
      'submittedByEmployee': {'staffMemberId': 'fixture-staff'},
    },
  ],
  'cancellationSubmissions': <WorkJson>[],
};
const _pendingTool = {
  'tools': [
    {'id': 'saved-tool', 'resourceId': 'fixture-tool', 'quantity': '2'},
  ],
};

QueuedOperation _pendingAdHoc({
  bool attempted = false,
  bool hasWork = false,
  bool registered = false,
  bool amended = false,
  bool correction = false,
  QueuedOperationState state = QueuedOperationState.pending,
}) => QueuedOperation(
  id: 'pending-creation',
  flightId: 'fixture-flight',
  expectedStationId: _adHocGrants['stationId'] as String,
  label: 'Ramp Airlines',
  method: 'PUT',
  path: registered
      ? '/api/v1/operations/flights/fixture-flight/operations-batch'
      : correction
      ? '/api/v1/operations/flights/mobile/adhoc/fixture-flight/details'
      : '/api/v1/operations/flights/mobile/adhoc/fixture-flight',
  attempted: attempted,
  state: state,
  hasAdHocWork: hasWork,
  adHocRevision: 4,
  adHocAmendmentAlternate: amended ? false : null,
  createdAt: DateTime.utc(2026, 12, 10),
);

class _AdHocUiApi extends Fake implements OperationsApi {
  Future<Object?> freshContext = Future.value(_adHocGrants);
  bool registrationUnavailable = false;
  WorkJson liveRegistration = _pendingRegistration;
  int verifiedActualReads = 0;
  List<WorkJson>? staffOptions;
  Map<String, Object> reviewCatalogs = const {};

  @override
  bool get isActive => true;

  @override
  String get subject => 'fixture-owner';

  @override
  void requireActive() {}

  @override
  Future<CachedResponse?> cached(String key) async => switch (key) {
    adHocContextPath => CachedResponse(
      _adHocGrants,
      DateTime.utc(2026, 12, 10),
    ),
    'catalog:tools' => CachedResponse([
      {'id': 'fixture-tool', 'name': 'Apron tug'},
    ], DateTime.utc(2026, 12, 10)),
    _ when reviewCatalogs[key] != null => CachedResponse(
      reviewCatalogs[key]!,
      DateTime.utc(2026, 12, 10),
    ),
    _ => null,
  };

  @override
  Future<void> cache(String key, Object? value) async {}

  @override
  Future<Object?> read(String path, {Map<String, String>? query}) async {
    if (path == adHocContextPath) return freshContext;
    expect(path, '/api/v1/operations/flights/mobile/fixture-flight');
    if (registrationUnavailable) throw const OperationsException('Offline');
    verifiedActualReads++;
    return liveRegistration;
  }

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
  }) => read(path, query: query);

  @override
  Future<http.Response> send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
    Map<String, String> headers = const {},
  }) async {
    if (path == '/api/v1/masterdata/staff-members/options' &&
        staffOptions != null) {
      expect(query, {'currentStationOnly': 'true'});
      return http.Response.bytes(
        utf8.encode(jsonEncode(staffOptions)),
        200,
        headers: {'x-staff-station-id': 'fixture-station'},
      );
    }
    final options = switch (path) {
      '/api/v1/masterdata/customers/options' => [
        {'id': 'fixture-customer', 'name': 'Ramp Airlines'},
      ],
      '/api/v1/masterdata/aircraft-types/options' => [
        {'id': 'fixture-aircraft', 'manufacturer': 'Boeing', 'model': '737'},
      ],
      _ => throw StateError('Unexpected catalog request $path'),
    };
    return http.Response(jsonEncode(options), 200);
  }
}

class _AdHocUiQueue extends OperationsQueue {
  _AdHocUiQueue(super.api) : super(autoSynchronize: false);

  final creations =
      <
        ({
          String path,
          String? flight,
          String? expectedStation,
          String? ifMatch,
          WorkJson? planning,
          Map<String, Object?>? work,
        })
      >[];
  final updates =
      <
        ({
          String id,
          int revision,
          Map<String, Object?>? planning,
          Map<String, Object?>? work,
          OperationDraftUpdate? draft,
          bool clear,
        })
      >[];
  QueuedOperation? retainedEntry;
  final earlierEntries = <QueuedOperation>[];
  final laterEntries = <QueuedOperation>[];
  final returnUpdates = <(String, int, WorkJson, OperationDraftUpdate)>[];
  final batchUpdates = <(String, int, WorkJson, WorkJson?, WorkJson?)>[];
  WorkJson retainedPlanning = _pendingPlanning;
  WorkJson? retainedWork;
  WorkJson? retainedActuals;
  WorkJson? capturedActualsBase;
  WorkJson? capturedAdHocPlanningBaseline;
  ReturnToRampCreation? capturedReturnCreation;
  WorkJson? capturedReturnReviewBase;
  String? capturedReturnPredecessor;
  String? replacedReview;
  bool reviewedRecordReplacement = false;
  bool reviewedActualReplacement = false;
  WorkJson? registration;
  Object? retainedDraft;
  OperationsException? updateFailure;
  AdHocPlanningReview? planningReview;
  final resumedPlanning = <(String, int, String)>[];
  Map<AdHocPlanningField, bool>? resumedPlanningChoices;

  @override
  Future<List<QueuedOperation>> entries() async => [
    ...earlierEntries,
    ?retainedEntry,
    ...laterEntries,
  ];

  @override
  Future<Object?> bodyFor(String id) async => switch (id) {
    'earlier-return-batch' => {'departure': _oldDeparture},
    'next-return' => _savedNewReturn,
    _ => retainedActuals,
  };

  @override
  Future<({QueuedOperation entry, WorkJson desired, Object? draft})?>
  pendingReturnFor(String id) async {
    final entry = retainedEntry;
    final desired = retainedActuals;
    if (entry == null || entry.id != id || desired == null) return null;
    return (entry: entry, desired: desired, draft: retainedDraft);
  }

  @override
  Future<void> updatePendingReturn(
    String id, {
    required int expectedRevision,
    required WorkJson desired,
    required OperationDraftUpdate draft,
  }) async {
    returnUpdates.add((id, expectedRevision, desired, draft));
  }

  @override
  Future<({QueuedOperation entry, WorkJson desired, Object? draft})?>
  pendingBatchFor(String id) => pendingReturnFor(id);

  @override
  Future<void> updatePendingBatch(
    String id, {
    required int expectedRevision,
    required WorkJson desired,
    required OperationDraftUpdate draft,
    WorkJson? actualsReviewBase,
    WorkJson? recordReviewBase,
  }) async {
    batchUpdates.add((
      id,
      expectedRevision,
      desired,
      actualsReviewBase,
      recordReviewBase,
    ));
  }

  @override
  Future<void> enqueue({
    required String id,
    required String label,
    required String method,
    required String path,
    Object? body,
    String? ifMatch,
    String? flightId,
    String? expectedStationId,
    String? replacesReviewedId,
    String? cancellationStaffMemberId,
    String? expectedCancellationSubmissionId,
    Map<String, dynamic>? actualsReviewBase,
    bool reviewedActuals = false,
    Map<String, dynamic>? recordReviewBase,
    bool reviewedRecords = false,
    bool? batchIsFlight,
    ReturnToRampCreation? returnToRampCreation,
    Map<String, dynamic>? returnToRampReviewBase,
    String? waitsForOperationId,
    OperationDraftUpdate? draft,
    Map<String, Object?>? adHocWork,
    Map<String, dynamic>? adHocPlanningBaseline,
  }) async {
    capturedActualsBase = actualsReviewBase;
    capturedAdHocPlanningBaseline = adHocPlanningBaseline;
    capturedReturnCreation = returnToRampCreation;
    capturedReturnReviewBase = returnToRampReviewBase;
    capturedReturnPredecessor = waitsForOperationId;
    replacedReview = replacesReviewedId;
    reviewedRecordReplacement = reviewedRecords;
    reviewedActualReplacement = reviewedActuals;
    creations.add((
      path: path,
      flight: flightId,
      expectedStation: expectedStationId,
      ifMatch: ifMatch,
      planning: asWorkJson(body),
      work: adHocWork,
    ));
  }

  @override
  Future<void> updatePendingAdHoc(
    String id, {
    required int expectedRevision,
    Map<String, Object?>? planning,
    Map<String, Object?>? adHocWork,
    OperationDraftUpdate? draft,
    String? label,
    bool clearAdHocWork = false,
  }) async {
    if (updateFailure case final failure?) throw failure;
    updates.add((
      id: id,
      revision: expectedRevision,
      planning: planning,
      work: adHocWork,
      draft: draft,
      clear: clearAdHocWork,
    ));
  }

  @override
  Future<
    ({
      QueuedOperation entry,
      WorkJson planning,
      WorkJson? work,
      Object? draft,
      WorkJson? acknowledgment,
    })?
  >
  pendingAdHocFor(String id, {bool forEditing = true}) async {
    final entry = retainedEntry;
    if (entry == null || id != entry.id) return null;
    return (
      entry: entry,
      planning: retainedPlanning,
      work: retainedWork,
      draft: retainedDraft,
      acknowledgment: registration,
    );
  }

  @override
  Future<Object?> savedDraft(String key) async => null;

  @override
  Future<WorkJson?> adHocAcknowledgmentFor(String id) async => registration;

  @override
  Future<AdHocPlanningReview?> readAdHocPlanningReview(
    String id, {
    required int expectedRevision,
  }) async => planningReview;

  @override
  Future<void> resumeReviewedAdHocAmendment(
    String id, {
    required int expectedRevision,
    required String expectedRowVersion,
    Map<AdHocPlanningField, bool>? planningChoices,
  }) async {
    resumedPlanning.add((id, expectedRevision, expectedRowVersion));
    resumedPlanningChoices = planningChoices;
  }
}

Future<OperationsSession> _signedInFixture({
  http.Response Function(http.Request)? reply,
}) async {
  FlutterSecureStorage.setMockInitialValues({});
  final session = OperationsSession(
    baseUrl: Uri.https('operations.example.test'),
    client: MockClient((request) async {
      if (request.url.path != '/api/v1/identity/auth/mobile/login' &&
          reply != null) {
        return reply(request);
      }
      expect(request.url.path, '/api/v1/identity/auth/mobile/login');
      return http.Response(
        jsonEncode({
          'accessToken': 'e30.eyJzdWIiOiJlbXBsb3llZSJ9.fixture',
          'accessTokenExpiresAtUtc': '2099-01-01T00:00:00Z',
          'refreshToken': 'fixture-refresh',
          'refreshTokenExpiresAtUtc': '2099-01-02T00:00:00Z',
        }),
        200,
      );
    }),
  );
  addTearDown(session.dispose);
  await session.signIn('employee@example.test', 'fixture-password');
  return session;
}

class _EmptyWorkQueue extends OperationsQueue {
  _EmptyWorkQueue(super.api) : super(autoSynchronize: false);

  @override
  Future<List<QueuedOperation>> entries() async => [];

  @override
  Future<Object?> savedDraft(String key) async => null;
}
