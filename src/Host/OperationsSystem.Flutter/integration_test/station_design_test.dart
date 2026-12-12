import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show Endian;
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart'
    show
        CupertinoDatePicker,
        CupertinoLocalizations,
        CupertinoNavigationBarBackButton,
        CupertinoPicker,
        CupertinoTabBar;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/background_sync.dart'
    show backgroundSyncChannel;
import 'package:operations_system_flutter/data/notifications.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/operations_queue.dart';
import 'package:operations_system_flutter/data/remote_notifications.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/features/flights/flight_card.dart';
import 'package:operations_system_flutter/features/work/work_fields.dart';
import 'package:operations_system_flutter/features/work/work_rules.dart'
    show workRecordInput;
import 'package:operations_system_flutter/ui/section_index.dart';
import 'package:operations_system_flutter/ui/sync_hub.dart';
import 'package:printing/printing.dart';
import 'package:operations_system_flutter/main.dart';
import 'package:timezone/data/latest_all.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

const _screenshots = bool.fromEnvironment('SMOKE_SCREENSHOTS');
const _testAlertPermission = bool.fromEnvironment('TEST_ALERT_PERMISSION');
const _employee = 'e221c63b-031b-4fbe-8b9e-26f497a76610';
const _station = '41398355-91e6-46a7-894e-d2301748ea98';
const _transferredStation = 'f6c3c081-7de8-4c8a-8344-371cc18de8bc';
const _flights = '/api/v1/operations/flights/mobile';
const _inbox = '/api/v1/notifications/me';
const _pagedInboxCount = 23;
const _pagedInboxFirst = 'paged-inbox-0';
const _pagedInboxArchive = '/api/v1/notifications/$_pagedInboxFirst/archive';
const _flightAlertId = 'a5419f30-6f39-462a-91b6-61d7b2698bda';
const _scheduleAlertId = '9fdc47ee-0db7-43b1-9c1a-6c0a448d463c';
const _fixturePassword = 'fixture-password';
const _replacementPassword = 'Synthetic-Password!2';
const _accountReview = '/api/v1/operations/flights/NG221/operations-batch';
const _ordinaryArrivalFlight = 'f29cf052-6c13-42e3-a349-6a4af168cb90';
const _ordinaryArrivalPath =
    '/api/v1/operations/flights/$_ordinaryArrivalFlight/operations-batch';
const _ordinaryArrivalReport = '22c5bdac-fd72-40f0-8ecd-13e5c640d293';
const _ordinaryAircraft = '3d36ce36-6c66-4bdd-96e1-30ad914aea59';
const _customer = '638397b3-d42b-4697-9838-40f00b431298';
const _correctedCustomer = 'cb317e55-7e7b-41aa-bb2b-d8e1ed562242';
const _tool = '1864a737-562f-4d79-90ef-2e05ce801608';
const _customerName = 'Example station vendor';
const _correctedCustomerName = 'Example ramp vendor';
const _toolName = 'Example towbar';
const _creationVersion = 'AAAAAABCAAI=';
const _amendmentVersion = 'AAAAAABCAAM=';
const _reviewedPlanningVersion = 'AAAAAABCAAY=';
const _reviewedAmendmentVersion = 'AAAAAABCAAc=';
const _adHocCreatorName = 'Example station operator';
const _cancellation = '/api/v1/operations/flights/NG223/cancellation';
const _cancellationReport = 'dfbcfc0b-4147-4a70-a220-6ddc72985f95';
const _standaloneCancellationFlight = 'd48386fe-45d6-4474-8ee4-2c10a84a6487';
const _standaloneCancellationPath =
    '/api/v1/operations/flights/$_standaloneCancellationFlight/cancellation';
const _standaloneCancellationVersion = 'AAAAAABCAAE=';
const _returnToRampFlight = '79795495-6fb1-4406-b4be-60210721865a';
const _returnToRampPath =
    '/api/v1/operations/flights/$_returnToRampFlight/returns-to-ramp/';
const _returnToRampVersion = 'AAAAAABCAAE=';
const _reviewedReturn = '67f20ea2-ce20-413b-992a-02085f26a63d';
const _reviewReturnPath = '$_returnToRampPath$_reviewedReturn';
const _recordedReturnRemarks = 'A second operator verified the stand.';
const _savedReturnRemarks = 'Original local arrival note.';
const _resolvedReturnRemarks = 'Reviewed notes with the ramp supervisor.';
const _recordedReturnService = '82d68524-d09c-4d17-ba57-78fa47a102b2';
const _rampService = '39b872b4-afe8-4210-a528-da8315da92a9';
const _rampServiceName = 'Example ramp inspection';
const _amendableNonFlight = '106138a8-0e4f-4bc2-8109-051c43b1f44b';
const _amendableFlight = 'da5415bb-c547-4836-9be3-6189814127d8';
const _invitationFlight = 'fad8ce40-2979-4c97-bede-4a052c50b56c';
const _invitationVersion = 'AAAAAABCAAQ=';
const _reviewedInvitationVersion = 'AAAAAABCAAU=';
const _invitee = '812e57ac-2be6-4613-acd4-295e2df4df13';
const _inviteeName = 'Reese Jordan';
const _remainingInvitee = 'd03ebc60-fd0b-40be-a106-ae3adfa09760';
const _remainingInviteeName = 'Dana Reed';
const _searchCloseFlight = 'a8fa65c9-7f1d-4190-812b-b128414a2221';
const _searchClosePath =
    '/api/v1/operations/flights/$_searchCloseFlight/operations-batch';
const _searchTask = 'c9a9a075-9a06-4dc4-b0b3-350dda64844b';
const _searchDurationName = 'Example inspection cart';
const _searchTaskNotes = 'Retain the recorded procedure.';
const _actualReviewFlight = 'b221f763-c41b-4a78-889d-f2acb179e92f';
const _actualReviewReport = '933f7679-5fa4-4281-9a89-595c29235ad0';
const _actualReviewPath =
    '/api/v1/operations/flights/$_actualReviewFlight/operations-batch';
const _arrivalPackageBefore = 'PKG-101';
const _arrivalPackageAfter = 'PKG-204';
const _arrivalPackageOffline = 'PKG-307';
const _workReviewFlight = '93412c92-56c6-49d6-8e7b-066659e1c76f';
const _workReviewPath =
    '/api/v1/operations/flights/$_workReviewFlight/operations-batch';
const _reviewServiceId = '2553bd4f-e59d-42cf-b2d9-5f5072150ccd';
const _reviewTaskId = '3743c53a-daad-45bf-8cdb-d76cdc2847a1';
const _flightControlsChapter = '8b86f20b-dd09-4a99-a415-7c1078a1750d';
const _reviewServiceName = 'Example gate inspection';
const _reviewServiceNotes = 'Local handover note for the inspection.';
const _reviewTaskNotes = 'Local follow-up for the equipment check.';
const _reviewRemoteTaskNotes = 'Another employee updated this note.';
const _reviewToolId = '8813ec30-d0c8-4f6f-95ee-64ae9f7f4abc';
const _reviewSecondToolId = '428da0db-6c51-4fb7-ab4f-9a52bf445535';
const _reviewSecondResource = '20bed4c7-4a92-4285-be97-026be3e41e0a';
const _reviewSecondTool = 'Example ramp stand';
const _resourceReviewFlight = '7353d90d-1f0a-48b0-a881-23005062dbf8';
const _resourceReviewPath =
    '/api/v1/operations/flights/$_resourceReviewFlight/operations-batch';
const _serverArrivalRemarks = 'Ramp team confirmed the equipment position.';
const _voiceService = '75167427-4bca-414e-81c4-8addc93161bc';
const _voiceAttachment = 'bfab6c3e-143a-4402-ad46-2714e70680ce';
const _voicePath =
    '$_flights/NG221/services/$_voiceService/attachments/$_voiceAttachment';
