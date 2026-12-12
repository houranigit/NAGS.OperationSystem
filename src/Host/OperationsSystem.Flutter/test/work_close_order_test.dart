import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/features/work/work_fields.dart';
import 'package:operations_system_flutter/features/work/work_record_editor.dart';
import 'package:operations_system_flutter/features/work/work_rules.dart';
import 'package:timezone/timezone.dart' as tz;

const _start = '2026-12-10T11:00:00Z';
const _end = '2026-12-10T12:00:00Z';
const _performer = {
  'id': 'period-1',
  'staffMemberId': 'employee-1',
  'startUtc': _start,
};
const _durationTool = {
  'id': 'tool-period',
  'resourceId': 'tool-1',
  'startUtc': _start,
  'calculationType': 1,
};

void main() {
  testWidgets('recorded service keeps a protected End when saved', (
    tester,
  ) async {
    WorkJson? result;
    await _openEditor(
      tester,
      record: const {
        'serviceId': 'service-1',
        '_recorded': true,
        'canEdit': true,
        'canSetEnd': false,
        'endUtc': _end,
        'performers': [
          {..._performer, 'endUtc': _end},
        ],
      },
      onDone: (record) => result = record,
    );

    expect(_dateTile(tester, 'Start').onTap, isNotNull);
    expect(_dateTile(tester, 'End').onTap, isNull);
    expect(find.byTooltip('Clear End'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Done'));
    await tester.pumpAndSettle();

    expect(result?['endUtc'], _end);
  });

  testWidgets('clearing an editable recorded End reapplies the blockers', (
    tester,
  ) async {
    await _openEditor(
      tester,
      task: true,
      record: const {
        '_recorded': true,
        'canEdit': false,
        'canSetEnd': true,
        'endUtc': _end,
        'performers': [_performer],
        'tools': [_durationTool],
      },
    );

    expect(_dateTile(tester, 'Start').onTap, isNull);
    expect(_dateTile(tester, 'End').onTap, isNotNull);
    final clear = find.byTooltip('Clear End');
    await tester.ensureVisible(clear);
    await tester.tap(clear);
    await tester.pumpAndSettle();

    expect(_dateTile(tester, 'End').onTap, isNull);
    expect(find.text('Close staff and resource periods first'), findsOneWidget);
    expect(clear, findsNothing);
  });

  for (final (name, tool, options, enabled) in const [
    (
      'explicit quantity',
      {'id': 'tool-period', 'resourceId': 'tool-1', 'calculationType': 0},
      null,
      true,
    ),
    ('open duration', _durationTool, null, false),
    (
      'unknown calculation type',
      {'id': 'tool-period', 'resourceId': 'tool-1', 'startUtc': _start},
      null,
      false,
    ),
    (
      'legacy quantity in the eligible cache',
      {'id': 'tool-period', 'resourceId': 'LEGACY-TOOL'},
      [
        {'id': 'legacy-tool', 'name': 'Tool', 'calculationType': 0},
      ],
      true,
    ),
    (
      'legacy quantity in a denied cache response',
      {'id': 'tool-period', 'resourceId': 'LEGACY-TOOL'},
      {
        'accessDenied': true,
        'items': [
          {'id': 'legacy-tool', 'name': 'Tool', 'calculationType': 0},
        ],
      },
      false,
    ),
  ]) {
    testWidgets('blank task End with $name', (tester) async {
      await _openEditor(
        tester,
        task: true,
        record: {
          'performers': [
            {..._performer, 'endUtc': _end},
          ],
          'tools': [tool],
        },
        toolOptions: options,
      );

      expect(_dateTile(tester, 'End').onTap, enabled ? isNotNull : isNull);
      expect(
        find.text('Close resource periods first'),
        enabled ? findsNothing : findsOneWidget,
      );
    });
  }
}

ListTile _dateTile(WidgetTester tester, String label) =>
    tester.widget<ListTile>(
      find.descendant(
        of: find.widgetWithText(WorkDateRow, label),
        matching: find.byType(ListTile),
      ),
    );

Future<void> _openEditor(
  WidgetTester tester, {
  required WorkJson record,
  bool task = false,
  Object? toolOptions,
  ValueChanged<WorkJson?>? onDone,
}) async {
  final catalogs = WorkCatalogs(_CatalogApi(toolOptions), null);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              final result = await Navigator.of(context).push<WorkJson>(
                MaterialPageRoute(
                  builder: (_) => WorkRecordEditor(
                    record: {'taskType': 0, 'startUtc': _start, ...record},
                    flight: const {'currentStaffMemberId': 'employee-1'},
                    catalogs: catalogs,
                    station: tz.UTC,
                    task: task,
                    arrival: null,
                    departure: null,
                  ),
                ),
              );
              onDone?.call(result);
            },
            child: const Text('Open editor'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open editor'));
  await tester.pumpAndSettle();
}

class _CatalogApi extends Fake implements OperationsApi {
  _CatalogApi(this.toolOptions);

  final Object? toolOptions;

  @override
  void requireActive() {}

  @override
  Future<CachedResponse?> cached(String key) async =>
      key == 'catalog:tools' && toolOptions != null
      ? CachedResponse(toolOptions, DateTime.utc(2026, 12, 10))
      : null;
}
