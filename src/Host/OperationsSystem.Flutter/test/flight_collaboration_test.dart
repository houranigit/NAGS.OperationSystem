import 'dart:async';
import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoSearchTextField, GlobalCupertinoLocalizations;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/features/flights/flight_collaboration.dart';
import 'package:operations_system_flutter/features/flights/flight_visibility.dart';
import 'package:operations_system_flutter/features/flights/flights_repository.dart';
import 'package:operations_system_flutter/ui/section_index.dart';

void main() {
  const recipientOrdering = MethodChannel('nags.operations/recipient-order');

  testWidgets('native recipient sections keep literal search and selection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final locale = ValueNotifier(const Locale('en'));
    addTearDown(locale.dispose);
    final fixture = _CollaborationFixture()
      ..api.roster = [
        _person('composed', 'Élodie', 'Ramp staff'),
        _person('decomposed', 'E\u0301lodie', 'Ramp staff'),
        _person('ordinary', 'Emma', 'Ramp staff'),
        _person('arabic', 'أمين', 'Ramp staff'),
      ];
    final calls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(recipientOrdering, (call) async {
      expect(call.method, 'groupRoster');
      final args = call.arguments as Map;
      final language = args['locale'] as String;
      calls.add(language);
      final employees = (args['recipients'] as List).cast<Map>();
      expect(
        employees.map((employee) => employee['id']),
        unorderedEquals(['composed', 'decomposed', 'ordinary', 'arabic']),
      );
      expect(employees.firstWhere((row) => row['id'] == 'decomposed'), {
        'id': 'decomposed',
        'name': 'E\u0301lodie',
        'employeeId': 'E-decomposed',
      });
      final arabic = {
        'letter': 'أ',
        'ids': ['arabic'],
      };
      return [
        if (language == 'ar') arabic,
        {
          'letter': 'E',
          'ids': ['ordinary'],
        },
        {
          'letter': 'É',
          'ids': ['composed', 'decomposed'],
        },
        if (language != 'ar') arabic,
      ];
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(recipientOrdering, null),
    );

    await _open(tester, fixture, localeChanges: locale);
    expect(calls, ['en']);
    expect(_heading('É'), findsOneWidget);
    await tester.tap(_recipient('decomposed').hitTestable());
    await tester.pumpAndSettle();

    final query = find.byType(EditableText);
    await tester.enterText(query, 'ÉLODIE');
    await tester.pumpAndSettle();
    final chip = find.widgetWithText(InputChip, 'E\u0301lodie');
    expect(chip, findsOneWidget);
    expect(_recipient('composed'), findsOneWidget);
    expect(_recipient('decomposed'), findsNothing);
    expect(calls, ['en']);

    locale.value = const Locale('ar');
    await tester.pumpAndSettle();
    expect(calls, ['en', 'ar']);
    expect(tester.widget<EditableText>(query).controller.text, 'ÉLODIE');
    expect(chip, findsOneWidget);
    await tester.enterText(query, '');
    await tester.pumpAndSettle();
    expect(tester.widget<SectionIndex>(find.byType(SectionIndex)).letters, [
      'أ',
      'E',
      'É',
    ]);
    expect(
      tester.widget<CheckboxListTile>(_recipient('decomposed')).value,
      isTrue,
    );
    expect(calls, ['en', 'ar']);
  });

  testWidgets('unrecognized native recipient IDs leave the roster available', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      recipientOrdering,
      (_) async => [
        {
          'letter': 'Z',
          'ids': ['unknown-recipient'],
        },
      ],
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(recipientOrdering, null),
    );
    final fixture = _CollaborationFixture();
    await _open(tester, fixture);
    expect(_heading('A'), findsOneWidget);
    expect(_heading('B'), findsOneWidget);
    expect(_recipient('first-agent'), findsOneWidget);
    expect(_recipient('second-agent'), findsOneWidget);
    expect(_heading('Z'), findsNothing);
  });

  testWidgets(
    'a late recipient ordering response cannot reopen an old roster',
    (tester) async {
      final ordering = Completer<Object?>();
      var requestedOrdering = false;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(recipientOrdering, (_) {
        requestedOrdering = true;
        return ordering.future;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(recipientOrdering, null),
      );
      final fixture = _CollaborationFixture();
      await _open(tester, fixture, waitForRoster: false);
      expect(requestedOrdering, isTrue);
      fixture.api.isActive = false;
      ordering.complete([
        {
          'letter': 'A',
          'ids': ['first-agent'],
        },
        {
          'letter': 'B',
          'ids': ['second-agent'],
        },
      ]);
      await tester.pumpAndSettle();

      expect(find.text('Sign in to continue.'), findsOneWidget);
      expect(_recipient('first-agent'), findsNothing);
      expect(_recipient('second-agent'), findsNothing);
      expect(tester.widget<FilledButton>(_button('Next')).enabled, isFalse);
      expect(fixture.api.writes, isEmpty);
    },
  );

  testWidgets('whole-station sharing discloses its audience before sending', (
    tester,
  ) async {
    final fixture = _CollaborationFixture();
    await _open(tester, fixture);

    expect(find.text('ORD station staff'), findsOneWidget);
    expect(find.text('All station employees'), findsOneWidget);
    await tester.tap(_button('Next'));
    await tester.pumpAndSettle();
    expect(
      find.text('This flight will be shared with all station employees.'),
      findsOneWidget,
    );
    expect(fixture.api.writes, isEmpty);

    await tester.tap(_button('Share'));
    await tester.pumpAndSettle();
    final request = fixture.api.writes.single;
    expect(request.method, 'PUT');
    expect(request.path, startsWith('$flightsPath/fixture-flight/shares/'));
    expect(request.body, {'message': null, 'staffMemberIds': <String>[]});
    expect(_button('Share'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('recipient search and a retry preserve a direct share', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = _CollaborationFixture()..api.failOnce = 503;
    await _open(tester, fixture, platform: TargetPlatform.iOS);

    final search = find.descendant(
      of: find.byType(CupertinoSearchTextField),
      matching: find.byType(EditableText),
    );
    await tester.enterText(search, 'A002');
    await tester.pumpAndSettle();
    expect(find.text('Alex Ramp'), findsNothing);
    await tester.tap(find.text('Bria Ground'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 2 selected'), findsOneWidget);
    await tester.tap(_button('Next'));
    await tester.pumpAndSettle();
    expect(
      find.text('This flight will be shared with all station employees.'),
      findsNothing,
    );
    expect(find.widgetWithText(InputChip, 'Bria Ground'), findsOneWidget);

    final message = find.byType(TextField);
    await tester.ensureVisible(message);
    await tester.enterText(message, '  Shift handover  ');
    tester.view.viewInsets = const FakeViewPadding(bottom: 210);
    await tester.pumpAndSettle();
    expect(_button('Share').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();

    await tester.tap(_button('Share'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(message).readOnly, isTrue);
    expect(find.byTooltip('Back to recipients'), findsNothing);
    await tester.tap(_button('Retry share'));
    await tester.pumpAndSettle();

    expect(fixture.api.writes, hasLength(2));
    expect(fixture.api.writes[1].path, fixture.api.writes[0].path);
    expect(fixture.api.writes[1].body, fixture.api.writes[0].body);
    expect(fixture.api.writes[0].body, {
      'message': 'Shift handover',
      'staffMemberIds': ['second-agent'],
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'recipient scrubbing reaches the final group without selecting it',
    (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final messenger = tester.binding.defaultBinaryMessenger;
      final ticks = <Object?>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') ticks.add(call.arguments);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final fixture = _CollaborationFixture()
        ..api.roster = [
          ..._recipientRows(['Amina', 'Mariam', 'Ziad'], manpower: 'Ramp crew'),
          _person('symbol', '7 Ground', 'Ramp crew'),
          _person('unmatched', 'Xavier', 'Cargo crew'),
        ];
      await _open(tester, fixture);

      await tester.tap(_recipient('0-0').hitTestable());
      await tester.pumpAndSettle();
      final chip = find.widgetWithText(InputChip, 'Amina 00');
      final fixedChip = tester.getCenter(chip);
      final search = find.byType(EditableText);
      await tester.enterText(search, 'Ramp');
      await tester.pumpAndSettle();
      expect(_heading('X'), findsNothing);
      final destination = _recipient('symbol').hitTestable();
      expect(destination, findsNothing);
      final rail = tester.getRect(
        find.byKey(const ValueKey('share-recipient-index')),
      );
      ticks.clear();

      final finger = await tester.startGesture(
        Offset(rail.center.dx, rail.top + 3),
      );
      await tester.pump();
      await finger.moveTo(Offset(rail.center.dx, rail.bottom - 3));
      await tester.pump();
      await finger.moveTo(Offset(rail.center.dx, rail.bottom - 2));
      await finger.up();
      await tester.pumpAndSettle();

      expect(ticks, List.filled(2, 'HapticFeedbackType.selectionClick'));
      expect(_heading('#').hitTestable(), findsOneWidget);
      expect(destination, findsOneWidget);
      expect(tester.widget<CheckboxListTile>(destination).value, isFalse);
      expect(chip.hitTestable(), findsOneWidget);
      expect(tester.getCenter(chip), fixedChip);
      expect(tester.widget<EditableText>(search).controller.text, 'Ramp');
      expect(tester.widget<EditableText>(search).focusNode.hasFocus, isFalse);

      await tester.tap(_button('Next'));
      await tester.pumpAndSettle();
      await tester.tap(_button('Share'));
      await tester.pumpAndSettle();
      expect(fixture.api.writes.single.body, {
        'message': null,
        'staffMemberIds': ['0-0'],
      });
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Arabic large-text section menu keeps search and selected chips',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fixture = _CollaborationFixture()
        ..api.roster = [
          ..._recipientRows(['ألف', 'باء', 'ميم'], manpower: 'مدرج'),
          _person('extra-z', 'Ziad', 'صيانة'),
          _person('extra-aa', 'أحمد', 'صيانة'),
        ];
      await _open(
        tester,
        fixture,
        platform: TargetPlatform.iOS,
        locale: const Locale('ar'),
        textScale: 1.75,
      );

      expect(_heading('أ').hitTestable(), findsOneWidget);
      await tester.tap(_recipient('extra-aa').hitTestable());
      await tester.pumpAndSettle();
      final search = find.byType(EditableText);
      await tester.enterText(search, 'مدرج');
      await tester.pumpAndSettle();
      expect(_recipient('extra-aa'), findsNothing);
      final jump = find.byTooltip('انتقل إلى قسم');
      expect(Directionality.of(tester.element(jump)), TextDirection.rtl);
      expect(find.byKey(const ValueKey('share-recipient-index')), findsNothing);
      final destination = _recipient('2-0').hitTestable();
      expect(destination, findsNothing);

      await tester.tap(jump);
      await tester.pumpAndSettle();
      final menu = find.byKey(const ValueKey('share-recipient-sections'));
      Finder section(String letter) =>
          find.descendant(of: menu, matching: find.text(letter));
      expect(section('Z'), findsNothing);
      await tester.tap(section('م'));
      await tester.pumpAndSettle();

      expect(destination, findsOneWidget);
      expect(tester.widget<CheckboxListTile>(destination).value, isFalse);
      expect(tester.widget<EditableText>(search).controller.text, 'مدرج');
      final chip = find.widgetWithText(InputChip, 'أحمد');
      expect(chip, findsOneWidget);
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      expect(chip.hitTestable(), findsOneWidget);
      expect(fixture.api.writes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a changed invitation roster requires explicit removal', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = _CollaborationFixture()..api.failOnce = 412;
    await _open(tester, fixture, share: false);

    final invite = _button('Send invite');
    expect(tester.widget<FilledButton>(invite).enabled, isFalse);
    await tester.tap(find.text('Alex Ramp').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bria Ground').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(invite);
    await tester.pumpAndSettle();
    expect(fixture.api.writes, hasLength(1));
    expect(
      find.text(
        'The roster changed. Review the current options before sending again.',
      ),
      findsOneWidget,
    );
    final unavailable = find.byKey(
      const ValueKey('unavailable-invitee:second-agent'),
    );
    expect(find.text('2 selected'), findsOneWidget);
    expect(
      find.descendant(of: unavailable, matching: find.text('Bria Ground')),
      findsOneWidget,
    );
    expect(
      find.text('No longer available. Clear this selection.'),
      findsOneWidget,
    );
    expect(tester.widget<CheckboxListTile>(unavailable).value, isTrue);
    expect(tester.widget<FilledButton>(invite).enabled, isFalse);

    await tester.tap(find.text('Refresh available employees'));
    await tester.pumpAndSettle();
    expect(fixture.api.invitationReads, 3);
    expect(fixture.api.writes, hasLength(1));
    expect(unavailable.hitTestable(), findsOneWidget);
    expect(tester.widget<FilledButton>(invite).enabled, isFalse);

    await tester.tap(unavailable);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(unavailable, findsNothing);
    expect(tester.widget<FilledButton>(invite).enabled, isTrue);

    await tester.tap(invite);
    await tester.pumpAndSettle();
    expect(fixture.api.writes, hasLength(2));
    final first = fixture.api.writes[0];
    final updated = fixture.api.writes[1];
    expect(first.method, 'POST');
    expect(first.path, '$flightsPath/fixture-flight/invite');
    expect(first.ifMatch, '"AQIDBAUGBwg="');
    expect(first.body, {
      'staffMemberIds': ['first-agent', 'second-agent'],
    });
    expect(updated.ifMatch, '"AAECAwQFBgc="');
    expect(updated.body, {
      'staffMemberIds': ['first-agent'],
    });
    expect(invite, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a denied invitation refresh clears the previous roster', (
    tester,
  ) async {
    final fixture = _CollaborationFixture()..api.failOnce = 409;
    await _open(tester, fixture, share: false);

    final invite = _button('Send invite');
    await tester.tap(find.text('Bria Ground'));
    await tester.pumpAndSettle();
    await tester.tap(invite);
    await tester.pumpAndSettle();
    final unavailable = find.byKey(
      const ValueKey('unavailable-invitee:second-agent'),
    );
    expect(unavailable, findsOneWidget);

    fixture.api.invitationReadError = 403;
    await tester.tap(find.text('Refresh available employees'));
    await tester.pumpAndSettle();
    expect(find.text('Fixture roster denied'), findsOneWidget);
    expect(find.text('Bria Ground'), findsNothing);
    expect(find.text('Alex Ramp'), findsNothing);
    expect(tester.widget<FilledButton>(invite).enabled, isFalse);

    fixture.api.invitationReadError = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Alex Ramp'), findsOneWidget);
    expect(find.text('0 selected'), findsOneWidget);
    expect(unavailable, findsNothing);
    expect(tester.widget<FilledButton>(invite).enabled, isFalse);
    expect(fixture.api.writes, hasLength(1));
  });

  testWidgets('a denied invitation send clears the previous roster', (
    tester,
  ) async {
    final fixture = _CollaborationFixture()..api.failOnce = 404;
    await _open(tester, fixture, share: false);

    final invite = _button('Send invite');
    await tester.tap(find.text('Alex Ramp'));
    await tester.pumpAndSettle();
    await tester.tap(invite);
    await tester.pumpAndSettle();
    expect(find.text('Fixture failure'), findsOneWidget);
    expect(find.text('Alex Ramp'), findsNothing);
    expect(find.text('Bria Ground'), findsNothing);
    expect(tester.widget<FilledButton>(invite).enabled, isFalse);
    expect(fixture.api.writes, hasLength(1));
  });

  testWidgets('invite waits for fresh options after loss of connection', (
    tester,
  ) async {
    final fixture = _CollaborationFixture();
    final connection = ValueNotifier<bool?>(true);
    addTearDown(connection.dispose);
    await _open(tester, fixture, share: false, connection: connection);

    final invite = _button('Send invite');
    await tester.tap(find.text('Bria Ground'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(invite).enabled, isTrue);

    connection.value = false;
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(invite).enabled, isFalse);
    expect(
      find.text('Connect to refresh availability and invite employees.'),
      findsOneWidget,
    );
    expect(find.text('Bria Ground'), findsNothing);

    fixture.api.rosterChanged = true;
    connection.value = true;
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(invite).enabled, isFalse);
    await tester.tap(find.text('Refresh available employees'));
    await tester.pumpAndSettle();
    expect(fixture.api.invitationReads, 2);
    expect(
      find.byKey(const ValueKey('unavailable-invitee:second-agent')),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(invite).enabled, isFalse);
    expect(fixture.api.writes, isEmpty);
  });

  testWidgets('sharing rejects a roster item from another station', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = _CollaborationFixture()..api.wrongStation = true;
    await _open(
      tester,
      fixture,
      platform: TargetPlatform.iOS,
      locale: const Locale('ar'),
      textScale: 1.75,
    );
    expect(
      find.text('The staff list does not match the flight station.'),
      findsOneWidget,
    );
    expect(find.text('Bria Ground'), findsNothing);
    expect(tester.widget<FilledButton>(_button('التالي')).enabled, isFalse);
    expect(find.text('إعادة المحاولة').hitTestable(), findsOneWidget);
    expect(fixture.api.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });
}

Finder _button(String label) => find.widgetWithText(FilledButton, label);
Finder _recipient(String id) => find.byKey(ValueKey('share-recipient:$id'));
Finder _heading(String letter) =>
    find.byKey(ValueKey('share-recipient-heading:$letter'));

Future<void> _open(
  WidgetTester tester,
  _CollaborationFixture fixture, {
  bool share = true,
  TargetPlatform platform = TargetPlatform.android,
  Locale locale = const Locale('en'),
  double textScale = 1,
  ValueNotifier<Locale>? localeChanges,
  ValueListenable<bool?>? connection,
  bool waitForRoster = true,
}) async {
  Widget app(Locale activeLocale) => MaterialApp(
    theme: ThemeData(platform: platform),
    locale: activeLocale,
    supportedLocales: const [Locale('en'), Locale('ar')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
    ],
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => share
              ? showFlightShare(context, fixture, _flight)
              : showFlightInvitation(
                  context,
                  fixture,
                  _flight,
                  connection: connection,
                ),
          child: const Text('Open collaboration'),
        ),
      ),
    ),
  );
  await tester.pumpWidget(
    localeChanges == null
        ? app(locale)
        : ValueListenableBuilder(
            valueListenable: localeChanges,
            builder: (_, activeLocale, _) => app(activeLocale),
          ),
  );
  await tester.tap(find.text('Open collaboration'));
  if (waitForRoster) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

const _flight = <String, dynamic>{
  'id': 'fixture-flight',
  'flightNumber': 'NG120',
  'stationIata': 'ORD',
  'stationId': 'fixture-station',
  'canShare': true,
  'rowVersion': 'AQIDBAUGBwg=',
};

const _staff = [
  {
    'id': 'first-agent',
    'fullName': 'Alex Ramp',
    'employeeId': 'A001',
    'stationId': 'fixture-station',
  },
  {
    'id': 'second-agent',
    'fullName': 'Bria Ground',
    'employeeId': 'A002',
    'stationId': 'fixture-station',
  },
];

List<FlightData> _recipientRows(
  List<String> names, {
  required String manpower,
}) => [
  for (final (group, name) in names.indexed)
    for (var row = 0; row < 20; row++)
      _person(
        '$group-$row',
        '$name ${row.toString().padLeft(2, '0')}',
        manpower,
      ),
];

FlightData _person(String id, String name, String manpower) => {
  'id': id,
  'fullName': name,
  'employeeId': 'E-$id',
  'manpowerTypeName': manpower,
  'stationId': 'fixture-station',
};

class _CollaborationFixture extends Fake implements FlightsRepository {
  @override
  final _CollaborationApi api = _CollaborationApi();

  @override
  Future<FlightRead> detail(String id) async => FlightRead({
    ..._flight,
    if (api.rosterChanged) 'rowVersion': 'AAECAwQFBgc=',
  });

  @override
  Future<Uint8List?> customerLogo(FlightData flight) async => null;
}

typedef _Write = ({String method, String path, Object? body, String? ifMatch});

class _CollaborationApi extends Fake implements OperationsApi {
  final writes = <_Write>[];
  int? failOnce;
  int? invitationReadError;
  int invitationReads = 0;
  bool rosterChanged = false;
  bool wrongStation = false;
  List<FlightData>? roster;

  @override
  bool isActive = true;

  @override
  void requireActive() {
    if (!isActive) {
      throw const OperationsException('Sign in to continue.', statusCode: 401);
    }
  }

  @override
  Future<http.Response> send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
    Map<String, String> headers = const {},
  }) async {
    expect(method, 'GET');
    expect(path, '/api/v1/masterdata/staff-members/options');
    expect(query, {'currentStationOnly': 'true'});
    return http.Response.bytes(
      utf8.encode(
        jsonEncode(
          roster ??
              [
                _staff[0],
                {
                  ..._staff[1],
                  if (wrongStation) 'stationId': 'another-station',
                },
              ],
        ),
      ),
      200,
      headers: {'x-staff-station-id': 'fixture-station'},
    );
  }

  @override
  Future<Object?> read(String path, {Map<String, String>? query}) async {
    expect(path, '$flightsPath/fixture-flight/invitation-options');
    invitationReads++;
    if (invitationReadError case final int status) {
      throw OperationsException('Fixture roster denied', statusCode: status);
    }
    return [
      for (final member in rosterChanged ? _staff.take(1) : _staff)
        {...member, 'staffMemberId': member['id']},
    ];
  }

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
  }) async {
    writes.add((method: method, path: path, body: body, ifMatch: ifMatch));
    if (failOnce case final int status) {
      failOnce = null;
      rosterChanged = status == 409 || status == 412;
      throw OperationsException('Fixture failure', statusCode: status);
    }
    return null;
  }
}
