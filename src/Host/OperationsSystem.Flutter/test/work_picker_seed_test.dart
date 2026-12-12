import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoDatePicker, GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/features/work/work_fields.dart';
import 'package:operations_system_flutter/features/work/work_record_editor.dart';
import 'package:operations_system_flutter/features/work/work_rules.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

void main() {
  setUpAll(tz.initializeTimeZones);

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets(
      'blank end starts at the last valid station minute on $platform',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 900);
        addTearDown(tester.view.reset);
        // On this date the station experienced 01:15 at two different instants.
        const recordedStart = '2024-11-03T06:07:05.123Z';
        await _openWorkEditor(
          tester,
          platform: platform,
          task: platform == TargetPlatform.iOS,
          start: recordedStart,
          arrival: DateTime.utc(2024, 11, 3, 5, 40),
          departure: DateTime.utc(2024, 11, 3, 7, 15, 9),
        );

        final start = find.widgetWithText(WorkDateRow, 'Start');
        final end = find.widgetWithText(WorkDateRow, 'End');
        await _openStationPicker(tester, end, platform, minute: 15);
        await tester.tap(find.text('Cancel').hitTestable());
        await tester.pumpAndSettle();
        expect(tester.widget<WorkDateRow>(end).value, isNull);

        final accept = find.text(
          platform == TargetPlatform.iOS ? 'Done' : 'OK',
        );
        await _openStationPicker(tester, start, platform, minute: 7);
        await tester.tap(accept.hitTestable().last);
        await tester.pumpAndSettle();
        expect(tester.widget<WorkDateRow>(start).value, recordedStart);

        await _openStationPicker(tester, end, platform, minute: 15);
        await tester.tap(accept.hitTestable().last);
        await tester.pumpAndSettle();
        expect(
          tester.widget<WorkDateRow>(end).value,
          '2024-11-03T07:15:00.000Z',
        );
      },
    );
  }

  testWidgets('an open task defaults End to the current minute', (
    tester,
  ) async {
    final now = DateTime.now().toUtc();
    await _openWorkEditor(
      tester,
      start: now.subtract(const Duration(minutes: 25)).toIso8601String(),
      arrival: now.subtract(const Duration(minutes: 45)),
    );
    final end = tester.widget<WorkDateRow>(
      find.widgetWithText(WorkDateRow, 'End'),
    );
    final candidate = end.seedAtOpen!();
    expect(candidate.isUtc, isTrue);
    expect(candidate.second, 0);
    expect(
      candidate.difference(DateTime.now()).inSeconds,
      inInclusiveRange(-60, 0),
    );
  });

  testWidgets('a new work start rounds its arrival lower bound up', (
    tester,
  ) async {
    final now = DateTime.now().toUtc();
    final arrival = DateTime.utc(
      now.year,
      now.month,
      now.day,
      now.hour,
      40,
      31,
    ).add(const Duration(hours: 2));
    await _openWorkEditor(tester, arrival: arrival);
    final start = tester.widget<WorkDateRow>(
      find.widgetWithText(WorkDateRow, 'Start'),
    );
    expect(
      start.seedAtOpen!(),
      DateTime.utc(arrival.year, arrival.month, arrival.day, arrival.hour, 41),
    );
    expect(start.value, isNull);
  });

  testWidgets(
    'performer and duration End start at their own first valid minute',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 900);
      addTearDown(tester.view.reset);
      await _openWorkEditor(
        tester,
        arrival: DateTime.utc(2024, 11, 3, 5, 40),
        departure: DateTime.utc(2024, 11, 3, 7, 15, 9),
        start: '2024-11-03T06:07:05.123Z',
        values: {
          'endUtc': '2024-11-03T07:15:00.000Z',
          'performers': [
            {
              'id': 'performer-period',
              'staffMemberId': 'employee',
              'startUtc': '2024-11-03T06:08:11.000Z',
            },
          ],
          'tools': [
            {
              'id': 'tool-period',
              'resourceId': 'tool',
              'name': 'Torque wrench',
              'calculationType': 1,
              'startUtc': '2024-11-03T06:11:31.000Z',
            },
          ],
        },
      );
      final list = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      final performerEnd = find.widgetWithText(WorkDateRow, 'Performer end');
      await tester.scrollUntilVisible(performerEnd, 120, scrollable: list);
      await _openStationPicker(
        tester,
        performerEnd,
        TargetPlatform.iOS,
        minute: 9,
      );
      await tester.tap(find.text('Done').hitTestable().last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<WorkDateRow>(performerEnd).value,
        '2024-11-03T06:09:00.000Z',
      );

      final resource = find.text('Torque wrench');
      await tester.scrollUntilVisible(resource, 120, scrollable: list);
      await tester.tap(resource.hitTestable());
      await tester.pumpAndSettle();
      final resourceEnd = find.widgetWithText(WorkDateRow, 'End');
      await _openStationPicker(
        tester,
        resourceEnd,
        TargetPlatform.iOS,
        minute: 12,
      );
      await tester.tap(find.text('Done').hitTestable().last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<WorkDateRow>(resourceEnd).value,
        '2024-11-03T06:12:00.000Z',
      );
    },
  );
}

Future<void> _openWorkEditor(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.iOS,
  bool task = true,
  String? start,
  DateTime? arrival,
  DateTime? departure,
  WorkJson values = const {},
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: platform),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: WorkRecordEditor(
        record: {
          'id': 'work-record',
          'startUtc': ?start,
          if (task)
            'taskType': 0
          else ...{
            'serviceId': 'ramp-inspection',
            'serviceName': 'Ramp inspection',
          },
          ...values,
        },
        flight: const {},
        catalogs: WorkCatalogs(_NoRequests(), null),
        station: tz.getLocation('America/Chicago'),
        task: task,
        arrival: arrival,
        departure: departure,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openStationPicker(
  WidgetTester tester,
  Finder field,
  TargetPlatform platform, {
  required int minute,
}) async {
  if (field.hitTestable().evaluate().isEmpty) {
    await Scrollable.ensureVisible(tester.element(field), alignment: .3);
    await tester.pumpAndSettle();
  }
  await tester.tap(field.hitTestable());
  await tester.pumpAndSettle();
  if (platform == TargetPlatform.iOS) {
    final picker = tester.widget<CupertinoDatePicker>(
      find.byType(CupertinoDatePicker),
    );
    expect(picker.initialDateTime, DateTime.utc(2024, 11, 3, 1, minute));
    return;
  }

  final date = tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));
  expect(date.initialDate, DateTime(2024, 11, 3));
  await tester.tap(find.text('OK').hitTestable());
  await tester.pumpAndSettle();
  final time = tester.widget<TimePickerDialog>(find.byType(TimePickerDialog));
  expect(time.initialTime, TimeOfDay(hour: 1, minute: minute));
}

class _NoRequests extends Fake implements OperationsApi {}
