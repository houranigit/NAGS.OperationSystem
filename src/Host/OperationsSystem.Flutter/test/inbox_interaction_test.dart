import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/notifications.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/ui/notification_inbox.dart';

void main() {
  testWidgets('a delayed offline read stays old on the next Inbox visit', (
    tester,
  ) async {
    final api = _InboxApi();
    api._rows.first['isRead'] = false;
    final active = ValueNotifier(false);
    addTearDown(active.dispose);
    final controller = await _openInbox(tester, api, active: active);
    await controller.refresh();
    await controller.refreshUnreadCount();
    await tester.pump();
    expect(controller.unreadCount, 1);
    expect(api.readCutoffs, isEmpty);

    api.offline = true;
    active.value = true;
    await tester.pumpAndSettle();
    expect(find.text('New'), findsOneWidget);
    expect(controller.items.first.isRead, isTrue);
    expect(controller.unreadCount, 0);
    expect(api.readCutoffs, isEmpty);

    active.value = false;
    await tester.pump();
    active.value = true;
    await tester.pumpAndSettle();
    expect(find.text('Flight assignment'), findsOneWidget);
    expect(find.text('New'), findsNothing);

    api.offline = false;
    await controller.refreshUnreadCount();
    await tester.pumpAndSettle();
    expect(api.readCutoffs, ['2026-12-09T11:00:00Z']);
    expect(controller.items.first.readAt, DateTime.utc(2026, 12, 9, 12));
    expect(controller.unreadCount, 0);
    expect(find.text('Flight assignment'), findsOneWidget);
    expect(find.text('New'), findsNothing);

    final arriving = _item('new', 'New station update', '2026-12-09T13:00:00Z');
    api._rows.insert(0, arriving..['isRead'] = false);
    await controller.refresh();
    await tester.pumpAndSettle();
    expect(find.text('New station update'), findsOneWidget);
    expect(find.text('New'), findsOneWidget);
    expect(api.readCutoffs, ['2026-12-09T11:00:00Z', '2026-12-09T13:00:00Z']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an earlier page uses any receipt from the current visit', (
    tester,
  ) async {
    final api = _InboxApi()..overlappingPages = true;
    final controller = await _openInbox(tester, api);
    final retry = find.text('Retry earlier messages');
    expect(api.pageReads, [1, 2]);
    expect(controller.items.map((item) => item.id), ['first']);
    expect(retry.hitTestable(), findsOneWidget);
    expect(find.text('New'), findsNothing);

    api._rows.last['readAtUtc'] = DateTime.utc(
      2026,
      12,
      9,
      12,
    ).toIso8601String();
    api._rows.first = _item('newer', 'Shift notice', '2026-12-09T11:30:00Z');
    await controller.refresh();
    await tester.pumpAndSettle();
    expect(api.readCutoffs, ['2026-12-09T11:00:00Z', '2026-12-09T11:30:00Z']);
    expect(find.text('New'), findsNothing);

    await tester.tap(retry);
    await tester.pumpAndSettle();

    expect(api.pageReads, [1, 2, 1, 2, 3]);
    expect(controller.items.map((item) => item.id), [
      'newer',
      'first',
      'second',
    ]);
    expect(find.text('Schedule changed'), findsOneWidget);
    expect(find.text('New'), findsOneWidget);
    expect(retry, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets(
      'Delete all requires confirmation and rolls back on ${platform.name}',
      (tester) async {
        final api = _InboxApi()..rejectBulkArchive = true;
        final controller = await _openInbox(tester, api, platform: platform);
        final deleteAll = find.byTooltip('Delete all messages');

        await tester.tap(deleteAll);
        await tester.pumpAndSettle();
        expect(find.text('Delete all messages?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(api.bulkWrites, 0);
        expect(controller.items.length, 2);

        await tester.tap(deleteAll);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete all'));
        await tester.pumpAndSettle();
        expect(api.bulkWrites, 1);
        expect(controller.items.length, 2);
        expect(find.text('Flight assignment'), findsOneWidget);
        expect(find.text('Schedule changed'), findsOneWidget);
        expect(
          find.textContaining('The inbox could not be deleted.'),
          findsOneWidget,
        );

        await tester.tap(deleteAll);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete all'));
        await tester.pumpAndSettle();
        expect(api.bulkWrites, 2);
        expect(controller.items, isEmpty);
        expect(controller.unreadCount, 0);
        expect(find.text('No notifications'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'partial swipe reveals Delete; failure restores it; full swipe commits',
    (tester) async {
      final api = _InboxApi()..rejectSingleArchive = true;
      final controller = await _openInbox(tester, api);
      final row = find.byKey(const ValueKey('first'));
      final delete = find.widgetWithText(TextButton, 'Delete');

      await tester.drag(row, const Offset(-100, 0));
      await tester.pumpAndSettle();
      expect(delete.hitTestable(), findsOneWidget);
      expect(api.singleWrites, isEmpty);

      await tester.tap(delete);
      await tester.pumpAndSettle();
      expect(api.singleWrites, ['first']);
      expect(controller.items.length, 2);
      expect(delete.hitTestable(), findsOneWidget);
      expect(
        find.textContaining('The message could not be deleted.'),
        findsOneWidget,
      );

      final visibleRow = tester.getRect(row);
      await tester.dragFrom(
        Offset(visibleRow.left + 218, visibleRow.center.dy),
        const Offset(-193, 0),
      );
      await tester.pumpAndSettle();
      expect(api.singleWrites, ['first', 'first']);
      expect(controller.items.map((item) => item.id), ['second']);
      expect(
        find.textContaining('The message could not be deleted.'),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('opening a second message action closes the first action', (
    tester,
  ) async {
    final api = _InboxApi();
    await _openInbox(tester, api);
    final delete = find.widgetWithText(TextButton, 'Delete');
    final actions = find.byTooltip('Message actions');

    await tester.tap(actions.first);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('first')),
        matching: delete,
      ),
      findsOneWidget,
    );

    await tester.tap(actions.last);
    await tester.pumpAndSettle();
    expect(delete.hitTestable(), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('second')),
        matching: delete,
      ),
      findsOneWidget,
    );
    expect(api.singleWrites, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'failed notification and email writes keep their acknowledged values',
    (tester) async {
      final api = _InboxApi()
        ..rejectPreference = true
        ..rejectEmail = true;
      await _openInbox(tester, api);
      await tester.tap(find.byTooltip('Notification settings'));
      await tester.pumpAndSettle();

      final flightAssignments = find.widgetWithText(
        SwitchListTile,
        'Flight assignments',
      );
      final workOrderEmails = find.widgetWithText(
        SwitchListTile,
        'Work order emails',
      );

      await tester.tap(flightAssignments);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(flightAssignments).value, isTrue);
      expect(
        find.text('Alert preferences could not be updated.'),
        findsOneWidget,
      );
      expect(api.preferenceWrites, [false]);
      expect(api.emailWrites, isEmpty);
      expect(
        tester.widget<SwitchListTile>(flightAssignments).onChanged,
        isNull,
      );

      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(flightAssignments).value, isTrue);
      expect(api.preferenceReads, 2);
      expect(api.profileReads, 1);
      await tester.tap(flightAssignments);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(flightAssignments).value, isFalse);
      expect(api.preferenceWrites, [false, false]);

      await tester.scrollUntilVisible(workOrderEmails, 180);
      await tester.pumpAndSettle();
      await tester.tap(workOrderEmails);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(workOrderEmails).value, isFalse);
      expect(api.emailWrites, [true]);
      expect(
        tester.widget<SwitchListTile>(workOrderEmails).onChanged,
        isNotNull,
      );
      expect(
        find.text('Work order emails could not be updated.'),
        findsOneWidget,
      );

      await tester.tap(workOrderEmails);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(workOrderEmails).value, isTrue);
      expect(api.emailWrites, [true, true]);
      expect(api.preferenceWrites, [false, false]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'device permission and email stay independent of an alert preference save',
    (tester) async {
      final allowWrite = Completer<void>();
      final api = _InboxApi()..preferenceWriteGate = allowWrite.future;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      var permission = 'blocked';
      var settingsOpened = 0;
      await _openInbox(
        tester,
        api,
        handleDeviceSettings: (call) async {
          switch (call.method) {
            case 'notificationPermission':
              return permission;
            case 'openNotificationSettings':
              settingsOpened++;
              return true;
            default:
              fail('Unexpected device settings action');
          }
        },
      );
      await tester.tap(find.byTooltip('Notification settings'));
      await tester.pumpAndSettle();

      final assignments = find.widgetWithText(
        SwitchListTile,
        'Flight assignments',
      );
      await tester.tap(assignments);
      await tester.pump();
      expect(api.preferenceWrites, [false]);
      expect(tester.widget<SwitchListTile>(assignments).value, isTrue);

      final settings = find.text('Device notification settings');
      await tester.scrollUntilVisible(settings, 150);
      await tester.pump();
      expect(find.text('Device alerts blocked'), findsOneWidget);
      await tester.tap(settings.hitTestable());
      await tester.pump();
      expect(settingsOpened, 1);

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      permission = 'allowed';
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();

      expect(find.text('Device alerts allowed'), findsOneWidget);
      expect(find.text('Device alerts blocked'), findsNothing);
      expect(api.preferenceReads, 1);
      expect(api.profileReads, 2);

      final email = find.widgetWithText(SwitchListTile, 'Work order emails');
      await tester.ensureVisible(email);
      await tester.pump();
      await tester.tap(email);
      await tester.pump();
      expect(api.emailWrites, [true]);
      expect(tester.widget<SwitchListTile>(email).value, isTrue);

      allowWrite.complete();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(assignments, -150);
      await tester.pump();
      expect(tester.widget<SwitchListTile>(assignments).value, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<NotificationsController> _openInbox(
  WidgetTester tester,
  _InboxApi api, {
  ValueNotifier<bool>? active,
  TargetPlatform platform = TargetPlatform.android,
  Future<Object?> Function(MethodCall)? handleDeviceSettings,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  const connectivity = MethodChannel('dev.fluttercommunity.plus/connectivity');
  const events = MethodChannel('dev.fluttercommunity.plus/connectivity_status');
  const settings = MethodChannel('nags.operations/settings');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(connectivity, (_) async => ['wifi']);
  messenger.setMockMethodCallHandler(events, (_) async => null);
  messenger.setMockMethodCallHandler(
    settings,
    handleDeviceSettings ?? (_) async => 'allowed',
  );
  addTearDown(() {
    messenger.setMockMethodCallHandler(connectivity, null);
    messenger.setMockMethodCallHandler(events, null);
    messenger.setMockMethodCallHandler(settings, null);
  });

  final controller = NotificationsController(api);
  addTearDown(controller.dispose);
  Widget inbox(bool visible) => NotificationInbox(
    api: api,
    controller: controller,
    scheduledContains: (_) async => false,
    onOpenFlight: (_) => fail('No fixture flight is in Scheduled'),
    active: visible,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: platform),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: Scaffold(
        body: active == null
            ? inbox(true)
            : ValueListenableBuilder(
                valueListenable: active,
                builder: (_, visible, _) => inbox(visible),
              ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

class _InboxApi implements OperationsApi {
  static const _notifications = '/api/v1/notifications';
  static const _profile = '/api/v1/identity/me';

  bool rejectSingleArchive = false;
  bool rejectBulkArchive = false;
  bool rejectPreference = false;
  bool rejectEmail = false;
  bool overlappingPages = false;
  bool offline = false;
  bool _assignments = true;
  bool _email = false;
  Future<void>? preferenceWriteGate;
  int preferenceReads = 0;
  int profileReads = 0;
  int bulkWrites = 0;
  final singleWrites = <String>[];
  final pageReads = <int>[];
  final readCutoffs = <String>[];
  final preferenceWrites = <bool>[];
  final emailWrites = <bool>[];
  final _cache = <String, Object?>{};
  final _rows = [
    _item('first', 'Flight assignment', '2026-12-09T11:00:00Z'),
    _item('second', 'Schedule changed', '2026-12-09T10:00:00Z'),
  ];

  @override
  bool get isActive => true;

  @override
  String get subject => 'account';

  @override
  Future<CachedResponse?> cached(String key) async => _cache.containsKey(key)
      ? CachedResponse(_cache[key], DateTime.utc(2026, 12, 9))
      : null;

  @override
  Future<void> cache(String key, Object? value) async {
    _cache[key] = value;
  }

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
  }) async {
    if (offline && path.startsWith(_notifications)) {
      throw const OperationsException('No connection.', statusCode: 503);
    }
    switch ((method, path)) {
      case ('GET', '$_notifications/me'):
        if (overlappingPages) {
          final page = int.parse(query!['page']!);
          final firstRetry = page == 2 && !pageReads.contains(page);
          pageReads.add(page);
          if (firstRetry) {
            throw const OperationsException(
              'Earlier messages could not be loaded.',
              statusCode: 503,
            );
          }
          return {
            'items': [_rows[page < 3 ? 0 : 1]],
            'page': page,
            'hasNextPage': page < 3,
          };
        }
        return {
          'items': [..._rows],
          'page': 1,
          'hasNextPage': false,
        };
      case ('GET', '$_notifications/me/unread-count'):
        return {'count': _rows.where((row) => row['isRead'] != true).length};
      case ('POST', '$_notifications/me/read-inbox'):
        final cutoff = (body as Map)['throughCreatedAtUtc'] as String;
        readCutoffs.add(cutoff);
        final through = DateTime.parse(cutoff);
        final readAt = DateTime.utc(2026, 12, 9, 12, readCutoffs.length - 1);
        for (final row in _rows) {
          final created = DateTime.parse(row['createdAtUtc'] as String);
          if (row['isRead'] != true && !created.isAfter(through)) {
            row['isRead'] = true;
            row['readAtUtc'] = readAt.toIso8601String();
          }
        }
        return {
          'readAtUtc': readAt.toIso8601String(),
          'unreadCount': _rows.where((row) => row['isRead'] != true).length,
        };
      case ('POST', '$_notifications/first/archive'):
        singleWrites.add('first');
        if (rejectSingleArchive) {
          rejectSingleArchive = false;
          throw const OperationsException(
            'The message could not be deleted.',
            statusCode: 503,
          );
        }
        _rows.removeWhere((row) => row['id'] == 'first');
        return null;
      case ('POST', '$_notifications/me/archive-all'):
        bulkWrites++;
        if (rejectBulkArchive) {
          rejectBulkArchive = false;
          throw const OperationsException(
            'The inbox could not be deleted.',
            statusCode: 503,
          );
        }
        _rows.clear();
        return null;
      case ('GET', '$_notifications/me/preferences'):
        preferenceReads++;
        return {'enabled': true, 'flightAssignments': _assignments};
      case ('PATCH', '$_notifications/me/preferences'):
        final values = body! as Map;
        expect(values['key'], 'flightAssignments');
        final requested = values['enabled'] as bool;
        preferenceWrites.add(requested);
        await preferenceWriteGate;
        if (rejectPreference) {
          rejectPreference = false;
          throw const OperationsException(
            'Alert preferences could not be updated.',
          );
        }
        _assignments = requested;
        return {'enabled': true, 'flightAssignments': requested};
      case ('GET', _profile):
        profileReads++;
        return {
          'id': subject,
          'displayName': 'Employee Test',
          'email': 'employee@example.test',
          'userType': 'StationStaff',
          'receiveWorkOrderSubmissionEmails': _email,
        };
      case ('PUT', '$_profile/work-order-email-preference'):
        final requested = (body! as Map)['enabled'] as bool;
        emailWrites.add(requested);
        if (rejectEmail) {
          rejectEmail = false;
          throw const OperationsException(
            'Work order emails could not be updated.',
            statusCode: 503,
          );
        }
        _email = requested;
        return null;
      default:
        fail('Unexpected fixture request $method $path');
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _item(String id, String title, String created) => {
  'id': id,
  'kind': 'StaffAssignedToFlight',
  'titleEn': title,
  'bodyEn': 'Flight 886 departs this station.',
  'isRead': true,
  'createdAtUtc': created,
};
