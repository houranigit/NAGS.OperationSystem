import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/main.dart' as app;

const _screenshots = bool.fromEnvironment('SMOKE_SCREENSHOTS');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('restores an employee workspace and opens a form and Sync Hub', (
    tester,
  ) async {
    app.main();
    await _until(tester, find.byTooltip('Create AdHoc'));
    expect(find.text('Scheduled'), findsWidgets);
    if (_screenshots && Platform.isAndroid) {
      await binding.convertFlutterSurfaceToImage();
      await tester.pump(const Duration(milliseconds: 350));
    }
    await _capture(binding, 'workspace');

    await tester.tap(find.byTooltip('Create AdHoc'));
    await _until(tester, find.text('Is flight'));
    expect(find.text('Customer'), findsWidgets);
    await tester.tap(find.text('Save'));
    await _until(
      tester,
      find.text('Choose a customer and enter the flight number, STA and STD.'),
    );
    await _capture(binding, 'validation');
    await tester.pageBack();
    await _until(tester, find.byTooltip('Create AdHoc'));

    await tester.tap(find.byKey(const ValueKey('sync-hub')));
    await _until(tester, find.text('Flight register'));
    await _capture(binding, 'sync');
  });
}

Future<void> _until(WidgetTester tester, Finder finder) async {
  for (var step = 0; step < 50 && finder.evaluate().isEmpty; step++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
  expect(finder, findsWidgets);
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _capture(
  IntegrationTestWidgetsFlutterBinding binding,
  String name,
) async {
  if (!_screenshots) return;
  final bytes = await binding.takeScreenshot(name);
  final storage = await const MethodChannel('nags.operations/storage')
      .invokeMethod<String>('privateDirectory');
  await File('$storage/smoke-$name.png').writeAsBytes(bytes, flush: true);
}
