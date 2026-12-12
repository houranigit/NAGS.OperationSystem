import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/background_sync.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/main.dart';

void main() {
  testWidgets('startup retry applies the retained device appearance', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'appearance': 'dark'});
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final session = OperationsSession(
      baseUrl: Uri.https('appearance.example.test'),
      client: MockClient((_) async => fail('Unexpected network request')),
    );
    addTearDown(session.dispose);
    const channel = MethodChannel('test/appearance-background-sync');
    final messenger = tester.binding.defaultBinaryMessenger;
    var claims = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'claim');
      return ++claims > 1;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    addTearDown(() => channel.setMethodCallHandler(null));

    await tester.pumpWidget(
      OperationsApp(
        session: session,
        backgroundSync: BackgroundSync(session, channel: channel),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Session unavailable'), findsOneWidget);
    expect(claims, 1);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(claims, 2);
    expect(find.text('Session unavailable'), findsNothing);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
  });
}