const _voiceName = 'Station voice fixture.wav';
const _voiceMime = 'audio/wav';
const _voiceSeconds = 12;
const _shareNames = [
  'Avery Hart',
  'Basil Abbott',
  'Camila Morgan',
  'Dani Carter',
  'Ellis Cooper',
  'Fatima Lane',
  'Greta Wilder',
  'Hana Kim',
  'Morgan Ellis',
  'Nia Adams',
  'Zoe Wright',
];
const _connectivity = MethodChannel('dev.fluttercommunity.plus/connectivity');
const _connectivityEvents = MethodChannel(
  'dev.fluttercommunity.plus/connectivity_status',
);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  zones.initializeTimeZones();

  testWidgets('flight editor shortcuts reveal active and completed work', (
    tester,
  ) async {
    final fixture = _StationFixture(
      reviewWorkRecords: true,
      workShortcutExample: true,
    );
    final mount = await _stationFixture(tester, fixture);
    await mount();
    final flight = find.text('NG221').hitTestable();
    await _until(tester, flight);
    await tester.tap(flight);
    final open = find.text('Open flight').hitTestable();
    await _until(tester, open);
    await tester.tap(open);
    const overviewName = 'flight-editor-work-shortcuts';
    final active = find.widgetWithText(OutlinedButton, '1 active');
    final complete = find.widgetWithText(OutlinedButton, '1 completed');
    await _until(tester, active.hitTestable());
    expect(complete.hitTestable(), findsOneWidget);
    await _prepareScreenshots(binding, tester);
    await _capture(binding, overviewName);

    await tester.tap(active.hitTestable());
    await tester.pumpAndSettle();
    final service = find.text(_reviewServiceName).hitTestable();
    expect(service, findsOneWidget);

    await tester.ensureVisible(complete);
    await tester.pumpAndSettle();
    await tester.tap(complete.hitTestable());
    await tester.pumpAndSettle();
    final task = find.widgetWithText(ListTile, 'Major task').hitTestable();
    expect(task, findsOneWidget);
    expect(
      find.descendant(
        of: task,
        matching: find.textContaining('Completed', findRichText: true),
      ),
      findsOneWidget,
    );
    await _capture(binding, 'flight-editor-completed-work-target');
    expect(fixture.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an ended flight seeds blank task End at valid station time', (
    tester,
  ) async {
    final fixture = _StationFixture(
      reviewWorkRecords: true,
      workTimeSeedExample: true,
    );
    final mount = await _stationFixture(tester, fixture);
    await mount();
    final flight = find.text('NG221').hitTestable();
    await _until(tester, flight);
    await tester.tap(flight);
    final open = find.text('Open flight').hitTestable();
    await _until(tester, open);
    await tester.tap(open);

    await _until(tester, find.text('Flight operations').hitTestable());
    final task = find.widgetWithText(ListTile, 'Major task');
    await _scrollTo(tester, task);
    await _until(tester, task.hitTestable());
    expect(tester.widget<ListTile>(task).onTap, isNotNull);
    await tester.tap(task.hitTestable());
    await _until(tester, find.text('Task details').hitTestable());
    final end = find.widgetWithText(WorkDateRow, 'End');
    await _scrollTo(tester, end);
    expect(tester.widget<WorkDateRow>(end).value, isNull);
    await tester.tap(end.hitTestable());

    final recorded = fixture.workTimeSeedDeparture;
    final expected = DateTime.utc(
      recorded.year,
      recorded.month,
      recorded.day,
      recorded.hour,
      recorded.minute,
    );
    final wall = tz.TZDateTime.from(
      expected,
      tz.getLocation('America/Chicago'),
    );
    if (Platform.isIOS) {
      final picker = find.byType(CupertinoDatePicker);
      await _until(tester, picker);
      final initial = tester
          .widget<CupertinoDatePicker>(picker)
          .initialDateTime;
      expect(
        initial,
        DateTime.utc(wall.year, wall.month, wall.day, wall.hour, wall.minute),
      );
    } else {
      final calendar = find.byType(DatePickerDialog);
      await _until(tester, calendar);
      final date = tester.widget<DatePickerDialog>(calendar).initialDate;
      expect(DateUtils.isSameDay(date, wall), isTrue);
      await tester.tap(find.text('OK').hitTestable());
      final clock = find.byType(TimePickerDialog);
      await _until(tester, clock);
      expect(
        tester.widget<TimePickerDialog>(clock).initialTime,
        TimeOfDay.fromDateTime(wall),
      );
    }
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'task-end-station-time');
    await tester.tap(find.text('Cancel').hitTestable());
    await tester.pumpAndSettle();
    expect(tester.widget<WorkDateRow>(end).value, isNull);
    await tester.tap(end.hitTestable());
    await _acceptStationPicker(tester);
    expect(tester.widget<WorkDateRow>(end).value, expected.toIso8601String());
    expect(fixture.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a Flight Details voice preview pauses, seeks and resumes', (
    tester,
  ) async {
    final fixture = _StationFixture(playVoiceNote: true);
    final mount = await _stationFixture(tester, fixture);
    await mount();
    await _until(tester, find.text('NG221'));
    await tester.tap(find.text('NG221').hitTestable().first);
    await _until(tester, find.text('Flight details'));
    final attachment = find.text(_voiceName);
    await _scrollTo(tester, attachment);
    await tester.tap(attachment.hitTestable());
    final play = find.text('Play voice note');
    await _until(tester, play);
    expect(fixture.voiceReads.single.queryParameters, {
      'expectedUploadedAt': fixture.voiceUploadedAt,
    });

    final timeline = find.byType(Slider);
    final pause = find.text('Pause playback');
    final resume = find.text('Resume playback');
    await tester.tap(play.hitTestable());
    await _until(tester, pause);
    await _until(tester, timeline);
    final duration = tester.widget<Slider>(timeline).max;
    expect(duration, closeTo(_voiceSeconds * 1000, 150));

    await tester.tap(pause.hitTestable());
    await _until(tester, resume);
    final paused = tester.widget<Slider>(timeline).value;
    expect(paused, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.widget<Slider>(timeline).value, closeTo(paused, 50));

    await tester.tapAt(tester.getCenter(timeline));
    await _until(tester, resume);
    final seeked = tester.widget<Slider>(timeline).value;
    expect(seeked, closeTo(duration / 2, 250));
    expect(find.text('Paused'), findsOneWidget);

    await tester.tap(resume.hitTestable());
    await _until(tester, pause);
    await _until(
      tester,
      find.byWidgetPredicate(
        (widget) => widget is Slider && widget.value > seeked + 250,
      ),
    );
    expect(fixture.voiceReads, hasLength(1));
    await _back(tester);
    await _until(tester, find.byTooltip('Close details'));
    expect(timeline, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a previously downloaded flight voice attachment plays offline', (
    tester,
  ) async {
    final fixture = _StationFixture(playVoiceNote: true);
    final mount = await _stationFixture(tester, fixture);
    final attachment = find.text(_voiceName);
    final play = find.text('Play voice note');

    Future<void> openVoice({required bool offline}) async {
      await _until(tester, find.text('NG221'));
      await tester.tap(find.text('NG221').hitTestable().first);
      await _until(
        tester,
        find.text(
          offline
              ? 'Showing saved details. Connect to check for updates.'
              : 'Flight details',
        ),
      );
      await _scrollTo(tester, attachment);
      await tester.tap(attachment.hitTestable());
      await _until(tester, play);
    }

    await mount();
    await openVoice(offline: false);
    expect(fixture.voiceReads.single.queryParameters, {
      'expectedUploadedAt': fixture.voiceUploadedAt,
    });
    await _back(tester);
    await _until(tester, find.byTooltip('Close details'));

    // A new workspace must read the same owner's saved version from disk.
    await _connect(tester, fixture, online: false);
    await tester.pumpWidget(const SizedBox.shrink());
    await mount();
    await openVoice(offline: true);
    await tester.tap(play.hitTestable());
    await _until(tester, find.text('Pause playback'));
    final timeline = find.byType(Slider);
    await _until(tester, timeline);
    expect(
      tester.widget<Slider>(timeline).max,
      closeTo(_voiceSeconds * 1000, 150),
    );
    await _until(
      tester,
      find.byWidgetPredicate(
        (widget) => widget is Slider && widget.value > 250,
      ),
    );
    expect(fixture.voiceReads, hasLength(1));
    expect(fixture.offlineVoiceRequests, 0);

    await _back(tester);
    await _until(tester, find.byTooltip('Close details'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('an attempted cancellation can be reverted after reconnecting', (
    tester,
  ) async {
    final fixture = _StationFixture(canRevertCancellation: true);
    final mount = await _stationFixture(
      tester,
      fixture,
      seed: (api) async {
        final outbox = OperationsQueue(api, autoSynchronize: false);
        try {
          await outbox.enqueue(
            id: 'station-cancellation',
            label: 'NG223 · Cancellation',
            method: 'PUT',
            path: _cancellation,
            flightId: 'NG223',
            ifMatch: 'AAAAAABCAAE=',
            body: fixture.cancellationInput,
          );
          await outbox.synchronize();
          expect((await outbox.entries()).single.attempted, isTrue);
        } finally {
          outbox.dispose();
        }
      },
    );
    await mount();
    await _until(tester, find.text('NG223'));
    await tester.tap(find.text('NG223').hitTestable().first);
    await _until(tester, find.text('Revert cancellation'));
    await tester.tap(find.text('Revert cancellation').hitTestable());
    await _until(tester, find.text('Save reversion'));
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'cancellation-reversion-confirm');
    await tester.tap(find.text('Save reversion').hitTestable());
    await _until(tester, find.text('Reversion pending'));
    await _capture(binding, 'cancellation-reversion-pending');
    expect(
      fixture.writes.where((request) => request.method == 'DELETE'),
      isEmpty,
    );

    await tester.tap(find.byTooltip('Close details'));
    await _until(tester, find.byKey(const ValueKey('sync-hub')));
    await tester.tap(find.byKey(const ValueKey('sync-hub')));
    await _until(tester, find.text('Sync now'));
    fixture.canAcknowledgeCancellation = true;
    await tester.tap(find.text('Sync now').hitTestable());
    await _until(tester, find.text('No saved changes to send'));

    final attempts = fixture.writes.where((request) => request.method == 'PUT');
    expect(attempts.length, greaterThanOrEqualTo(2));
    for (final attempt in attempts) {
      expect(attempt.body, attempts.first.body);
      expect(attempt.headers['if-match'], '"AAAAAABCAAE="');
    }
    final reversion = fixture.writes
        .where((request) => request.method == 'DELETE')
        .single;
    expect(reversion.url.path, '$_cancellation/$_cancellationReport');
    expect(reversion.headers['if-match'], '"$_creationVersion"');
    expect(reversion.body, isEmpty);
  });

  testWidgets(
    'an acknowledged standalone cancellation stays in My Work offline',
    (tester) async {
      final fixture = _StationFixture(recordStandaloneCancellation: true);
      final mount = await _stationFixture(tester, fixture);
      await mount();

      final myWork = find.text('My Work');
      Finder card(String id) => find
          .byWidgetPredicate(
            (widget) => widget is FlightCard && widget.flight['id'] == id,
          )
          .hitTestable();
      final cancellationCard = card(_standaloneCancellationFlight);
      final existingCard = card('NG221');
      final lastActivity = find.descendant(
        of: cancellationCard,
        matching: find.textContaining('Last activity'),
      );
      final sync = find.byKey(const ValueKey('sync-hub'));

      await _until(tester, myWork);
      await tester.tap(myWork.last.hitTestable());
      await _until(tester, existingCard);
      expect(cancellationCard, findsNothing);
      expect(fixture.historyReads, greaterThan(0));
      final existingActivity = DateTime.parse(
        tester.widget<FlightCard>(existingCard).flight['lastInteractionAtUtc']
            as String,
      );
      fixture.historyUnavailable = true;

      await tester.tap(find.text('Flights').last.hitTestable());
      await _until(tester, cancellationCard);
      await tester.tap(cancellationCard);
      await _until(tester, find.text('Cancel flight'));
      await tester.tap(find.text('Cancel flight').hitTestable());
      await _until(tester, find.text('Flight cancellation'));
      final time = find.text('Cancellation time');
      await _scrollTo(tester, time);
      await tester.tap(time.hitTestable());
      await _acceptStationPicker(tester);
      final savedFrom = DateTime.now().toUtc();
      await tester.tap(find.text('Save').hitTestable());
      final close = find.byTooltip('Close details');
      await _until(tester, close);
      await tester.tap(close.hitTestable());
      await _until(tester, sync);
      await tester.tap(sync.hitTestable());
      await _until(tester, find.text('No saved changes to send'));

      final request = fixture.writes.single;
      expect(request.method, 'PUT');
      expect(request.url.path, _standaloneCancellationPath);
      expect(request.headers['if-match'], '"$_standaloneCancellationVersion"');
      expect(jsonDecode(request.body)['cancellationType'], 'Unplanned');
      await _back(tester);
      await _until(tester, myWork);
      await tester.tap(myWork.last.hitTestable());
      await _until(tester, lastActivity);

      final savedFlight = tester.widget<FlightCard>(cancellationCard);
      final savedAt = DateTime.parse(
        savedFlight.flight['lastInteractionAtUtc'] as String,
      );
      final displayedActivity = tester.widget<Text>(lastActivity).data;
      expect(savedAt.isAfter(existingActivity), isTrue);
      expect(savedAt.isBefore(savedFrom), isFalse);
      expect(
        savedAt.isAfter(fixture.standaloneCancellationReceivedAt),
        isFalse,
      );
      expect(savedFlight.pendingNotice, isNull);

      await _connect(tester, fixture, online: false);
      final historyReads = fixture.historyReads;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await mount();
      await _until(tester, myWork);
      await tester.tap(myWork.last.hitTestable());
      await _until(tester, lastActivity);

      expect(find.text('Showing saved data').hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: cancellationCard, matching: find.text('Canceled')),
        findsOneWidget,
      );
      final reopened = tester.widget<FlightCard>(cancellationCard);
      expect(
        reopened.flight['lastInteractionAtUtc'],
        savedAt.toIso8601String(),
      );
      expect(tester.widget<Text>(lastActivity).data, displayedActivity);
      expect(reopened.pendingNotice, isNull);
      expect(
        tester.getTopLeft(cancellationCard).dy,
        lessThan(tester.getTopLeft(existingCard).dy),
      );
      expect(fixture.historyReads, historyReads);
      expect(fixture.standaloneCancellationWrites, 1);
      await _prepareScreenshots(binding, tester);
      await _capture(binding, 'acknowledged-cancellation-my-work-offline');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('an acknowledged AdHoc create stays in My Work offline', (
    tester,
  ) async {
    final fixture = _StationFixture(adHocResources: true);
    final mount = await _stationFixture(tester, fixture);
    await mount();
    final myWork = find.text('My Work');
    await _until(tester, myWork);
    await tester.tap(myWork.last.hitTestable());
    await _until(tester, find.text('NG221'));
    expect(fixture.historyReads, greaterThan(0));
    fixture.historyUnavailable = true;

    final create = find.byTooltip('Create AdHoc');
    await tester.tap(create.hitTestable());
    await _until(tester, find.text('Is flight'));
    await tester.tap(find.text('Is flight').hitTestable());
    await tester.tap(find.text('Customer').hitTestable());
    await _until(tester, find.text(_customerName));
    await tester.tap(find.text(_customerName).hitTestable());
    await _connect(tester, fixture, online: false);
    final savedFrom = DateTime.now().toUtc();
    await tester.tap(find.text('Save').hitTestable());
    await _until(tester, create);
    expect(fixture.writes, isEmpty);

    final sync = find.byKey(const ValueKey('sync-hub'));
    await tester.tap(sync.hitTestable());
    await _until(tester, find.byType(SyncHub));
    final queue = tester.widget<SyncHub>(find.byType(SyncHub)).queue;
    final queued = (await queue.entries()).single;
    expect(queued.createdAt.isBefore(savedFrom), isFalse);
    await _connect(tester, fixture, online: true);
    await _until(tester, find.text('No saved changes to send'));
    final request = fixture.writes.single;
    expect(request.url.path, '$_flights/adhoc/${queued.flightId}');
    expect(request.headers['if-match'], isNull);
    expect(jsonDecode(request.body)['isFlight'], isFalse);

    await _connect(tester, fixture, online: false);
    final historyReads = fixture.historyReads;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await mount();
    await _until(tester, myWork);
    await tester.tap(myWork.last.hitTestable());
    final card = find
        .byWidgetPredicate(
          (widget) =>
              widget is FlightCard && widget.flight['id'] == queued.flightId,
        )
        .hitTestable();
    await _until(tester, card);
    expect(find.text('Showing saved data').hitTestable(), findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text(_customerName)),
      findsOneWidget,
    );
    final saved = tester.widget<FlightCard>(card);
    expect(
      saved.flight['lastInteractionAtUtc'],
      queued.createdAt.toUtc().toIso8601String(),
    );
    expect(saved.pendingNotice, isNull);
    expect(fixture.writes, hasLength(1));
    expect(fixture.historyReads, historyReads);
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'acknowledged-adhoc-my-work-offline');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'an acknowledged AdHoc planning correction stays in My Work offline',
    (tester) async {
      final fixture = _StationFixture(adHocResources: true);
      fixture._materialized = {
        ...fixture._createdWorkOrder(_amendableNonFlight, {
          'isFlight': false,
          'customerId': _customer,
        }),
        'createdAtUtc': fixture._at(-150),
      };
      final mount = await _stationFixture(tester, fixture);
      await mount();

      Finder card(String id) => find
          .byWidgetPredicate(
            (widget) => widget is FlightCard && widget.flight['id'] == id,
          )
          .hitTestable();
      final myWork = find.text('My Work');
      final edited = card(_amendableNonFlight);
      final earlier = card('NG221');
      await _until(tester, myWork);
      await tester.tap(myWork.last.hitTestable());
      await _until(tester, earlier);
      expect(edited, findsNothing);
      fixture.historyUnavailable = true;

      await tester.tap(find.text('Flights').last.hitTestable());
      final tab = find.widgetWithText(Tab, 'Non-Flights');
      await _until(tester, tab);
      await tester.tap(tab.hitTestable());
      await _until(tester, edited);
      await tester.tap(edited);
      final open = find.text('Open work order');
      await _until(tester, open);
      await tester.tap(open.hitTestable());
      final customer = find.text('Customer');
      await _until(tester, customer);
      await tester.tap(customer.hitTestable());
      final replacement = find.text(_correctedCustomerName);
      await _until(tester, replacement);
      await tester.tap(replacement.hitTestable());
      await _until(tester, customer);
      await _connect(tester, fixture, online: false);
      await tester.tap(find.text('Save').hitTestable());
      final close = find.byTooltip('Close details');
      await _until(tester, close);
      await tester.tap(close.hitTestable());
      expect(fixture.writes, isEmpty);

      final sync = find.byKey(const ValueKey('sync-hub'));
      await _until(tester, sync);
      await tester.tap(sync.hitTestable());
      final hub = find.byType(SyncHub);
      await _until(tester, hub);
      final queue = tester.widget<SyncHub>(hub).queue;
      final staged = (await queue.entries()).single;
      expect(staged.hasAdHocWork, isFalse);
      await _connect(tester, fixture, online: true);
      await _until(tester, find.text('No saved changes to send'));
      final request = fixture.writes.single;
      expect(request.url.path, '$_flights/adhoc/$_amendableNonFlight/details');
      expect(request.headers['if-match'], '"$_creationVersion"');
      expect(
        jsonDecode(request.body),
        containsPair('customerId', _correctedCustomer),
      );

      await _connect(tester, fixture, online: false);
      final historyReads = fixture.historyReads;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await mount();
      await _until(tester, myWork);
      await tester.tap(myWork.last.hitTestable());
      await _until(tester, edited);
      expect(find.text('Showing saved data').hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: edited, matching: replacement),
        findsOneWidget,
      );
      final saved = tester.widget<FlightCard>(edited);
      expect(
        saved.flight['lastInteractionAtUtc'],
        staged.createdAt.toIso8601String(),
      );
      expect(saved.pendingNotice, isNull);
      expect(
        tester.getTopLeft(edited).dy,
        lessThan(tester.getTopLeft(earlier).dy),
      );
      expect(fixture.writes, hasLength(1));
      expect(fixture.historyReads, historyReads);
      await _prepareScreenshots(binding, tester);
      await _capture(binding, 'acknowledged-adhoc-planning-my-work-offline');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a station employee can jump to a share recipient', (
    tester,
  ) async {
    final fixture = _StationFixture(canShare: true);
    final mount = await _stationFixture(tester, fixture);
    await mount();
    await _until(tester, find.text('NG221'));
    await tester.tap(find.text('NG221').first);
    await _until(tester, find.text('Share flight'));
    await tester.tap(find.text('Share flight'));
    await _until(tester, find.text('Avery Hart'));
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'share-recipient-index');

    final index = tester.getRect(
      find.byKey(const ValueKey('share-recipient-index')),
    );
    await tester.tapAt(Offset(index.center.dx, index.bottom - 4));
    await _until(tester, find.text('Zoe Wright'));
    await tester.tap(find.text('Zoe Wright').hitTestable());
    await tester.pump();
    await tester.tap(find.text('Next'));
    await _until(tester, find.byTooltip('Back to recipients'));
    expect(find.widgetWithText(InputChip, 'Zoe Wright'), findsOneWidget);
    await _capture(binding, 'share-message');
    await tester.tap(find.text('Share').hitTestable());
    await _until(tester, find.text('Flight shared.'));
    final request = fixture.writes.single;
    expect(request.url.path, startsWith('$_flights/NG221/shares/'));
    expect(jsonDecode(request.body), {
      'message': null,
      'staffMemberIds': ['employee-${_shareNames.length - 1}'],
    });
  });

  testWidgets('the native share index groups accented and Arabic initials', (
    tester,
  ) async {
    final fixture = _StationFixture(canShare: true, localizedShareRoster: true);
    final mount = await _stationFixture(tester, fixture);
    await mount();
    await _until(tester, find.text('NG221'));
    await tester.tap(find.text('NG221').first.hitTestable());
    final share = find.text('Share flight');
    await _until(tester, share);
    await tester.tap(share.hitTestable());
    final rail = find.byKey(const ValueKey('share-recipient-index'));
    await _until(tester, rail);
    final letters = tester
        .widget<SectionIndex>(find.byType(SectionIndex))
        .letters;
    expect(letters.where({'E', 'É', 'F'}.contains), ['E', 'É', 'F']);
    expect(letters.where({'أ', 'ب'}.contains), ['أ', 'ب']);
    expect(letters, isNot(contains('ا')));
    expect(letters.last, '#');

    final index = tester.getRect(rail);
    final position = letters.indexOf('É');
    await tester.tapAt(
      Offset(
        index.center.dx,
        index.top + index.height * (position + .5) / letters.length,
      ),
    );
    Finder employee(String id) => find.byKey(ValueKey('share-recipient:$id'));
    final composed = employee('accent-first');
    final decomposed = employee('accent-second');
    await _until(tester, decomposed);
    expect(
      tester.getTopLeft(composed).dy,
      lessThan(tester.getTopLeft(decomposed).dy),
    );
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'share-recipient-canonical-order');
    await tester.tap(decomposed.hitTestable());
    await tester.pump();
    expect(tester.widget<CheckboxListTile>(decomposed).value, isTrue);
    expect(tester.widget<CheckboxListTile>(composed).value, isFalse);
    expect(fixture.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final retryNewReturn in [false, true]) {
    testWidgets(
      retryNewReturn
          ? 'a rejected new return keeps the same occurrence through review'
          : 'a return to ramp stays open until a later departure is saved',
      (tester) async {
        final fixture = _StationFixture(
          recordRampArrival: true,
          reviewNewRamp: retryNewReturn,
        );
        final mount = await _stationFixture(tester, fixture);
        await mount();
        await _until(tester, find.text('NG221'));
        await _scrollTo(tester, find.text('NG217'));
        await tester.tap(find.text('NG217').hitTestable());
        await _until(tester, find.text('Open flight'));
        await tester.tap(find.text('Open flight').hitTestable());
        await _until(tester, find.text('Flight operations'));
        await _scrollTo(tester, find.text('Add return to ramp'));
        await tester.tap(find.text('Add return to ramp').hitTestable());
        await _until(tester, find.text('Record actual arrival'));
        await tester.tap(find.text('Record actual arrival').hitTestable());

        final stationArrival = fixture.rampStationArrival;
        await _setRampArrivalHour(tester, stationArrival.hour);
        await _until(tester, find.text('Actual arrival'));
        await tester.tap(find.text('Save').hitTestable());
        await _until(tester, find.byTooltip('Close details'));
        if (retryNewReturn) {
          await tester.tap(find.byTooltip('Close details').hitTestable());
          final sync = find.byKey(const ValueKey('sync-hub'));
          await _until(tester, sync);
          await tester.tap(sync);
          final review = find.text('Review flight');
          await _until(tester, review);
          expect(fixture.writes, hasLength(1));
          await tester.tap(review.hitTestable());
          await _until(tester, find.text('Review saved new return to ramp'));
          await _prepareScreenshots(binding, tester);
          await _capture(binding, 'review-new-return');
          await tester.tap(find.text('Save').hitTestable());
          final confirm = find.text('Save reviewed changes');
          await _until(tester, confirm);
          await tester.tap(confirm.hitTestable());
          await _until(tester, find.text('No saved changes to send'));
          final [first, saved] = fixture.writes;
          expect(first.headers['if-match'], '"$_returnToRampVersion"');
          expect(saved.headers['if-match'], '"$_creationVersion"');
          expect(saved.url, first.url);
          expect(jsonDecode(saved.body), jsonDecode(first.body));
          expect(tester.takeException(), isNull);
          return;
        }
        await _scrollTo(tester, find.text('Return to ramp 1'));
        expect(find.text('Return to ramp 1').hitTestable(), findsOneWidget);

        final request = fixture.writes.single;
        expect(request.method, 'PUT');
        expect(request.url.path, startsWith(_returnToRampPath));
        expect(
          request.url.pathSegments.last,
          matches(RegExp(r'^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$')),
        );
        expect(request.headers['if-match'], '"$_returnToRampVersion"');
        expect(jsonDecode(request.body), {
          'arrival': {'arrivedAtUtc': stationArrival.toUtc().toIso8601String()},
          'services': [],
          'tasks': [],
        });

        await tester.tap(find.byTooltip('Close details').hitTestable());
        await _until(tester, find.text('Scheduled'));
        await _scrollTo(tester, find.text('NG217'));
        await tester.tap(find.text('NG217').hitTestable());
        await _until(tester, find.text('Open flight'));
        await tester.tap(find.text('Open flight').hitTestable());
        await _until(tester, find.text('Flight operations'));
        final occurrence = find.widgetWithText(ListTile, 'Return 1');
        await _scrollTo(tester, occurrence);
        expect(
          find.descendant(
            of: occurrence,
            matching: find.textContaining('Open · '),
          ),
          findsOneWidget,
        );

        await tester.tap(occurrence.hitTestable());
        final depart = find.text('Record actual departure');
        await _scrollTo(tester, depart);
        await tester.tap(depart.hitTestable());
        await _acceptStationPicker(tester);
        await _until(tester, find.text('Actual departure'));
        await tester.tap(find.text('Save').hitTestable());
        final serviceRequired = find.text(
          'Finish at least one service or task before departure from this return to ramp.',
        );
        await _until(tester, serviceRequired);
        expect(fixture.writes, hasLength(1));

        final addService = find.text('Add service');
        await _scrollTo(tester, addService);
        await tester.tap(addService.hitTestable());
        final service = find.widgetWithText(WorkOptionRow, 'Service');
        await _until(tester, service);
        await tester.tap(service.hitTestable());
        await _until(tester, find.text(_rampServiceName));
        await tester.tap(find.text(_rampServiceName).hitTestable());
        await _until(tester, find.text('Service details'));
        await tester.tap(
          find.widgetWithText(WorkDateRow, 'Start').hitTestable(),
        );
        await _acceptStationPicker(tester, wallTime: stationArrival);
        final serviceEnd = stationArrival.add(const Duration(minutes: 2));
        final end = find.widgetWithText(WorkDateRow, 'End');
        await _scrollTo(tester, end);
        expect(tester.widget<WorkDateRow>(end).onChanged, isNull);
        final blocked = find.text('Close staff periods first');
        await _until(tester, blocked);
        await _prepareScreenshots(binding, tester);
        await _capture(binding, 'return-to-ramp-service-end-blocked');
        final performerEnd = find.widgetWithText(WorkDateRow, 'Performer end');
        await _scrollTo(tester, performerEnd);
        expect(tester.widget<WorkDateRow>(performerEnd).onChanged, isNotNull);
        await tester.tap(performerEnd.hitTestable());
        await _acceptStationPicker(tester, wallTime: serviceEnd);
        await _scrollTo(tester, end, delta: -175);
        expect(tester.widget<WorkDateRow>(end).onChanged, isNotNull);
        expect(blocked, findsNothing);
        await tester.tap(end.hitTestable());
        await _acceptStationPicker(tester, wallTime: serviceEnd);
        await tester.tap(find.text('Done').hitTestable());
        await _until(tester, find.text('Save'));
        await _scrollTo(tester, find.text(_rampServiceName));
        expect(serviceRequired, findsNothing);
        await _capture(binding, 'return-to-ramp-close');
        await tester.tap(find.text('Save').hitTestable());
        await _until(tester, find.byTooltip('Close details'));

        expect(fixture.writes, hasLength(2));
        final closure = fixture.writes.last;
        expect(closure.method, 'PUT');
        expect(closure.url, request.url);
        expect(closure.headers['if-match'], '"$_creationVersion"');
        final input = jsonDecode(closure.body) as Map<String, dynamic>;
        expect(
          input['arrival'],
          containsPair(
            'arrivedAtUtc',
            stationArrival.toUtc().toIso8601String(),
          ),
        );
        expect(input['departure'], {
          'departedAtUtc': fixture.rampStationDeparture
              .toUtc()
              .toIso8601String(),
        });
        expect(input['tasks'], isEmpty);
        final [savedService] = input['services'] as List;
        final serviceInput = savedService['input'] as Map<String, dynamic>;
        expect(serviceInput['serviceId'], _rampService);
        expect(
          serviceInput['startUtc'],
          stationArrival.toUtc().toIso8601String(),
        );
        expect(serviceInput['endUtc'], serviceEnd.toUtc().toIso8601String());
        final [performer] = serviceInput['performers'] as List;
        expect(performer, containsPair('staffMemberId', _employee));
        expect(
          performer,
          containsPair('endUtc', serviceEnd.toUtc().toIso8601String()),
        );
        await tester.tap(find.byTooltip('Close details').hitTestable());
        await _until(tester, find.text('Scheduled'));
        await _scrollTo(tester, find.text('NG217'));
        await tester.tap(find.text('NG217').hitTestable());
        await _until(tester, find.text('Open flight'));
        await tester.tap(find.text('Open flight').hitTestable());
        await _until(tester, find.text('Flight operations'));
        await _scrollTo(tester, occurrence);
        expect(
          find.descendant(
            of: occurrence,
            matching: find.textContaining('Closed · '),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('an acknowledged standalone return stays in My Work offline', (
    tester,
  ) async {
    final fixture = _StationFixture(recordRampArrival: true);
    final mount = await _stationFixture(tester, fixture);
    await mount();

    final myWork = find.text('My Work');
    Finder card(String id) => find
        .byWidgetPredicate(
          (widget) => widget is FlightCard && widget.flight['id'] == id,
        )
        .hitTestable();
    final returnCard = card(_returnToRampFlight);
    final existingCard = card('NG221');
    final lastActivity = find.descendant(
      of: returnCard,
      matching: find.textContaining('Last activity'),
    );
    final sync = find.byKey(const ValueKey('sync-hub'));

    await _until(tester, myWork);
    await tester.tap(myWork.last.hitTestable());
    await _until(tester, existingCard);
    expect(returnCard, findsNothing);
    expect(fixture.historyReads, greaterThan(0));
    fixture.historyUnavailable = true;
    fixture.returnDetailUnavailableAfterWrite = true;

    await tester.tap(find.text('Flights').last.hitTestable());
    await _until(tester, find.text('Scheduled'));
    await _scrollTo(tester, find.text('NG217'));
    await tester.tap(find.text('NG217').hitTestable());
    await _until(tester, find.text('Open flight'));
    await tester.tap(find.text('Open flight').hitTestable());
    await _until(tester, find.text('Flight operations'));
    await _scrollTo(tester, find.text('Add return to ramp'));
    await tester.tap(find.text('Add return to ramp').hitTestable());
    await _until(tester, find.text('Record actual arrival'));
    await tester.tap(find.text('Record actual arrival').hitTestable());
    await _setRampArrivalHour(tester, fixture.rampStationArrival.hour);
    await _until(tester, find.text('Actual arrival'));
    await tester.tap(find.text('Save').hitTestable());
    final close = find.byTooltip('Close details');
    await _until(tester, close);
    await tester.tap(close.hitTestable());
    await _until(tester, sync);
    await tester.tap(sync.hitTestable());
    await _until(tester, find.text('No saved changes to send'));
    final request = fixture.writes.single;
    expect(request.method, 'PUT');
    expect(request.url.path, startsWith(_returnToRampPath));
    expect(request.headers['if-match'], '"$_returnToRampVersion"');
    await _back(tester);
    await _until(tester, myWork);
    await tester.tap(myWork.last.hitTestable());
    await _until(tester, lastActivity);

    final activity = tester.widget<Text>(lastActivity).data;
    final savedFlight = tester.widget<FlightCard>(returnCard);
    final savedAt = savedFlight.flight['lastInteractionAtUtc'] as String;
    final initialActivity =
        tester.widget<FlightCard>(existingCard).flight['lastInteractionAtUtc']
            as String;
    expect(
      DateTime.parse(savedAt).isAfter(DateTime.parse(initialActivity)),
      isTrue,
    );
    expect(savedFlight.pendingNotice, isNull);
    expect(
      tester.getTopLeft(returnCard).dy,
      lessThan(tester.getTopLeft(existingCard).dy),
    );

    await _connect(tester, fixture, online: false);
    final readsBeforeReopen = fixture.historyReads;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await mount();
    await _until(tester, myWork);
    await tester.tap(myWork.last.hitTestable());
    await _until(tester, lastActivity);
    expect(find.text('Showing saved data').hitTestable(), findsOneWidget);
    expect(returnCard, findsOneWidget);
    expect(
      find.descendant(of: returnCard, matching: find.text('RTR')),
      findsOneWidget,
    );
    final reopened = tester.widget<FlightCard>(returnCard);
    expect(reopened.flight['lastInteractionAtUtc'], savedAt);
    expect(tester.widget<Text>(lastActivity).data, activity);
    expect(reopened.pendingNotice, isNull);
    expect(
      tester.getTopLeft(returnCard).dy,
      lessThan(tester.getTopLeft(existingCard).dy),
    );
    expect(fixture.historyReads, readsBeforeReopen);
    expect(fixture.writes, hasLength(1));
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'acknowledged-return-my-work-offline');
    await tester.tap(returnCard);
    await _until(
      tester,
      find.text('No saved details for this flight. Reconnect to load them.'),
    );
    expect(find.text('Retry').hitTestable(), findsNothing);
    await _capture(binding, 'acknowledged-return-details-offline');
    expect(tester.takeException(), isNull);
  });

  testWidgets('customer logos match the current flight and reopen offline', (
    tester,
  ) async {
    final fixture = _StationFixture(customerLogos: true);
    final mount = await _stationFixture(tester, fixture);
    Finder card(String id, {bool detail = false}) => find.byWidgetPredicate(
      (widget) =>
          widget is FlightCard &&
          widget.flight['id'] == id &&
          widget.compact == detail,
    );
    Finder logo(Finder card) => find.descendant(
      of: card,
      matching: find.byWidgetPredicate(
        (widget) => widget is RawImage && widget.image != null,
      ),
    );
    await mount();
    await _until(tester, logo(card('NG221')));
    final missing = find.descendant(
      of: card('NG223'),
      matching: find.byIcon(Icons.flight_outlined),
    );
    await _until(tester, missing);
    expect(logo(card('NG223')), findsNothing);
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      fixture.logoReads.map((url) => url.queryParameters),
      containsAll([
        {'expectedVersion': 'air-logo-v1'},
        {'expectedVersion': 'regional-logo-v1'},
      ]),
    );

    await tester.tap(find.text('NG221').hitTestable());
    await _until(tester, logo(card('NG221', detail: true)));
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'flight-detail-customer-logo');
    await tester.tap(find.byTooltip('Close details').hitTestable());
    await _connect(tester, fixture, online: false);
    final acceptedLogoReads = fixture.logoReads.where(
      (url) => url.pathSegments.last == _customer,
    );
    final previousLogoReads = acceptedLogoReads.length;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await mount();
    await _until(tester, logo(card('NG221')));
    await tester.tap(find.text('NG221').hitTestable());
    await _until(tester, logo(card('NG221', detail: true)));
    expect(acceptedLogoReads.length, previousLogoReads);
    expect(
      find.text('Showing saved details. Connect to check for updates.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'open Search flight updates after reconnect and clears on denial',
    (tester) async {
      final fixture = _StationFixture(canShare: true);
      final mount = await _stationFixture(tester, fixture);
      await mount();
      await _until(tester, find.text('Search'));
      await tester.tap(find.text('Search').last.hitTestable());
      final flight = find.text('NG221');
      await _until(tester, flight);
      await tester.tap(flight.first.hitTestable());
      final open = find.text('Open flight');
      final close = find.byTooltip('Close details');
      final saved = find.text(
        'Showing saved details. Connect to check for updates.',
      );
      await _until(tester, open);
      await _connect(tester, fixture, online: false);
      await _until(tester, saved);
      expect(close.hitTestable(), findsOneWidget);
      final share = find.widgetWithText(TextButton, 'Share flight');
      expect(tester.widget<TextButton>(share).onPressed, isNull);

      fixture._scheduled.addAll({
        'rowVersion': _creationVersion,
        'approvalStatus': 'Approved',
        'approvedByDisplayName': 'Casey Ramp',
        'approvedAtUtc': fixture._at(-1),
        'approvedReturnToRampSequence': 1,
        'hasDepartureSubmission': true,
        'departureSubmissions': [
          {'atd': fixture._at(-10)},
        ],
        'returnToRamps': [
          {
            'id': 'b8df2a8f-fcc1-413e-b873-c429bff98c42',
            'sequence': 1,
            'arrivedAtUtc': fixture._at(-7),
            'departedAtUtc': fixture._at(-4),
            'canEdit': false,
          },
        ],
        'canShare': false,
      });
      await _connect(tester, fixture, online: true);
      await _until(tester, find.textContaining('Casey Ramp'));
      expect(close.hitTestable(), findsOneWidget);
      expect(open, findsNothing);
      expect(share, findsNothing);
      expect(saved, findsNothing);
      await _prepareScreenshots(binding, tester);
      await _capture(binding, 'search-flight-details-reconnected');
      await _scrollTo(tester, find.text('Return to ramp 1'));
      expect(find.text('Return to ramp 1').hitTestable(), findsOneWidget);

      await _connect(tester, fixture, online: false);
      fixture.denyScheduledDetail = true;
      await _connect(tester, fixture, online: true);
      await _until(tester, find.text('This flight is no longer available.'));
      expect(find.textContaining('Casey Ramp'), findsNothing);
      expect(find.text('Return to ramp 1'), findsNothing);
      expect(fixture.writes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'staff can revise a saved return after its upload reply was lost',
    (tester) async {
      final fixture = _StationFixture(
        recordRampArrival: true,
        editAttemptedRamp: true,
      );
      const originalRemarks = 'Ramp inspection started.';
      const revisedRemarks = 'Ramp inspection confirmed by the lead.';
      final mount = await _stationFixture(
        tester,
        fixture,
        seed: (api) async {
          final queue = OperationsQueue(api, autoSynchronize: false);
          try {
            await queue.enqueue(
              id: 'editable-return',
              flightId: _returnToRampFlight,
              label: 'NG217 · Return to ramp',
              method: 'PUT',
              path: _reviewReturnPath,
              ifMatch: _returnToRampVersion,
              body: {
                'arrival': {
                  'arrivedAtUtc': fixture.rampStationArrival
                      .toUtc()
                      .toIso8601String(),
                  'remarks': originalRemarks,
                },
                'services': [],
                'tasks': [],
              },
              returnToRampCreation: ReturnToRampCreation.fromDetail(
                fixture._departed,
                _reviewedReturn,
              ),
            );
            await queue.synchronize();
            expect((await queue.entries()).single.attempted, isTrue);
            expect(fixture.writes, hasLength(1));
          } finally {
            queue.dispose();
          }
        },
      );
      await mount();
      await _until(tester, find.text('NG221'));
      final flight = find.text('NG217');
      await _scrollTo(tester, flight);
      await tester.tap(flight.hitTestable());
      final open = find.text('Open flight');
      await _until(tester, open);
      await _connect(tester, fixture, online: false);
      await tester.tap(open.hitTestable());
      await _until(tester, find.text('Flight operations'));
      final savedReturn = find.widgetWithText(ListTile, 'Return 1');
      await _scrollTo(tester, savedReturn);
      await tester.tap(savedReturn.hitTestable());
      await _until(
        tester,
        find.text('Earlier save will retry before these edits'),
      );
      expect(find.textContaining('· Return 1'), findsOneWidget);
      await _prepareScreenshots(binding, tester);
      await _capture(binding, 'edit-saved-return-during-retry');
      final remarks = find.descendant(
        of: find.widgetWithText(WorkTextRow, 'Arrival remarks'),
        matching: find.byType(EditableText),
      );
      await _scrollTo(tester, remarks);
      expect(
        tester.widget<EditableText>(remarks).controller.text,
        originalRemarks,
      );
      final attemptsBeforeEdit = fixture.writes.length;
      await tester.enterText(remarks, revisedRemarks);
      final save = find.text('Save');
      await _until(tester, save);
      await tester.tap(save.hitTestable());
      final close = find.byTooltip('Close details');
      await _until(tester, close);
      expect(fixture.writes, hasLength(attemptsBeforeEdit));
      expect(
        (fixture._departed['returnToRamps'] as List).single['arrivalRemarks'],
        originalRemarks,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await mount();
      final sync = find.byKey(const ValueKey('sync-hub'));
      await _until(tester, sync);
      await tester.tap(sync.hitTestable());
      await _until(tester, find.textContaining('NG217 · Return to ramp'));
      fixture.allowRampReplay = true;
      await _connect(tester, fixture, online: true);
      final syncNow = find.widgetWithText(FilledButton, 'Sync now');
      await _until(tester, syncNow);
      await tester.tap(syncNow.hitTestable());
      await tester.pump();
      await _until(tester, find.text('No saved changes to send'));
      final acceptedEdits = fixture.writes
          .where(
            (request) => request.headers['if-match'] == '"$_creationVersion"',
          )
          .toList();
      expect(acceptedEdits, hasLength(1));
      expect(fixture.writes.last, same(acceptedEdits.single));
      for (final request in fixture.writes.take(fixture.writes.length - 1)) {
        expect(request.url.path, _reviewReturnPath);
        expect(request.bodyBytes, fixture.writes.first.bodyBytes);
        expect(request.headers['if-match'], '"$_returnToRampVersion"');
      }
      expect(acceptedEdits.single.url.path, _reviewReturnPath);
      expect(
        jsonDecode(acceptedEdits.single.body)['arrival']['remarks'],
        revisedRemarks,
      );
      expect(
        (fixture._departed['returnToRamps'] as List).single['arrivalRemarks'],
        revisedRemarks,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a new return waits for saved flight work across reconnection', (
    tester,
  ) async {
    final fixture = _StationFixture(
      recordRampArrival: true,
      chainRampWithWork: true,
    );
    final mount = await _stationFixture(
      tester,
      fixture,
      seed: (api) async {
        final queue = OperationsQueue(api, autoSynchronize: false);
        try {
          final departure =
              (fixture._departed['departureSubmissions'] as List).single
                  as Map<String, dynamic>;
          await queue.enqueue(
            id: 'saved-flight-work',
            flightId: _returnToRampFlight,
            label: 'NG217 · Operational work',
            method: 'PUT',
            path:
                '/api/v1/operations/flights/$_returnToRampFlight/operations-batch',
            ifMatch: _returnToRampVersion,
            body: {
              'departure': {
                'atd': departure['atd'],
                'targetSubmissionId': departure['id'],
                'remarks': 'Work order checked before return.',
              },
            },
            actualsReviewBase: {
              'flightId': _returnToRampFlight,
              'stationId': _station,
              'staffMemberId': _employee,
              'rowVersion': _returnToRampVersion,
              'departure': {
                'atd': departure['atd'],
                'targetSubmissionId': departure['id'],
                'remarks': null,
              },
            },
          );
        } finally {
          queue.dispose();
        }
      },
    );
    await mount();
    await _until(tester, find.text('NG221'));
    final flight = find.text('NG217');
    await _scrollTo(tester, flight);
    await tester.tap(flight.hitTestable());
    final open = find.text('Open flight');
    await _until(tester, open);
    await _connect(tester, fixture, online: false);
    await tester.tap(open.hitTestable());
    await _until(tester, find.text('Flight operations'));
    final add = find.text('Add return to ramp');
    await _scrollTo(tester, add);
    await tester.tap(add.hitTestable());
    final arrive = find.text('Record actual arrival');
    await _until(tester, arrive);
    await tester.tap(arrive.hitTestable());
    await _setRampArrivalHour(tester, fixture.rampStationArrival.hour);
    await _until(tester, find.text('Actual arrival'));
    await tester.tap(find.text('Save').hitTestable());
    final close = find.byTooltip('Close details');
    await _until(tester, close);
    expect(fixture.writes, isEmpty);
    await tester.tap(close.hitTestable());
    final sync = find.byKey(const ValueKey('sync-hub'));
    await _until(tester, sync);
    await tester.tap(sync.hitTestable());
    await _until(tester, find.text('Sync now'));
    final normalCard = find.text('NG217 · Operational work');
    await _scrollTo(tester, normalCard);
    final returnCard = find.textContaining('NG217 · Return to ramp');
    await _scrollTo(tester, returnCard);
    expect(
      find.text('Waiting for earlier work to sync').hitTestable(),
      findsOneWidget,
    );
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'return-to-ramp-waits-for-flight-work');

    fixture.rampWritesAvailable = true;
    await _connect(tester, fixture, online: true);
    await tester.scrollUntilVisible(
      find.text('Network available'),
      -175,
      scrollable: _verticalList().first,
    );
    final syncNow = find.widgetWithText(FilledButton, 'Sync now');
    await _until(tester, syncNow);
    await tester.tap(syncNow.hitTestable());
    await tester.pump();
    await _until(tester, syncNow);
    expect(fixture.writes, hasLength(2));
    await _until(tester, find.text('No saved changes to send'));
    final [normal, returned] = fixture.writes;
    expect(normal.url.path, endsWith('/operations-batch'));
    expect(normal.headers['if-match'], '"$_returnToRampVersion"');
    expect(returned.url.path, startsWith(_returnToRampPath));
    expect(returned.headers['if-match'], '"$_creationVersion"');
    expect(
      jsonDecode(returned.body)['arrival']['arrivedAtUtc'],
      fixture.rampStationArrival.toUtc().toIso8601String(),
    );
    expect(
      (fixture._departed['returnToRamps'] as List).single['id'],
      returned.url.pathSegments.last,
    );
    expect(tester.takeException(), isNull);
  });

  for (final downloadedReturn in [false, true]) {
    testWidgets(
      downloadedReturn
          ? 'a downloaded return stays versioned and preserves a colleague’s work'
          : 'return review edits the same occurrence and keeps recorded work',
      (tester) async {
        final fixture = _StationFixture(
          reviewRamp: true,
          reviewRampFromDownload: downloadedReturn,
        );
        final mount = await _stationFixture(
          tester,
          fixture,
          seed: (api) async {
            final queue = OperationsQueue(api, autoSynchronize: false);
            try {
              final recordedServices =
                  (fixture._returnForReview['services'] as List)
                      .cast<Map<String, dynamic>>();
              await queue.enqueue(
                id: 'saved-return-to-ramp',
                flightId: _returnToRampFlight,
                label: 'NG217 · Return to ramp',
                method: 'PUT',
                path: _reviewReturnPath,
                ifMatch: '"$_returnToRampVersion"',
                body: {
                  'arrival': {
                    'arrivedAtUtc': fixture._at(-35),
                    'remarks': _savedReturnRemarks,
                  },
                  'services': [
                    if (downloadedReturn)
                      for (final service in recordedServices)
                        {
                          'recordId': service['id'],
                          'input': workRecordInput(
                            service,
                            task: false,
                            preserveAttachments: true,
                          ),
                        },
                  ],
                  'tasks': [],
                },
                returnToRampReviewBase: downloadedReturn
                    ? queue.captureReturnToRampReviewBase(
                        fixture._departed,
                        _reviewedReturn,
                      )
                    : null,
              );
              await queue.synchronize();
              expect(
                (await queue.entries()).single.state,
                QueuedOperationState.review,
              );
            } finally {
              queue.dispose();
            }
          },
        );
        await mount();
        if (downloadedReturn) {
          await _until(tester, find.text('NG221'));
          final flight = find.text('NG217');
          await _scrollTo(tester, flight);
          await tester.tap(flight.hitTestable());
          await _until(tester, find.text('Open flight'));
          await tester.tap(find.byTooltip('Close details').hitTestable());
          await _connect(tester, fixture, online: false);
        }
        final sync = find.byKey(const ValueKey('sync-hub'));
        await _until(tester, sync);
        await tester.tap(sync);
        final review = find.text('Review flight');
        await _until(tester, review);
        await tester.tap(review.hitTestable());
        if (downloadedReturn) {
          final downloaded = find.text('Review downloaded work');
          await _until(tester, downloaded);
          await tester.tap(downloaded.hitTestable());
        }
        final comparison = find.text('Compare saved return to ramp');
        await _until(tester, comparison);
        expect(find.textContaining(_recordedReturnRemarks), findsWidgets);
        expect(find.textContaining(_savedReturnRemarks), findsOneWidget);
        expect(fixture.writes, hasLength(1));
        await _prepareScreenshots(binding, tester);
        await _capture(
          binding,
          downloadedReturn
              ? 'review-downloaded-return'
              : 'review-return-to-ramp',
        );

        if (downloadedReturn) {
          final keep = find.text('Keep recorded values for conflicts');
          await _scrollTo(tester, keep);
          await tester.tap(keep.hitTestable());
        }

        final update = find.text('Update arrival details');
        await _scrollTo(tester, update);
        await tester.tap(update.hitTestable());
        final remarks = find.descendant(
          of: find.widgetWithText(WorkTextRow, 'Arrival remarks'),
          matching: find.byType(EditableText),
        );
        await _scrollTo(tester, remarks);
        expect(
          tester.widget<EditableText>(remarks).controller.text,
          _recordedReturnRemarks,
        );
        await tester.enterText(remarks, _resolvedReturnRemarks);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await _until(tester, find.text('Save'));
        await tester.tap(find.text('Save').hitTestable());
        final confirm = find.text(
          downloadedReturn ? 'Save on this device' : 'Save reviewed changes',
        );
        await _until(tester, confirm);
        expect(fixture.writes, hasLength(1));
        await tester.tap(confirm.hitTestable());
        if (downloadedReturn) {
          await _until(tester, find.text('Changes saved on this device'));
          expect(fixture.writes, hasLength(1));
          await _connect(tester, fixture, online: true);
        }
        await _until(tester, find.text('No saved changes to send'));

        final [initial, saved] = fixture.writes;
        expect(initial.url.path, _reviewReturnPath);
        expect(saved.url.path, _reviewReturnPath);
        expect(saved.headers['if-match'], '"$_creationVersion"');
        final body = jsonDecode(saved.body) as Map<String, dynamic>;
        expect(body['arrival'], {
          'arrivedAtUtc': fixture._at(-34),
          'remarks': _resolvedReturnRemarks,
        });
        final [service] = body['services'] as List;
        expect(service['recordId'], _recordedReturnService);
        expect(
          service['input'],
          containsPair('notes', 'Recorded stand inspection.'),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a station employee can invite another employee', (tester) async {
    final fixture = _StationFixture(employeeInvitations: true);
    final mount = await _stationFixture(tester, fixture);
    await mount();
    await _until(tester, find.text('NG221'));
    await tester.tap(find.text('NG221').hitTestable().first);
    await _until(tester, find.text('Invite'));

    fixture.invitationRowVersion = _invitationVersion;
    await tester.tap(find.text('Invite').hitTestable());
    await _until(tester, find.text('Invite employees'));
    await _until(tester, find.text(_inviteeName));
    expect(find.text(_remainingInviteeName).hitTestable(), findsOneWidget);
    await tester.tap(find.text(_inviteeName).hitTestable());
    await tester.pump();
    await tester.tap(find.text('Send invite').hitTestable());
    await _until(tester, find.text('Employees invited.'));
    expect(find.byTooltip('Close details').hitTestable(), findsOneWidget);

    final request = fixture.writes.single;
    expect(request.method, 'POST');
    expect(request.url.path, '$_flights/$_invitationFlight/invite');
    expect(request.headers['if-match'], '"$_invitationVersion"');
    expect(jsonDecode(request.body), {
      'staffMemberIds': [_invitee],
    });
  });

  testWidgets(
    'station invitation conflict requires explicit recipient review',
    (tester) async {
      final fixture = _StationFixture(
        employeeInvitations: true,
        invitationConflict: true,
      )..invitationRowVersion = _invitationVersion;
      final mount = await _stationFixture(tester, fixture);
      await mount();
      await _until(tester, find.text('NG221'));
      await tester.tap(find.text('NG221').hitTestable().first);
      await _until(tester, find.text('Invite'));
      await tester.tap(find.text('Invite').hitTestable());
      await _until(tester, find.text(_inviteeName));

      final send = find.widgetWithText(FilledButton, 'Send invite');
      expect(tester.widget<FilledButton>(send).enabled, isFalse);
      await tester.tap(find.text(_remainingInviteeName).hitTestable());
      await tester.pump();
      await tester.tap(find.text(_inviteeName).hitTestable());
      await tester.pump();
      expect(tester.widget<FilledButton>(send).enabled, isTrue);
      await tester.tap(send.hitTestable());

      final unavailable = find.byKey(
        const ValueKey('unavailable-invitee:$_invitee'),
      );
      await _until(tester, unavailable);
      expect(fixture.writes, hasLength(1));
      expect(tester.widget<FilledButton>(send).enabled, isFalse);
      expect(find.text('2 selected').hitTestable(), findsOneWidget);
      expect(
        find.text('No longer available. Clear this selection.'),
        findsOneWidget,
      );
      expect(
        find.text('Refresh available employees').hitTestable(),
        findsOneWidget,
      );
      await _prepareScreenshots(binding, tester);
      await _capture(binding, 'invitation-conflict');

      await tester.tap(unavailable.hitTestable());
      await _until(tester, find.text('1 selected'));
      expect(unavailable, findsNothing);
      expect(tester.widget<FilledButton>(send).enabled, isTrue);
      await tester.tap(send.hitTestable());
      await _until(tester, find.text('Employees invited.'));

      final [first, retried] = fixture.writes;
      for (final request in [first, retried]) {
        expect(request.method, 'POST');
        expect(request.url.path, '$_flights/$_invitationFlight/invite');
      }
      expect(first.headers['if-match'], '"$_invitationVersion"');
      expect(jsonDecode(first.body), {
        'staffMemberIds': [_invitee, _remainingInvitee],
      });
      expect(retried.headers['if-match'], '"$_reviewedInvitationVersion"');
      expect(jsonDecode(retried.body), {
        'staffMemberIds': [_remainingInvitee],
      });
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('station Search completes open work without rewriting it', (
    tester,
  ) async {
    final fixture = _StationFixture(closeSearchTask: true);
    final mount = await _stationFixture(tester, fixture);
    await mount();
    await _until(tester, find.text('Search'));
    await tester.tap(find.text('Search').last.hitTestable());
    await _until(tester, find.text('NG227'));
    await tester.tap(find.text('NG227').hitTestable());
    await _until(tester, find.text('Open flight'));
    await tester.tap(find.text('Open flight').hitTestable());
    await _until(tester, find.text('Flight operations'));
    final task = find.text('Major task');
    await _scrollTo(tester, task);
    expect(find.text('Add task'), findsNothing);
    expect(find.byTooltip('Remove task'), findsNothing);
    await tester.tap(task.hitTestable());
    await _until(tester, find.text('Complete task'));
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'search-complete-task');

    final start = find.widgetWithText(WorkDateRow, 'Start');
    final end = find.widgetWithText(WorkDateRow, 'End');
    final station = tz.getLocation('America/Chicago');
    DateTime closeAt(int minutes) => tz.TZDateTime.from(
      fixture.closeStart.add(Duration(minutes: minutes)),
      station,
    );
    expect(tester.widget<WorkDateRow>(start).onChanged, isNull);
    final done = find.text('Done').hitTestable();
    await _scrollTo(tester, end);
    final blocked = find.text('Close staff and resource periods first');
    expect(tester.widget<WorkDateRow>(end).onChanged, isNull);
    expect(blocked.hitTestable(), findsOneWidget);
    await tester.tap(end.hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoDatePicker), findsNothing);
    expect(find.byType(DatePickerDialog), findsNothing);
    expect(tester.widget<WorkDateRow>(end).value, isNull);
    await _capture(binding, 'search-task-end-blocked');
    await tester.tap(done);
    await _until(tester, blocked);
    final needsEnd = find.text('Choose an end time to complete this work.');
    expect(needsEnd, findsNothing);
    expect(fixture.writes, isEmpty);

    final operator = find.text('Ramp Operator');
    await _scrollTo(tester, operator);
    await tester.tap(operator.hitTestable());
    final performerEnd = find.widgetWithText(WorkDateRow, 'Performer end');
    await _scrollTo(tester, performerEnd);
    expect(tester.widget<WorkDateRow>(performerEnd).onChanged, isNotNull);
    await tester.tap(performerEnd.hitTestable());
    await _acceptStationPicker(tester, wallTime: closeAt(1));
    await _scrollTo(tester, end, delta: -175);
    expect(tester.widget<WorkDateRow>(end).onChanged, isNull);
    expect(
      find.text('Close resource periods first').hitTestable(),
      findsOneWidget,
    );

    final durationResource = find.text(_searchDurationName);
    for (final duration in [1, 2]) {
      await _scrollTo(tester, durationResource);
      await tester.tap(durationResource.hitTestable());
      await _until(tester, find.text('Resource details'));
      await _scrollTo(tester, end);
      expect(tester.widget<WorkDateRow>(end).onChanged, isNotNull);
      await tester.tap(end.hitTestable());
      await _acceptStationPicker(tester, wallTime: closeAt(duration));
      await tester.tap(done);
      await _until(tester, find.text('Complete task'));
    }
    expect(fixture.writes, isEmpty);
    await _scrollTo(tester, end, delta: -175);
    expect(tester.widget<WorkDateRow>(end).onChanged, isNotNull);
    expect(find.text('Close resource periods first'), findsNothing);
    await _capture(binding, 'search-task-end-ready');
    await tester.tap(done);
    await _until(tester, needsEnd);
    expect(find.descendant(of: end, matching: needsEnd), findsOneWidget);
    expect(end.hitTestable(), findsOneWidget);
    await _capture(binding, 'search-task-missing-end');
    await tester.tap(end.hitTestable());
    await _acceptStationPicker(tester, wallTime: closeAt(3));
    expect(needsEnd, findsNothing);
    await tester.tap(done);
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester
          .widgetList<WorkNotice>(find.byType(WorkNotice))
          .where((notice) => notice.error)
          .map((notice) => notice.message),
      isEmpty,
    );
    await _until(tester, find.text('Flight operations'));
    await _scrollTo(tester, task);
    await tester.tap(task.hitTestable());
    await _until(tester, find.text('Complete task'));
    await _scrollTo(tester, operator);
    await tester.tap(operator.hitTestable());
    await _scrollTo(tester, performerEnd);
    expect(tester.widget<WorkDateRow>(performerEnd).onChanged, isNotNull);
    await tester.tap(performerEnd.hitTestable());
    await _acceptStationPicker(tester, wallTime: closeAt(2));
    await tester.tap(done);
    await _until(tester, find.text('Flight operations'));
    await tester.tap(find.text('Save').hitTestable());
    await _until(tester, find.byTooltip('Close details'));
    for (var frame = 0; frame < 60 && fixture.writes.isEmpty; frame++) {
      await tester.pump(const Duration(milliseconds: 250));
    }

    final write = fixture.writes.single;
    expect(write.url.path, _searchClosePath);
    expect(write.headers['if-match'], '"AAAAAABCAAE="');
    final body = jsonDecode(write.body) as Map<String, dynamic>;
    expect(body.keys, ['taskChanges']);
    final [change] = body['taskChanges'] as List<dynamic>;
    expect(change['recordId'], _searchTask);
    final input = change['input'] as Map<String, dynamic>;
    final startUtc = fixture.closeStart;
    final correctedEnd = startUtc.add(const Duration(minutes: 2));
    expect(input['taskType'], 0);
    expect(input['customerReferenceNumber'], 'CHK-37');
    expect(input['notes'], _searchTaskNotes);
    expect(input['startUtc'], startUtc.toIso8601String());
    expect(
      input['endUtc'],
      startUtc.add(const Duration(minutes: 3)).toIso8601String(),
    );
    final [open, recorded] = input['performers'] as List<dynamic>;
    expect(open['notes'], 'Original performer remarks');
    expect(open['endUtc'], correctedEnd.toIso8601String());
    expect(
      recorded['endUtc'],
      startUtc.add(const Duration(minutes: 1)).toIso8601String(),
    );
    final [duration, quantity] = input['tools'] as List<dynamic>;
    expect(duration['endUtc'], correctedEnd.toIso8601String());
    expect(duration['notes'], 'Originally checked out');
    expect(quantity['quantity'], 2);
    expect(input.containsKey('attachments'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('inbox actions and account preferences stay independent', (
    tester,
  ) async {
    final fixture = _StationFixture(additionalNotice: true);
    final mount = await _stationFixture(tester, fixture);
    await mount();
    await _until(tester, find.text('Inbox'));
    await tester.tap(find.text('Inbox').last);
    final assignment = find.text('Flight assignment updated');
    final handover = find.text('Station handover');
    await _until(tester, assignment);
    await _until(tester, handover);

    await tester.tap(find.byTooltip('Notification settings'));
    final assignments = find.widgetWithText(
      SwitchListTile,
      'Flight assignments',
    );
    await _until(tester, assignments);
    expect(tester.widget<SwitchListTile>(assignments).value, isTrue);
    await tester.tap(assignments);
    await _until(tester, find.text('Flight invitations'));
    expect(tester.widget<SwitchListTile>(assignments).value, isFalse);

    final emails = find.widgetWithText(SwitchListTile, 'Work order emails');
    await _scrollTo(tester, emails);
    expect(tester.widget<SwitchListTile>(emails).value, isFalse);
    await tester.tap(emails);
    await _until(tester, emails);
    expect(tester.widget<SwitchListTile>(emails).value, isTrue);
    await _back(tester);
    await _until(tester, assignment);
    expect(handover, findsOneWidget);

    final actions = find.descendant(
      of: find.byKey(const ValueKey('notice-fixture')),
      matching: find.byTooltip('Message actions'),
    );
    await tester.tap(actions.hitTestable());
    final delete = find.text('Delete').hitTestable();
    await _until(tester, delete);
    await tester.tap(delete);
    await _until(tester, handover);
    expect(assignment, findsNothing);

    final deleteAll = find.byTooltip('Delete all messages');
    await tester.tap(deleteAll);
    await _until(tester, find.text('Delete all messages?'));
    await tester.tap(find.text('Cancel'));
    await _until(tester, handover);
    expect(
      fixture.writes.any((write) => write.url.path.endsWith('/archive-all')),
      isFalse,
    );
    await tester.tap(deleteAll);
    await _until(tester, find.text('Delete all').hitTestable());
    await tester.tap(find.text('Delete all').hitTestable());
    await _until(tester, find.text('No notifications'));

    expect(
      fixture.writes.map((request) => (request.method, request.url.path)),
      [
        ('POST', '$_inbox/read-inbox'),
        ('PATCH', '$_inbox/preferences'),
        ('PUT', '/api/v1/identity/me/work-order-email-preference'),
        ('POST', '/api/v1/notifications/notice-fixture/archive'),
        ('POST', '$_inbox/archive-all'),
      ],
    );
    expect(fixture.writes.first.body, contains('throughCreatedAtUtc'));
    expect(jsonDecode(fixture.writes[1].body), {
      'key': 'flightAssignments',
      'enabled': false,
    });
    expect(jsonDecode(fixture.writes[2].body), {'enabled': true});
    expect(tester.takeException(), isNull);
  });

  testWidgets('system alerts open the exact flight or refresh Scheduled', (
    tester,
  ) async {
    final fixture = _StationFixture(closeSearchTask: true);
    late String ownerScope;
    final mount = await _stationFixture(
      tester,
      fixture,
      seed: (api) async => ownerScope = api.ownerScope,
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    Map<String, String>? tap;
    final receipts = <String>[];
    messenger.setMockMethodCallHandler(remoteNotificationsChannel, (
      call,
    ) async {
      expect(call.arguments['scope'], ownerScope);
      if (call.method == 'peekTap') return tap;
      if (call.method != 'ackTap') return null;
      final receipt = call.arguments['tapId'] as String;
      expect(receipt, tap?['tapId']);
      receipts.add(receipt);
      tap = null;
      return true;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(remoteNotificationsChannel, null);
    });

    Future<void> openAlert(String notification, {String? flightId}) async {
      tap = {
        'tapId': 'receipt-$notification',
        'notificationId': notification,
        'flightId': ?flightId,
      };
      await messenger.handlePlatformMessage(
        remoteNotificationsChannel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('remoteTapped'),
        ),
        null,
      );
      await tester.pumpAndSettle();
    }

    await mount();
    final scheduled = find.text('NG221');
    final target = find.text('NG227');
    final perLanding = find.text('Per Landing').hitTestable();
    final sheet = find.byType(DraggableScrollableSheet);
    await _until(tester, scheduled);
    expect(target, findsNothing);
    await tester.tap(perLanding);
    await _until(tester, find.text('NG230'));

    await openAlert(_flightAlertId, flightId: _searchCloseFlight);
    await _until(tester, find.descendant(of: sheet, matching: target));
    expect(fixture.remoteAlertReads, [_flightAlertId]);
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'remote-alert-flight-details');

    await tester.tap(find.byTooltip('Close details').hitTestable());
    await _until(tester, scheduled.hitTestable());
    await tester.tap(perLanding);
    await _until(tester, find.text('NG230'));
    final beforeSummary = fixture.scheduledReads;
    await openAlert(_scheduleAlertId);
    await tester.pump(const Duration(milliseconds: 500));
    await _until(tester, scheduled.hitTestable());

    expect(sheet, findsNothing);
    expect(fixture.scheduledReads, greaterThan(beforeSummary));
    expect(fixture.remoteAlertReads, [_flightAlertId, _scheduleAlertId]);
    expect(fixture.inboxReadCutoffs, isEmpty);
    expect(receipts, ['receipt-$_flightAlertId', 'receipt-$_scheduleAlertId']);
    expect(tester.takeException(), isNull);
  });

  if (_testAlertPermission && Platform.isAndroid) {
    testWidgets('Android offers flight alerts once after sign-in', (
      tester,
    ) async {
      final mount = await _stationFixture(tester, _StationFixture());
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      // The native settings channel stays real while the synthetic build
      // avoids Firebase enrollment and network calls.
      messenger.setMockMethodCallHandler(remoteNotificationsChannel, (_) async {
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(remoteNotificationsChannel, null);
      });
      const settings = MethodChannel('nags.operations/settings');
      final offer = find.text('Allow flight alerts');
      final scheduled = find.text('NG221').hitTestable();

      expect(await backgroundSyncChannel.invokeMethod<bool>('claim'), isTrue);
      await mount();
      await _until(tester, offer);
      expect(
        await settings.invokeMethod<String>('notificationPermission'),
        'prompt',
      );
      await _prepareScreenshots(binding, tester);
      await _capture(binding, 'flight-alert-permission-offer');
      await tester.tap(find.text('Not now').hitTestable());
      await _until(tester, scheduled);
      await tester.pumpAndSettle();
      expect(offer, findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await mount();
      await _until(tester, scheduled);
      await tester.pumpAndSettle();
      expect(offer, findsNothing);
      expect(
        await settings.invokeMethod<String>('notificationPermission'),
        'prompt',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('deleting an Inbox message preserves the next page boundary', (
    tester,
  ) async {
    final fixture = _StationFixture(paginateInbox: true);
    final mount = await _stationFixture(tester, fixture);
    await mount();
    await _until(tester, find.text('Inbox'));
    await tester.tap(find.text('Inbox').last);

    final newest = find.text(_pagedInboxTitle(0));
    await _until(tester, newest);
    expect(fixture.inboxPages, [1]);

    final actions = find.descendant(
      of: find.byKey(const ValueKey(_pagedInboxFirst)),
      matching: find.byTooltip('Message actions'),
    );
    await tester.tap(actions.hitTestable());
    final delete = find.text('Delete').hitTestable();
    await _until(tester, delete);
    await tester.tap(delete);
    await _until(tester, find.text(_pagedInboxTitle(1)));
    expect(newest, findsNothing);
    expect(fixture.writes.single.url.path, _pagedInboxArchive);

    // This message was the first row of page 2. The deletion moved it into
    // page 1, so continuing at the old offset would leave it out of the feed.
    final shifted = find.text(_pagedInboxTitle(20));
    await _scrollTo(tester, shifted);
    expect(shifted.hitTestable(), findsOneWidget);
    final oldest = find.text(_pagedInboxTitle(_pagedInboxCount - 1));
    await _scrollTo(tester, oldest);
    expect(oldest.hitTestable(), findsOneWidget);
    expect(fixture.inboxPages, [1, 1, 2]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an offline Inbox replay does not relabel the next visit', (
    tester,
  ) async {
    final fixture = _StationFixture();
    final mount = await _stationFixture(
      tester,
      fixture,
      seed: (api) async {
        final controller = NotificationsController(api);
        try {
          await controller.refresh();
          await controller.refreshUnreadCount();
        } finally {
          controller.dispose();
        }
      },
    );
    fixture.online = false;
    await mount();
    final inbox = find.text('Inbox');
    final assignment = find.text('Flight assignment updated');
    final newHeading = find.text('New');
    await _until(tester, inbox);
    await tester.tap(inbox.last.hitTestable());
    await _until(tester, assignment);
    expect(newHeading, findsOneWidget);
    expect(fixture.inboxReadCutoffs, isEmpty);

    await tester.tap(find.text('Flights').last.hitTestable());
    await _until(tester, find.text('Scheduled'));
    await tester.tap(inbox.last.hitTestable());
    await _until(tester, assignment);
    expect(newHeading.hitTestable(), findsNothing);

    await _connect(tester, fixture, online: true);
    for (
      var attempt = 0;
      attempt < 40 && fixture.inboxReadCutoffs.isEmpty;
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await _until(tester, assignment);
    expect(fixture.inboxReadCutoffs, [fixture.initialNoticeAt]);
    expect(newHeading.hitTestable(), findsNothing);

    fixture.freshInboxNotice = true;
    await tester.drag(assignment.hitTestable(), const Offset(0, 340));
    final fresh = find.text('New dispatch update');
    await _until(tester, fresh);
    await _until(tester, newHeading);
    final dateHeading = find.textContaining(RegExp(r'^(Today|Yesterday)$'));
    await _until(tester, dateHeading);
    expect(
      tester.getTopLeft(fresh).dy,
      lessThan(tester.getTopLeft(dateHeading).dy),
    );
    expect(
      tester.getTopLeft(assignment).dy,
      greaterThan(tester.getTopLeft(dateHeading).dy),
    );
    expect(fixture.inboxReadCutoffs, [
      fixture.initialNoticeAt,
      fixture.freshNoticeAt,
    ]);
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'inbox-after-offline-read-replay');
    expect(tester.takeException(), isNull);
  });

  testWidgets('an approved flight shows attribution and readable details', (
    tester,
  ) async {
    final fixture = _StationFixture(approvedFlight: true);
    final mount = await _stationFixture(tester, fixture);
    await mount();
    await _until(tester, find.text('NG221'));
    final semantics = tester.ensureSemantics();
    try {
      await tester.pump();
      expect(
        find.bySemanticsLabel(RegExp('Flight approved and locked')),
        findsWidgets,
      );
    } finally {
      semantics.dispose();
    }
    await tester.tap(find.text('NG221').first.hitTestable());
    await _until(tester, find.textContaining('approved by Morgan Ellis'));
    expect(find.text('Open flight'), findsNothing);
    expect(find.text('Invite'), findsNothing);
    expect(find.text('Cancel flight'), findsNothing);
    expect(find.text('Export Work Order').hitTestable(), findsOneWidget);
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'approved-flight-details');
    await _scrollTo(tester, find.text('Schedule'));
    expect(fixture.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('flight details keep the first card visible before lowering', (
    tester,
  ) async {
    final fixture = _StationFixture(workReadback: true);
    final originalFlight = jsonEncode(fixture._scheduled);
    final mount = await _stationFixture(tester, fixture);
    await mount();
    final semantics = tester.ensureSemantics();
    try {
      final flight = find.text('NG221');
      await _until(tester, flight);
      await tester.tap(flight.first.hitTestable());

      final handle = find.byKey(const ValueKey('flight-details-sheet-handle'));
      await _until(tester, handle);
      final sheet = find.byType(DraggableScrollableSheet);
      final size = tester.widget<DraggableScrollableSheet>(sheet).controller!;
      final body = find.descendant(
        of: sheet,
        matching: find.byType(CustomScrollView),
      );
      final scroll = tester.widget<CustomScrollView>(body).controller!;
      final detailsNumber = find.descendant(of: sheet, matching: flight);
      await _until(tester, detailsNumber);
      expect(size.size, closeTo(.79, .01));
      expect(find.bySemanticsLabel('Expand flight details'), findsOneWidget);
      await _prepareScreenshots(binding, tester);
      await _capture(binding, 'flight-details-compact-sheet');

      await tester.tap(handle);
      await tester.pumpAndSettle();
      expect(size.size, closeTo(.98, .01));
      expect(find.bySemanticsLabel('Collapse flight details'), findsOneWidget);
      await _capture(binding, 'flight-details-expanded-sheet');

      expect(scroll.position.maxScrollExtent, greaterThan(160));
      scroll.jumpTo(scroll.position.maxScrollExtent.clamp(0, 300).toDouble());
      await tester.pumpAndSettle();
      await tester.flingFrom(
        tester.getCenter(body),
        const Offset(0, 100),
        2200,
      );
      await tester.pumpAndSettle();
      expect(scroll.offset, closeTo(0, 1));
      expect(size.size, closeTo(.98, .01));
      expect(detailsNumber.hitTestable(), findsOneWidget);

      await tester.drag(handle, Offset(0, size.sizeToPixels(.21)));
      await tester.pumpAndSettle();
      expect(size.size, closeTo(.79, .01));
      expect(find.bySemanticsLabel('Expand flight details'), findsOneWidget);

      final reversal = await tester.startGesture(tester.getCenter(handle));
      await reversal.moveBy(const Offset(0, 30));
      await tester.pump();
      await reversal.moveBy(Offset(0, size.sizeToPixels(.48)));
      await tester.pump(const Duration(milliseconds: 80));
      expect(size.size, closeTo(.40, .01));
      expect(sheet, findsOneWidget);
      await reversal.moveBy(const Offset(0, -28));
      await tester.pump(const Duration(milliseconds: 80));
      await reversal.up();
      await tester.pumpAndSettle();
      expect(size.size, closeTo(.79, .01));
      expect(detailsNumber.hitTestable(), findsOneWidget);
      expect(find.bySemanticsLabel('Expand flight details'), findsOneWidget);
      await _capture(binding, 'flight-details-after-drag-reversal');

      await tester.drag(handle, Offset(0, size.sizeToPixels(.48)));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(flight.hitTestable(), findsOneWidget);
      expect(jsonEncode(fixture._scheduled), originalFlight);
      expect(fixture.writes, isEmpty);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'staff can revise saved flight work after its upload reply was lost',
    (tester) async {
      final fixture = _StationFixture(
        reviewActualArrival: true,
        editAttemptedBatch: true,
      );
      final mount = await _stationFixture(
        tester,
        fixture,
        seed: (api) async {
          final queue = OperationsQueue(api, autoSynchronize: false);
          try {
            final [raw] = fixture._scheduled['arrivalSubmissions'] as List;
            final recorded = raw as Map<String, dynamic>;
            final base = {
              'targetSubmissionId': recorded['id'],
              for (final key in [
                'ata',
                'aircraftTypeId',
                'aircraftTailNumber',
                'customerWorkReferenceNumber',
                'remarks',
              ])
                key: recorded[key],
            };
            final version = fixture._scheduled['rowVersion'] as String;
            await queue.enqueue(
              id: 'editable-batch',
              flightId: _actualReviewFlight,
              label: 'NG221 · Operational work',
              method: 'PUT',
              path: _actualReviewPath,
              ifMatch: version,
              batchIsFlight: true,
              body: {
                'arrival': {
                  ...base,
                  'customerWorkReferenceNumber': _arrivalPackageAfter,
                },
              },
              actualsReviewBase: {
                'flightId': _actualReviewFlight,
                'stationId': _station,
                'staffMemberId': _employee,
                'rowVersion': version,
                'arrival': base,
              },
            );
            await queue.synchronize();
            expect((await queue.entries()).single.attempted, isTrue);
            expect(fixture.writes, hasLength(1));
          } finally {
            queue.dispose();
          }
        },
      );
      await mount();
      await _until(tester, find.text('NG221'));
      await tester.tap(find.text('NG221').first.hitTestable());
      final open = find.text('Open flight');
      await _until(tester, open);
      await _connect(tester, fixture, online: false);
      await tester.tap(open.hitTestable());
      await _until(
        tester,
        find.text('Earlier save will retry before these edits'),
      );
      await _prepareScreenshots(binding, tester);
      await _capture(binding, 'edit-saved-flight-work-during-retry');
      final package = find.descendant(
        of: find.widgetWithText(WorkTextRow, 'Work package number'),
        matching: find.byType(EditableText),
      );
      await _scrollTo(tester, package);
      expect(
        tester.widget<EditableText>(package).controller.text,
        _arrivalPackageAfter,
      );
      final attemptsBeforeEdit = fixture.writes.length;
      await tester.enterText(package, _arrivalPackageOffline);
      await tester.pump();
      await tester.tap(find.text('Save').hitTestable());
      await _until(tester, find.byTooltip('Close details'));
      expect(fixture.writes, hasLength(attemptsBeforeEdit));
      expect(
        (fixture._scheduled['arrivalSubmissions'] as List)
            .single['customerWorkReferenceNumber'],
        _arrivalPackageAfter,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await mount();
      final sync = find.byKey(const ValueKey('sync-hub'));
      await _until(tester, sync);
      await tester.tap(sync.hitTestable());
      await _until(tester, find.text('NG221 · Operational work'));
      fixture.allowBatchReplay = true;
      await _connect(tester, fixture, online: true);
      final syncNow = find.widgetWithText(FilledButton, 'Sync now');
      await _until(tester, syncNow);
      await tester.tap(syncNow.hitTestable());
      await _until(tester, find.text('No saved changes to send'));

      final revised = fixture.writes.last;
      final original = fixture.writes.first;
      expect(fixture.writes.length, greaterThanOrEqualTo(3));
      expect(revised.url.path, _actualReviewPath);
      expect(revised.headers['if-match'], '"$_creationVersion"');
      expect(
        jsonDecode(revised.body)['arrival'],
        containsPair('customerWorkReferenceNumber', _arrivalPackageOffline),
      );
      expect(
        (fixture._scheduled['arrivalSubmissions'] as List)
            .single['customerWorkReferenceNumber'],
        _arrivalPackageOffline,
      );
      for (final replay in fixture.writes.take(fixture.writes.length - 1)) {
        expect(replay.url.path, _actualReviewPath);
        expect(replay.headers['if-match'], original.headers['if-match']);
        expect(replay.bodyBytes, original.bodyBytes);
      }
      expect(tester.takeException(), isNull);
    },
  );

  for (final saveDownloaded in [false, true]) {
    testWidgets(
      saveDownloaded
          ? 'an offline review saves edits at the downloaded flight version'
          : 'reviewing a changed arrival keeps both employees’ edits',
      (tester) async {
        final fixture = _StationFixture(reviewActualArrival: true);
        final mount = await _stationFixture(tester, fixture);
        await mount();
        await _until(tester, find.text('NG221'));
        await tester.tap(find.text('NG221').first.hitTestable());
        await _until(tester, find.text('Open flight'));
        await tester.tap(find.text('Open flight').hitTestable());
        await _until(tester, find.text('Flight operations'));
        final update = find.text('Update arrival details');
        await _scrollTo(tester, update);
        await tester.tap(update.hitTestable());
        final package = find.descendant(
          of: find.widgetWithText(WorkTextRow, 'Work package number'),
          matching: find.byType(EditableText),
        );
        await _scrollTo(tester, package);
        expect(tester.widget<EditableText>(package).readOnly, isFalse);
        await tester.enterText(package, _arrivalPackageAfter);
        await tester.pump();
        await tester.tap(find.text('Save').hitTestable());
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          tester
              .widgetList<WorkNotice>(find.byType(WorkNotice))
              .where((notice) => notice.error)
              .map((notice) => notice.message),
          isEmpty,
        );

        final close = find.byTooltip('Close details');
        await _until(tester, close);
        await tester.tap(close.hitTestable());
        final sync = find.byKey(const ValueKey('sync-hub'));
        await _until(tester, sync);
        await tester.tap(sync);
        final review = find.text('Review flight');
        await _until(tester, review);
        expect(fixture.writes, hasLength(1));
        await _connect(tester, fixture, online: false);
        await tester.tap(review.hitTestable());
        await _until(tester, find.text('Offline comparison'));
        expect(find.textContaining('Last downloaded values'), findsWidgets);
        expect(find.textContaining('Saved on this device'), findsWidgets);
        expect(find.text('Save'), findsNothing);
        expect(fixture.writes, hasLength(1));
        await _prepareScreenshots(binding, tester);
        await _capture(binding, 'offline-arrival-comparison');

        if (saveDownloaded) {
          final edit = find.text('Review downloaded work');
          await _until(tester, edit);
          await tester.tap(edit.hitTestable());
          await _until(tester, find.text('Compare saved changes'));
          await _scrollTo(tester, package);
          expect(
            tester.widget<EditableText>(package).controller.text,
            _arrivalPackageAfter,
          );
          await tester.enterText(package, _arrivalPackageOffline);
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await _capture(binding, 'offline-arrival-editor');
          await tester.tap(find.text('Save').hitTestable());
          final stage = find.text('Save on this device');
          await _until(tester, stage);
          await tester.tap(stage.hitTestable());
          await _until(tester, find.text('Changes saved on this device'));
          expect(fixture.writes, hasLength(1));

          await _connect(tester, fixture, online: true);
          await _until(tester, review);
          expect(fixture.writes, hasLength(2));
          final pinned = fixture.writes.last;
          expect(pinned.headers['if-match'], '"AAAAAABCAAE="');
          expect(
            jsonDecode(pinned.body)['arrival'],
            containsPair('customerWorkReferenceNumber', _arrivalPackageOffline),
          );
          await tester.tap(review.hitTestable());
        } else {
          final refresh = find.text('Refresh');
          await _until(tester, refresh);
          await tester.tap(refresh.hitTestable());
          await _until(
            tester,
            find.text(
              'Could not refresh this flight. Try again when connected.',
            ),
          );
          expect(fixture.writes, hasLength(1));
          await _connect(tester, fixture, online: true);
          await tester.tap(refresh.hitTestable());
        }
        await _until(tester, find.text('Compare saved changes'));
        final recordedAndProposed = find.textContaining('Proposed ·');
        await _scrollTo(tester, recordedAndProposed);
        final comparison = tester.widget<Text>(recordedAndProposed).data!;
        final [recorded, proposed] = comparison.split('\n');
        expect(recorded, contains(_arrivalPackageBefore));
        expect(recorded, contains(_serverArrivalRemarks));
        expect(recorded, contains('B737-800'));
        final packageNumber = saveDownloaded
            ? _arrivalPackageOffline
            : _arrivalPackageAfter;
        expect(proposed, contains(packageNumber));
        expect(proposed, contains(_serverArrivalRemarks));
        expect(proposed, contains('B737-800'));
        expect(fixture.writes, hasLength(saveDownloaded ? 2 : 1));

        await _capture(binding, 'review-arrival-merge');
        await tester.tap(find.text('Save').hitTestable());
        final confirm = find.text('Save reviewed changes');
        await _until(tester, confirm);
        expect(fixture.writes, hasLength(saveDownloaded ? 2 : 1));
        await tester.tap(confirm.hitTestable());
        await _until(tester, find.text('No saved changes to send'));

        final first = fixture.writes.first;
        final confirmed = fixture.writes.last;
        expect(first.headers['if-match'], '"AAAAAABCAAE="');
        expect(confirmed.headers['if-match'], '"$_creationVersion"');
        final body = jsonDecode(confirmed.body) as Map<String, dynamic>;
        expect(body.keys, ['arrival']);
        expect(
          body['arrival'],
          containsPair('targetSubmissionId', _actualReviewReport),
        );
        expect(
          body['arrival'],
          containsPair('customerWorkReferenceNumber', packageNumber),
        );
        expect(body['arrival'], containsPair('remarks', _serverArrivalRemarks));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'record and correct ordinary arrival through the station work form',
    (tester) async {
      final fixture = _StationFixture(recordOrdinaryArrival: true);
      final mount = await _stationFixture(tester, fixture);
      await mount();
      final flight = find.text('NG221');
      final open = find.text('Open flight');
      final close = find.byTooltip('Close details');
      final save = find.text('Save').hitTestable();
      final arrivalButton = find.text('Record actual arrival');
      final aircraft = find.widgetWithText(ListTile, 'Aircraft');
      final tail = find.widgetWithText(WorkTextRow, 'Tail number');
      final arrivalTime = find.widgetWithText(ListTile, 'Actual arrival');
      await _until(tester, flight);
      await tester.tap(flight.first.hitTestable());
      await _until(tester, open);
      await tester.tap(open.hitTestable());
      await _until(tester, arrivalButton);
      await tester.tap(arrivalButton.hitTestable());
      await _acceptStationPicker(tester, minute: 23);
      await _until(tester, arrivalTime);
      await tester.tap(find.byTooltip('Clear Actual arrival').hitTestable());

      await _until(tester, save);
      await tester.tap(save);
      await _until(tester, find.text('Choose the actual arrival time.'));
      expect(
        find.descendant(
          of: aircraft,
          matching: find.text('Select an aircraft type.'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: tail,
          matching: find.text('Enter the aircraft tail number.'),
        ),
        findsOneWidget,
      );
      expect(fixture.writes, isEmpty);
      await _prepareScreenshots(binding, tester);
      await _capture(binding, 'ordinary-arrival-field-errors');

      await tester.tap(arrivalTime.hitTestable());
      await _acceptStationPicker(tester, minute: 23);
      expect(find.text('Choose the actual arrival time.'), findsNothing);
      await tester.tap(aircraft.hitTestable());
      final aircraftOption = find.text('Boeing 737-800');
      await _until(tester, aircraftOption);
      await tester.tap(aircraftOption.hitTestable());
      await _until(tester, tail);
      expect(find.text('Select an aircraft type.'), findsNothing);
      final tailInput = find.descendant(
        of: tail,
        matching: find.byType(EditableText),
      );
      await tester.enterText(tailInput, 'ex-731');
      await tester.pump();
      expect(find.text('Enter the aircraft tail number.'), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _connect(tester, fixture, online: false);
      await _until(tester, save);
      await tester.tap(save);
      await _until(tester, close);
      expect(fixture.writes, isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await mount();
      await _until(tester, flight);
      await tester.tap(flight.first.hitTestable());
      await _until(tester, find.text('EX-731'));
      await _capture(binding, 'ordinary-arrival-saved-offline');
      expect(fixture.writes, isEmpty);

      await _connect(tester, fixture, online: true);
      await _until(tester, find.text('Original ramp employee'));
      expect(fixture.writes, hasLength(1));
      final first = fixture.writes.single;
      final original =
          jsonDecode(first.body)['arrival'] as Map<String, dynamic>;
      final seed = DateTime.parse(
        fixture._scheduled['scheduledArrivalUtc'] as String,
      );
      final station = tz.getLocation('America/Chicago');
      final localSeed = tz.TZDateTime.from(seed, station);
      final selected = tz.TZDateTime(
        station,
        localSeed.year,
        localSeed.month,
        localSeed.day,
        localSeed.hour,
        23,
      );
      expect(first.url.path, _ordinaryArrivalPath);
      expect(first.headers['if-match'], '"AAAAAABCAAE="');
      final submittedTime = DateTime.parse(original['ata'] as String);
      expect(submittedTime.isUtc, isTrue);
      expect(submittedTime.isAtSameMomentAs(selected), isTrue);
      expect(original['aircraftTypeId'], _ordinaryAircraft);
      expect(original['aircraftTailNumber'], 'EX-731');
      expect(original['targetSubmissionId'], isNull);

      await _scrollTo(tester, open);
      await tester.tap(open.hitTestable());
      final update = find.text('Update arrival details');
      await _scrollTo(tester, update);
      await tester.tap(update.hitTestable());
      final package = find.descendant(
        of: find.widgetWithText(WorkTextRow, 'Work package number'),
        matching: find.byType(EditableText),
      );
      await _scrollTo(tester, package);
      await tester.enterText(package, 'pkg-731');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _until(tester, save);
      await tester.tap(save);
      await _until(tester, close);
      await _scrollTo(tester, find.textContaining('PKG-731'));
      for (var step = 0; step < 60 && fixture.writes.length < 2; step++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(fixture.writes, hasLength(2));
      final correction = fixture.writes.last;
      expect(correction.url.path, _ordinaryArrivalPath);
      expect(correction.headers['if-match'], '"$_creationVersion"');
      final changed =
          jsonDecode(correction.body)['arrival'] as Map<String, dynamic>;
      expect(changed['targetSubmissionId'], _ordinaryArrivalReport);
      expect(changed['ata'], original['ata']);
      expect(changed['customerWorkReferenceNumber'], 'PKG-731');

      await tester.tap(close.hitTestable());
      final sync = find.byKey(const ValueKey('sync-hub'));
      await _until(tester, sync);
      await tester.tap(sync.hitTestable());
      await _until(tester, find.text('No saved changes to send'));
      await _connect(tester, fixture, online: false);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await mount();
      final myWork = find.text('My Work');
      await _until(tester, myWork);
      await tester.tap(myWork.last.hitTestable());
      await _until(tester, flight);
      expect(flight.hitTestable(), findsOneWidget);
      expect(find.textContaining('· 737-800 ·').hitTestable(), findsOneWidget);
      expect(find.text('No services or tasks recorded'), findsOneWidget);
      await _capture(binding, 'acknowledged-arrival-my-work-offline');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('an accepted departure signature stays in the work editor', (
    tester,
  ) async {
    final mount = await _stationFixture(tester, _StationFixture());
    await mount();
    await _until(tester, find.text('NG221'));
    await tester.tap(find.text('NG221').hitTestable().first);
    await _until(tester, find.text('Open flight'));
    await tester.tap(find.text('Open flight').hitTestable());
    await _until(tester, find.text('Flight operations'));

    final departure = find.text('Record actual departure');
    await _scrollTo(tester, departure);
    await tester.tap(departure.hitTestable());
    if (Platform.isIOS) {
      await _until(tester, find.text('Station time'));
      await tester.tap(find.text('Done').hitTestable());
    } else {
      await _until(tester, find.text('Station date'));
      await tester.tap(find.text('OK').hitTestable());
      await _until(tester, find.text('Station time'));
      await tester.tap(find.text('OK').hitTestable());
    }
    await _until(tester, find.widgetWithText(ListTile, 'Actual departure'));

    final signature = find.widgetWithText(ListTile, 'Customer signature');
    await _scrollTo(tester, signature);
    await tester.tap(signature.hitTestable());
    final canvas = find.bySemanticsLabel('Signature drawing area');
    final semantics = tester.ensureSemantics();
    final Rect box;
    try {
      await _until(tester, canvas);
      box = tester.getRect(canvas);
    } finally {
      semantics.dispose();
    }
    final save = find.widgetWithText(FilledButton, 'Save signature');
    final undo = find.widgetWithText(TextButton, 'Undo');
    final redo = find.widgetWithText(TextButton, 'Redo');
    bool canSave() => tester.widget<FilledButton>(save).onPressed != null;
    expect(canSave(), isFalse);

    Offset point(double x, double y) =>
        Offset(box.left + x * box.width, box.top + y * box.height);
    final pen = await tester.startGesture(point(.25, .65));
    await pen.moveTo(point(.38, .35));
    await pen.moveTo(point(.50, .65));
    await pen.moveTo(point(.68, .35));
    await pen.up();
    await tester.pump();
    expect(canSave(), isTrue);

    await tester.tap(undo);
    await tester.pump();
    expect(canSave(), isFalse);
    await tester.tap(redo);
    await tester.pump();
    expect(canSave(), isTrue);
    await tester.tap(save);
    await _until(tester, find.text('Signature recorded'));

    final preview = find.descendant(
      of: signature,
      matching: find.byType(Image),
    );
    final accepted = tester.widget<Image>(preview).image as MemoryImage;
    final codec = await ui.instantiateImageCodec(accepted.bytes);
    try {
      final frame = await codec.getNextFrame();
      try {
        final pixels = (await frame.image.toByteData())!.buffer.asUint8List();
        expect(
          Iterable<int>.generate(pixels.length ~/ 4).any(
            (index) => pixels[index * 4] < 64 && pixels[index * 4 + 3] > 200,
          ),
          isTrue,
          reason: 'The accepted signature bitmap contains the synthetic mark.',
        );
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }

    await tester.tap(signature.hitTestable());
    await _until(tester, find.text('Replace signature'));
    final previewSemantics = tester.ensureSemantics();
    try {
      await tester.pump();
      expect(
        find.bySemanticsLabel('Recorded customer signature'),
        findsOneWidget,
      );
    } finally {
      previewSemantics.dispose();
    }
    await _back(tester);
    await _until(tester, find.text('Signature recorded'));
    expect(tester.widget<Image>(preview).image, accepted);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reviewing service and task changes keeps recorded work', (
    tester,
  ) async {
    final fixture = _StationFixture(reviewWorkRecords: true);
    final mount = await _stationFixture(tester, fixture);
    await mount();
    await _until(tester, find.text('NG221'));
    await tester.tap(find.text('NG221').hitTestable().first);
    await _until(tester, find.text('Open flight'));
    await tester.tap(find.text('Open flight').hitTestable());
    await _until(tester, find.text('Flight operations'));

    for (final (name, details, notes) in [
      (_reviewServiceName, 'Service details', _reviewServiceNotes),
      ('Major task', 'Task details', _reviewTaskNotes),
    ]) {
      final record = find.text(name);
      await _scrollTo(tester, record);
      await tester.tap(record.hitTestable());
      await _until(tester, find.text(details));
      final remarks = find.descendant(
        of: find.widgetWithText(WorkTextRow, 'Remarks'),
        matching: find.byType(EditableText),
      );
      await _scrollTo(tester, remarks);
      await tester.enterText(remarks, notes);
      await tester.pump();
      await tester.tap(find.text('Done').hitTestable());
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        tester
            .widgetList<WorkNotice>(find.byType(WorkNotice))
            .where((notice) => notice.error)
            .map((notice) => notice.message),
        isEmpty,
      );
      await _until(tester, find.text('Flight operations'));
    }
    await tester.tap(find.text('Save').hitTestable());
    final close = find.byTooltip('Close details');
    await _until(tester, close);
    await tester.tap(close.hitTestable());
    final sync = find.byKey(const ValueKey('sync-hub'));
    await _until(tester, sync);
    await tester.tap(sync);
    final review = find.text('Review flight');
    await _until(tester, review);
    expect(fixture.writes, hasLength(1));
    await tester.tap(review.hitTestable());
    await _until(tester, find.text('Compare saved changes'));
    await _scrollTo(tester, find.textContaining(_reviewServiceNotes).first);
    expect(find.textContaining('SVC-404'), findsWidgets);
    expect(find.textContaining('Updated by Ramp Coordinator'), findsOneWidget);
    final choose = find.text('Use saved work');
    await _scrollTo(tester, choose);
    expect(find.textContaining(_reviewTaskNotes), findsWidgets);
    expect(find.textContaining(_reviewRemoteTaskNotes), findsWidgets);
    expect(find.textContaining(_reviewSecondTool), findsWidgets);
    final save = find.ancestor(
      of: find.text('Save'),
      matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
    );
    expect(tester.widget<ButtonStyleButton>(save).onPressed, isNull);
    expect(fixture.writes, hasLength(1));
    if (_screenshots) {
      await tester.ensureVisible(find.text('Major task').first);
      await tester.pump();
      await _prepareScreenshots(binding, tester);
      await _capture(binding, 'review-recorded-service-task');
      await _scrollTo(tester, choose);
    }
    await tester.tap(choose.hitTestable());
    await _until(tester, find.text('Save'));
    expect(tester.widget<ButtonStyleButton>(save).onPressed, isNotNull);

    await tester.tap(find.text('Save').hitTestable());
    final confirm = find.text('Save reviewed changes');
    await _until(tester, confirm);
    expect(fixture.writes, hasLength(1));
    await tester.tap(confirm.hitTestable());
    await _until(tester, find.text('No saved changes to send'));

    final [first, second] = fixture.writes;
    expect(first.headers['if-match'], '"AAAAAABCAAE="');
    expect(second.headers['if-match'], '"$_creationVersion"');
    final body = jsonDecode(second.body) as Map<String, dynamic>;
    expect(body.keys.toSet(), {'serviceChanges', 'taskChanges'});
    final [service] = body['serviceChanges'] as List;
    final [task] = body['taskChanges'] as List;
    expect(service['recordId'], _reviewServiceId);
    expect(service['input'], containsPair('notes', _reviewServiceNotes));
    expect(
      service['input'],
      containsPair('customerReferenceNumber', 'SVC-404'),
    );
    expect(task['recordId'], _reviewTaskId);
    expect(task['input'], containsPair('notes', _reviewTaskNotes));
    final tools = (task['input']['tools'] as List).cast<Map<String, dynamic>>();
    expect(tools.map((item) => item['id']), [
      _reviewToolId,
      _reviewSecondToolId,
    ]);
    expect(tools.map((item) => num.parse(item['quantity'].toString())), [5, 1]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the workspace identifies the current station employee', (
    tester,
  ) async {
    final fixture = _StationFixture(staffHeader: true);
    final mount = await _stationFixture(tester, fixture);
    await mount();
    final employee = find.textContaining('ST401');
    final manpower = find.text('Ramp agent');
    await _until(tester, employee);
    expect(
      find.textContaining('Station Employee').hitTestable(),
      findsOneWidget,
    );
    expect(manpower.hitTestable(), findsOneWidget);
    expect(find.textContaining('ST999'), findsNothing);
    expect(find.text('Other shift employee'), findsNothing);
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'station-employee-header');

    await tester.tap(find.text('My Work').last);
    await _until(tester, find.text('NG221'));
    expect(employee.hitTestable(), findsOneWidget);
    expect(manpower.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile stays available offline and refreshes on reconnect', (
    tester,
  ) async {
    final fixture = _StationFixture();
    final mount = await _stationFixture(tester, fixture);
    await mount();

    final account = find.byTooltip('Account');
    await _until(tester, account);
    await tester.tap(account);
    await _until(tester, find.text('My profile'));
    final savedName = find.text('Station Employee');
    await _until(tester, savedName);
    await _back(tester);
    await _until(tester, account);

    await _connect(tester, fixture, online: false);
    fixture.profileName = 'Updated Station Employee';
    await tester.tap(account);
    final offline = find.text('Connect to refresh your profile.');
    await _until(tester, offline);
    expect(savedName.hitTestable(), findsOneWidget);
    expect(fixture.offlineProfileRequests, 0);
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'profile-offline');

    await _connect(tester, fixture, online: true);
    await _until(tester, find.text('Updated Station Employee'));
    expect(offline, findsNothing);
    expect(fixture.offlineProfileRequests, 0);
    expect(tester.takeException(), isNull);
  });

  for (final offlineResourceReview in [false, true]) {
    testWidgets(
      offlineResourceReview
          ? 'downloaded Non-Flight resource review stages the current list'
          : 'Non-Flight resource review edits the recorded list',
      (tester) async {
        final fixture = _StationFixture(reviewResources: true);
        final mount = await _stationFixture(
          tester,
          fixture,
          seed: (api) async {
            final queue = OperationsQueue(api, autoSynchronize: false);
            try {
              final resources = {
                'tools': [
                  {'id': _reviewToolId, 'resourceId': _tool, 'quantity': 3},
                ],
              };
              await queue.enqueue(
                id: 'saved-nonflight-resources',
                flightId: _resourceReviewFlight,
                label: 'Example station support',
                method: 'PUT',
                path: _resourceReviewPath,
                ifMatch: '"AAAAAABCAAE="',
                body: resources,
                recordReviewBase: queue.captureRecordReviewBase(
                  fixture._nonFlight,
                  resources,
                ),
              );
              await queue.synchronize();
              expect(
                (await queue.entries()).single.state,
                QueuedOperationState.review,
              );
            } finally {
              queue.dispose();
            }
          },
        );
        await mount();
        if (offlineResourceReview) {
          await _until(tester, find.text('NG221'));
          final categoryPicker = find
              .byTooltip('Flight category')
              .hitTestable();
          if (categoryPicker.evaluate().isNotEmpty) {
            await tester.tap(categoryPicker);
          }
          final nonFlights = find.text('Non-Flights');
          await _until(tester, nonFlights);
          await tester.tap(nonFlights.hitTestable().first);
          final record = find.text('Example station support');
          await _until(tester, record);
          await tester.tap(record.hitTestable());
          await _until(tester, find.text('Open work order'));
          await tester.tap(find.byTooltip('Close details').hitTestable());
          await _connect(tester, fixture, online: false);
        }
        final sync = find.byKey(const ValueKey('sync-hub'));
        await _until(tester, sync);
        await tester.tap(sync);
        final review = find.text('Review flight');
        await _until(tester, review);
        await tester.tap(review.hitTestable());
        if (offlineResourceReview) {
          final downloaded = find.text('Review downloaded work');
          await _until(tester, downloaded);
          await tester.tap(downloaded.hitTestable());
        }
        await _until(tester, find.text('Compare saved changes'));
        final edit = find.text('Edit recorded list');
        await _scrollTo(tester, edit);
        final compare = find.ancestor(
          of: find.text('Compare tools'),
          matching: find.byType(WorkSection),
        );
        expect(
          find.descendant(of: compare, matching: find.text(_reviewSecondTool)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: compare,
            matching: find.text(
              offlineResourceReview
                  ? 'Last downloaded resources'
                  : 'Recorded resources',
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: compare, matching: find.text('Saved resources')),
          findsOneWidget,
        );
        expect(fixture.writes, hasLength(1));
        if (_screenshots) {
          await tester.ensureVisible(find.text('Compare tools'));
          await tester.pump();
          await _prepareScreenshots(binding, tester);
          await _capture(
            binding,
            offlineResourceReview
                ? 'offline-nonflight-editor'
                : 'review-nonflight-resources',
          );
          await _scrollTo(tester, edit);
        }
        await tester.tap(edit.hitTestable());

        final tools = find.ancestor(
          of: find.text('Tools'),
          matching: find.byType(WorkSection),
        );
        final towbar = find.descendant(
          of: tools,
          matching: find.text(_toolName),
        );
        await _scrollTo(tester, towbar);
        await tester.tap(towbar.hitTestable());
        final quantity = find.descendant(
          of: find.widgetWithText(WorkTextRow, 'Quantity'),
          matching: find.byType(EditableText),
        );
        await _until(tester, quantity);
        expect(tester.widget<EditableText>(quantity).controller.text, '5');
        await tester.enterText(quantity, '6');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.tap(find.text('Done').hitTestable());
        final save = find.text('Save');
        await _until(tester, save);
        await tester.tap(save.hitTestable());
        final confirm = find.text(
          offlineResourceReview
              ? 'Save on this device'
              : 'Save reviewed changes',
        );
        await _until(tester, confirm);
        expect(fixture.writes, hasLength(1));
        await tester.tap(confirm.hitTestable());
        if (offlineResourceReview) {
          await _until(tester, find.text('Changes saved on this device'));
          expect(fixture.writes, hasLength(1));
          await _connect(tester, fixture, online: true);
        }
        await _until(tester, find.text('No saved changes to send'));

        final [initial, confirmed] = fixture.writes;
        expect(initial.headers['if-match'], '"AAAAAABCAAE="');
        expect(confirmed.headers['if-match'], '"$_creationVersion"');
        final body = jsonDecode(confirmed.body) as Map<String, dynamic>;
        expect(body.keys.toSet(), {'tools'});
        final rows = (body['tools'] as List).cast<Map<String, dynamic>>();
        expect(
          {
            for (final row in rows)
              row['id']: num.parse(row['quantity'].toString()),
          },
          {_reviewToolId: 6, _reviewSecondToolId: 1},
        );
      },
    );
  }

  testWidgets('password change retains saved work until explicit sign-out', (
    tester,
  ) async {
    final fixture = _StationFixture(changeAccountPassword: true);
    late Directory owner;
    final mount = await _stationFixture(
      tester,
      fixture,
      seed: (api) async {
        owner = (await api.queueDirectory()).parent;
        final queue = OperationsQueue(api, autoSynchronize: false);
        try {
          await queue.enqueue(
            id: 'saved-work-before-password-change',
            flightId: 'NG221',
            label: 'Saved handover for NG221',
            method: 'PUT',
            path: _accountReview,
            ifMatch: '"AAAAAABCAAE="',
            body: {'taskChanges': []},
          );
          await queue.synchronize();
          expect(
            (await queue.entries()).single.state,
            QueuedOperationState.review,
          );
        } finally {
          queue.dispose();
        }
      },
    );
    await mount();
    final account = find.byTooltip('Account');
    await _until(tester, account);
    await tester.tap(account);
    await _until(tester, find.text('My profile'));
    await _until(tester, find.text('Station Employee'));
    final manage = find.text('Manage password');
    await _scrollTo(tester, manage);
    await tester.tap(manage.hitTestable());
    final fields = find.byType(TextFormField);
    await _until(tester, fields);
    expect(find.text('Current password'), findsOneWidget);
    await tester.enterText(fields.at(0), _fixturePassword);
    await tester.enterText(fields.at(1), _replacementPassword);
    await tester.enterText(fields.at(2), _replacementPassword);
    await tester.tap(find.text('Change password').hitTestable());

    final signInEmail = find.byKey(const ValueKey('email'));
    await _until(tester, signInEmail);
    final passwordNotice = find.text(
      'Password updated. Sign in again with your new password. '
      'Your saved work is still on this device.',
    );
    await _until(tester, passwordNotice);
    expect(fixture.passwordChanged, isTrue);
    expect(await owner.exists(), isTrue);
    await tester.enterText(signInEmail, 'employee@example.test');
    await tester.enterText(
      find.byKey(const ValueKey('password')),
      _replacementPassword,
    );
    await tester.tap(
      find.widgetWithText(FilledButton, 'Sign in').hitTestable(),
    );
    final sync = find.byKey(const ValueKey('sync-hub'));
    await _until(tester, sync);
    await tester.tap(sync);
    await _until(tester, find.text('Saved handover for NG221'));
    await _back(tester);
    await _until(tester, account);
    await tester.tap(account);
    await _until(tester, find.text('My profile'));
    await _until(tester, find.text('Station Employee'));
    final signOut = find.text('Sign out');
    await _scrollTo(tester, signOut);
    await tester.tap(signOut.hitTestable());
    await _until(tester, find.text('Sign out?'));
    await tester.tap(signOut.hitTestable());
    await _until(tester, signInEmail);
    expect(passwordNotice, findsNothing);
    expect(await owner.exists(), isFalse);
    expect(fixture.logoutCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('workspace distinguishes pending, rejected and changed work', (
    tester,
  ) async {
    final fixture = _StationFixture();
    const changes = [
      ('NG221', 'NG221 · Saved departure', 422, QueuedOperationState.failed),
      ('NG223', 'NG223 · Saved arrival', 412, QueuedOperationState.review),
      ('NG225', 'NG225 · Saved services', 503, QueuedOperationState.pending),
    ];
    final mount = await _stationFixture(
      tester,
      fixture,
      seed: (api) async {
        final queue = OperationsQueue(api, autoSynchronize: false);
        try {
          for (final (flight, label, status, _) in changes) {
            final path = '/api/v1/operations/flights/$flight/operations-batch';
            fixture.savedChangeResponses[path] = status;
            await queue.enqueue(
              id: 'sync-status-$flight',
              flightId: flight,
              label: label,
              method: 'PUT',
              path: path,
              ifMatch: '"AAAAAABCAAE="',
              body: {'taskChanges': []},
            );
          }
          await queue.synchronize();
          expect(
            {for (final row in await queue.entries()) row.flightId: row.state},
            {for (final (flight, _, _, state) in changes) flight: state},
          );
        } finally {
          queue.dispose();
        }
      },
    );
    await mount();
    final notice = find.textContaining(
      '1 item needs review · 1 change could not sync · 1 saved on device',
    );
    await _until(tester, notice);
    await _until(tester, find.text('Could not sync'));
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'workspace-saved-change-status');
    await tester.tap(notice.hitTestable());
    await _until(tester, find.text('Saved work needs review'));
    expect(find.text('1 Needs review'), findsOneWidget);
    expect(find.text('1 Could not sync'), findsOneWidget);
    expect(find.text('1 Waiting to send'), findsOneWidget);
    await _capture(binding, 'sync-hub-saved-change-status');
    await _scrollTo(tester, find.text('NG221 · Saved departure'));
    expect(find.text('Could not sync').hitTestable(), findsOneWidget);
    expect(find.text('Retry').hitTestable(), findsWidgets);
    await _scrollTo(tester, find.text('Review flight'));
    expect(find.text('NG223 · Saved arrival'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('flight details place saved work in the right flight cycle', (
    tester,
  ) async {
    final fixture = _StationFixture(workReadback: true);
    const path = '$_flights/NG221/operations-batch';
    fixture.savedChangeResponses[path] = 412;
    final mount = await _stationFixture(
      tester,
      fixture,
      seed: (api) async {
        final queue = OperationsQueue(api, autoSynchronize: false);
        try {
          await queue.enqueue(
            id: 'flight-details-readback',
            flightId: 'NG221',
            expectedStationId: _station,
            label: 'NG221 · Recorded task correction',
            method: 'PUT',
            path: path,
            ifMatch: '"$_returnToRampVersion"',
            body: {
              'taskChanges': [
                {
                  'recordId': _reviewTaskId,
                  'input': {
                    'ataChapterId': _flightControlsChapter,
                    'notes': 'Saved inspection correction',
                  },
                },
              ],
            },
          );
          await queue.synchronize();
          expect(
            (await queue.entries()).single.state,
            QueuedOperationState.review,
          );
        } finally {
          queue.dispose();
        }
      },
    );
    await mount();
    await _until(tester, find.text('Scheduled'));
    final flight = find.text('NG221');
    await _scrollTo(tester, flight);
    await tester.tap(flight.hitTestable());
    await _until(tester, find.text('Flight details'));
    final ordinaryDisclosure = find.text('Closed work (2)');
    await _scrollTo(tester, ordinaryDisclosure);
    await tester.tap(ordinaryDisclosure.hitTestable());
    await tester.pumpAndSettle();
    final task = find.textContaining('Flight controls inspection');
    final service = find.text('Gate handover');
    await _scrollTo(tester, task);
    expect(tester.getTopLeft(task).dy, lessThan(tester.getTopLeft(service).dy));
    expect(find.text('Major task'), findsOneWidget);
    expect(find.textContaining('ATA 27'), findsOneWidget);
    final taskRow = find.byWidget(
      tester.element(task).findAncestorWidgetOfExactType<Column>()!,
    );
    final serviceRow = find.byWidget(
      tester.element(service).findAncestorWidgetOfExactType<Column>()!,
    );
    final review = find.text('Needs review');
    expect(find.descendant(of: taskRow, matching: review), findsOneWidget);
    expect(find.descendant(of: serviceRow, matching: review), findsNothing);
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'flight-details-ordinary-work-readback');

    final firstReturn = find.text('Return to ramp 1');
    await _scrollTo(tester, firstReturn);
    final firstCard = find.byWidget(
      tester.element(firstReturn).findAncestorWidgetOfExactType<Material>()!,
    );
    final firstStatus = find.descendant(
      of: firstCard,
      matching: find.text('Closed'),
    );
    final returnedWork = find.descendant(
      of: firstCard,
      matching: find.text('Closed work (1)'),
    );
    expect(firstStatus, findsOneWidget);
    expect(
      find.descendant(of: firstCard, matching: find.text('Departure')),
      findsOneWidget,
    );
    await _scrollTo(tester, returnedWork);
    await tester.tap(returnedWork.hitTestable());
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: firstCard, matching: find.text('First-return tow')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: firstCard, matching: find.text('Needs review')),
      findsNothing,
    );

    final secondReturn = find.text('Return to ramp 2');
    await _scrollTo(tester, secondReturn);
    final secondCard = find.byWidget(
      tester.element(secondReturn).findAncestorWidgetOfExactType<Material>()!,
    );
    expect(
      find.descendant(of: secondCard, matching: find.text('Open')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: secondCard, matching: find.text('Departure')),
      findsNothing,
    );
    expect(
      find.descendant(
        of: secondCard,
        matching: find.text('Second-return safety team'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: secondCard, matching: find.text('Needs review')),
      findsNothing,
    );
    await _capture(binding, 'flight-details-return-to-ramp-readback');
    expect(tester.takeException(), isNull);
  });

  testWidgets('flight details identify the exact saved and recorded reports', (
    tester,
  ) async {
    final fixture = _StationFixture(reportReadback: true);
    const path = '$_flights/NG221/operations-batch';
    fixture.savedChangeResponses[path] = 412;
    final mount = await _stationFixture(
      tester,
      fixture,
      seed: (api) async {
        final queue = OperationsQueue(api, autoSynchronize: false);
        try {
          await queue.enqueue(
            id: 'report-readback',
            flightId: 'NG221',
            expectedStationId: _station,
            label: 'NG221 · Recorded arrival correction',
            method: 'PUT',
            path: path,
            ifMatch: '"$_returnToRampVersion"',
            body: {
              'arrival': {
                'targetSubmissionId': _actualReviewReport,
                'ata': fixture._at(-104),
                'aircraftTypeId': _ordinaryAircraft,
                'aircraftTailNumber': 'EX-SAVED',
              },
            },
          );
          await queue.synchronize();
          expect(
            (await queue.entries()).single.state,
            QueuedOperationState.review,
          );
        } finally {
          queue.dispose();
        }
      },
    );
    await mount();
    final flight = find.text('NG221').hitTestable();
    await _until(tester, flight);
    await tester.tap(flight);
    final heading = find.text('Actual details');
    await _until(tester, find.text('Flight details').hitTestable());
    await _scrollTo(tester, heading);
    final summary = find.byWidget(
      tester.element(heading).findAncestorWidgetOfExactType<Material>()!,
    );
    for (final value in [
      'EX-SAVED',
      '787-9',
      'Needs review',
      'Original ramp author',
      'Second shift updater',
    ]) {
      expect(
        find.descendant(of: summary, matching: find.textContaining(value)),
        findsOneWidget,
      );
    }
    expect(find.text('EX-OWN'), findsNothing);
    expect(find.text('757-200'), findsNothing);
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'flight-details-actual-attribution');
    await _scrollTo(tester, find.text('Unplanned'));
    for (final value in [
      'Planned',
      'Unplanned',
      'Station Supervisor',
      'Ramp Supervisor',
    ]) {
      expect(
        find.descendant(of: summary, matching: find.text(value)),
        findsOneWidget,
      );
    }
    await _capture(binding, 'flight-details-cancellation-attribution');
    expect(fixture.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a changed role removes open and previously loaded flights', (
    tester,
  ) async {
    final fixture = _StationFixture();
    final mount = await _stationFixture(tester, fixture);
    await mount();
    await _until(tester, find.text('NG221'));
    await tester.tap(find.text('NG221').first.hitTestable());
    await _until(tester, find.text('Flight details'));
    await _until(tester, find.text('Example Air'));
    await _prepareScreenshots(binding, tester);

    await _connect(tester, fixture, online: false);
    await _until(
      tester,
      find.text('Showing saved details. Connect to check for updates.'),
    );
    await _connect(tester, fixture, online: true);
    final export = find.text('Export Work Order').hitTestable();
    await _until(tester, export);
    await tester.tap(export);
    await _until(tester, find.text('Download PDF'));
    await _until(tester, find.text('Page 1 of 2'));
    await tester.tap(find.byTooltip('Next page').hitTestable());
    await _until(tester, find.text('Page 2 of 2'));
    await _capture(binding, 'work-order-page-two');
    await tester.fling(
      find.byType(PageView).last.hitTestable(),
      const Offset(330, 0),
      900,
    );
    await _until(tester, find.text('Page 1 of 2'));
    await _connect(tester, fixture, online: false);
    fixture.canViewFlights = false;
    fixture.flightReadsUnavailable = true;
    await _connect(tester, fixture, online: true);
    final denied = find.text('You do not have permission to view flights.');
    await _until(tester, denied);
    expect(find.byType(PdfPreviewCustom).hitTestable(), findsNothing);
    expect(find.text('Example Air').hitTestable(), findsNothing);
    expect(find.text('Retry').hitTestable(), findsNothing);
    await _capture(binding, 'flight-detail-access-removed');

    await tester.tap(find.byTooltip('Close details').hitTestable());
    await _until(
      tester,
      find.text('Ask your station administrator to review your access.'),
    );
    final screenCenter =
        tester.view.physicalSize.width / tester.view.devicePixelRatio / 2;
    expect(tester.getCenter(denied.hitTestable()).dx, closeTo(screenCenter, 1));
    expect(find.text('NG221').hitTestable(), findsNothing);
    await _capture(binding, 'workspace-flight-access-removed');
    for (final tab in ['Shared', 'Search', 'My Work']) {
      await tester.tap(find.text(tab).last.hitTestable());
      await _until(tester, denied);
      expect(find.text('NG221').hitTestable(), findsNothing);
    }
    await tester.tap(find.text('Inbox').last.hitTestable());
    await _until(tester, find.text('Flight assignment updated'));
    expect(find.text('View').hitTestable(), findsNothing);
    expect(denied.hitTestable(), findsNothing);

    await tester.tap(find.text('Flights').last.hitTestable());
    await _until(tester, denied);
    await _connect(tester, fixture, online: false);
    fixture.canViewFlights = true;
    fixture.flightReadsUnavailable = false;
    await _connect(tester, fixture, online: true);
    await _until(tester, find.text('NG221'));
    expect(denied.hitTestable(), findsNothing);
    expect(fixture.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('station Search distinguishes saved results from live results', (
    tester,
  ) async {
    final fixture = _StationFixture();
    final mount = await _stationFixture(tester, fixture);
    await mount();
    await _until(tester, find.text('NG221'));
    await tester.tap(find.text('Search').last.hitTestable());
    await _until(tester, find.text('NG227'));
    await _prepareScreenshots(binding, tester);

    await _connect(tester, fixture, online: false);
    await _until(tester, find.text('Showing saved data'));
    expect(find.text('NG227').hitTestable(), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    await _capture(binding, 'search-saved-results-offline');

    final search = find.byType(EditableText).hitTestable();
    await tester.enterText(search, 'NG999');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    final noSaved = find.text('No saved results for this search');
    await _until(tester, noSaved);
    expect(find.text('No matching flights'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(fixture.offlineSearchRequests, 0);
    await _capture(binding, 'search-no-saved-results');

    await _connect(tester, fixture, online: true);
    await _until(tester, find.text('No matching flights'));
    expect(noSaved, findsNothing);
    expect(fixture.offlineSearchRequests, 0);
    expect(fixture.writes, isEmpty);
  });

  testWidgets('My Work reloads after a station transfer', (tester) async {
    final fixture = _StationFixture();
    final mount = await _stationFixture(tester, fixture);
    await mount();
    await _until(tester, find.text('NG221'));
    final myWork = find.text('My Work');
    await tester.tap(myWork.last.hitTestable());
    await _until(tester, find.textContaining('Last activity'));
    expect(find.text('NG221').hitTestable(), findsOneWidget);

    await tester.tap(find.text('Flights').last.hitTestable());
    await _until(tester, find.text('Scheduled'));
    final sync = find.byKey(const ValueKey('sync-hub'));
    await tester.tap(sync.hitTestable());
    final syncNow = find.text('Sync now');
    await _until(tester, syncNow);
    fixture.stationTransferred = true;
    await tester.tap(syncNow.hitTestable());
    await tester.pump();
    await _until(tester, syncNow);
    await _back(tester);
    await _until(tester, find.text('NG321'));
    await _until(tester, find.textContaining('MDW · Chicago'));
    expect(find.text('NG221').hitTestable(), findsNothing);

    final earlierReads = fixture.transferredHistoryReads;
    await tester.tap(myWork.last.hitTestable());
    await _until(tester, find.textContaining('Last activity'));
    expect(fixture.transferredHistoryReads, greaterThan(earlierReads));
    expect(find.text('NG321').hitTestable(), findsOneWidget);
    expect(find.text('NG221').hitTestable(), findsNothing);
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'my-work-transferred-station');
    expect(fixture.writes, isEmpty);
  });

  testWidgets('station staff can navigate the operational workspace', (
    tester,
  ) async {
    final mount = await _stationFixture(tester, _StationFixture());
    await mount();
    await _until(tester, find.text('NG221'));
    await _until(tester, find.byTooltip('Create AdHoc'));
    await _prepareScreenshots(binding, tester);
    await _capture(binding, 'scheduled');

    await tester.tap(find.text('Search flights'));
    final categorySearch = find.byType(EditableText).hitTestable();
    await _until(tester, categorySearch);
    await tester.enterText(categorySearch, 'NG225');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    final otherFlight = find.text('NG221').hitTestable();
    for (var step = 0; step < 40 && otherFlight.evaluate().isNotEmpty; step++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await _until(tester, find.text('NG225'));
    expect(otherFlight, findsNothing);
    await _capture(binding, 'scheduled-category-search');
    await tester.tap(find.text('Close').hitTestable());
    await _until(tester, find.text('NG221'));

    await tester.tap(find.text('NG221').first);
    await _until(tester, find.text('Schedule'));
    await _capture(binding, 'flight-details');
    await tester.tap(find.text('Export Work Order').hitTestable());
    await _until(
      tester,
      find.descendant(
        of: find.byType(PdfPreviewCustom),
        matching: find.byType(Image),
      ),
    );
    expect(find.text('Download PDF'), findsOneWidget);
    await _capture(binding, 'work-order-preview');
    await _back(tester);
    await _until(tester, find.byTooltip('Close details'));
    await tester.tap(find.byTooltip('Close details'));
    await _until(tester, find.text('Per Landing'));

    for (final (category, record, screenshot) in [
      ('Per Landing', 'NG230', 'per-landing'),
      ('AdHoc', 'NG240', 'adhoc-register'),
      ('Non-Flights', 'Example station support', 'non-flights'),
    ]) {
      await tester.tap(find.text(category).last);
      await _until(tester, find.text(record));
      await _capture(binding, screenshot);
    }

    for (final (destination, record, screenshot) in [
      ('Shared', 'Shift handover for NG221', 'shared-flights'),
      ('Search', 'NG221', 'station-search'),
      ('My Work', 'NG221', 'my-work'),
      ('Inbox', 'Flight assignment updated', 'inbox'),
    ]) {
      await tester.tap(find.text(destination).last);
      await _until(tester, find.text(record));
      await _capture(binding, screenshot);
    }

    await tester.tap(find.text('View'));
    await _until(tester, find.text('Schedule'));
    await tester.tap(find.byTooltip('Close details'));
    await _until(tester, find.text('Scheduled'));

    await tester.tap(find.text('Search').last);
    await _until(tester, find.text('NG227'));
    final search = find.byType(EditableText).hitTestable();
    expect(search, findsOneWidget);
    await tester.enterText(search, 'ng227');
    await _until(tester, find.text('NG227'));
    expect(find.text('NG221'), findsNothing);
    await tester.tap(find.text('Inbox').last);
    await _until(tester, find.text('Flight assignment updated'));

    await tester.tap(find.byTooltip('Notification settings'));
    await _until(tester, find.text('In-app alerts'));
    await _capture(binding, 'notification-settings');
    await _back(tester);
    await _until(tester, find.byTooltip('Account'));

    await tester.tap(find.byTooltip('Account'));
    await _until(tester, find.text('My profile'));
    await _until(tester, find.text('Station Employee'));
    await _capture(binding, 'profile');
    final password = find.text('Manage password');
    await tester.scrollUntilVisible(password, 120);
    await tester.ensureVisible(password);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(password.hitTestable());
    await tester.pump(const Duration(milliseconds: 650));
    await tester.pump();
    await _capture(binding, 'manage-password');
    expect(find.byType(TextFormField), findsNWidgets(3));
    expect(find.text('Current password'), findsOneWidget);
    await tester.tap(find.text('Change password'));
    await _until(tester, find.text('Enter your current password.'));
    await _capture(binding, 'password-validation');
    await _back(tester);
    await _until(tester, find.text('My profile'));
    await _until(tester, find.text('Station Employee'));
    await _back(tester);
    await _until(tester, find.byKey(const ValueKey('sync-hub')));

    await tester.tap(find.byKey(const ValueKey('sync-hub')));
    await _until(tester, find.text('Flight register'));
    await _capture(binding, 'sync-hub');
    await _back(tester);
    await _until(tester, find.byTooltip('Create AdHoc'));

    await tester.tap(find.byTooltip('Create AdHoc'));
    await _until(tester, find.text('Is flight'));
    await _capture(binding, 'create-adhoc');
    await tester.tap(find.text('Save'));
    await _until(
      tester,
      find.text('Choose a customer and enter the flight number, STA and STD.'),
    );
    await _capture(binding, 'adhoc-validation');
    await _back(tester);
    await _until(tester, find.byTooltip('Account'));

    await tester.tap(find.text('Flights').last);
    final scheduled = find.widgetWithText(Tab, 'Scheduled');
    await _until(tester, scheduled);
    await tester.tap(scheduled);
    await _until(tester, find.text('NG221'));
    await tester.tap(find.text('NG221'));
    await _until(tester, find.text('Open flight'));
    await tester.tap(find.text('Open flight'));
    await _until(tester, find.text('Flight operations'));
    await _capture(binding, 'flight-operations');

    await _scrollTo(tester, find.text('Add service'));
    await tester.tap(find.text('Add service').hitTestable());
    await _until(tester, find.text('Service'));
    await _capture(binding, 'service-editor');
    await _back(tester);
    await _until(tester, find.text('Flight operations'));

    await _scrollTo(tester, find.text('Add task'));
    await tester.tap(find.text('Add task').hitTestable());
    await _until(tester, find.text('Task'));
    await _capture(binding, 'task-editor');
    await _scrollTo(tester, find.text('Add attachment'));
    await tester.tap(find.text('Add attachment').hitTestable());
    await _until(tester, find.text('Attachment options'));
    await _capture(binding, 'attachment-options');
    final cancelAttachment = find.text('Cancel').hitTestable();
    if (cancelAttachment.evaluate().isNotEmpty) {
      await tester.tap(cancelAttachment);
    } else {
      await tester.tapAt(const Offset(16, 100));
    }
    await _until(tester, find.text('Task'));
    await _back(tester);
    await _until(tester, find.text('Flight operations'));
    await _back(tester);
    await _until(tester, find.byTooltip('Close details'));
    await tester.tap(find.byTooltip('Close details'));

    await _until(tester, find.text('NG223'));
    await tester.tap(find.text('NG223'));
    await _until(tester, find.text('Cancel flight'));
    await tester.tap(find.text('Cancel flight'));
    await _until(tester, find.text('Flight cancellation'));
    await _capture(binding, 'flight-cancellation');
    await _back(tester);
    await _until(tester, find.byTooltip('Close details'));
    await tester.tap(find.byTooltip('Close details'));

    await _until(tester, find.text('Scheduled'));
    await _scrollTo(tester, find.text('NG217'));
    await tester.tap(find.text('NG217').hitTestable());
    await _until(tester, find.text('Open flight'));
    await tester.tap(find.text('Open flight'));
    await _until(tester, find.text('Flight operations'));
    await _scrollTo(tester, find.text('Add return to ramp'));
    await tester.tap(find.text('Add return to ramp').hitTestable());
    await _until(tester, find.text('Return to ramp'));
    await _capture(binding, 'return-to-ramp');
    await _back(tester);
    await _until(tester, find.byTooltip('Close details'));
    await tester.tap(find.byTooltip('Close details'));

    await _until(tester, find.text('Non-Flights'));
    await tester.tap(find.text('Non-Flights').last);
    await _until(tester, find.text('Example station support'));
    await tester.tap(find.text('Example station support'));
    await _until(tester, find.text('Open work order'));
    await tester.tap(find.text('Open work order'));
    await _until(tester, find.text('Work order'));
    await _capture(binding, 'non-flight-work-order');
    final tools = find.ancestor(
      of: find.text('Tools'),
      matching: find.byType(WorkSection),
    );
    final addTool = find.descendant(
      of: tools,
      matching: find.text('Add resource'),
    );
    await _scrollTo(tester, addTool);
    await tester.tap(addTool.hitTestable());
    await _until(tester, find.text('Tools'));
    await _capture(binding, 'tool-editor');
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact navigation follows flight list scrolling', (
    tester,
  ) async {
    final mount = await _stationFixture(tester, _StationFixture());
    await mount();
    await _until(tester, find.text('NG221'));
    await _prepareScreenshots(binding, tester);
    final dock = Platform.isIOS
        ? find.byType(CupertinoTabBar)
        : find.byType(NavigationBar);
    final fullDock = tester.getSize(dock).width;
    final flightList = _verticalList().first;
    await tester.drag(flightList, const Offset(0, -215));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(tester.getSize(dock).width, lessThan(fullDock));
    await _capture(binding, 'compact-navigation');
    await tester.drag(flightList, const Offset(0, 275));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(tester.getSize(dock).width, closeTo(fullDock, 0.5));
    await _until(tester, find.text('NG221'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'first Non-Flight work can be corrected offline before it syncs in order',
    (tester) async {
      final fixture = _StationFixture(adHocResources: true);
      final mount = await _stationFixture(tester, fixture);
      await mount();
      await _until(tester, find.text('NG221'));
      await _until(tester, find.byTooltip('Create AdHoc'));

      // Observe completed station catalogs before changing network availability.
      await tester.tap(find.byKey(const ValueKey('sync-hub')));
      await _openSyncedCatalog(tester, 'Tools', '1 records');
      await _back(tester);
      await _until(tester, find.byTooltip('Create AdHoc'));

      await _connect(tester, fixture, online: false);
      await tester.tap(find.byTooltip('Create AdHoc'));
      await _until(tester, find.text('Is flight'));
      await tester.tap(find.text('Is flight'));
      await tester.tap(find.text('Customer'));
      await _until(tester, find.text(_customerName));
      await tester.tap(find.text(_customerName));
      await _until(tester, find.text(_customerName));

      await _addStagedTool(tester, quantity: 2);
      await _prepareScreenshots(binding, tester);
      await _capture(binding, 'adhoc-first-work');
      await tester.tap(find.text('Save').hitTestable());
      await _until(tester, find.byTooltip('Create AdHoc'));
      expect(fixture.writes, isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await mount();
      await _until(tester, find.text('Non-Flights'));
      await tester.tap(find.widgetWithText(Tab, 'Non-Flights'));
      await _until(tester, find.text(_customerName));
      await tester.tap(find.text(_customerName));
      await _until(tester, find.text('Saved work order details'));
      await _until(
        tester,
        find.text('Work will sync after the planning record.'),
      );
      expect(find.text('Tools'), findsOneWidget);
      await _capture(binding, 'adhoc-first-work-saved');

      await _editStagedTool(tester, from: 2, to: 3);
      await _capture(binding, 'adhoc-first-work-edited');
      await tester.tap(find.text('Save').hitTestable());
      await _until(tester, find.text('Saved work order details'));
      expect(fixture.writes, isEmpty);

      await tester.tap(find.byTooltip('Close details'));
      await _until(tester, find.byKey(const ValueKey('sync-hub')));
      await tester.tap(find.byKey(const ValueKey('sync-hub')));
      await _until(
        tester,
        find.text('Work will sync after the planning record.'),
      );
      await _capture(binding, 'adhoc-first-work-sync-hub');

      // The first connection only lasts long enough to register planning.
      fixture.interruptAfterNextCreation = true;
      await _connect(tester, fixture, online: true);
      await _until(
        tester,
        find.text('Planning synced. Work is waiting to sync.'),
      );
      expect(fixture.writes, hasLength(1));
      await _connect(tester, fixture, online: false);
      final syncHub = find.byType(SyncHub);
      final queue = tester.widget<SyncHub>(syncHub).queue;
      final beforeEdit = (await queue.entries()).single;
      expect(beforeEdit.adHocPlanningPublished, isTrue);
      expect(beforeEdit.canEditAdHocWork, isTrue);
      await _scrollTo(
        tester,
        find.widgetWithText(TextButton, 'Edit saved work'),
      );
      await _capture(binding, 'sync-hub-edit-saved-adhoc');
      await _editStagedTool(tester, from: 3, to: 4);
      await _capture(binding, 'adhoc-registered-work-edited');
      final editor = find.byWidgetPredicate(
        (widget) =>
            widget is WorkFormScaffold && widget.title == 'Edit saved work',
      );
      expect(editor, findsOneWidget);
      final save = find
          .descendant(
            of: editor,
            matching: Platform.isIOS
                ? find.widgetWithText(TextButton, 'Save')
                : find.widgetWithText(FilledButton, 'Save'),
          )
          .hitTestable();
      expect(save, findsOneWidget, reason: 'The editor Save must be visible.');
      expect(
        tester.widget<ButtonStyleButton>(save).onPressed,
        isNotNull,
        reason: 'The corrected Quantity must enable Save.',
      );
      await tester.tap(save);

      final hubTitle = find
          .descendant(of: syncHub, matching: find.text('Sync Hub'))
          .hitTestable();
      String? saveError;
      for (var step = 0; step < 60 && hubTitle.evaluate().isEmpty; step++) {
        await tester.pump(const Duration(milliseconds: 250));
        final form = find.descendant(
          of: editor,
          matching: find.byType(WorkFormBody),
        );
        saveError = tester
            .widgetList<WorkFormBody>(form)
            .map((body) => body.error)
            .nonNulls
            .firstOrNull;
        if (saveError != null) break;
      }
      if (hubTitle.evaluate().isEmpty) {
        await _capture(binding, 'adhoc-registered-save-did-not-return');
      }
      expect(
        hubTitle,
        findsOneWidget,
        reason: saveError ?? 'Save did not return to the Sync Hub route.',
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(editor.hitTestable(), findsNothing);
      expect(fixture.writes, hasLength(1));
      final saved = (await queue.entries()).single;
      expect(saved.id, beforeEdit.id);
      expect(saved.adHocRevision, beforeEdit.adHocRevision + 1);
      expect(saved.adHocPlanningPublished, isTrue);
      expect(saved.state, QueuedOperationState.pending, reason: saved.error);
      final savedWork =
          await queue.adHocWorkBodyFor(saved.id) as Map<String, dynamic>;
      final [savedTool] = savedWork['tools'] as List;
      expect(savedTool, containsPair('resourceId', _tool));
      expect(num.tryParse(savedTool['quantity'].toString()), 4);

      final waitingStatus = find.descendant(
        of: syncHub,
        matching: find.text('Planning synced. Work is waiting to sync.'),
      );
      final hubList = find
          .descendant(of: syncHub, matching: find.byType(Scrollable))
          .first;
      if (waitingStatus.hitTestable().evaluate().isEmpty) {
        final position = tester.state<ScrollableState>(hubList).position;
        position.jumpTo(position.minScrollExtent);
        await tester.pump();
        await tester.scrollUntilVisible(
          waitingStatus,
          120,
          scrollable: hubList,
        );
        await Scrollable.ensureVisible(
          tester.element(waitingStatus),
          alignment: 0.5,
        );
        await tester.pump();
      }
      await _until(tester, waitingStatus);
      await _capture(binding, 'adhoc-registered-work-saved-in-sync-hub');

      await _connect(tester, fixture, online: true);
      for (var step = 0; step < 60 && fixture.writes.length < 2; step++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(fixture.writes, hasLength(2));
      final [planning, work] = fixture.writes;
      expect(planning.url.path, startsWith('$_flights/adhoc/'));
      final id = planning.url.pathSegments.last;
      expect(jsonDecode(planning.body), containsPair('isFlight', false));
      expect(work.url.path, '/api/v1/operations/flights/$id/operations-batch');
      expect(work.headers['if-match'], '"$_creationVersion"');
      final [tool] =
          (jsonDecode(work.body) as Map<String, dynamic>)['tools'] as List;
      expect(tool, containsPair('resourceId', _tool));
      expect(num.tryParse(tool['quantity'].toString()), 4);
      for (
        var step = 0;
        step < 60 && (await queue.entries()).isNotEmpty;
        step++
      ) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(await queue.entries(), isEmpty);
      final position = tester.state<ScrollableState>(hubList).position;
      position.jumpTo(position.minScrollExtent);
      await _until(tester, find.text('No saved changes to send'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('an unsent Non-Flight can correct its saved planning', (
    tester,
  ) async {
    final fixture = _StationFixture(adHocResources: true);
    final mount = await _stationFixture(tester, fixture);
    await mount();
    await _until(tester, find.text('NG221'));
    await _until(tester, find.byTooltip('Create AdHoc'));
    await tester.tap(find.byKey(const ValueKey('sync-hub')));
    await _openSyncedCatalog(tester, 'Customers', '2 records');
    await _back(tester);
    await _until(tester, find.byTooltip('Create AdHoc'));

    await _connect(tester, fixture, online: false);
    await tester.tap(find.byTooltip('Create AdHoc'));
    await _until(tester, find.text('Is flight'));
    await tester.tap(find.text('Is flight'));
    await tester.tap(find.text('Customer').hitTestable());
    await _until(tester, find.text(_customerName));
    await tester.tap(find.text(_customerName));
    await _until(tester, find.text(_customerName));
    await tester.tap(find.text('Save').hitTestable());
    await _until(tester, find.widgetWithText(Tab, 'Non-Flights'));
    await tester.tap(find.widgetWithText(Tab, 'Non-Flights'));
    await _until(tester, find.text(_customerName));
    await tester.tap(find.text(_customerName));
    await _until(tester, find.text('Edit saved details'));
    await tester.tap(find.text('Edit saved details'));
    await _until(tester, find.text('Customer').hitTestable());
    await tester.tap(find.text('Customer').hitTestable());
    await _until(tester, find.text(_correctedCustomerName));
    await tester.tap(find.text(_correctedCustomerName));
    await _until(tester, find.text(_correctedCustomerName));
    await tester.tap(find.text('Save').hitTestable());
    await _until(tester, find.text('Saved work order details'));
    await _until(tester, find.text(_correctedCustomerName));
    expect(find.text(_customerName), findsNothing);
    expect(fixture.writes, isEmpty);

    await tester.tap(find.byTooltip('Close details'));
    await _until(tester, find.byKey(const ValueKey('sync-hub')));
    await tester.tap(find.byKey(const ValueKey('sync-hub')));
    await _until(tester, find.text('1 Waiting to send'));
    await _connect(tester, fixture, online: true);
    await _until(tester, find.text('No saved changes to send'));
    expect(fixture.writes, hasLength(1));
    expect(fixture.writes.single.url.path, startsWith('$_flights/adhoc/'));
    expect(
      jsonDecode(fixture.writes.single.body),
      containsPair('customerId', _correctedCustomer),
    );
    expect(tester.takeException(), isNull);
  });

  for (final resolveOverlap in [false, true]) {
    testWidgets(
      resolveOverlap
          ? 'AdHoc planning review preserves recorded edits and the saved first arrival'
          : 'existing AdHoc flight saves planning and first arrival together',
      (tester) async {
        final fixture = _StationFixture(
          adHocResources: true,
          recordOrdinaryArrival: true,
        );
        fixture._materialized = fixture._createdWorkOrder(_amendableFlight, {
          'isFlight': true,
          'customerId': _customer,
          'flightNumber': 'NG242',
          'scheduledArrivalUtc': fixture._at(-20),
          'scheduledDepartureUtc': fixture._at(65),
        });
        final recordedDeparture = fixture._at(85);
        if (resolveOverlap) {
          fixture.advanceBeforeCorrection = true;
          fixture.planningChangeBeforeCorrection = {
            'flightNumber': 'NG243',
            'scheduledDepartureUtc': recordedDeparture,
          };
        }
        final mount = await _stationFixture(tester, fixture);
        await mount();
        final tab = find.widgetWithText(Tab, 'AdHoc');
        await _until(tester, tab.hitTestable());
        await tester.tap(tab.hitTestable());
        final card = find.widgetWithText(FlightCard, 'NG242');
        await _until(tester, card.hitTestable());
        await tester.tap(card.hitTestable());
        final open = find.text('Open flight');
        await _until(tester, open.hitTestable());
        await tester.tap(open.hitTestable());

        final customerLabel = find.text('Customer');
        await _until(tester, customerLabel.hitTestable());
        expect(find.text('Is flight'), findsNothing);
        final attribution = find.textContaining(
          'Created by $_adHocCreatorName on',
        );
        await _until(tester, attribution.hitTestable());
        final localCreated = tz.TZDateTime.from(
          DateTime.parse(fixture._materialized!['createdAtUtc'] as String),
          tz.getLocation('America/Chicago'),
        );
        final locale = MaterialLocalizations.of(
          tester.element(attribution.hitTestable()),
        );
        final createdTime = locale.formatTimeOfDay(
          TimeOfDay.fromDateTime(localCreated),
          alwaysUse24HourFormat: true,
        );
        final expectedAttribution =
            'Created by $_adHocCreatorName on ${locale.formatMediumDate(localCreated)} · $createdTime.';
        expect(find.text(expectedAttribution).hitTestable(), findsOneWidget);
        await _prepareScreenshots(binding, tester);
        if (!resolveOverlap) {
          await _capture(binding, 'adhoc-existing-editor-creation-attribution');
        }
        if (resolveOverlap) {
          final number = find.descendant(
            of: find.widgetWithText(WorkTextRow, 'Flight number'),
            matching: find.byType(EditableText),
          );
          await _scrollTo(tester, number);
          await tester.enterText(number, 'NG244');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await _until(tester, _verticalList());
          await tester.ensureVisible(customerLabel);
          await _until(tester, customerLabel);
        }
        await tester.tap(customerLabel.hitTestable());
        final customer = find.text(_correctedCustomerName);
        await _until(tester, customer.hitTestable());
        await tester.tap(customer.hitTestable());
        await _until(tester, customerLabel.hitTestable());

        final arrival = find.text('Record actual arrival');
        await _scrollTo(tester, arrival);
        await tester.tap(arrival.hitTestable());
        await _acceptStationPicker(tester);
        final aircraft = find.widgetWithText(ListTile, 'Aircraft');
        await _scrollTo(tester, aircraft);
        await tester.tap(aircraft.hitTestable());
        final option = find.text('Boeing 737-800');
        await _until(tester, option.hitTestable());
        await tester.tap(option.hitTestable());
        await _until(tester, _verticalList());

        final tail = find.widgetWithText(WorkTextRow, 'Tail number');
        await _scrollTo(tester, tail);
        final tailInput = find.descendant(
          of: tail,
          matching: find.byType(EditableText),
        );
        await tester.enterText(tailInput, 'ex-742');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        if (resolveOverlap) {
          await _until(tester, _verticalList());
          final reference = find.descendant(
            of: find.widgetWithText(WorkTextRow, 'Work package number'),
            matching: find.byType(EditableText),
          );
          await _scrollTo(tester, reference);
          await tester.enterText(reference.hitTestable(), 'PKG-742');
          await tester.testTextInput.receiveAction(TextInputAction.done);
        }
        await _connect(tester, fixture, online: false);
        if (!resolveOverlap) {
          await _capture(binding, 'existing-adhoc-first-arrival');
        }
        await tester.tap(find.text('Save').hitTestable());

        final close = find.byTooltip('Close details');
        await _until(tester, close.hitTestable());
        await tester.tap(close.hitTestable());
        final sync = find.byKey(const ValueKey('sync-hub'));
        await _until(tester, sync.hitTestable());
        await tester.tap(sync.hitTestable());
        await _until(tester, find.text('Discard planning').hitTestable());
        expect(fixture.writes, isEmpty);
        final queue = tester.widget<SyncHub>(find.byType(SyncHub)).queue;
        final staged = (await queue.entries()).single;
        final savedWork = await queue.adHocWorkBodyFor(staged.id);
        await _connect(tester, fixture, online: true);
        if (resolveOverlap) {
          final review = find.text('Review saved details');
          await _until(tester, review);
          expect(fixture.writes, hasLength(1));
          await tester.tap(review.hitTestable());
          await _until(tester, find.text('Compare planning'));
          expect(find.text(expectedAttribution), findsOneWidget);
          final recorded = find.widgetWithText(RadioListTile<bool>, 'Recorded');
          await _scrollTo(tester, recorded);
          expect(find.text('NG243').hitTestable(), findsWidgets);
          expect(find.text('NG244').hitTestable(), findsWidgets);
          await tester.tap(recorded.hitTestable());
          final confirm = find.text('Confirm planning and first work');
          await _until(tester, confirm);
          await _capture(binding, 'adhoc-planning-overlap-review');
          final savedArrival = find.textContaining('EX-742');
          await _scrollTo(tester, savedArrival);
          expect(find.textContaining('Boeing 737-800'), findsWidgets);
          expect(find.textContaining('PKG-742'), findsWidgets);
          await _capture(binding, 'adhoc-planning-review-saved-arrival');
          await tester.tap(confirm.hitTestable());
        }
        await _until(tester, find.text('No saved changes to send'));

        expect(fixture.writes, hasLength(resolveOverlap ? 3 : 2));
        final plan = fixture.writes[fixture.writes.length - 2];
        final work = fixture.writes.last;
        expect(plan.url.path, '$_flights/adhoc/$_amendableFlight/details');
        expect(
          plan.headers['if-match'],
          '"${resolveOverlap ? _reviewedPlanningVersion : _creationVersion}"',
        );
        final requestedPlan = jsonDecode(plan.body) as Map<String, dynamic>;
        expect(requestedPlan, containsPair('customerId', _correctedCustomer));
        if (resolveOverlap) {
          expect(
            jsonDecode(fixture.writes.first.body)['flightNumber'],
            'NG244',
          );
          expect(requestedPlan['flightNumber'], 'NG243');
          expect(
            DateTime.parse(requestedPlan['scheduledDepartureUtc'] as String),
            DateTime.parse(recordedDeparture),
          );
        }
        expect(
          work.url.path,
          '/api/v1/operations/flights/$_amendableFlight/operations-batch',
        );
        expect(
          work.headers['if-match'],
          '"${resolveOverlap ? _reviewedAmendmentVersion : _amendmentVersion}"',
        );
        expect(jsonDecode(work.body), savedWork);
        final report = jsonDecode(work.body)['arrival'] as Map<String, dynamic>;
        expect(report['targetSubmissionId'], isNull);
        expect(report['aircraftTypeId'], _ordinaryAircraft);
        expect(report['aircraftTailNumber'], 'EX-742');
        if (resolveOverlap) {
          expect(report['customerWorkReferenceNumber'], 'PKG-742');
        }
        expect(DateTime.parse(report['ata'] as String).isUtc, isTrue);
        expect(fixture._materialized!['canEditFlightDetails'], isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final discardPlanning in [false, true]) {
    testWidgets(
      discardPlanning
          ? 'discarding an existing AdHoc plan keeps its first work'
          : 'existing AdHoc planning and first work survive offline review',
      (tester) async {
        final fixture = _StationFixture(adHocResources: true);
        fixture._materialized = fixture._createdWorkOrder(_amendableNonFlight, {
          'isFlight': false,
          'customerId': _customer,
        });
        fixture.advanceBeforeCorrection = !discardPlanning;
        const correction = '$_flights/adhoc/$_amendableNonFlight/details';
        const workPath =
            '/api/v1/operations/flights/$_amendableNonFlight/operations-batch';
        final mount = await _stationFixture(tester, fixture);
        await mount();

        final tab = find.widgetWithText(Tab, 'Non-Flights');
        await _until(tester, tab.hitTestable());
        await tester.tap(tab.hitTestable());
        final card = find.widgetWithText(FlightCard, _customerName);
        await _until(tester, card.hitTestable());
        await tester.tap(card.hitTestable());
        final open = find.text('Open work order');
        await _until(tester, open.hitTestable());
        await tester.tap(open.hitTestable());

        final planning = find.text('Customer');
        await _until(tester, planning.hitTestable());
        expect(find.text('Is flight'), findsNothing);
        await tester.tap(planning.hitTestable());
        final customer = find.text(_correctedCustomerName);
        await _until(tester, customer.hitTestable());
        await tester.tap(customer.hitTestable());
        await _until(tester, customer.hitTestable());
        await _addStagedTool(tester, quantity: 3);
        await _connect(tester, fixture, online: false);

        if (!discardPlanning) {
          await _prepareScreenshots(binding, tester);
          await _capture(binding, 'existing-adhoc-first-work-editor');
        }
        await tester.tap(find.text('Save').hitTestable());
        final close = find.byTooltip('Close details');
        await _until(tester, close.hitTestable());
        await tester.tap(close.hitTestable());
        final sync = find.byKey(const ValueKey('sync-hub'));
        await _until(tester, sync.hitTestable());
        await tester.tap(sync.hitTestable());
        final discard = find.text('Discard planning');
        await _until(tester, discard.hitTestable());

        final hub = find.byType(SyncHub);
        final queue = tester.widget<SyncHub>(hub).queue;
        final staged = (await queue.entries()).single;
        expect(staged.path, correction);
        expect(staged.hasAdHocWork, isTrue);
        expect(staged.expectedStationId, _station);
        expect(fixture.writes, isEmpty);

        if (discardPlanning) {
          await tester.tap(discard.hitTestable());
          await _until(tester, find.text('Discard saved planning?'));
          await _prepareScreenshots(binding, tester);
          await _capture(binding, 'existing-adhoc-discard-planning');
          await tester.tap(discard.hitTestable().last);
          for (var step = 0; step < 60; step++) {
            await tester.pump(const Duration(milliseconds: 250));
            if ((await queue.entries()).singleOrNull?.path == workPath) break;
          }
          expect((await queue.entries()).single.path, workPath);
          expect(fixture.writes, isEmpty);
          await _connect(tester, fixture, online: true);
        } else {
          await _connect(tester, fixture, online: true);
          final review = find.text('Review saved details');
          await _until(tester, review.hitTestable());
          final rejectedAmendment = fixture.writes.single;
          expect(rejectedAmendment.url.path, correction);
          expect(rejectedAmendment.headers['if-match'], '"$_creationVersion"');
          await tester.tap(review.hitTestable());
          final keep = _confirmAdHocPlanning();
          await _until(tester, keep.hitTestable());
          expect(find.textContaining(_customerName), findsWidgets);
          expect(find.textContaining(_correctedCustomerName), findsWidgets);
          expect(find.text(_toolName), findsOneWidget);
          expect(find.text('Quantity · 3'), findsOneWidget);
          await _capture(binding, 'existing-adhoc-planning-review');
          await tester.tap(keep.hitTestable());
        }

        await _until(tester, find.text('No saved changes to send'));
        expect(await queue.entries(), isEmpty);
        final work = fixture.writes.last;
        expect(work.url.path, workPath);
        expect(
          work.headers['if-match'],
          '"${discardPlanning ? _creationVersion : _reviewedAmendmentVersion}"',
        );
        final [tool] =
            (jsonDecode(work.body) as Map<String, dynamic>)['tools'] as List;
        expect(tool, containsPair('resourceId', _tool));
        expect(num.tryParse(tool['quantity'].toString()), 3);
        if (discardPlanning) {
          expect(fixture.writes, [work]);
          expect(fixture._materialized!['customerId'], _customer);
        } else {
          final [rejected, amendment, _] = fixture.writes;
          expect(amendment.url.path, correction);
          expect(amendment.headers['if-match'], '"$_reviewedPlanningVersion"');
          expect(amendment.body, rejected.body);
          expect(fixture._materialized!['customerId'], _correctedCustomer);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final scenario in [
    (withFirstWork: false, reviewPlanning: false),
    (withFirstWork: true, reviewPlanning: false),
    (withFirstWork: true, reviewPlanning: true),
  ]) {
    final (:withFirstWork, :reviewPlanning) = scenario;
    testWidgets(
      switch (scenario) {
        (reviewPlanning: true, withFirstWork: true) =>
          'keep reviewed planning before sending the saved first work',
        (reviewPlanning: false, withFirstWork: true) =>
          'first work waits for an amended Non-Flight plan to synchronize',
        _ => 'a Non-Flight can amend planning after its original send',
      },
      (tester) async {
        final fixture = _StationFixture(adHocResources: true)
          ..holdCreationReply = true
          ..advanceBeforeCorrection = reviewPlanning;
        const creation = '$_flights/adhoc/$_amendableNonFlight';
        const correction = '$creation/details';
        const workPath =
            '/api/v1/operations/flights/$_amendableNonFlight/operations-batch';
        final mount = await _stationFixture(
          tester,
          fixture,
          seed: (api) async {
            final outbox = OperationsQueue(api, autoSynchronize: false);
            try {
              await outbox.enqueue(
                id: 'station-planning-amendment',
                label: 'New Non-Flight',
                method: 'PUT',
                path: creation,
                flightId: _amendableNonFlight,
                expectedStationId: _station,
                body: {'isFlight': false, 'customerId': _customer},
              );
              await outbox.synchronize();
              expect((await outbox.entries()).single.attempted, isTrue);
            } finally {
              outbox.dispose();
            }
          },
        );
        await mount();
        await _until(tester, find.widgetWithText(Tab, 'Non-Flights'));
        await tester.tap(find.widgetWithText(Tab, 'Non-Flights'));
        await _until(tester, find.text(_customerName));
        await tester.tap(find.text(_customerName).hitTestable().first);
        await _until(tester, find.text('Edit saved details'));
        await tester.tap(find.text('Edit saved details').hitTestable());
        await _until(tester, find.text('Customer'));
        await tester.tap(find.text('Customer').hitTestable());
        await _until(tester, find.text(_correctedCustomerName));
        await tester.tap(find.text(_correctedCustomerName).hitTestable());
        await _until(tester, find.text(_correctedCustomerName));
        if (withFirstWork) await _addStagedTool(tester, quantity: 3);
        await _prepareScreenshots(binding, tester);
        await _capture(binding, switch (scenario) {
          (reviewPlanning: true, withFirstWork: true) =>
            'adhoc-review-first-work-saved',
          (reviewPlanning: false, withFirstWork: true) =>
            'adhoc-amendment-first-work',
          _ => 'adhoc-attempted-planning-amendment',
        });
        await tester.tap(find.text('Save').hitTestable());
        await _until(tester, find.byTooltip('Close details'));
        await _until(
          tester,
          find.text(
            withFirstWork
                ? 'First work will sync after the planning amendment.'
                : 'Planning amendment is waiting to sync.',
          ),
        );
        final edit = find.text(
          withFirstWork ? 'Edit saved work' : 'Edit saved details',
        );
        await _until(tester, edit);
        await tester.tap(edit.hitTestable());
        await _until(tester, find.text(_correctedCustomerName));
        if (withFirstWork) {
          await _scrollTo(tester, find.text(_toolName));
          expect(find.text('Quantity · 3'), findsOneWidget);
        }
        await _back(tester);
        expect(
          fixture.writes.where(
            (request) =>
                request.url.path == correction || request.url.path == workPath,
          ),
          isEmpty,
        );

        await _until(tester, find.byTooltip('Close details'));
        await tester.tap(find.byTooltip('Close details'));
        await _until(tester, find.byKey(const ValueKey('sync-hub')));
        await tester.tap(find.byKey(const ValueKey('sync-hub')));
        await _until(tester, find.text('Sync now'));
        fixture.holdCreationReply = false;
        await tester.tap(find.text('Sync now').hitTestable());
        if (reviewPlanning) {
          final review = find.text('Review saved details');
          await _until(tester, review);
          expect(
            fixture.writes.where((request) => request.url.path == workPath),
            isEmpty,
          );
          await tester.tap(review.hitTestable());
          final keep = _confirmAdHocPlanning();
          await _until(tester, keep);
          expect(find.textContaining(_customerName), findsWidgets);
          expect(find.textContaining(_correctedCustomerName), findsWidgets);
          expect(find.text(_toolName), findsOneWidget);
          expect(find.text('Quantity · 3'), findsOneWidget);
          await _capture(binding, 'adhoc-review-first-work');
          await tester.tap(keep.hitTestable());
        }
        await _until(tester, find.text('No saved changes to send'));
        final creations = fixture.writes.where(
          (request) => request.url.path == creation,
        );
        expect(creations.length, greaterThanOrEqualTo(2));
        expect(creations.map((request) => request.body).toSet(), hasLength(1));
        expect(
          jsonDecode(creations.first.body),
          containsPair('customerId', _customer),
        );
        final amendments = fixture.writes
            .where((request) => request.url.path == correction)
            .toList();
        expect(amendments, hasLength(reviewPlanning ? 2 : 1));
        expect(amendments.first.headers['if-match'], '"$_creationVersion"');
        final amendment = amendments.last;
        if (reviewPlanning) {
          expect(amendment.headers['if-match'], '"$_reviewedPlanningVersion"');
          expect(amendment.body, amendments.first.body);
        }
        expect(
          jsonDecode(amendment.body),
          containsPair('customerId', _correctedCustomer),
        );
        final work = fixture.writes.where(
          (request) => request.url.path == workPath,
        );
        if (withFirstWork) {
          final request = work.single;
          expect(
            fixture.writes.indexOf(amendment),
            lessThan(fixture.writes.indexOf(request)),
          );
          expect(
            request.headers['if-match'],
            '"${reviewPlanning ? _reviewedAmendmentVersion : _amendmentVersion}"',
          );
          final [tool] =
              (jsonDecode(request.body) as Map<String, dynamic>)['tools']
                  as List;
          expect(tool, containsPair('resourceId', _tool));
          expect(num.tryParse(tool['quantity'].toString()), 3);
        } else {
          expect(work, isEmpty);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}

Future<void> _addStagedTool(
  WidgetTester tester, {
  required int quantity,
}) async {
  final tools = find.ancestor(
    of: find.text('Tools'),
    matching: find.byType(WorkSection),
  );
  final addTool = find.descendant(
    of: tools,
    matching: find.text('Add resource'),
  );
  await _scrollTo(tester, addTool);
  await tester.tap(addTool.hitTestable());
  await _until(tester, find.text('Resource'));
  await tester.tap(find.text('Resource'));
  await _until(tester, find.text(_toolName));
  await tester.tap(find.text(_toolName));
  await _until(tester, find.text('Quantity'));
  await tester.enterText(find.byType(EditableText).first, '$quantity');
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.tap(find.text('Done'));
  await _until(tester, find.text(_toolName));
}

Finder _confirmAdHocPlanning() => find.byWidgetPredicate(
  (widget) =>
      widget is Text &&
      {
        'Keep saved planning',
        'Confirm planning and first work',
      }.contains(widget.data),
);

Future<void> _acceptStationPicker(
  WidgetTester tester, {
  int? minute,
  DateTime? wallTime,
}) async {
  final targetMinute = wallTime?.minute ?? minute;
  if (Platform.isIOS) {
    final picker = find.byType(CupertinoDatePicker);
    await _until(tester, picker);
    final wheels = find.descendant(
      of: picker,
      matching: find.byType(CupertinoPicker),
    );
    if (wallTime != null) {
      final initial = tester
          .widget<CupertinoDatePicker>(picker)
          .initialDateTime;
      final dateOffset =
          DateTime.utc(wallTime.year, wallTime.month, wallTime.day)
              .difference(
                DateTime.utc(initial.year, initial.month, initial.day),
              )
              .inDays;
      final days = tester
          .widget<CupertinoPicker>(wheels.first)
          .scrollController!;
      if (dateOffset != 0) days.jumpToItem(days.selectedItem + dateOffset);
      final hours = tester
          .widget<CupertinoPicker>(wheels.at(1))
          .scrollController!;
      final selected = hours.selectedItem;
      hours.jumpToItem(selected - (selected % 24) + wallTime.hour);
      await tester.pumpAndSettle();
    }
    if (targetMinute != null) {
      final minutes = wheels.at(2);
      final label = CupertinoLocalizations.of(tester.element(picker))
          .datePickerMinute(targetMinute);
      final target = find
          .descendant(of: minutes, matching: find.text(label))
          .hitTestable();
      if (target.evaluate().isEmpty) {
        final wheel = tester.widget<CupertinoPicker>(minutes).scrollController!;
        final selection = wheel.selectedItem;
        wheel.jumpToItem(selection - (selection % 60) + targetMinute);
        await tester.pumpAndSettle();
      }
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Done').hitTestable());
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    return;
  }
  final date = find.byType(DatePickerDialog);
  await _until(tester, date);
  if (wallTime != null &&
      !DateUtils.isSameDay(
        tester.widget<DatePickerDialog>(date).initialDate,
        wallTime,
      )) {
    await tester.tap(find.byIcon(Icons.edit_outlined).hitTestable());
    final input = find.descendant(
      of: date,
      matching: find.byType(EditableText),
    );
    await _until(tester, input);
    final labels = MaterialLocalizations.of(tester.element(date));
    await tester.enterText(input, labels.formatCompactDate(wallTime));
  }
  await tester.tap(find.text('OK').hitTestable());
  final time = find.byType(TimePickerDialog);
  await _until(tester, time);
  if (targetMinute != null) {
    await tester.tap(find.byIcon(Icons.keyboard_outlined).hitTestable());
    final fields = find.descendant(
      of: time,
      matching: find.byType(EditableText),
    );
    await _until(tester, fields);
    if (wallTime != null) {
      await tester.enterText(fields.first, '${wallTime.hour}');
    }
    await tester.enterText(fields.last, '$targetMinute');
  }
  await tester.tap(find.text('OK').hitTestable());
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

Future<void> _editStagedTool(
  WidgetTester tester, {
  required int from,
  required int to,
}) async {
  await _until(tester, find.text('Edit saved work'));
  await tester.tap(find.text('Edit saved work'));
  await _until(tester, find.text('Edit saved work'));
  final tool = find.text(_toolName);
  await _scrollTo(tester, tool);
  expect(find.text('Quantity · $from'), findsOneWidget);
  await tester.tap(tool.hitTestable());
  await _until(tester, find.text('Quantity'));
  final quantity = find.byType(EditableText).first;
  expect(tester.widget<EditableText>(quantity).controller.text, '$from');
  await tester.enterText(quantity, '$to');
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.tap(find.text('Done'));
  await _until(tester, find.text('Quantity · $to'));
}

Future<Future<void> Function()> _stationFixture(
  WidgetTester tester,
  _StationFixture fixture, {
  Future<void> Function(OperationsApi)? seed,
}) async {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    _connectivity,
    (_) async => [fixture.online ? 'wifi' : 'none'],
  );
  messenger.setMockMethodCallHandler(_connectivityEvents, (_) async => null);
  FlutterSecureStorage.setMockInitialValues({});
  final session = OperationsSession(
    baseUrl: Uri.https('design-review.example.test'),
    client: MockClient(fixture.respond),
  );
  final directory = await Directory.systemTemp.createTemp('station-design-');
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    messenger.setMockMethodCallHandler(_connectivity, null);
    messenger.setMockMethodCallHandler(_connectivityEvents, null);
    session.dispose();
    await directory.delete(recursive: true);
  });
  await session.signIn('employee@example.test', _fixturePassword);
  await seed?.call(OperationsApi(session, dataDirectory: directory));
  return () => tester.pumpWidget(
    OperationsApp(session: session, dataDirectory: directory),
  );
}

Future<void> _setRampArrivalHour(WidgetTester tester, int hour) async {
  if (Platform.isIOS) {
    final picker = find.byType(CupertinoDatePicker);
    await _until(tester, picker);
    final hours = find
        .descendant(of: picker, matching: find.byType(CupertinoPicker))
        .at(1);
    final hourLabel = CupertinoLocalizations.of(tester.element(picker))
        .datePickerHour(hour);
    await tester.tap(
      find.descendant(of: hours, matching: find.text(hourLabel)).hitTestable(),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done').hitTestable());
  } else {
    await _until(tester, find.byType(DatePickerDialog));
    await tester.tap(find.text('OK').hitTestable());
    await _until(tester, find.byType(TimePickerDialog));
    await tester.tap(find.byIcon(Icons.keyboard_outlined).hitTestable());
    final fields = find.descendant(
      of: find.byType(TimePickerDialog),
      matching: find.byType(EditableText),
    );
    await _until(tester, fields);
    await tester.enterText(fields.first, '$hour');
    await tester.tap(find.text('OK').hitTestable());
  }
}

Future<void> _connect(
  WidgetTester tester,
  _StationFixture fixture, {
  required bool online,
}) async {
  fixture.online = online;
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        _connectivityEvents.name,
        const StandardMethodCodec().encodeSuccessEnvelope([
          online ? 'wifi' : 'none',
        ]),
        null,
      );
  await tester.pump(const Duration(milliseconds: 250));
}

Finder _verticalList() => find
    .byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    )
    .hitTestable();

Future<void> _openSyncedCatalog(
  WidgetTester tester,
  String name,
  String recordCount,
) async {
  await _until(tester, find.text('Flight register'));
  final title = find.text(name).hitTestable();
  await _scrollTo(tester, title);
  final catalog = find.widgetWithText(ExpansionTile, name);
  await _until(tester, catalog.hitTestable());
  await tester.tap(title);
  await _scrollTo(
    tester,
    find.descendant(of: catalog, matching: find.textContaining(recordCount)),
  );
}

Future<void> _scrollTo(
  WidgetTester tester,
  Finder finder, {
  Finder? scrollable,
  double delta = 175,
}) async {
  final list = scrollable ?? _verticalList();
  expect(list, findsWidgets);
  await tester.scrollUntilVisible(finder, delta, scrollable: list.first);
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _back(WidgetTester tester) async {
  final iosBack = find.byType(CupertinoNavigationBarBackButton).hitTestable();
  if (iosBack.evaluate().isNotEmpty) {
    await tester.tap(iosBack.first);
  } else {
    final materialBack = find.byTooltip('Back').hitTestable();
    expect(materialBack, findsOneWidget);
    await tester.tap(materialBack);
  }
}

Future<void> _until(WidgetTester tester, Finder finder) async {
  for (
    var step = 0;
    step < 60 && finder.hitTestable().evaluate().isEmpty;
    step++
  ) {
    await tester.pump(const Duration(milliseconds: 250));
  }
  expect(finder.hitTestable(), findsWidgets);
  for (var frame = 0; frame < 3; frame++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

Future<void> _capture(
  IntegrationTestWidgetsFlutterBinding binding,
  String name,
) async {
  if (!_screenshots) return;
  final bytes = await binding.takeScreenshot(name);
  final storage = await const MethodChannel('nags.operations/storage')
      .invokeMethod<String>('privateDirectory');
  await File('$storage/design-$name.png').writeAsBytes(bytes, flush: true);
}

Future<void> _prepareScreenshots(
  IntegrationTestWidgetsFlutterBinding binding,
  WidgetTester tester,
) async {
  if (!_screenshots || !Platform.isAndroid) return;
  await binding.convertFlutterSurfaceToImage();
  await tester.pump(const Duration(milliseconds: 350));
}

class _StationFixture {
  _StationFixture({
    this.adHocResources = false,
    this.canShare = false,
    this.localizedShareRoster = false,
    this.canRevertCancellation = false,
    this.recordStandaloneCancellation = false,
    this.employeeInvitations = false,
    this.invitationConflict = false,
    this.recordRampArrival = false,
    this.additionalNotice = false,
    this.paginateInbox = false,
    this.changeAccountPassword = false,
    this.closeSearchTask = false,
    this.approvedFlight = false,
    this.reviewActualArrival = false,
    this.recordOrdinaryArrival = false,
    this.reviewWorkRecords = false,
    this.workShortcutExample = false,
    this.workTimeSeedExample = false,
    this.workReadback = false,
    this.reportReadback = false,
    this.reviewResources = false,
    this.playVoiceNote = false,
    this.staffHeader = false,
    this.reviewRamp = false,
    this.reviewRampFromDownload = false,
    this.reviewNewRamp = false,
    this.chainRampWithWork = false,
    this.customerLogos = false,
    this.editAttemptedRamp = false,
    this.editAttemptedBatch = false,
  });

  final now = DateTime.now().toUtc();
  final bool adHocResources;
  final bool canShare;
  final bool localizedShareRoster;
  final bool canRevertCancellation;
  final bool recordStandaloneCancellation;
  final bool employeeInvitations;
  final bool invitationConflict;
  final bool recordRampArrival;
  final bool additionalNotice;
  final bool paginateInbox;
  final bool changeAccountPassword;
  final bool closeSearchTask;
  final bool approvedFlight;
  final bool reviewActualArrival;
  final bool recordOrdinaryArrival;
  final bool reviewWorkRecords;
  final bool workShortcutExample;
  final bool workTimeSeedExample;
  final bool workReadback;
  final bool reportReadback;
  final bool reviewResources;
  final bool playVoiceNote;
  final bool staffHeader;
  final bool reviewRamp;
  final bool reviewRampFromDownload;
  final bool reviewNewRamp;
  final bool chainRampWithWork;
  final bool customerLogos;
  final bool editAttemptedRamp;
  final bool editAttemptedBatch;
  bool allowRampReplay = false;
  bool allowBatchReplay = false;
  bool rampWritesAvailable = false;
  final writes = <http.Request>[];
  final savedChangeResponses = <String, int>{};
  final inboxPages = <int>[];
  final inboxReadCutoffs = <String>[];
  final remoteAlertReads = <String>[];
  final voiceReads = <Uri>[];
  final logoReads = <Uri>[];
  int offlineVoiceRequests = 0;
  int offlineProfileRequests = 0;
  int offlineSearchRequests = 0;
  int historyReads = 0;
  int scheduledReads = 0;
  int standaloneCancellationWrites = 0;
  late DateTime standaloneCancellationReceivedAt;
  bool historyUnavailable = false;
  bool returnDetailUnavailableAfterWrite = false;
  int transferredHistoryReads = 0;
  String profileName = 'Station Employee';
  late final voiceUploadedAt = _at(-5);
  late final _preferences = <String, dynamic>{
    'enabled': true,
    if (changeAccountPassword) 'syncIssues': false,
  };
  final _archived = <String>{};
  bool _workOrderEmail = false;
  bool passwordChanged = false;
  int logoutCalls = 0;
  String? invitationRowVersion;
  bool online = true;
  bool stationTransferred = false;
  bool canViewFlights = true;
  bool flightReadsUnavailable = false;
  bool freshInboxNotice = false;
  String? _inboxReadThrough;
  bool denyScheduledDetail = false;
  bool canAcknowledgeCancellation = false;
  bool holdCreationReply = false;
  bool interruptAfterNextCreation = false;
  bool advanceBeforeCorrection = false;
  Map<String, Object?> planningChangeBeforeCorrection = const {};
  Map<String, dynamic>? _materialized;

  String get _currentStation =>
      stationTransferred ? _transferredStation : _station;
  String get _currentStationCode => stationTransferred ? 'MDW' : 'ORD';
  String get initialNoticeAt => _at(-4);
  String get freshNoticeAt => _at(-1);
  bool get _freshInboxRead {
    final through = _inboxReadThrough;
    return through != null &&
        !DateTime.parse(through).isBefore(DateTime.parse(freshNoticeAt));
  }

  int get _unreadInboxCount =>
      (_read ? 0 : 1) + (freshInboxNotice && !_freshInboxRead ? 1 : 0);

  late final _transferredFlight = {
    ..._flight('NG321', 'Example Midway Air', -15),
    'stationId': _transferredStation,
    'stationIata': 'MDW',
  };

  late final _scheduled = {
    ..._flight(
      'NG221',
      'Example Air',
      workReadback || reportReadback ? -130 : -22,
    ),
    if (workReadback) ...{
      'isFlight': true,
      'hasDepartureSubmission': true,
      'hasOpenReturnToRamp': true,
      'lastReturnToRampSequence': 2,
      'latestReturnToRampSequence': 2,
      'departureSubmissions': [
        {'atd': _at(-65)},
      ],
      'services': [
        {
          'id': _reviewServiceId,
          'serviceName': 'Gate handover',
          'startUtc': _at(-97),
          'endUtc': _at(-81),
        },
      ],
      'tasks': [
        {
          'id': _reviewTaskId,
          'taskType': 0,
          'ataChapterId': _flightControlsChapter,
          'ataChapterCode': '27',
          'ataChapterTitle': 'Flight controls inspection',
          'startUtc': _at(-109),
          'endUtc': _at(-101),
        },
      ],
      'returnToRamps': [
        {
          'id': _reviewedReturn,
          'sequence': 1,
          'isOpen': false,
          'arrivedAtUtc': _at(-54),
          'departedAtUtc': _at(-40),
          'receivedByFullName': 'Ramp Employee',
          'services': [
            {
              'id': '268a4602-d5a7-4a78-aa7a-0db96535633d',
              'serviceName': 'First-return tow',
              'startUtc': _at(-48),
              'endUtc': _at(-42),
            },
          ],
        },
        {
          'id': 'd3e27571-62a1-49b4-9714-f6246baed3fd',
          'sequence': 2,
          'isOpen': true,
          'arrivedAtUtc': _at(-23),
          'receivedByFullName': 'Safety Employee',
          'services': [
            {
              'id': '49c9a7a6-d573-45b7-8f4e-05d4d7172525',
              'serviceName': 'Second-return safety team',
              'startUtc': _at(-17),
            },
          ],
        },
      ],
    },
    if (recordOrdinaryArrival) ...{
      'id': _ordinaryArrivalFlight,
      'isFlight': true,
      'isAutoClosed': false,
      'hasArrivalSubmission': false,
      'arrivalSubmissions': <Map<String, dynamic>>[],
      'departureSubmissions': <Map<String, dynamic>>[],
      'cancellationSubmissions': <Map<String, dynamic>>[],
      'returnToRamps': <Map<String, dynamic>>[],
      'services': <Map<String, dynamic>>[],
      'tasks': <Map<String, dynamic>>[],
    },
    if (reportReadback) ...{
      'isFlight': true,
      'aircraftTypeId': _ordinaryAircraft,
      'aircraftTypeModel': '787-9',
      'hasArrivalSubmission': true,
      'hasCancellationSubmission': true,
      'arrivalSubmissions': [
        {
          'id': _ordinaryArrivalReport,
          'ata': _at(-111),
          'aircraftTailNumber': 'EX-OWN',
          'aircraftTypeModel': 'A320',
          'submittedByEmployee': {'staffMemberId': _employee},
        },
        {
          'id': _actualReviewReport,
          'ata': _at(-110),
          'aircraftTypeId': 'bfa0fc44-da7d-43fc-93e8-cd0646719ba2',
          'aircraftTypeModel': '757-200',
          'aircraftTailNumber': 'EX-RECORD',
          'createdByDisplayName': 'Original ramp author',
          'createdAtUtc': _at(-108),
          'updatedByDisplayName': 'Second shift updater',
          'updatedAtUtc': _at(-106),
          'receivedByEmployee': {'fullName': 'Original receiver'},
          'submittedByEmployee': {'staffMemberId': _invitee},
          'isAccepted': true,
        },
      ],
      'cancellationSubmissions': [
        {
          'cancellationType': 'Planned',
          'canceledAtUtc': _at(-49),
          'submittedByEmployee': {'fullName': 'Station Supervisor'},
        },
        {
          'cancellationType': 'Unplanned',
          'canceledAtUtc': _at(-47),
          'submittedByEmployee': {'fullName': 'Ramp Supervisor'},
        },
      ],
    },
    if (customerLogos) ...{
      'customerId': _customer,
      'customerLogoVersion': 'air-logo-v1',
    },
    if (approvedFlight) ...{
      'approvalStatus': 'Approved',
      'approvedByDisplayName': 'Morgan Ellis',
      'approvedAtUtc': _at(-6),
    },
    if (reviewActualArrival) ...{
      'id': _actualReviewFlight,
      'isFlight': true,
      'arrivalSubmissions': [
        {
          'id': _actualReviewReport,
          'ata': _at(-14),
          'aircraftTypeId': '3d36ce36-6c66-4bdd-96e1-30ad914aea59',
          'aircraftTypeModel': 'B737-800',
          'aircraftTailNumber': 'EX-821',
          'customerWorkReferenceNumber': _arrivalPackageBefore,
          'remarks': 'Existing arrival remarks.',
          'submittedByEmployee': {'staffMemberId': _employee},
        },
      ],
      'departureSubmissions': [],
    },
    if (reviewWorkRecords) ...{
      'id': _workReviewFlight,
      'isFlight': true,
      'services': [_workReviewService],
      'tasks': [
        {..._workReviewTask, if (workShortcutExample) 'endUtc': _at(-3)},
      ],
    },
    if (workTimeSeedExample) ...{
      'hasArrivalSubmission': true,
      'hasDepartureSubmission': true,
      'arrivalSubmissions': [
        {
          'ata': _at(-20),
          'aircraftTypeId': _ordinaryAircraft,
          'aircraftTailNumber': 'EX-821',
        },
      ],
      'departureSubmissions': [
        {'atd': workTimeSeedDeparture.toIso8601String()},
      ],
    },
    if (employeeInvitations) ...{
      'id': _invitationFlight,
      'assignedEmployees': [
        {
          'staffMemberId': _employee,
          'fullName': 'Station Employee',
          'employeeId': 'ST101',
        },
      ],
    },
    if (playVoiceNote)
      'services': [
        {
          'id': _voiceService,
          'serviceName': 'Ramp handover fixture',
          'startUtc': _at(-10),
          'attachments': [
            {
              'id': _voiceAttachment,
              'fileName': _voiceName,
              'contentType': _voiceMime,
              'uploadedAtUtc': voiceUploadedAt,
            },
          ],
        },
      ],
    'canSaveArrival': true,
    'canSaveDeparture': true,
    'canSaveServices': true,
    'canSaveTasks': true,
    'canShare': canShare,
  };
  late final _dueSoon = {
    ..._flight('NG223', 'Example Air', 24),
    'canSaveCancellation': true,
    if (recordStandaloneCancellation) ...{
      'id': _standaloneCancellationFlight,
      'rowVersion': _standaloneCancellationVersion,
      'isFlight': true,
      'isAutoClosed': false,
      'departureSubmissions': [],
      'cancellationSubmissions': [],
      'returnToRamps': [],
      'services': [],
      'tasks': [],
    },
    if (customerLogos) ...{
      'customerName': 'Example Regional',
      'customerId': _correctedCustomer,
      'customerLogoVersion': 'regional-logo-v1',
    },
  };
  late final _later = _flight('NG225', 'Example Regional', 120);
  late final _additionalScheduled = [
    _flight('NG253', 'Example Regional', 160),
    _flight('NG255', 'Example Air', 205),
  ];
  late Map<String, dynamic> _departed = {
    ..._flight(
      'NG217',
      'Example Air',
      recordRampArrival ? _rampSeed.difference(now).inMinutes : -150,
    ),
    if (recordRampArrival || reviewRamp) ...{
      'id': _returnToRampFlight,
      'isFlight': true,
      'isAutoClosed': false,
      'scheduledArrivalUtc': _rampSeed.toIso8601String(),
      'scheduledDepartureUtc': rampStationDeparture.toUtc().toIso8601String(),
      'rowVersion': _returnToRampVersion,
      'lastReturnToRampSequence': 0,
      'cancellationSubmissions': [],
      'returnToRamps': [],
    },
    'hasDepartureSubmission': true,
    'departureSubmissions': [
      {
        if (chainRampWithWork) ...{
          'id': 'normal-departure',
          'submittedByEmployee': {'staffMemberId': _employee},
        },
        'atd': recordRampArrival
            ? rampStationArrival
                  .toUtc()
                  .subtract(const Duration(hours: 1))
                  .toIso8601String()
            : _at(-55),
      },
    ],
    'canSaveReturnsToRamp': true,
    if (reviewRamp) ...{
      'hasOpenReturnToRamp': true,
      'latestReturnToRampSequence': 1,
      'lastReturnToRampSequence': 1,
      'returnToRamps': [_returnForReview],
      'cancellationSubmissions': [],
    },
  };
  late final _returnForReview = {
    'id': _reviewedReturn,
    'sequence': 1,
    'arrivedAtUtc': _at(-35),
    'arrivalRemarks': 'Recorded arrival before review.',
    'receivedByStaffMemberId': _employee,
    'receivedByFullName': 'Station Employee',
    'isOpen': true,
    'canEdit': true,
    'services': [
      {
        'id': _recordedReturnService,
        'serviceId': _rampService,
        'serviceName': _rampServiceName,
        'startUtc': _at(-30),
        'endUtc': _at(-25),
        'notes': reviewRampFromDownload
            ? 'Earlier inspection note.'
            : 'Recorded stand inspection.',
        'canEdit': true,
        'performers': [
          {
            'id': '202179ea-712a-4833-9d1a-c8cd65482e51',
            'staffMemberId': _employee,
            'fullName': 'Station Employee',
            'startUtc': _at(-30),
            'endUtc': _at(-25),
          },
        ],
        'attachments': [],
      },
    ],
    'tasks': [],
  };
  late final workTimeSeedDeparture = now
      .subtract(const Duration(minutes: 3))
      .copyWith(second: 37, millisecond: 0, microsecond: 0);

  late final closeStart = DateTime.utc(
    now.year,
    now.month,
    now.day,
    now.hour,
    10,
  ).subtract(const Duration(hours: 2));
  late Map<String, dynamic> _discovery = closeSearchTask
      ? {
          ..._flight('NG227', 'Example Cargo', -150),
          'id': _searchCloseFlight,
          'isFlight': true,
          'isUnassignedSearchFlight': true,
          'canSaveTasks': true,
          'canAddTasks': false,
          'arrivalSubmissions': [
            {
              'ata': closeStart
                  .subtract(const Duration(minutes: 10))
                  .toIso8601String(),
              'aircraftTypeId': '3d36ce36-6c66-4bdd-96e1-30ad914aea59',
              'aircraftTailNumber': 'EX-821',
            },
          ],
          'tasks': [_openSearchTask],
        }
      : _flight('NG227', 'Example Cargo', 65);

  late final _openSearchTask = {
    'id': _searchTask,
    'taskType': 0,
    'startUtc': closeStart.toIso8601String(),
    'customerReferenceNumber': 'CHK-37',
    'notes': _searchTaskNotes,
    'canEdit': false,
    'canSetEnd': true,
    'canDelete': false,
    'canCloseOnly': true,
    'performers': [
      {
        'id': '27afa519-0de7-4372-aee1-aee0037d3a16',
        'staffMemberId': _employee,
        'fullName': 'Ramp Operator',
        'startUtc': closeStart.toIso8601String(),
        'notes': 'Original performer remarks',
      },
      {
        'id': 'a6a9b4ef-070a-46d2-b7c2-e96b40548eb1',
        'staffMemberId': _invitee,
        'fullName': 'Recorded Operator',
        'startUtc': closeStart.toIso8601String(),
        'endUtc': closeStart.add(const Duration(minutes: 1)).toIso8601String(),
      },
    ],
    'tools': [
      {
        'id': '7b25c91b-c0ed-4895-ba4d-e70757f423b3',
        'resourceId': '3be410cc-1ffd-403a-a335-cd38d050404b',
        'name': _searchDurationName,
        'calculationType': 1,
        'startUtc': closeStart.toIso8601String(),
        'notes': 'Originally checked out',
      },
      {
        'id': 'e806a7c0-92ab-4c5b-9e84-71bef0d1416e',
        'resourceId': _tool,
        'name': _toolName,
        'calculationType': 0,
        'quantity': 2,
      },
    ],
    'materials': [],
    'generalSupports': [],
  };

  late final _workReviewService = {
    'id': _reviewServiceId,
    'serviceId': _rampService,
    'serviceName': _reviewServiceName,
    'startUtc': _at(-9),
    'customerReferenceNumber': 'SVC-101',
    'notes': 'Original inspection note.',
    'createdByDisplayName': 'Station Employee',
    'createdAtUtc': _at(-9),
    'performers': [
      {
        'id': '6c12df48-e8d0-4288-a543-5141f4e36700',
        'staffMemberId': _employee,
        'fullName': 'Station Employee',
        'startUtc': _at(-9),
      },
    ],
    'attachments': [],
    'canEdit': true,
  };

  late final _workReviewTask = {
    'id': _reviewTaskId,
    'taskType': 0,
    'startUtc': _at(-8),
    'customerReferenceNumber': 'TSK-101',
    'notes': 'Original task note.',
    'performers': [
      {
        'id': '01c172a6-6398-4680-83b8-289720157536',
        'staffMemberId': _employee,
        'fullName': 'Station Employee',
        'startUtc': _at(-8),
        if (workTimeSeedExample) 'endUtc': _at(-5),
      },
    ],
    'tools': [
      {
        'id': _reviewToolId,
        'resourceId': _tool,
        'name': _toolName,
        'quantity': 2,
        'calculationType': 0,
      },
    ],
    'materials': [],
    'generalSupports': [],
    'attachments': [],
    'canEdit': true,
  };
  late final _perLanding = _flight('NG230', 'Example Charter', 90);
  late final _adHoc = _flight('NG240', 'Example Air', 70);
  late final _nonFlight = {
    ..._flight('NG250', 'Example station support', 15),
    'flightNumber': '',
    'isFlight': false,
    'aircraftTypeModel': null,
    'registration': null,
    'scheduledArrivalUtc': null,
    'scheduledDepartureUtc': null,
    'operationTypeName': 'Station support',
    'canSaveFlightResources': true,
    if (reviewResources) ...{
      'id': _resourceReviewFlight,
      'nonFlightWorkOrderSubmittedAtUtc': _at(-10),
      'tools': [_firstReviewResource],
      'materials': [],
      'generalSupports': [],
      'cancellationSubmissions': [],
    },
  };
  static const _firstReviewResource = {
    'id': _reviewToolId,
    'resourceId': _tool,
    'name': _toolName,
    'calculationType': 0,
    'quantity': 2,
  };
  static const _addedReviewResource = {
    'id': _reviewSecondToolId,
    'resourceId': _reviewSecondResource,
    'name': _reviewSecondTool,
    'calculationType': 0,
    'quantity': 1,
  };
  bool _read = false;

  String _at(int minutes) =>
      now.add(Duration(minutes: minutes)).toIso8601String();

  late final rampStationArrival = () {
    final station = tz.getLocation('America/Chicago');
    final recent = tz.TZDateTime.from(
      now.subtract(const Duration(hours: 1)),
      station,
    );
    // Leave room to move the picker forward on the same station date.
    return recent.hour < 4
        ? tz.TZDateTime(
            station,
            recent.year,
            recent.month,
            recent.day - 1,
            23,
            15,
          )
        : tz.TZDateTime(
            station,
            recent.year,
            recent.month,
            recent.day,
            recent.hour,
            15,
          );
  }();

  late final _rampSeed = rampStationArrival.toUtc().subtract(
    const Duration(hours: 2),
  );
  late final rampStationDeparture = rampStationArrival.add(
    const Duration(minutes: 20),
  );

  late final cancellationInput = {
    'canceledAtUtc': _at(0),
    'cancellationType': 'Unplanned',
    'remarks': 'Synthetic weather advisory',
  };

  Map<String, dynamic> _flight(String number, String customer, int arrival) => {
    'id': number,
    'flightNumber': number,
    'customerName': customer,
    'stationId': _station,
    'stationIata': 'ORD',
    'stationTimeZoneId': 'America/Chicago',
    'operationTypeName': 'Passenger turnaround',
    'aircraftTypeModel': 'B737-800',
    'registration': 'EX-821',
    'scheduledArrivalUtc': _at(arrival),
    'scheduledDepartureUtc': _at(arrival + 80),
    'hasArrivalSubmission': arrival < 0,
    'hasDepartureSubmission': false,
    'hasCancellationSubmission': false,
    'arrivalSubmissions': [
      if (arrival < 0)
        {
          'ata': _at(arrival + 8),
          'aircraftTypeId': '3d36ce36-6c66-4bdd-96e1-30ad914aea59',
          'aircraftTailNumber': 'EX-821',
          'receivedByEmployeeName': 'Station Employee',
        },
    ],
    'currentStaffMemberId': _employee,
    'rowVersion': 'AAAAAABCAAE=',
  };

  Iterable<Map<String, dynamic>> get _records => [
    if (stationTransferred)
      _transferredFlight
    else ...[
      _scheduled,
      _dueSoon,
      _later,
      ..._additionalScheduled,
      _departed,
      _discovery,
      _perLanding,
      _adHoc,
      _nonFlight,
      ?_materialized,
    ],
  ];

  Map<String, dynamic> _page(Uri url, List<Object> items) {
    final search = url.path == _flights
        ? url.queryParameters['search']?.trim().toLowerCase() ?? ''
        : '';
    final matches = search.isEmpty
        ? items
        : items.whereType<Map<String, dynamic>>().where((flight) {
            return ['flightNumber', 'customerName', 'id'].any((key) {
              return flight[key]?.toString().toLowerCase().contains(search) ??
                  false;
            });
          }).toList();
    return {
      'stationId': _currentStation,
      'asOfUtc': _at(0),
      'windowStartUtc': _at(-720),
      'windowEndUtc': _at(720),
      'page': int.parse(url.queryParameters['page'] ?? '1'),
      'hasNextPage': false,
      'totalCount': matches.length,
      'items': matches,
    };
  }

  Future<http.Response> respond(http.Request request) async {
    final url = request.url;
    if (request.method == 'GET' &&
        url.path == _flights &&
        url.queryParameters['category'] == 'MyFlights') {
      scheduledReads++;
    }
    if (request.method == 'POST') {
      for (final id in [_flightAlertId, _scheduleAlertId]) {
        if (url.path == '/api/v1/notifications/$id/read') {
          remoteAlertReads.add(id);
          return http.Response('', 204);
        }
      }
    }
    if (request.method == 'PUT' && url.path == _standaloneCancellationPath) {
      standaloneCancellationWrites++;
    }
    if (request.method == 'GET' && url.path == '$_flights/history') {
      historyReads++;
      if (historyUnavailable && online) return http.Response('', 503);
    }
    if (returnDetailUnavailableAfterWrite &&
        request.method == 'GET' &&
        url.path == '$_flights/$_returnToRampFlight' &&
        writes.isNotEmpty) {
      return http.Response('', 503);
    }
    if (customerLogos &&
        request.method == 'GET' &&
        url.path.startsWith('$_flights/customer-logos/')) {
      logoReads.add(url);
      if (online) {
        final etag = url.pathSegments.last == _customer
            ? 'air-logo-v1'
            : 'older-regional-logo';
        return http.Response.bytes(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAE0lEQVR4nGOQVDX48OE1AxADWQAtCAZzJv+/6gAAAABJRU5ErkJggg==',
          ),
          200,
          headers: {'etag': '"$etag"', 'content-type': 'image/png'},
        );
      }
    }
    if (!online) {
      if (playVoiceNote && request.method == 'GET' && url.path == _voicePath) {
        offlineVoiceRequests++;
      }
      if (request.method == 'GET' && url.path == '/api/v1/identity/me') {
        offlineProfileRequests++;
      }
      if (request.method == 'GET' && url.path == '$_flights/search') {
        offlineSearchRequests++;
      }
      throw http.ClientException('Offline station fixture', url);
    }
    if ((request.method, savedChangeResponses[url.path]) case (
      'PUT',
      final int status,
    )) {
      return http.Response('', status);
    }
    if (flightReadsUnavailable &&
        request.method == 'GET' &&
        (url.path == _flights || url.path == '$_flights/NG221')) {
      return http.Response('', 503);
    }
    if (stationTransferred &&
        request.method == 'GET' &&
        url.path == '$_flights/history') {
      transferredHistoryReads++;
      return _json(
        _page(url, [
          {..._transferredFlight, 'lastInteractionAtUtc': _at(-5)},
        ]),
      );
    }
    if (denyScheduledDetail &&
        request.method == 'GET' &&
        url.path == '$_flights/NG221') {
      return http.Response('{}', 403);
    }
    if (paginateInbox) {
      switch ((request.method, url.path)) {
        case ('GET', _inbox):
          final page = int.parse(url.queryParameters['page']!);
          final pageSize = int.parse(url.queryParameters['pageSize']!);
          inboxPages.add(page);
          final remaining = [
            for (var index = 0; index < _pagedInboxCount; index++)
              if (!_archived.contains('paged-inbox-$index'))
                {
                  'id': 'paged-inbox-$index',
                  'kind': 'FlightSharedWithStation',
                  'titleEn': _pagedInboxTitle(index),
                  'bodyEn': 'Example station update.',
                  'createdAtUtc': _at(-5 - index),
                  'isRead': true,
                },
          ];
          return _json({
            'page': page,
            'hasNextPage': page * pageSize < remaining.length,
            'items': remaining
                .skip((page - 1) * pageSize)
                .take(pageSize)
                .toList(),
          });
        case ('POST', _pagedInboxArchive):
          writes.add(request);
          _archived.add(_pagedInboxFirst);
          return http.Response('', 204);
        case ('GET', '$_inbox/unread-count'):
          return _json({'count': 0});
      }
    }
    if (recordOrdinaryArrival &&
        request.method == 'PUT' &&
        url.path == _ordinaryArrivalPath) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final arrival = body['arrival'] as Map<String, dynamic>?;
      final previous =
          (_scheduled['arrivalSubmissions'] as List).firstOrNull as Map?;
      if (arrival == null ||
          request.headers['if-match'] != '"${_scheduled['rowVersion']}"' ||
          arrival['targetSubmissionId'] != previous?['id']) {
        return http.Response('Unexpected arrival target or version.', 412);
      }
      writes.add(request);
      _scheduled['hasArrivalSubmission'] = true;
      _scheduled['arrivalSubmissions'] = [
        {
          ...arrival,
          'id': _ordinaryArrivalReport,
          'aircraftTypeModel': '737-800',
          'submittedByEmployee': {
            'staffMemberId': _employee,
            'fullName': 'Original ramp employee',
          },
          'receivedByEmployee': {
            'staffMemberId': _employee,
            'fullName': 'Original ramp employee',
          },
          'createdAtUtc': _at(0),
        }..remove('targetSubmissionId'),
      ];
      _scheduled['rowVersion'] = previous == null
          ? _creationVersion
          : _amendmentVersion;
      return _json(_scheduled);
    }
    if (reviewActualArrival &&
        request.method == 'PUT' &&
        url.path == _actualReviewPath) {
      writes.add(request);
      final [current] = _scheduled['arrivalSubmissions'] as List;
      final recorded = Map<String, dynamic>.from(current as Map);
      if (editAttemptedBatch) {
        final first = writes.first;
        if (writes.length > 1 && !allowBatchReplay) {
          return http.Response('Simulated transport outage.', 503);
        }
        if (writes.length > 1 &&
            request.headers['if-match'] == first.headers['if-match']) {
          return request.body == first.body
              ? _json(_scheduled)
              : http.Response('The original request was changed.', 412);
        }
        if (request.headers['if-match'] != '"${_scheduled['rowVersion']}"') {
          return http.Response('Arrival changed.', 412);
        }
        final input =
            jsonDecode(request.body)['arrival'] as Map<String, dynamic>;
        _scheduled['arrivalSubmissions'] = [
          {...recorded, ...input}..remove('targetSubmissionId'),
        ];
        if (writes.length == 1) {
          _scheduled['rowVersion'] = _creationVersion;
          return http.Response('Simulated lost response after commit.', 503);
        }
        _scheduled['rowVersion'] = _amendmentVersion;
        return _json(_scheduled);
      }
      if (writes.length == 1) {
        _scheduled['rowVersion'] = _creationVersion;
        _scheduled['arrivalSubmissions'] = [
          {...recorded, 'remarks': _serverArrivalRemarks},
        ];
        return http.Response('Arrival changed.', 412);
      }
      if (request.headers['if-match'] != '"${_scheduled['rowVersion']}"') {
        return http.Response('Arrival changed.', 412);
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final arrival = body['arrival'] as Map<String, dynamic>;
      _scheduled['rowVersion'] = _amendmentVersion;
      _scheduled['arrivalSubmissions'] = [
        {...recorded, ...arrival}..remove('targetSubmissionId'),
      ];
      return _json(_scheduled);
    }
    if (reviewWorkRecords &&
        request.method == 'PUT' &&
        url.path == _workReviewPath) {
      writes.add(request);
      if (writes.length == 1) {
        _scheduled['rowVersion'] = _creationVersion;
        _scheduled['services'] = [
          {
            ..._workReviewService,
            'customerReferenceNumber': 'SVC-404',
            'updatedByDisplayName': 'Ramp Coordinator',
            'updatedAtUtc': _at(-1),
          },
        ];
        _scheduled['tasks'] = [
          {
            ..._workReviewTask,
            'notes': _reviewRemoteTaskNotes,
            'tools': [
              {
                ...(_workReviewTask['tools'] as List).single as Map,
                'quantity': 5,
              },
              {
                'id': _reviewSecondToolId,
                'resourceId': _reviewSecondResource,
                'name': _reviewSecondTool,
                'calculationType': 0,
                'quantity': 1,
              },
            ],
          },
        ];
        return http.Response('Operational work changed.', 412);
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      _scheduled['rowVersion'] = _amendmentVersion;
      for (final (key, readKey) in [
        ('serviceChanges', 'services'),
        ('taskChanges', 'tasks'),
      ]) {
        final [edited] = body[key] as List;
        final [recorded] = _scheduled[readKey] as List;
        _scheduled[readKey] = [
          {...recorded as Map, ...edited['input'] as Map},
        ];
      }
      return _json(_scheduled);
    }
    if (reviewResources &&
        request.method == 'PUT' &&
        url.path == _resourceReviewPath) {
      writes.add(request);
      if (writes.length == 1) {
        _nonFlight['rowVersion'] = _creationVersion;
        _nonFlight['tools'] = [
          {..._firstReviewResource, 'quantity': 5},
          _addedReviewResource,
        ];
        return http.Response('The recorded resource list changed.', 412);
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      _nonFlight['rowVersion'] = _amendmentVersion;
      _nonFlight['tools'] = body['tools'];
      return _json(_nonFlight);
    }
    if (playVoiceNote && request.method == 'GET' && url.path == _voicePath) {
      if (request.headers['authorization']?.startsWith('Bearer ') != true) {
        return http.Response('', 401);
      }
      if (url.queryParameters['expectedUploadedAt'] != voiceUploadedAt) {
        return http.Response('', 412);
      }
      voiceReads.add(url);
      return http.Response.bytes(
        _sampleSilentWav(),
        200,
        headers: const {'content-type': _voiceMime},
      );
    }
    if (closeSearchTask &&
        request.method == 'PUT' &&
        url.path == _searchClosePath) {
      writes.add(request);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final [task] = body['taskChanges'] as List;
      _discovery = {
        ..._discovery,
        'rowVersion': _creationVersion,
        'canSaveTasks': false,
        'tasks': [
          {
            ..._openSearchTask,
            ...task['input'] as Map<String, dynamic>,
            'canSetEnd': false,
            'canCloseOnly': false,
          },
        ],
      };
      return _json(_discovery);
    }
    if (changeAccountPassword) {
      switch ((request.method, url.path)) {
        case ('PUT', _accountReview):
          return http.Response('Saved flight changed.', 409);
        case ('POST', '/api/v1/identity/auth/change-password'):
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (request.headers['authorization'] == null ||
              body['currentPassword'] != _fixturePassword ||
              body['newPassword'] != _replacementPassword) {
            return http.Response('', 400);
          }
          passwordChanged = true;
          return http.Response('', 204);
        case ('POST', '/api/v1/identity/auth/mobile/logout'):
          logoutCalls++;
          return http.Response('', 204);
        case ('POST', '/api/v1/identity/auth/mobile/login'):
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body['password'] !=
              (passwordChanged ? _replacementPassword : _fixturePassword)) {
            return http.Response('', 401);
          }
      }
    }
    if (recordStandaloneCancellation &&
        request.method == 'PUT' &&
        url.path == _standaloneCancellationPath) {
      writes.add(request);
      if (request.headers['if-match'] != '"$_standaloneCancellationVersion"') {
        return http.Response('', 412);
      }
      standaloneCancellationReceivedAt = DateTime.now().toUtc();
      final input = jsonDecode(request.body) as Map<String, dynamic>;
      final submission = {
        'id': _cancellationReport,
        'submittedByEmployee': {
          'staffMemberId': _employee,
          'fullName': 'Station Employee',
        },
        'canceledAtUtc': input['canceledAtUtc'],
        'cancellationType': input['cancellationType'],
        'remarks': input['remarks'],
        'isAccepted': true,
        'createdAtUtc': standaloneCancellationReceivedAt.toIso8601String(),
      };
      _dueSoon.addAll({
        'rowVersion': _creationVersion,
        'hasCancellationSubmission': true,
        'cancellationSubmissions': [submission],
      });
      return _json({'rowVersion': _creationVersion, 'submission': submission});
    }
    if (canRevertCancellation &&
        request.method == 'PUT' &&
        url.path == _cancellation) {
      writes.add(request);
      if (!canAcknowledgeCancellation) {
        throw http.ClientException('Cancellation reply interrupted', url);
      }
      return _json({
        'rowVersion': _creationVersion,
        'submission': {
          ...cancellationInput,
          'id': _cancellationReport,
          'submittedByEmployee': {'staffMemberId': _employee},
        },
      });
    }
    if (canRevertCancellation &&
        request.method == 'DELETE' &&
        url.path == '$_cancellation/$_cancellationReport') {
      writes.add(request);
      return _json({
        'rowVersion': 'AAAAAABCAAM=',
        'cancellationSubmissions': [],
      });
    }
    if (canShare &&
        request.method == 'PUT' &&
        url.path.startsWith('$_flights/NG221/shares/')) {
      writes.add(request);
      return http.Response('', 204);
    }
    if (employeeInvitations &&
        request.method == 'POST' &&
        url.path == '$_flights/$_invitationFlight/invite') {
      writes.add(request);
      if (invitationConflict && writes.length == 1) {
        invitationRowVersion = _reviewedInvitationVersion;
        return http.Response('Invitation options changed.', 412);
      }
      return http.Response('', 204);
    }
    if (reviewRamp &&
        request.method == 'PUT' &&
        url.path == _reviewReturnPath) {
      writes.add(request);
      if (writes.length == 1) {
        _departed['rowVersion'] = _creationVersion;
        _returnForReview['arrivedAtUtc'] = _at(-34);
        _returnForReview['arrivalRemarks'] = _recordedReturnRemarks;
        final service =
            (_returnForReview['services'] as List).single
                as Map<String, dynamic>;
        service['notes'] = 'Recorded stand inspection.';
        return http.Response('The recorded return changed.', 412);
      }
      final input = jsonDecode(request.body) as Map<String, dynamic>;
      _departed['rowVersion'] = _amendmentVersion;
      _returnForReview['arrivalRemarks'] = input['arrival']['remarks'];
      return _json(_departed);
    }
    if (chainRampWithWork &&
        request.method == 'PUT' &&
        url.path ==
            '/api/v1/operations/flights/$_returnToRampFlight/operations-batch') {
      if (!rampWritesAvailable) return http.Response('', 503);
      writes.add(request);
      final input = jsonDecode(request.body) as Map<String, dynamic>;
      final report =
          (_departed['departureSubmissions'] as List).single
              as Map<String, dynamic>;
      report['remarks'] = input['departure']['remarks'];
      _departed['rowVersion'] = _creationVersion;
      return _json(_departed);
    }
    if (recordRampArrival &&
        request.method == 'PUT' &&
        url.path.startsWith(_returnToRampPath)) {
      writes.add(request);
      if (reviewNewRamp && writes.length == 1) {
        _departed['rowVersion'] = _creationVersion;
        return http.Response('The flight row version changed.', 412);
      }
      final input = jsonDecode(request.body) as Map<String, dynamic>;
      final existing =
          (_departed['returnToRamps'] as List?)?.firstOrNull
              as Map<String, dynamic>?;
      final firstVersionReplay =
          editAttemptedRamp &&
          existing != null &&
          request.headers['if-match'] == '"$_returnToRampVersion"';
      if (firstVersionReplay) {
        return allowRampReplay ? _json(_departed) : http.Response('', 503);
      }
      final arrival = input['arrival'] as Map<String, dynamic>?;
      final departure = input['departure'] as Map<String, dynamic>?;
      _departed = {
        ..._departed,
        'rowVersion':
            departure == null &&
                !reviewNewRamp &&
                (!editAttemptedRamp || existing == null)
            ? _creationVersion
            : _amendmentVersion,
        'hasOpenReturnToRamp': departure == null,
        'latestReturnToRampSequence': 1,
        'lastReturnToRampSequence': 1,
        'returnToRamps': [
          {
            'id': url.pathSegments.last,
            'sequence': 1,
            'createdByUserId': _employee,
            'createdAtUtc':
                existing?['createdAtUtc'] ??
                DateTime.now().toUtc().toIso8601String(),
            if (existing != null) ...{
              'updatedByUserId': _employee,
              'updatedAtUtc': DateTime.now().toUtc().toIso8601String(),
            },
            'arrivedAtUtc':
                arrival?['arrivedAtUtc'] ?? existing?['arrivedAtUtc'],
            'arrivalRemarks': arrival?['remarks'],
            'receivedByStaffMemberId': _employee,
            'receivedByFullName': 'Station Employee',
            'departedAtUtc': departure?['departedAtUtc'],
            'canEdit': true,
            'isOpen': departure == null,
            'services': [
              for (final row in input['services'] as List)
                {
                  'id': row['recordId'],
                  'serviceName': _rampServiceName,
                  ...row['input'] as Map<String, dynamic>,
                },
            ],
            'tasks': [],
          },
        ],
      };
      if (editAttemptedRamp && !allowRampReplay) return http.Response('', 503);
      return _json(_departed);
    }
    if (adHocResources && request.method == 'PUT') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (_materialized?['id'] case final String id
          when url.path == '$_flights/adhoc/$id/details') {
        writes.add(request);
        if (advanceBeforeCorrection) {
          advanceBeforeCorrection = false;
          _materialized = {
            ..._materialized!,
            ...planningChangeBeforeCorrection,
            'rowVersion': _reviewedPlanningVersion,
            'updatedAtUtc': DateTime.now().toUtc().toIso8601String(),
          };
          return http.Response(
            '{"title":"The saved plan changed."}',
            409,
            headers: const {'content-type': 'application/json'},
          );
        }
        _materialized = {
          ..._createdWorkOrder(id, body),
          'createdAtUtc': _materialized!['createdAtUtc'],
          'updatedAtUtc': DateTime.now().toUtc().toIso8601String(),
          'rowVersion': _materialized!['rowVersion'] == _reviewedPlanningVersion
              ? _reviewedAmendmentVersion
              : _amendmentVersion,
        };
        return _json(_materialized);
      }
      if (url.path.startsWith('$_flights/adhoc/')) {
        writes.add(request);
        _materialized = _createdWorkOrder(url.pathSegments.last, body);
        if (holdCreationReply) {
          throw http.ClientException(
            'Planning creation reply interrupted',
            url,
          );
        }
        if (interruptAfterNextCreation) {
          interruptAfterNextCreation = false;
          online = false;
        }
        return _json(_materialized);
      }
      if (url.path.endsWith('/operations-batch') && _materialized != null) {
        writes.add(request);
        final arrival = body['arrival'];
        _materialized = {
          ..._materialized!,
          'canEditFlightDetails': false,
          if (_materialized!['isFlight'] == false) ...{
            'nonFlightWorkOrderSubmittedAtUtc': _at(0),
            'tools': body['tools'],
          },
          if (arrival is Map<String, dynamic>) ...{
            'hasArrivalSubmission': true,
            'arrivalSubmissions': [
              {
                ...arrival,
                'id': _ordinaryArrivalReport,
                'aircraftTypeModel': '737-800',
                'submittedByEmployee': {'staffMemberId': _employee},
              },
            ],
          },
          'rowVersion': switch (_materialized!['rowVersion']) {
            _reviewedAmendmentVersion => 'AAAAAABCAAg=',
            _amendmentVersion => 'AAAAAABCAAQ=',
            _ => _amendmentVersion,
          },
        };
        return _json(_materialized);
      }
    }
    if (request.method == 'GET' && url.path == '$_flights/NG221/print') {
      return http.Response.bytes(
        _sampleWorkOrderPdf(),
        200,
        headers: const {
          'content-type': 'application/pdf',
          'content-disposition': 'attachment; filename="Work Order NG221.pdf"',
        },
      );
    }
    if (recordOrdinaryArrival &&
        request.method == 'GET' &&
        url.path == '$_flights/history' &&
        writes.isNotEmpty) {
      return http.Response(
        'The fixture History is temporarily unavailable.',
        503,
      );
    }
    final body = switch ((request.method, url.path)) {
      ('POST', '/api/v1/identity/auth/mobile/login') => {
        'accessToken':
            'e30.${base64Url.encode(utf8.encode(jsonEncode({'sub': _employee})))}.fixture',
        'accessTokenExpiresAtUtc': _at(240),
        'refreshToken': 'fixture-refresh',
        'refreshTokenExpiresAtUtc': _at(1440),
      },
      ('GET', '/api/v1/identity/me') => {
        'id': _employee,
        'displayName': profileName,
        'email': 'employee@example.test',
        'userType': 'StationStaff',
        'receiveWorkOrderSubmissionEmails': _workOrderEmail,
        'permissions': [
          'operations.flights.invite',
          if (canViewFlights) 'operations.flights.view',
          if (adHocResources ||
              recordRampArrival ||
              recordOrdinaryArrival ||
              reviewRamp ||
              closeSearchTask)
            'operations.flights.operate',
        ],
      },
      ('GET', '$_flights/adhoc/context') => {
        'stationId': _currentStation,
        'stationIata': _currentStationCode,
        'stationCity': 'Chicago',
        'stationTimeZoneId': 'America/Chicago',
        'canCreate': true,
        'currentStaffMemberId': _employee,
        'canSaveFlightResources': adHocResources,
        'allowedServiceIds': [],
      },
      ('GET', _flights) when stationTransferred => _page(url, [
        if (url.queryParameters['category'] == 'MyFlights') _transferredFlight,
      ]),
      ('GET', _flights) => _page(url, switch (url.queryParameters['category']) {
        'PerLanding' => [_perLanding],
        'AdHoc' => [
          if (_materialized?['isFlight'] == true) _materialized!,
          _adHoc,
        ],
        'NonFlights' => [
          if (_materialized?['isFlight'] == false) _materialized!,
          _nonFlight,
        ],
        _ => [_scheduled, _dueSoon, _later, _departed, ..._additionalScheduled],
      }),
      ('GET', '$_flights/search') => _page(url, [
        for (final flight
            in stationTransferred
                ? [_transferredFlight]
                : [_scheduled, _discovery])
          if ((flight['flightNumber'] as String).toLowerCase().contains(
            url.queryParameters['flightNumber']?.toLowerCase() ?? '',
          ))
            flight,
      ]),
      ('GET', '$_flights/search/offline') => _page(
        url,
        stationTransferred ? [] : [_discovery],
      ),
      ('GET', '$_flights/history') => _page(url, [
        if (!recordOrdinaryArrival)
          {..._scheduled, 'lastInteractionAtUtc': _at(-8)},
      ]),
      ('GET', '$_flights/shares') when stationTransferred => _page(url, []),
      ('GET', '$_flights/shares') => _page(url, [
        {
          'id': 'shared-fixture',
          'authorFullName': 'Ramp Coordinator',
          'stationName': 'Chicago',
          'createdAtUtc': _at(-12),
          'message': 'Shift handover for NG221',
          'flight': _scheduled,
        },
      ]),
      ('POST', '$_flights/details/batch') => {
        'items': _records
            .where(
              (record) =>
                  _requestedIds(request).contains(record['id']) &&
                  (!denyScheduledDetail || record['id'] != 'NG221'),
            )
            .toList(),
        'missingFlightIds': [
          if (denyScheduledDetail && _requestedIds(request).contains('NG221'))
            'NG221',
        ],
      },
      ('GET', '$_flights/$_invitationFlight') when employeeInvitations => {
        ..._scheduled,
        'rowVersion': invitationRowVersion ?? _scheduled['rowVersion'],
      },
      ('GET', '$_flights/$_invitationFlight/invitation-options')
          when employeeInvitations =>
        [
          {
            'staffMemberId': _remainingInvitee,
            'fullName': _remainingInviteeName,
            'employeeId': 'ST221',
          },
          if (!invitationConflict || writes.isEmpty)
            {
              'staffMemberId': _invitee,
              'fullName': _inviteeName,
              'employeeId': 'ST222',
            },
        ],
      ('GET', final path) when path.startsWith('$_flights/') =>
        _records
            .where((record) => record['id'] == path.split('/').last)
            .firstOrNull,
      ('GET', '$_inbox/unread-count') => {'count': _unreadInboxCount},
      ('GET', '$_inbox/preferences') => _preferences,
      ('GET', _inbox) => _page(url, [
        if (freshInboxNotice)
          {
            'id': 'fresh-dispatch',
            'kind': 'StaffAssignedToFlight',
            'titleEn': 'New dispatch update',
            'createdAtUtc': freshNoticeAt,
            'isRead': _freshInboxRead,
          },
        if (!_archived.contains('notice-fixture'))
          {
            'id': 'notice-fixture',
            'kind': 'StaffAssignedToFlight',
            'titleEn': 'Flight assignment updated',
            'bodyEn': 'NG221 is ready for the next team.',
            'createdAtUtc': initialNoticeAt,
            'isRead': _read,
            'payload': {'flightId': 'NG221', 'flightNumber': 'NG221'},
          },
        if (additionalNotice && !_archived.contains('station-handover'))
          {
            'id': 'station-handover',
            'kind': 'FlightSharedWithStation',
            'titleEn': 'Station handover',
            'createdAtUtc': _at(-8),
            'isRead': _read,
          },
      ]),
      ('POST', '$_inbox/read-inbox') => _acknowledge(request),
      ('PATCH', '$_inbox/preferences') => _updatePreferences(request),
      ('PUT', '/api/v1/identity/me/work-order-email-preference') =>
        _updateWorkOrderEmail(request),
      ('POST', '/api/v1/notifications/notice-fixture/archive') =>
        _archiveNotices(request, ['notice-fixture']),
      ('POST', '$_inbox/archive-all') => _archiveNotices(request, [
        'notice-fixture',
        'station-handover',
      ]),
      ('GET', '/api/v1/masterdata/customers/options') when adHocResources => [
        {'id': _customer, 'name': _customerName},
        {'id': _correctedCustomer, 'name': _correctedCustomerName},
      ],
      ('GET', '/api/v1/masterdata/tools/options')
          when adHocResources || reviewResources =>
        [
          {'id': _tool, 'name': _toolName, 'calculationType': 0},
          if (reviewResources)
            {
              'id': _reviewSecondResource,
              'name': _reviewSecondTool,
              'calculationType': 0,
            },
        ],
      ('GET', '/api/v1/masterdata/aircraft-types/options')
          when recordOrdinaryArrival =>
        [
          {
            'id': _ordinaryAircraft,
            'manufacturer': 'Boeing',
            'model': '737-800',
          },
        ],
      ('GET', '/api/v1/masterdata/services/options') when recordRampArrival => [
        {'id': _rampService, 'name': _rampServiceName},
      ],
      ('GET', '/api/v1/masterdata/staff-members/options') when staffHeader => [
        {
          'id': 'f83bbca0-c95b-4bd3-802a-1587ea49dbb7',
          'fullName': 'Other shift employee',
          'employeeId': 'ST999',
          'manpowerTypeName': 'Ramp supervisor',
          'stationId': _station,
        },
        {
          'id': _employee,
          'fullName': 'Station Employee',
          'employeeId': 'ST401',
          'manpowerTypeName': 'Ramp agent',
          'stationId': _station,
        },
      ],
      ('GET', '/api/v1/masterdata/staff-members/options')
          when localizedShareRoster =>
        [
          for (final (id, name, code) in [
            ('accent-second', 'E\u0301lodie Lambert', 'ST022'),
            ('b', 'باسم علي', 'ST038'),
            ('tail', '7 Ground', 'ST042'),
            ('accent-first', 'Élodie Lambert', 'ST011'),
            ('arabic-composed', 'أمين سالم', 'ST033'),
            ('e', 'Emma Ruiz', 'ST026'),
            ('f', 'Farah Allen', 'ST027'),
            ('arabic-decomposed', 'ا\u0654مين سالم', 'ST036'),
          ])
            {
              'id': id,
              'fullName': name,
              'employeeId': code,
              'manpowerTypeName': 'Ramp crew',
              'stationId': _station,
            },
        ],
      ('GET', '/api/v1/masterdata/staff-members/options') when canShare => [
        for (final (index, name) in _shareNames.indexed)
          {
            'id': 'employee-$index',
            'fullName': name,
            'employeeId': 'ST${100 + index}',
            'manpowerTypeName': 'Ramp coordinator',
            'stationId': _station,
          },
      ],
      ('GET', final path) when path.startsWith('/api/v1/masterdata/') =>
        const [],
      _ => null,
    };
    return _json(body, staff: url.path.endsWith('/staff-members/options'));
  }

  Map<String, dynamic> _createdWorkOrder(
    String id,
    Map<String, dynamic> planning,
  ) => {
    ..._nonFlight,
    ...planning,
    'id': id,
    'customerName': planning['customerId'] == _correctedCustomer
        ? _correctedCustomerName
        : _customerName,
    'createdByUserId': _employee,
    'createdByDisplayName': _adHocCreatorName,
    'createdAtUtc': DateTime.now().toUtc().toIso8601String(),
    'isAdHocFlight': true,
    'isMyAdHocFlight': true,
    'operationTypeId': '30000000-0000-0000-0000-000000000001',
    'canEditFlightDetails': true,
    'isPerLanding': false,
    'isAutoClosed': false,
    if (planning['isFlight'] == true) ...{
      'operationTypeName': 'AdHoc turnaround',
      'canSaveArrival': true,
      'canSaveDeparture': true,
    },
    'departureSubmissions': [],
    'cancellationSubmissions': [],
    'returnToRamps': [],
    'services': [],
    'tasks': [],
    'tools': [],
    'materials': [],
    'generalSupports': [],
    'rowVersion': _creationVersion,
  };

  http.Response _json(Object? body, {bool staff = false}) => http.Response(
    jsonEncode(body),
    body == null ? 404 : 200,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      if (staff) 'x-staff-station-id': _currentStation,
    },
  );

  List<dynamic> _requestedIds(http.Request request) =>
      (jsonDecode(request.body) as Map<String, dynamic>)['flightIds'] as List;

  Map<String, Object> _acknowledge(http.Request request) {
    if (additionalNotice) writes.add(request);
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final cutoff = body['throughCreatedAtUtc'] as String;
    inboxReadCutoffs.add(cutoff);
    _inboxReadThrough = cutoff;
    _read = true;
    return {'unreadCount': _unreadInboxCount, 'readAtUtc': _at(0)};
  }

  Map<String, dynamic> _updatePreferences(http.Request request) {
    writes.add(request);
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    _preferences[body['key'] as String] = body['enabled'];
    return _preferences;
  }

  Map<String, bool> _updateWorkOrderEmail(http.Request request) {
    writes.add(request);
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    _workOrderEmail = body['enabled'] == true;
    return {'enabled': _workOrderEmail};
  }

  Map<String, Object> _archiveNotices(http.Request request, List<String> ids) {
    writes.add(request);
    _archived.addAll(ids);
    return {'unreadCount': 0};
  }
}

String _pagedInboxTitle(int index) => 'Inbox fixture message ${index + 1}';

Uint8List _sampleSilentWav() {
  const sampleRate = 8000;
  const bytesPerSample = 2;
  const pcmLength = _voiceSeconds * sampleRate * bytesPerSample;
  final wav = Uint8List(44 + pcmLength)
    ..setAll(0, 'RIFF'.codeUnits)
    ..setAll(8, 'WAVEfmt '.codeUnits)
    ..setAll(36, 'data'.codeUnits);
  ByteData.sublistView(wav)
    ..setUint32(4, wav.length - 8, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little) // Linear PCM.
    ..setUint16(22, 1, Endian.little) // Mono.
    ..setUint32(24, sampleRate, Endian.little)
    ..setUint32(28, sampleRate * bytesPerSample, Endian.little)
    ..setUint16(32, bytesPerSample, Endian.little)
    ..setUint16(34, bytesPerSample * 8, Endian.little)
    ..setUint32(40, pcmLength, Endian.little);
  return wav;
}

List<int> _sampleWorkOrderPdf() {
  const content =
      'BT /F1 20 Tf 48 728 Td (Example station work order) Tj\n'
      '0 -29 Td /F1 12 Tf (ORD  /  NG221  /  Synthetic data) Tj ET\n';
  const secondPage =
      'BT /F1 20 Tf 48 728 Td (Example service record) Tj\n'
      '0 -29 Td /F1 12 Tf (ORD  /  NG221  /  Page two) Tj ET\n';
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Count 2 /Kids [3 0 R 6 0 R] >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
        '/Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Length ${content.length} >>\nstream\n${content}endstream',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
        '/Resources << /Font << /F1 4 0 R >> >> /Contents 7 0 R >>',
    '<< /Length ${secondPage.length} >>\nstream\n${secondPage}endstream',
  ];
  final pdf = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (final (index, object) in objects.indexed) {
    offsets.add(pdf.length);
    pdf.writeln('${index + 1} 0 obj\n$object\nendobj');
  }
  final crossReference = pdf.length;
  final count = objects.length + 1;
  pdf.writeln('xref\n0 $count\n0000000000 65535 f ');
  for (final offset in offsets) {
    pdf.writeln('${offset.toString().padLeft(10, '0')} 00000 n ');
  }
  pdf.writeln('trailer\n<< /Size $count /Root 1 0 R >>');
  pdf.writeln('startxref\n$crossReference\n%%EOF');
  return ascii.encode(pdf.toString());
}
