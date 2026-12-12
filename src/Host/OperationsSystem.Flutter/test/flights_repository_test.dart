import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:operations_system_flutter/data/catalogs.dart';
import 'package:operations_system_flutter/data/flight_lifecycle_ack.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/operations_queue.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/features/flights/flight_media.dart';
import 'package:operations_system_flutter/features/flights/flight_visibility.dart';
import 'package:operations_system_flutter/features/flights/flights_repository.dart';
import 'package:timezone/data/latest.dart' as zones;

final _now = DateTime.utc(2026, 12, 10, 16);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  zones.initializeTimeZones();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'offline preparation includes versioned media from return-to-ramp work',
    () {
      const version = '2026-12-10T15:30:00.1234567Z';
      final media = flightMedia({
        'returnToRamps': [
          {
            'id': 'return',
            'hasSignature': true,
            'updatedAtUtc': version,
            'tasks': [
              {
                'id': 'task',
                'attachments': [
                  {
                    'id': 'photo',
                    'fileName': 'verification.png',
                    'contentType': 'image/png',
                    'uploadedAtUtc': version,
                  },
                ],
              },
            ],
          },
        ],
      }).toList();
      expect(
        media.map((file) => (file.route, file.versionParameter, file.version)),
        [
          ('returns-to-ramp/return/signature', 'expectedUpdatedAt', version),
          ('tasks/task/attachments/photo', 'expectedUploadedAt', version),
        ],
      );
    },
  );

  test(
    'retains overdue and open work, and expires only completed flight coverage',
    () {
      final overdue = {
        ..._card('flight', 'station'),
        'scheduledArrivalUtc': '2026-12-07T13:00:00Z',
        'scheduledDepartureUtc': '2026-12-07T14:00:00Z',
      };
      expect(isFlightVisible(overdue, _now), isTrue);
      expect(
        isFlightVisible({...overdue, 'visibilityPolicyVersion': null}, _now),
        isFalse,
      );

      final departed = {
        ...overdue,
        'hasArrivalSubmission': true,
        'hasDepartureSubmission': true,
        'latestDepartureAtUtc': '2026-12-10T04:00:00Z',
      };
      expect(isFlightVisible(departed, _now), isTrue);
      expect(
        isFlightVisible(departed, _now.add(const Duration(seconds: 1))),
        isFalse,
      );
      expect(
        isFlightVisible({
          ...departed,
          'hasOpenReturnToRamp': true,
        }, _now.add(const Duration(days: 1))),
        isTrue,
      );
    },
  );

  test('cancellation conflict takes precedence and missing legacy evidence stays scheduled', () {
    final card = _card('flight', 'station');
    expect(flightStatus(card, _now), FlightStatus.awaitingArrival);
    expect(
      flightStatus({...card, 'hasArrivalSubmission': null}, _now),
      FlightStatus.scheduled,
    );
    expect(
      flightStatus({
        ...card,
        'hasCancellationSubmission': true,
        'latestReturnToRampSequence': 1,
      }, _now),
      FlightStatus.conflict,
    );
    final inStation = flightLocalTime(
      '2026-12-10T14:00:00Z',
      'America/Chicago',
    );
    expect(inStation?.hour, 8);
  });

  test('a partial full sync keeps complete Scheduled proof scoped to account and station', () async {
    final directory = await Directory.systemTemp.createTemp('nags-flights');
    addTearDown(() => directory.delete(recursive: true));
    var station = 'first';
    Future<http.Response> read(http.Request request) async {
      if (request.url.path == '$flightsPath/shares') {
        return http.Response('', 503);
      }
      if (request.url.path != flightsPath) {
        fail('Unexpected route ${request.url.path}');
      }
      final List<FlightData> items =
          request.url.queryParameters['category'] == 'MyFlights'
          ? [_card('scheduled', station)]
          : const [];
      return _page(items, station);
    }

    final first = await _signIn('first-account', directory, read);
    await expectLater(first.synchronize(), throwsA(isA<OperationsException>()));
    expect(await first.scheduledContains('SCHEDULED'), isTrue);
    expect((await first.preparationStatus()).isReady, isFalse);
    expect((await first.preparationStatus()).counts, isEmpty);

    final relaunched = FlightsRepository(first.api, now: () => _now);
    addTearDown(relaunched.dispose);
    expect(await relaunched.scheduledContains('scheduled'), isTrue);

    final other = await _signIn('other-account', directory, read);
    expect(await other.scheduledContains('scheduled'), isFalse);

    station = 'second';
    final changed = await relaunched.page(FlightFeed.perLanding, 1, '');
    expect(changed.items, isEmpty);
    expect(await relaunched.scheduledContains('scheduled'), isFalse);
    expect(await relaunched.cachedPage(FlightFeed.scheduled, 1, ''), isNull);
  });

  test(
    'complete flight preparation survives a partial refresh and relaunch',
    () async {
      final directory = await Directory.systemTemp.createTemp('nags-flights');
      addTearDown(() => directory.delete(recursive: true));
      var station = 'first';
      var partial = false;
      Future<http.Response> read(http.Request request) async {
        final path = request.url.path;
        if (path == '$flightsPath/details/batch') {
          final ids =
              (jsonDecode(request.body) as FlightData)['flightIds'] as List;
          return _json({
            'items': [for (final String id in ids) _card(id, station)],
            'missingFlightIds': [],
          });
        }
        if (path == '$flightsPath/shares') {
          if (partial) return http.Response('', 503);
          return _page([
            {'id': 'share-one', 'flight': _card('scheduled', station)},
            {'id': 'share-two', 'flight': _card('scheduled', station)},
          ], station);
        }
        if (path == '$flightsPath/history') {
          return _page([_card('scheduled', station)], station);
        }
        if (path == '$flightsPath/search/offline') {
          return _page([_card('unassigned', station)], station);
        }
        if (path == flightsPath) {
          return _page(switch (request.url.queryParameters['category']) {
            'MyFlights' => [
              _card('scheduled', station),
              if (partial) _card('new-scheduled', station),
            ],
            'AdHoc' => [_card('ad-hoc', station)],
            _ => [],
          }, station);
        }
        fail('Unexpected route $path');
      }

      final repo = await _signIn('employee', directory, read);
      await repo.synchronize();
      final initial = await repo.preparationStatus();
      expect(initial.isReady, isTrue);
      expect(initial.preparedAt?.isUtc, isTrue);
      expect(initial.duration, isNotNull);
      expect(initial.registerCount, 2);
      expect(initial.counts, {
        FlightFeed.scheduled: 1,
        FlightFeed.perLanding: 0,
        FlightFeed.adHoc: 1,
        FlightFeed.nonFlights: 0,
        FlightFeed.shared: 2,
        FlightFeed.search: 2,
        FlightFeed.myWork: 1,
      });

      partial = true;
      await expectLater(
        repo.synchronize(),
        throwsA(isA<OperationsException>()),
      );
      expect(await repo.scheduledContains('new-scheduled'), isTrue);
      final relaunched = FlightsRepository(repo.api, now: () => _now);
      addTearDown(relaunched.dispose);
      final retained = await relaunched.preparationStatus();
      expect(retained.isReady, isTrue);
      expect(retained.preparedAt, initial.preparedAt);
      expect(retained.duration, initial.duration);
      expect(retained.counts, initial.counts);

      final other = await _signIn('other-employee', directory, read);
      expect((await other.preparationStatus()).isReady, isFalse);
      station = 'second';
      await relaunched.page(FlightFeed.perLanding, 1, '');
      final invalidated = await relaunched.preparationStatus();
      expect(invalidated.isReady, isFalse);
      expect(invalidated.counts, isEmpty);
      expect(invalidated.preparedAt, isNull);
    },
  );

  test(
    'interrupted publication keeps the last receipt and its details',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nags-preparation',
      );
      addTearDown(() => directory.delete(recursive: true));
      const station = 'station';
      const ids = ['kept', 'may-lose-access'];
      var detailValue = 'Previous download';
      var deny = false;
      var offline = false;
      FlightData detail(String id, {String? name}) => {
        ..._card(id, station),
        'customerName': name ?? detailValue,
      };
      final signedIn = await _signIn('employee', directory, (request) async {
        if (offline) throw const SocketException('Offline after relaunch');
        final path = request.url.path;
        if (path == '$flightsPath/details/batch') {
          final batch =
              (jsonDecode(request.body) as FlightData)['flightIds'] as List;
          return _json({
            'items': [
              for (final String id in batch)
                if (!deny || id == ids.first) detail(id),
            ],
            'missingFlightIds': [
              if (deny && batch.contains(ids.last)) ids.last,
            ],
          });
        }
        if (path == '$flightsPath/${ids.first}') {
          return _json(detail(ids.first, name: 'Latest live detail'));
        }
        return _page([
          if (request.url.queryParameters['category'] == 'MyFlights')
            for (final id in ids) detail(id),
        ], station);
      });
      final api = _StopBeforePreparationReceipt(
        signedIn.api.session,
        dataDirectory: directory,
      );
      final repo = FlightsRepository(api, now: () => _now);
      addTearDown(repo.dispose);
      FlightsRepository relaunch() {
        final repo = FlightsRepository(
          OperationsApi(api.session, dataDirectory: directory),
          now: () => _now,
        );
        addTearDown(repo.dispose);
        return repo;
      }

      await repo.synchronize();
      final baseline = await repo.preparationStatus();
      expect(baseline.isReady, isTrue);
      expect(
        (await repo.cachedDetail(ids.first))?.data['customerName'],
        'Previous download',
      );

      detailValue = 'New download';
      api.interrupt = true;
      await expectLater(
        repo.synchronize(),
        throwsA(isA<OperationsException>()),
      );
      offline = true;
      final afterInterrupt = relaunch();
      expect(
        (await afterInterrupt.preparationStatus()).preparedAt,
        baseline.preparedAt,
      );
      expect(
        (await afterInterrupt.cachedDetail(ids.first))?.data['customerName'],
        'Previous download',
      );
      expect(
        (await afterInterrupt.cachedDetail(ids.last))?.data['customerName'],
        'Previous download',
      );

      offline = false;
      await repo.synchronize();
      final afterCommit = relaunch();
      expect(
        (await afterCommit.cachedDetail(ids.first))?.data['customerName'],
        'New download',
      );
      expect(
        (await afterCommit.cachedDetail(ids.last))?.data['customerName'],
        'New download',
      );

      await repo.detail(ids.first);
      expect(
        (await relaunch().cachedDetail(ids.first))?.data['customerName'],
        'Latest live detail',
      );

      deny = true;
      api.interrupt = true;
      await expectLater(
        repo.synchronize(),
        throwsA(isA<OperationsException>()),
      );
      offline = true;
      final afterRevocation = relaunch();
      expect(await afterRevocation.cachedDetail(ids.last), isNull);
      expect(
        (await afterRevocation.cachedDetail(ids.first))?.data['customerName'],
        'Latest live detail',
      );
      expect((await afterRevocation.preparationStatus()).registerCount, 1);
    },
  );

  test(
    'an older detail reply cannot undo a batched auto-closure after restart',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nags-preparation',
      );
      addTearDown(() => directory.delete(recursive: true));
      const station = 'station';
      const id = 'auto-closed';
      final flight = _card(id, station);
      final olderReply = Completer<http.Response>();
      final olderRequested = Completer<void>();
      var autoClosed = false;
      final signedIn = await _signIn('employee', directory, (request) async {
        final path = request.url.path;
        if (path == '$flightsPath/$id') {
          olderRequested.complete();
          return olderReply.future;
        }
        if (path == '$flightsPath/details/batch') {
          expect(jsonDecode(request.body), {
            'flightIds': [id],
          });
          return _json({
            'items': [
              {...flight, 'isAutoClosed': autoClosed},
            ],
            'missingFlightIds': [],
          });
        }
        return _page([
          if (request.url.queryParameters['category'] == 'MyFlights') flight,
        ], station);
      });
      final api = _StopBeforePreparationReceipt(
        signedIn.api.session,
        dataDirectory: directory,
      );
      final repo = FlightsRepository(api, now: () => _now);
      addTearDown(repo.dispose);
      await repo.synchronize();
      final preparedAt = (await repo.preparationStatus()).preparedAt;
      expect(preparedAt, isNotNull);
      expect(await repo.cachedDetail(id), isNotNull);

      final rejected = expectLater(
        repo.detail(id),
        throwsA(isA<OperationsException>()),
      );
      await olderRequested.future;
      autoClosed = true;
      api.interrupt = true;
      await expectLater(
        repo.synchronize(),
        throwsA(
          isA<OperationsException>().having(
            (failure) => failure.message,
            'message',
            'Interrupted before publishing receipt.',
          ),
        ),
      );
      expect(await repo.cachedDetail(id), isNull);
      olderReply.complete(_json({...flight, 'isAutoClosed': false}));
      await rejected;

      final reopened = FlightsRepository(
        OperationsApi(api.session, dataDirectory: directory),
        now: () => _now,
      );
      addTearDown(reopened.dispose);
      final receipt = await reopened.preparationStatus();
      expect(receipt.preparedAt, preparedAt);
      expect(await reopened.cachedDetail(id), isNull);
      expect(await reopened.scheduledContains(id), isFalse);
    },
  );

  test(
    'malformed detail coverage cannot replace a preparation receipt',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nags-batch-coverage',
      );
      addTearDown(() => directory.delete(recursive: true));
      const station = 'station';
      final requested = _card('requested', station);
      final outside = _card('outside-batch', station);
      var details = <String, Object?>{
        'items': [requested],
        'missingFlightIds': <String>[],
      };
      final repository = await _signIn('batch-owner', directory, (
        request,
      ) async {
        if (request.url.path == '$flightsPath/details/batch') {
          expect(jsonDecode(request.body), {
            'flightIds': ['requested'],
          });
          return _json(details);
        }
        if (request.url.path == '$flightsPath/outside-batch') {
          return _json(outside);
        }
        return _page(
          request.url.queryParameters['category'] == 'MyFlights'
              ? [requested]
              : [],
          station,
        );
      });
      await repository.synchronize();
      await repository.detail('outside-batch');
      final prepared = await repository.preparationStatus();
      expect(prepared.isReady, isTrue);

      for (final (items, missing) in [
        ([requested], ['outside-batch']),
        ([requested], ['requested']),
        ([requested, requested], <String>[]),
        ([requested], [17]),
      ]) {
        details = {'items': items, 'missingFlightIds': missing};
        await expectLater(
          repository.synchronize(),
          throwsA(isA<OperationsException>()),
        );
        expect(
          (await repository.cachedDetail('outside-batch'))?.fromCache,
          isTrue,
        );
        expect((await repository.cachedDetail('requested'))?.fromCache, isTrue);
        expect(
          (await repository.preparationStatus()).preparedAt,
          prepared.preparedAt,
        );
      }
    },
  );

  test('legacy offline preparation keeps its date without guessing duration or missing counts', () async {
    final directory = await Directory.systemTemp.createTemp('nags-flights');
    addTearDown(() => directory.delete(recursive: true));
    final repo = await _signIn(
      'employee',
      directory,
      (request) async => fail('Unexpected route ${request.url.path}'),
    );
    await repo.api.cache('flights-scope:1', {
      'stationId': 'station',
      'generation': 'legacy',
      'asOfUtc': _now.toIso8601String(),
      'denied': ['denied'],
    });
    final payload = <String, List<FlightData>>{
      for (final feed in FlightFeed.values) feed.name: [],
      FlightFeed.scheduled.name: [
        _card('eligible', 'station'),
        _card('denied', 'station'),
        {
          ..._card('expired', 'station'),
          'hasDepartureSubmission': true,
          'latestDepartureAtUtc': '2026-12-10T03:59:59Z',
        },
      ],
    };
    await repo.api.cache('flights-complete:legacy', payload);
    final snapshot = await repo.api.cached('flights-complete:legacy');
    final restored = await repo.preparationStatus();
    expect(restored.isReady, isTrue);
    expect(restored.preparedAt, snapshot!.savedAt);
    expect(restored.duration, isNull);
    expect(restored.counts[FlightFeed.scheduled], 1);
    expect(restored.counts[FlightFeed.nonFlights], 0);
    expect(restored.registerCount, 1);

    payload.remove(FlightFeed.nonFlights.name);
    await repo.api.cache('flights-complete:legacy', payload);
    final incomplete = await repo.preparationStatus();
    expect(incomplete.isReady, isFalse);
    expect(incomplete.counts[FlightFeed.scheduled], 1);
    expect(incomplete.counts[FlightFeed.nonFlights], isNull);
    expect(incomplete.registerCount, isNull);
  });

  test('a late feed response cannot restore an older station after a new station was accepted', () async {
    final directory = await Directory.systemTemp.createTemp('nags-flights');
    addTearDown(() => directory.delete(recursive: true));
    final old = Completer<http.Response>();
    final requested = Completer<void>();
    final repo = await _signIn('employee', directory, (request) async {
      if (request.url.queryParameters['category'] == 'MyFlights') {
        requested.complete();
        return old.future;
      }
      return _page([_card('flight2', 'new')], 'new');
    });
    final first = repo.page(FlightFeed.scheduled, 1, '');
    final failed = expectLater(first, throwsA(isA<OperationsException>()));
    await requested.future;
    await repo.page(FlightFeed.perLanding, 1, '');
    old.complete(_page([_card('flight1', 'old')], 'old'));
    await failed;
    expect(repo.stationId, 'new');
    expect(await repo.cachedPage(FlightFeed.scheduled, 1, ''), isNull);
  });

  test(
    'a denied detail evicts its cached content and older page rows',
    () async {
      final directory = await Directory.systemTemp.createTemp('nags-flights');
      addTearDown(() => directory.delete(recursive: true));
      final card = _card('flight1', 'station1');
      var denied = false;
      final repo = await _signIn('employee', directory, (request) async {
        if (request.url.path == '$flightsPath/flight1') {
          return denied
              ? http.Response('', 404)
              : _json({...card, 'rowVersion': 'AAAAAAAAAAE='});
        }
        return _page([card], 'station1');
      });
      await repo.page(FlightFeed.scheduled, 1, '');
      await repo.detail('flight1');
      expect(await repo.cachedDetail('flight1'), isNotNull);

      denied = true;
      await expectLater(
        repo.detail('flight1'),
        throwsA(isA<OperationsException>()),
      );
      expect(await repo.cachedDetail('flight1'), isNull);
      expect(
        (await repo.cachedPage(FlightFeed.scheduled, 1, ''))?.items,
        isEmpty,
      );

      final restarted = FlightsRepository(repo.api, now: () => _now);
      addTearDown(restarted.dispose);
      expect(await restarted.cachedDetail('flight1'), isNull);
      expect(
        (await restarted.cachedPage(FlightFeed.scheduled, 1, ''))?.items,
        isEmpty,
      );
    },
  );

  test(
    'terminal ACK expires previously open My Work after an offline restart',
    () async {
      final directory = await Directory.systemTemp.createTemp('nags-flights');
      addTearDown(() => directory.delete(recursive: true));
      final card = _openWorkedCard();
      Future<http.Response> read(http.Request request) async {
        return request.url.path == '$flightsPath/worked'
            ? _json(_workedDetail(card))
            : _page([card], 'station');
      }

      final repo = await _signIn('employee', directory, read);
      final history = await repo.page(FlightFeed.myWork, 1, '');
      final original = (await repo.detail('worked')).data;
      expect(history.items.single['id'], 'worked');
      expect(await repo.cachedDetail('worked'), isNotNull);

      final queue = OperationsQueue(repo.api, autoSynchronize: false);
      addTearDown(queue.dispose);
      await queue.enqueue(
        id: 'independent',
        flightId: 'worked',
        label: 'Independent work',
        method: 'PUT',
        path: '/api/v1/operations/flights/worked/tasks/other',
        body: {},
      );
      final revision = repo.cacheRevision.value;
      await saveTerminalFlightAck(
        repo.api,
        flightId: 'worked',
        detail: _workedDetail(
          card,
          version: 'AAAAAAAAAAI=',
          departure: '2026-12-10T03:59:59Z',
        ),
      );
      expect(repo.cacheRevision.value, greaterThan(revision));
      expect(repo.visibleRows(FlightFeed.myWork, history.items), isEmpty);
      expect(repo.canReadCachedDetail(original), isFalse);

      final durable =
          (await repo.api.cached('flight-terminal-acks:1'))!.value
              as Map<String, dynamic>;
      await repo.api.cache('flight-terminal-acks:1', durable['lifecycle']);
      final restarted = FlightsRepository(
        OperationsApi(repo.api.session, dataDirectory: directory),
        now: () => _now,
      );
      addTearDown(restarted.dispose);
      expect(
        (await restarted.cachedPage(FlightFeed.myWork, 1, ''))!.items,
        isEmpty,
      );
      expect(await restarted.cachedDetail('worked'), isNull);
      expect((await queue.entries()).single.id, 'independent');

      final other = await _signIn('another-employee', directory, read);
      expect(
        (await other.page(FlightFeed.myWork, 1, '')).items.single['id'],
        'worked',
      );
      expect(await other.detail('worked'), isNotNull);
    },
  );

  test('eligible terminal ACK keeps the row through its inclusive cutoff but fences stale detail', () async {
    final directory = await Directory.systemTemp.createTemp('nags-flights');
    addTearDown(() => directory.delete(recursive: true));
    final card = _openWorkedCard();
    const actual = '2026-12-10T04:00:00Z';
    var accepted = false;
    final repository = await _signIn('employee', directory, (request) async {
      if (request.url.path == '$flightsPath/worked') {
        return _json(
          accepted
              ? _workedDetail(card, version: 'AAAAAAAAAAI=', departure: actual)
              : _workedDetail(card),
        );
      }
      return _page([card], 'station');
    });
    var now = _now;
    final repo = FlightsRepository(repository.api, now: () => now);
    addTearDown(repo.dispose);
    await repo.page(FlightFeed.myWork, 1, '');
    final original = (await repo.detail('worked')).data;
    await saveTerminalFlightAck(
      repository.api,
      flightId: 'worked',
      expectedStationId: 'station',
      detail: _workedDetail(card, version: 'AAAAAAAAAAI=', departure: actual),
    );

    expect(
      (await repo.cachedPage(
        FlightFeed.myWork,
        1,
        '',
      ))!.items.single['lastInteractionAtUtc'],
      card['lastInteractionAtUtc'],
    );
    expect(await repo.cachedDetail('worked'), isNull);
    expect(repo.canReadCachedDetail(original), isFalse);
    accepted = true;
    expect((await repo.detail('worked')).data['rowVersion'], 'AAAAAAAAAAI=');
    expect(await repo.cachedDetail('worked'), isNotNull);

    now = now.add(const Duration(microseconds: 1));
    expect((await repo.cachedPage(FlightFeed.myWork, 1, ''))!.items, isEmpty);
    expect(await repo.cachedDetail('worked'), isNull);
  });

  test(
    'ordinary ACK keeps a scoped My Work card through offline restart',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nags-saved-work',
      );
      addTearDown(() => directory.delete(recursive: true));
      final card = _openWorkedCard();
      var now = _now;
      var station = 'station';
      var receiptVersion = 'AAAAAAAAAAE=';
      final signedIn = await _signIn('employee', directory, (request) async {
        if (request.method == 'PUT') {
          return _json({
            ..._workedDetail(
              card,
              version: receiptVersion,
              departure: '2026-12-10T04:00:00Z',
            ),
            'currentStaffMemberId': 'staff',
            'aircraftTypeModel': 'Scheduled model',
            'arrivalSubmissions': [
              {
                'ata': '2026-12-07T13:30:00Z',
                'aircraftTypeModel': 'Other accepted model',
                'isAccepted': true,
                'submittedByEmployee': {'staffMemberId': 'other-staff'},
              },
              {
                'ata': '2026-12-07T13:32:00Z',
                'aircraftTypeModel': '737-800',
                'isAccepted': false,
                'submittedByEmployee': {'staffMemberId': 'staff'},
              },
            ],
            'services': [
              {'endUtc': null},
            ],
            'tasks': [
              {'endUtc': '2026-12-10T03:45:00Z'},
            ],
          });
        }
        return _page([], station);
      });
      await signedIn.page(FlightFeed.myWork, 1, '');
      final headless = OperationsApi(
        signedIn.api.session,
        dataDirectory: directory,
      );
      final queue = OperationsQueue(headless, autoSynchronize: false);
      addTearDown(queue.dispose);
      Future<void> save(String id) => queue.enqueue(
        id: id,
        flightId: 'worked',
        label: 'Ordinary departure',
        method: 'PUT',
        path: '/api/v1/operations/flights/worked/operations-batch',
        ifMatch: 'AAAAAAAAAAE=',
        body: {
          'departure': {'atd': '2026-12-10T04:00:00Z'},
        },
        actualsReviewBase: {
          'flightId': 'worked',
          'stationId': 'station',
          'staffMemberId': 'staff',
          'rowVersion': 'AAAAAAAAAAE=',
          'departure': null,
        },
      );
      FlightsRepository reopen() {
        final repo = FlightsRepository(
          OperationsApi(signedIn.api.session, dataDirectory: directory),
          now: () => now,
        );
        addTearDown(repo.dispose);
        return repo;
      }

      await save('no-op');
      await queue.synchronize();
      expect(await queue.entries(), isEmpty);
      final afterNoOp = reopen();
      await afterNoOp.cachedPage(FlightFeed.myWork, 1, '');
      expect(afterNoOp.savedMyWork(''), isEmpty);

      receiptVersion = 'AAAAAAAAAAI=';
      await save('ordinary-write');
      final savedAt = (await queue.entries()).single.createdAt;
      await queue.synchronize();
      expect(await queue.entries(), isEmpty);
      final reopened = reopen();
      expect(
        (await reopened.cachedPage(FlightFeed.myWork, 1, ''))?.items,
        isEmpty,
      );
      final saved = reopened.savedMyWork('').single;
      expect(saved['id'], 'worked');
      expect(saved['lastInteractionAtUtc'], savedAt.toIso8601String());
      expect(saved['aircraftTypeModel'], 'Scheduled model');
      expect(saved['arrivalAircraftTypeModel'], '737-800');
      expect(saved['activeWorkCount'], 1);
      expect(saved['completedWorkCount'], 1);
      for (final detailKey in [
        'arrivalSubmissions',
        'departureSubmissions',
        'services',
        'tasks',
      ]) {
        expect(saved, isNot(contains(detailKey)));
      }
      expect(await reopened.cachedDetail('worked'), isNull);
      expect(await reopened.cachedPage(FlightFeed.search, 1, ''), isNull);

      final other = await _signIn(
        'another-employee',
        directory,
        (_) async => _page([], station),
      );
      await other.page(FlightFeed.myWork, 1, '');
      expect(other.savedMyWork(''), isEmpty);
      final otherOrigin = await _signIn(
        'employee',
        directory,
        (_) async => _page([], station),
        host: 'other.example.test',
      );
      await otherOrigin.page(FlightFeed.myWork, 1, '');
      expect(otherOrigin.savedMyWork(''), isEmpty);

      now = now.add(const Duration(microseconds: 1));
      expect(reopened.savedMyWork(''), isEmpty);
      now = _now;
      station = 'another-station';
      await reopened.page(FlightFeed.scheduled, 1, '');
      station = 'station';
      await reopened.page(FlightFeed.scheduled, 1, '');
      expect(reopened.savedMyWork(''), isEmpty);
    },
  );

  for (final (name, receiptFields, addsMember) in [
    ('retains the scoped save after an exact retry', <String, Object?>{}, true),
    ('ignores another creator', {'createdByUserId': 'other-account'}, false),
    ('ignores another station', {'stationId': 'other-station'}, false),
    ('ignores missing creation evidence', {'createdAtUtc': null}, false),
  ]) {
    test('offline AdHoc creation $name', () async {
      final directory = await Directory.systemTemp.createTemp('nags-adhoc');
      addTearDown(() => directory.delete(recursive: true));
      const flight = 'e146c133-caea-48fc-b050-baa771dc2c30';
      const staff = '76df1e93-c13a-4a98-9b60-5dfbc32ff253';
      const path = '/api/v1/operations/flights/mobile/adhoc';
      final card = _card(flight, 'station');
      final requests = <(String, String?)>[];
      var offline = false;
      final signedIn = await _signIn('employee', directory, (request) async {
        if (request.url.path == '$path/context') {
          return _json({'stationId': 'station', 'canCreate': true});
        }
        if (request.url.path == '$path/$flight' && request.method == 'PUT') {
          requests.add((request.body, request.headers['if-match']));
          if (requests.length == 1) throw http.ClientException('Reply lost');
          return _json({
            ..._workedDetail(card, version: 'AAAAAAAAAAI='),
            // Replay returns the current plan, after a later valid change.
            'flightNumber': 'NG225',
            'createdByUserId': 'employee',
            'createdAtUtc': '2026-12-10T14:05:00Z',
            'currentStaffMemberId': staff,
            'isAdHocFlight': true,
            'arrivalSubmissions': [],
            ...receiptFields,
          });
        }
        if (offline) fail('Offline My Work made a network request');
        return _page([], 'station');
      });
      expect((await signedIn.page(FlightFeed.myWork, 1, '')).items, isEmpty);
      final queue = OperationsQueue(
        OperationsApi(signedIn.api.session, dataDirectory: directory),
        autoSynchronize: false,
      );
      addTearDown(queue.dispose);
      await queue.enqueue(
        id: 'planning-only-creation',
        flightId: flight,
        expectedStationId: 'station',
        label: 'NG224 · New AdHoc',
        method: 'PUT',
        path: '$path/$flight',
        body: {
          'customerId': 'd2be4f1a-23fa-4699-bcf3-c1bb2e15b28e',
          'flightNumber': 'NG224',
          'scheduledArrivalUtc': card['scheduledArrivalUtc'],
          'scheduledDepartureUtc': card['scheduledDepartureUtc'],
          'isFlight': true,
        },
      );
      final savedAt = (await queue.entries()).single.createdAt;
      await queue.synchronize();
      expect((await queue.entries()).single.attempted, isTrue);
      FlightsRepository reopen() {
        final repo = FlightsRepository(
          OperationsApi(signedIn.api.session, dataDirectory: directory),
          now: () => _now,
        );
        addTearDown(repo.dispose);
        return repo;
      }

      final unresolved = reopen();
      await unresolved.cachedPage(FlightFeed.myWork, 1, '');
      expect(unresolved.savedMyWork(''), isEmpty);
      await queue.synchronize();
      expect(requests, [requests.first, requests.first]);
      expect(requests.first.$2, isNull);
      expect(await queue.entries(), isEmpty);

      offline = true;
      final reopened = reopen();
      expect(
        (await reopened.cachedPage(FlightFeed.myWork, 1, ''))?.items,
        isEmpty,
      );
      final saved = reopened.savedMyWork('');
      if (addsMember) {
        expect(saved.single['id'], flight);
        expect(saved.single['lastInteractionAtUtc'], savedAt.toIso8601String());
        expect(saved.single['flightNumber'], 'NG225');
        expect(saved.single['isAdHocFlight'], isTrue);
        expect(saved.single, isNot(contains('arrivalSubmissions')));
      } else {
        expect(saved, isEmpty);
      }
      expect(await reopened.cachedDetail(flight), isNull);
    });
  }

  for (final (name, mode, addsMember) in [
    ('retains a planning-only save after exact replay', 'planning', true),
    ('updates one activity when first work also confirms', 'grouped', true),
    ('ignores a normalized no-op', 'no-op', false),
    ('leaves a version gap to server History', 'gap', false),
    ('leaves ambiguous server chronology to History', 'chronology', false),
    ('ignores a receipt from a different creation', 'creation', false),
  ]) {
    test('offline AdHoc planning $name', () async {
      final directory = await Directory.systemTemp.createTemp('nags-planning');
      addTearDown(() => directory.delete(recursive: true));
      const flight = 'e146c133-caea-48fc-b050-baa771dc2c30';
      const staff = '76df1e93-c13a-4a98-9b60-5dfbc32ff253';
      const customer = 'd2be4f1a-23fa-4699-bcf3-c1bb2e15b28e';
      const station = 'station';
      const originalVersion = 'AAAAAAAAAAE=';
      const planningVersion = 'AAAAAAAAAAI=';
      const batchVersion = 'AAAAAAAAAAM=';
      const detailPath = '$flightsPath/$flight';
      const contextPath = '$flightsPath/adhoc/context';
      const planningPath = '$flightsPath/adhoc/$flight/details';
      const batchPath = '/api/v1/operations/flights/$flight/operations-batch';
      const arrival = {
        'clientSubmissionId': '7c2d00d9-2014-4fb3-8acd-097cd1400bef',
        'ata': '2026-12-10T14:15:00Z',
        'aircraftTypeId': '8ebcd845-c9f7-4582-9ced-d49d277b8547',
        'aircraftTailNumber': 'NDELTA',
      };
      final card = _card(flight, station);
      final baseline = {
        ..._workedDetail(card, version: originalVersion),
        'createdByUserId': 'employee',
        'createdAtUtc': '2026-12-10T14:00:00Z',
        'updatedAtUtc': null,
        'currentStaffMemberId': staff,
        'customerId': customer,
        'isAdHocFlight': true,
        'canEditFlightDetails': true,
        'canSaveArrival': true,
        'flightNumber': 'NG201',
        'arrivalSubmissions': [],
        'services': [],
        'tasks': [],
        'tools': [],
        'materials': [],
        'generalSupports': [],
      };
      final desired = {
        'customerId': customer,
        'flightNumber': mode == 'no-op' ? '  ng201 ' : 'NG202',
        'scheduledArrivalUtc': card['scheduledArrivalUtc'],
        'scheduledDepartureUtc': card['scheduledDepartureUtc'],
        'isFlight': true,
      };
      final corrected = {
        ...baseline,
        'flightNumber': mode == 'no-op' ? 'NG201' : 'NG202',
        'rowVersion': mode == 'gap' ? batchVersion : planningVersion,
        if (mode == 'creation') 'createdAtUtc': '2026-12-10T13:55:00Z',
        'updatedAtUtc': mode == 'chronology'
            ? baseline['createdAtUtc']
            : '2026-12-10T14:10:00Z',
      };
      final planWrites = <(String, String?)>[];
      final batchWrites = <(String, String?)>[];
      var offline = false;
      var live = baseline;
      final signedIn = await _signIn('employee', directory, (request) async {
        if (offline) fail('Offline My Work made a network request');
        if (request.url.path == contextPath) {
          return _json({'stationId': station, 'currentStaffMemberId': staff});
        }
        if (request.url.path == detailPath) return _json(live);
        if (request.url.path == planningPath) {
          expect(request.method, 'PUT');
          planWrites.add((request.body, request.headers['if-match']));
          live = corrected;
          if (planWrites.length == 1) throw http.ClientException('Reply lost');
          return _json(corrected);
        }
        if (request.url.path == batchPath) {
          expect(mode, 'grouped');
          batchWrites.add((request.body, request.headers['if-match']));
          if (batchWrites.length == 1) throw http.ClientException('Reply lost');
          return _json({
            ...corrected,
            'rowVersion': batchVersion,
            'arrivalSubmissions': [
              {
                ...arrival,
                'aircraftTypeModel': 'B737',
                'submittedByEmployee': {'staffMemberId': staff},
              },
            ],
          });
        }
        return _page([], station);
      });
      await signedIn.page(FlightFeed.myWork, 1, '');
      expect(
        (await signedIn.detail(flight)).data['rowVersion'],
        originalVersion,
      );
      final queue = OperationsQueue(
        OperationsApi(signedIn.api.session, dataDirectory: directory),
        autoSynchronize: false,
      );
      addTearDown(queue.dispose);
      await queue.enqueue(
        id: 'planning-change',
        flightId: flight,
        expectedStationId: station,
        label: 'AdHoc planning details',
        method: 'PUT',
        path: planningPath,
        ifMatch: originalVersion,
        body: desired,
        adHocPlanningBaseline: baseline,
        adHocWork: mode == 'grouped' ? {'arrival': arrival} : null,
      );
      final savedAt = (await queue.entries()).single.createdAt;
      Future<FlightsRepository> reopen() async {
        final repo = FlightsRepository(
          OperationsApi(signedIn.api.session, dataDirectory: directory),
          now: () => _now,
        );
        addTearDown(repo.dispose);
        final history = await repo.cachedPage(FlightFeed.myWork, 1, '');
        expect(history?.items, isEmpty);
        return repo;
      }

      await queue.synchronize();
      expect((await queue.entries()).single.attempted, isTrue);
      expect((await reopen()).savedMyWork(''), isEmpty);
      await queue.synchronize();
      expect(planWrites, [
        (jsonEncode(desired), '"$originalVersion"'),
        (jsonEncode(desired), '"$originalVersion"'),
      ]);
      expect(await queue.entries(), hasLength(mode == 'grouped' ? 1 : 0));

      offline = true;
      final repo = await reopen();
      final saved = repo.savedMyWork('');
      if (addsMember) {
        expect(saved.single['id'], flight);
        expect(saved.single['flightNumber'], 'NG202');
        expect(saved.single['lastInteractionAtUtc'], savedAt.toIso8601String());
        expect(saved.single['hasArrivalSubmission'], isFalse);
        expect(saved.single, isNot(contains('arrivalSubmissions')));
        expect(await repo.cachedDetail(flight), isNull);
      } else {
        expect(saved, isEmpty);
        expect(
          (await repo.cachedDetail(flight))?.data['rowVersion'],
          originalVersion,
        );
      }
      if (mode != 'grouped') return;
      offline = false;
      await queue.synchronize();
      expect(await queue.entries(), isEmpty);
      expect(batchWrites, [
        (jsonEncode({'arrival': arrival}), '"$planningVersion"'),
        (jsonEncode({'arrival': arrival}), '"$planningVersion"'),
      ]);
      offline = true;
      final finished = (await reopen()).savedMyWork('').single;
      expect(finished['lastInteractionAtUtc'], savedAt.toIso8601String());
      expect(finished['flightNumber'], 'NG202');
      expect(finished['hasArrivalSubmission'], isTrue);
      expect(finished['arrivalAircraftTypeModel'], 'B737');
    });
  }

  for (final (name, receiptVersion, revert, inHistory) in [
    ('expires after the inclusive cutoff', 'AAAAAAAAAAI=', false, true),
    ('adds an uncached flight to My Work', 'AAAAAAAAAAI=', false, false),
    ('leaves a non-consecutive receipt unmerged', 'AAAAAAAAAAQ=', false, true),
    (
      'keeps an ambiguous uncached flight out of My Work',
      'AAAAAAAAAAQ=',
      false,
      false,
    ),
    (
      'supersedes the cancellation after exact reversion',
      'AAAAAAAAAAI=',
      true,
      false,
    ),
  ]) {
    test('offline cancellation lifecycle $name', () async {
      final directory = await Directory.systemTemp.createTemp('nags-flights');
      addTearDown(() => directory.delete(recursive: true));
      const flightId = 'f36cef2f-2c92-432e-a06a-1192ad0f547a';
      const staffId = 'f420fff9-3a61-43cc-8ba2-659e14796ee8';
      const reportId = '23d2434f-0a16-419d-b107-f6b028fc4dfe';
      const canceledAt = '2026-12-10T04:00:00Z';
      const baseVersion = 'AAAAAAAAAAE=';
      const cancellationPath =
          '/api/v1/operations/flights/$flightId/cancellation';
      final card = {
        ..._openWorkedCard(),
        'id': flightId,
        'hasArrivalSubmission': false,
      };
      final report = {
        'id': reportId,
        'submittedByEmployee': {'staffMemberId': staffId},
        'canceledAtUtc': canceledAt,
        'cancellationType': 'Unplanned',
      };
      final baseline = {
        ..._workedDetail(card),
        'currentStaffMemberId': staffId,
        'arrivalSubmissions': [],
      };
      var live = baseline;
      var offline = false;
      final repo = await _signIn('employee', directory, (request) async {
        expect(offline, isFalse);
        if (request.method == 'PUT') {
          expect(request.url.path, cancellationPath);
          expect(request.headers['if-match'], '"$baseVersion"');
          return _json({'rowVersion': receiptVersion, 'submission': report});
        }
        if (request.method == 'DELETE') {
          expect(request.url.path, '$cancellationPath/$reportId');
          expect(request.headers['if-match'], '"$receiptVersion"');
          return _json({
            'rowVersion': 'AAAAAAAAAAM=',
            'cancellationSubmissions': [],
          });
        }
        return request.url.path == '$flightsPath/$flightId'
            ? _json(live)
            : _page([if (inHistory) card], 'station');
      });
      await repo.page(FlightFeed.myWork, 1, '');
      await repo.detail(flightId);

      final queue = OperationsQueue(repo.api, autoSynchronize: false);
      addTearDown(queue.dispose);
      await queue.enqueue(
        id: 'cancel',
        flightId: flightId,
        label: 'Cancel flight',
        method: 'PUT',
        path: cancellationPath,
        ifMatch: baseVersion,
        cancellationStaffMemberId: staffId,
        body: {'canceledAtUtc': canceledAt, 'cancellationType': 'Unplanned'},
      );
      var savedAt = (await queue.entries()).single.createdAt;
      await queue.synchronize();
      expect(await queue.entries(), isEmpty);
      if (revert) {
        live = {
          ...baseline,
          'rowVersion': receiptVersion,
          'hasCancellationSubmission': true,
          'cancellationSubmissions': [report],
        };
        await repo.detail(flightId);
        await queue.enqueue(
          id: 'revert',
          flightId: flightId,
          label: 'Revert cancellation',
          method: 'DELETE',
          path: '$cancellationPath/$reportId',
          ifMatch: receiptVersion,
        );
        savedAt = (await queue.entries()).single.createdAt;
        await queue.synchronize();
        expect(await queue.entries(), isEmpty);
      }
      offline = true;

      var now = _now;
      final reopened = FlightsRepository(
        OperationsApi(repo.api.session, dataDirectory: directory),
        now: () => now,
      );
      addTearDown(reopened.dispose);
      expect(
        (await reopened.cachedPage(
          FlightFeed.myWork,
          1,
          '',
        ))!.items.map((item) => item['id']),
        [if (inHistory) flightId],
      );
      if (receiptVersion == 'AAAAAAAAAAI=') {
        final saved = reopened.savedMyWork('').single;
        expect(saved['id'], flightId);
        expect(saved['lastInteractionAtUtc'], savedAt.toIso8601String());
        expect(saved['hasCancellationSubmission'], !revert);
        expect(reopened.savedMyWork('another flight'), isEmpty);
        expect(await reopened.cachedDetail(flightId), isNull);
      } else {
        expect(reopened.savedMyWork(''), isEmpty);
      }
      now = now.add(const Duration(microseconds: 1));
      final history = (await reopened.cachedPage(FlightFeed.myWork, 1, ''))!;
      expect(history.items.map((item) => item['id']), [
        if (inHistory && receiptVersion != 'AAAAAAAAAAI=') flightId,
      ]);
      if (receiptVersion == 'AAAAAAAAAAI=' && !revert) {
        expect(reopened.savedMyWork(''), isEmpty);
      }
    });
  }

  for (final (name, creating, remarks, updater, addsWork) in [
    ('new occurrence', true, 'Tow complete', 'employee', true),
    ('own correction', false, 'Tow complete', 'employee', true),
    (
      'matching no-op with a newer version',
      false,
      'Original',
      'employee',
      false,
    ),
    (
      'matching correction by another employee',
      false,
      'Tow complete',
      'another',
      false,
    ),
  ]) {
    test('offline Return to Ramp My Work records $name correctly', () async {
      final directory = await Directory.systemTemp.createTemp(
        'nags-return-work',
      );
      addTearDown(() => directory.delete(recursive: true));
      const occurrenceId = '1ffcb745-a368-44ed-a26c-8347520395cc';
      const version = 'AAAAAAAAAAE=';
      const departure = '2026-12-10T04:00:00Z';
      const arrival = '2026-12-10T04:10:00Z';
      final occurrence = {
        'id': occurrenceId,
        'sequence': 1,
        'isOpen': true,
        'arrivedAtUtc': arrival,
        'arrivalRemarks': 'Original',
        'receivedByStaffMemberId': 'staff',
        'createdByUserId': 'employee',
        'services': [],
        'tasks': [],
      };
      final baseline = {
        ..._workedDetail(_openWorkedCard(), departure: departure),
        'currentStaffMemberId': 'staff',
        'canSaveReturnsToRamp': true,
        'lastReturnToRampSequence': creating ? 0 : 1,
        'returnToRamps': [if (!creating) occurrence],
      };
      final receipt = {
        ...baseline,
        'rowVersion': 'AAAAAAAAAAQ=',
        'lastReturnToRampSequence': 1,
        'returnToRamps': [
          {
            ...occurrence,
            'arrivalRemarks': remarks,
            if (!creating) 'updatedByUserId': updater,
          },
        ],
      };
      const returnPath =
          '/api/v1/operations/flights/worked/returns-to-ramp/$occurrenceId';
      var offline = false;
      final repo = await _signIn('employee', directory, (request) async {
        expect(offline, isFalse);
        if (request.method == 'PUT') {
          expect(request.url.path, returnPath);
          expect(request.headers['if-match'], '"$version"');
          return _json(receipt);
        }
        return request.url.path == '$flightsPath/worked'
            ? _json(baseline)
            : _page([], 'station');
      });
      await repo.page(FlightFeed.myWork, 1, '');
      expect((await repo.detail('worked')).data['rowVersion'], version);
      final queue = OperationsQueue(repo.api, autoSynchronize: false);
      addTearDown(queue.dispose);
      final proof = ReturnToRampCreation.fromDetail(baseline, occurrenceId);
      final review = queue.captureReturnToRampReviewBase(
        baseline,
        occurrenceId,
      );
      expect(creating ? proof : review, isNotNull);
      await queue.enqueue(
        id: 'standalone-return',
        flightId: 'worked',
        label: 'Return to ramp',
        method: 'PUT',
        path: returnPath,
        ifMatch: version,
        returnToRampCreation: proof,
        returnToRampReviewBase: review,
        body: {
          'arrival': {'arrivedAtUtc': arrival, 'remarks': remarks},
          'services': [],
          'tasks': [],
        },
      );
      final savedAt = (await queue.entries()).single.createdAt;
      await queue.synchronize();
      expect(await queue.entries(), isEmpty);
      offline = true;

      final reopened = FlightsRepository(
        OperationsApi(repo.api.session, dataDirectory: directory),
        now: () => _now,
      );
      addTearDown(reopened.dispose);
      expect(
        (await reopened.cachedPage(FlightFeed.myWork, 1, ''))!.items,
        isEmpty,
      );
      final rows = reopened.savedMyWork('');
      if (addsWork) {
        expect(rows.single['id'], 'worked');
        expect(rows.single['lastInteractionAtUtc'], savedAt.toIso8601String());
        expect(rows.single['hasOpenReturnToRamp'], isTrue);
        expect(rows.single['latestReturnToRampSequence'], 1);
      } else {
        expect(rows, isEmpty);
      }
      final cached = await reopened.cachedDetail('worked');
      if (addsWork) {
        expect(cached, isNull);
      } else {
        expect(cached?.data['rowVersion'], version);
      }
    });
  }

  test(
    'a delayed batch ACK preserves a newer authorized return to ramp offline',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nags-saved-work',
      );
      addTearDown(() => directory.delete(recursive: true));
      const base = 'AAAAAAAAAAE=';
      const acknowledged = 'AAAAAAAAAAI=';
      const observed = 'AAAAAAAAAAM=';
      const departure = '2026-12-10T03:00:00Z';
      final card = _openWorkedCard();
      final receipt = {
        ..._workedDetail(card, version: acknowledged, departure: departure),
        'currentStaffMemberId': 'staff',
      };
      final reopenedOnServer = {
        ...receipt,
        'rowVersion': observed,
        'arrivalSubmissions': [
          {
            'ata': '2026-12-07T13:29:00Z',
            'aircraftTypeModel': 'Unaccepted model',
            'isAccepted': false,
          },
          {
            'ata': '2026-12-07T13:33:00Z',
            'aircraftTypeModel': 'First accepted model',
            'isAccepted': true,
          },
          {
            'ata': '2026-12-07T13:31:00Z',
            'aircraftTypeModel': 'Later accepted model',
            'isAccepted': true,
          },
        ],
        'services': [
          {'endUtc': '2026-12-10T02:45:00Z'},
        ],
        'tasks': [],
        'returnToRamps': [
          {
            'sequence': 1,
            'arrivedAtUtc': '2026-12-10T03:10:00Z',
            'departedAtUtc': '2026-12-10T03:20:00Z',
            'isOpen': false,
            'services': [],
            'tasks': [
              {'endUtc': '2026-12-10T03:19:00Z'},
            ],
          },
          {
            'sequence': 2,
            'arrivedAtUtc': '2026-12-10T03:30:00Z',
            'departedAtUtc': null,
            'isOpen': true,
            'services': [
              {'endUtc': null},
            ],
            'tasks': [
              {'endUtc': null},
              {'endUtc': '2026-12-10T03:45:00Z'},
            ],
          },
        ],
      };
      final batchRequested = Completer<void>();
      final batchReply = Completer<http.Response>();
      final repo = await _signIn('employee', directory, (request) async {
        if (request.method == 'PUT') {
          batchRequested.complete();
          return batchReply.future;
        }
        if (request.url.path == '$flightsPath/worked') {
          return _json(reopenedOnServer);
        }
        return _page([], 'station');
      });
      await repo.page(FlightFeed.myWork, 1, '');
      final queue = OperationsQueue(repo.api, autoSynchronize: false);
      addTearDown(queue.dispose);
      await queue.enqueue(
        id: 'departure-before-return',
        flightId: 'worked',
        label: 'Ordinary departure',
        method: 'PUT',
        path: '/api/v1/operations/flights/worked/operations-batch',
        ifMatch: base,
        body: {
          'departure': {'atd': departure},
        },
        actualsReviewBase: {
          'flightId': 'worked',
          'stationId': 'station',
          'staffMemberId': 'staff',
          'rowVersion': base,
          'departure': null,
        },
      );
      final savedAt = (await queue.entries()).single.createdAt;
      final flushing = queue.synchronize();
      await batchRequested.future;
      expect((await repo.detail('worked')).data['rowVersion'], observed);
      batchReply.complete(_json(receipt));
      await flushing;
      expect(await queue.entries(), isEmpty);

      final restarted = FlightsRepository(
        OperationsApi(repo.api.session, dataDirectory: directory),
        now: () => _now,
      );
      addTearDown(restarted.dispose);
      expect(
        (await restarted.cachedDetail('worked'))?.data['rowVersion'],
        observed,
      );
      final saved = restarted.savedMyWork('').single;
      expect(saved['hasOpenReturnToRamp'], isTrue);
      expect(saved['latestReturnToRampSequence'], 2);
      expect(saved['arrivalAircraftTypeModel'], 'First accepted model');
      expect(saved['activeWorkCount'], 2);
      expect(saved['completedWorkCount'], 1);
      expect(saved['lastInteractionAtUtc'], savedAt.toIso8601String());
      expect(saved, isNot(contains('returnToRamps')));
    },
  );

  test(
    'a newer authorized detail cannot turn a delayed no-op into saved work',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nags-saved-work',
      );
      addTearDown(() => directory.delete(recursive: true));
      const base = 'AAAAAAAAAAE=';
      const unrelatedUpdate = 'AAAAAAAAAAI=';
      final card = _openWorkedCard();
      final unchangedReceipt = {
        ..._workedDetail(card, version: base),
        'currentStaffMemberId': 'staff',
      };
      final repo = await _signIn('employee', directory, (request) async {
        if (request.url.path == '$flightsPath/worked') {
          return _json({...unchangedReceipt, 'rowVersion': unrelatedUpdate});
        }
        return _page([], 'station');
      });
      await repo.page(FlightFeed.myWork, 1, '');
      expect((await repo.detail('worked')).data['rowVersion'], unrelatedUpdate);

      await saveTerminalFlightAck(
        repo.api,
        flightId: 'worked',
        expectedStationId: 'station',
        detail: unchangedReceipt,
        savedWork: (
          operationId: 'no-op',
          savedAt: _now,
          staffMemberId: 'staff',
          rowVersion: base,
        ),
      );
      expect(repo.savedMyWork(''), isEmpty);
      expect(
        (await repo.cachedDetail('worked'))?.data['rowVersion'],
        unrelatedUpdate,
      );
    },
  );

  test(
    'only complete History started after a saved ACK can retire its card',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nags-saved-work',
      );
      addTearDown(() => directory.delete(recursive: true));
      late Completer<void> started;
      late Completer<http.Response> older;
      var holdNext = false;
      var partial = false;
      var denyDetail = false;
      final repo = await _signIn('employee', directory, (request) async {
        if (denyDetail && request.url.path == '$flightsPath/worked') {
          return http.Response('', 403);
        }
        if (holdNext) {
          holdNext = false;
          started.complete();
          return older.future;
        }
        if (partial) {
          return _json({
            ...jsonDecode(_page([], 'station').body) as Map<String, dynamic>,
            'hasNextPage': true,
            'totalCount': 1,
          });
        }
        return _page([], 'station');
      });
      final card = _openWorkedCard();
      const firstVersion = 'AAAAAAAAAAE=';
      const secondVersion = 'AAAAAAAAAAI=';
      Future<void> acknowledge(
        String id,
        DateTime savedAt, {
        OperationsApi? api,
      }) => saveTerminalFlightAck(
        api ?? repo.api,
        flightId: 'worked',
        expectedStationId: 'station',
        detail: {
          ..._workedDetail(card, version: secondVersion),
          'currentStaffMemberId': 'staff',
        },
        savedWork: (
          operationId: id,
          savedAt: savedAt,
          staffMemberId: 'staff',
          rowVersion: firstVersion,
        ),
      );

      Future<FlightPage> delayHistory() {
        started = Completer<void>();
        older = Completer<http.Response>();
        holdNext = true;
        return repo.page(FlightFeed.myWork, 1, '');
      }

      await repo.page(FlightFeed.myWork, 1, '');
      final previous = delayHistory();
      await started.future;
      final firstSave = _now.subtract(const Duration(minutes: 1));
      await acknowledge('ordinary-work', firstSave);
      older.complete(_page([], 'station'));
      await previous;
      expect(repo.savedMyWork('').single['id'], 'worked');

      final obsolete = delayHistory();
      await started.future;
      await acknowledge('newer-work', _now);
      older.complete(_page([], 'station'));
      await obsolete;
      expect(
        repo.savedMyWork('').single['lastInteractionAtUtc'],
        _now.toIso8601String(),
      );

      await repo.page(FlightFeed.myWork, 1, 'other');
      expect(repo.savedMyWork('').single['id'], 'worked');
      partial = true;
      await repo.page(FlightFeed.myWork, 1, '');
      expect(repo.savedMyWork('').single['id'], 'worked');
      partial = false;
      await repo.page(FlightFeed.myWork, 1, '');
      expect(repo.savedMyWork(''), isEmpty);

      final reopened = FlightsRepository(
        OperationsApi(repo.api.session, dataDirectory: directory),
        now: () => _now,
      );
      addTearDown(reopened.dispose);
      await reopened.cachedPage(FlightFeed.myWork, 1, '');
      await acknowledge('newer-work', _now, api: reopened.api);
      await acknowledge('ordinary-work', firstSave, api: reopened.api);
      expect(reopened.savedMyWork(''), isEmpty);

      await acknowledge(
        'post-history-work',
        _now.add(const Duration(seconds: 1)),
      );
      expect(repo.savedMyWork('').single['id'], 'worked');
      denyDetail = true;
      await expectLater(
        repo.detail('worked'),
        throwsA(isA<OperationsException>()),
      );
      expect(repo.savedMyWork(''), isEmpty);

      final afterDenial = FlightsRepository(
        OperationsApi(repo.api.session, dataDirectory: directory),
        now: () => _now,
      );
      addTearDown(afterDenial.dispose);
      await afterDenial.cachedPage(FlightFeed.myWork, 1, '');
      expect(afterDenial.savedMyWork(''), isEmpty);
    },
  );

  test(
    'an older complete preparation cannot revoke a newer saved My Work card',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nags-saved-work',
      );
      addTearDown(() => directory.delete(recursive: true));
      final open = _openWorkedCard();
      final historyRequested = Completer<void>();
      final olderHistory = Completer<http.Response>();
      var omitFlight = false;
      final repo = await _signIn('employee', directory, (request) async {
        if (request.url.path == '$flightsPath/details/batch') {
          return _json({
            'items': [_workedDetail(open)],
            'missingFlightIds': [],
          });
        }
        if (omitFlight && request.url.path == '$flightsPath/history') {
          historyRequested.complete();
          return olderHistory.future;
        }
        final scheduled =
            request.url.queryParameters['category'] == 'MyFlights';
        return _page([if (!omitFlight && scheduled) open], 'station');
      });
      await repo.synchronize();
      expect(await repo.scheduledContains('worked'), isTrue);

      omitFlight = true;
      final preparation = repo.synchronize();
      await historyRequested.future;
      await saveTerminalFlightAck(
        repo.api,
        flightId: 'worked',
        expectedStationId: 'station',
        detail: {
          ..._workedDetail(open, version: 'AAAAAAAAAAI='),
          'currentStaffMemberId': 'staff',
        },
        savedWork: (
          operationId: 'new-work',
          savedAt: _now,
          staffMemberId: 'staff',
          rowVersion: 'AAAAAAAAAAE=',
        ),
      );
      olderHistory.complete(_page([], 'station'));
      await preparation;
      expect(repo.savedMyWork('').single['id'], 'worked');
      expect(await repo.scheduledContains('worked'), isFalse);
      expect(await repo.cachedDetail('worked'), isNull);
    },
  );

  test('a stale history read cannot replace a post-ACK online row, and a full open ACK supersedes terminal evidence', () async {
    final directory = await Directory.systemTemp.createTemp('nags-flights');
    addTearDown(() => directory.delete(recursive: true));
    final original = _openWorkedCard();
    final lateResponse = Completer<http.Response>();
    final requested = Completer<void>();
    var holdNext = false;
    var onlineCard = original;
    var onlineDetail = _workedDetail(original);
    final repo = await _signIn('employee', directory, (request) async {
      if (request.url.path == '$flightsPath/worked') return _json(onlineDetail);
      if (holdNext) {
        holdNext = false;
        requested.complete();
        return lateResponse.future;
      }
      return _page([onlineCard], 'station');
    });
    await repo.page(FlightFeed.myWork, 1, '');
    holdNext = true;
    final olderRead = repo.page(FlightFeed.myWork, 1, '');
    await requested.future;

    final terminal = _workedDetail(
      original,
      version: 'AAAAAAAAAAI=',
      departure: '2026-12-10T03:59:59Z',
    );
    await saveTerminalFlightAck(repo.api, flightId: 'worked', detail: terminal);
    await saveTerminalFlightAck(
      repo.api,
      flightId: 'worked',
      detail: {
        ..._workedDetail(original, version: 'AAAAAAAAAAM='),
        'stationId': 'other',
      },
      expectedStationId: 'station',
    );
    await saveTerminalFlightAck(
      repo.api,
      flightId: 'worked',
      detail: {'id': 'worked', 'rowVersion': 'AAAAAAAAAAM='},
    );
    expect((await repo.cachedPage(FlightFeed.myWork, 1, ''))!.items, isEmpty);

    onlineCard = {...original, 'flightNumber': 'AUTH-NEW'};
    onlineDetail = _workedDetail(onlineCard, version: 'AAAAAAAAAAM=');
    expect(
      (await repo.page(FlightFeed.myWork, 1, '')).items.single['flightNumber'],
      'AUTH-NEW',
    );
    expect((await repo.detail('worked')).data['rowVersion'], 'AAAAAAAAAAM=');
    lateResponse.complete(_page([original], 'station'));
    expect((await olderRead).items, isEmpty);
    expect(
      (await repo.cachedPage(
        FlightFeed.myWork,
        1,
        '',
      ))!.items.single['flightNumber'],
      'AUTH-NEW',
    );

    await saveTerminalFlightAck(
      repo.api,
      flightId: 'worked',
      detail: _workedDetail(onlineCard, version: 'AAAAAAAAAAQ='),
    );
    final restarted = FlightsRepository(
      OperationsApi(repo.api.session, dataDirectory: directory),
      now: () => _now,
    );
    addTearDown(restarted.dispose);
    expect(
      (await restarted.cachedPage(
        FlightFeed.myWork,
        1,
        '',
      ))!.items.single['id'],
      'worked',
    );
    // The open ACK replaces rather than erases the fence. It never grants
    // cached detail capabilities from the previous server revision.
    expect(await restarted.cachedDetail('worked'), isNull);
  });
  test('Shared posts expire after the inclusive cutoff and stay hidden after restart', () async {
    final directory = await Directory.systemTemp.createTemp('nags-flights');
    addTearDown(() => directory.delete(recursive: true));
    final flight = _openWorkedCard();
    final other = _card('other', 'station');
    final posts = [
      _sharePost('first', flight),
      _sharePost('second', flight),
      _sharePost('unaffected', other),
    ];
    final repo = await _signIn('employee', directory, (request) async {
      return switch (request.url.path) {
        '$flightsPath/shares' => _page(posts, 'station'),
        '$flightsPath/details/batch' => _json({
          'items': [_workedDetail(flight), other],
          'missingFlightIds': [],
        }),
        _ => _page([], 'station'),
      };
    });
    await repo.synchronize();
    await saveTerminalFlightAck(
      repo.api,
      flightId: 'worked',
      expectedStationId: 'station',
      detail: _workedDetail(
        flight,
        version: 'AAAAAAAAAAI=',
        departure: '2026-12-10T04:00:00Z',
      ),
    );

    final atCutoff = await repo.cachedPage(FlightFeed.shared, 1, '');
    expect(atCutoff?.items, posts);
    expect((await repo.preparationStatus()).counts[FlightFeed.shared], 3);
    expect(await repo.cachedDetail('worked'), isNull);

    final restarted = FlightsRepository(
      OperationsApi(repo.api.session, dataDirectory: directory),
      now: () => _now.add(const Duration(microseconds: 1)),
    );
    addTearDown(restarted.dispose);
    final offline = await restarted.cachedPage(FlightFeed.shared, 1, '');
    expect(offline?.fromCache, isTrue);
    expect(offline?.items, [posts.last]);
    expect((await restarted.preparationStatus()).counts[FlightFeed.shared], 1);
  });

  test('Shared foreground and full-sync reads started before a terminal ACK cannot restore stale posts', () async {
    final directory = await Directory.systemTemp.createTemp('nags-flights');
    addTearDown(() => directory.delete(recursive: true));
    final flight = _openWorkedCard();
    final post = _sharePost('shared', flight);
    final delayed = {
      '20': Completer<http.Response>(),
      '100': Completer<http.Response>(),
    };
    final requested = {
      for (final size in delayed.keys) size: Completer<void>(),
    };
    var serverPost = post;
    var serverDetail = _workedDetail(flight);
    final repo = await _signIn('employee', directory, (request) async {
      final path = request.url.path;
      if (path == '$flightsPath/shares') {
        final size = request.url.queryParameters['pageSize'];
        final waiting = delayed.remove(size);
        if (waiting != null) {
          requested[size]!.complete();
          return waiting.future;
        }
        return _page([serverPost], 'station');
      }
      if (path == '$flightsPath/worked') return _json(serverDetail);
      if (path == '$flightsPath/details/batch') {
        return _json({
          'items': [serverDetail],
          'missingFlightIds': [],
        });
      }
      return _page([], 'station');
    });

    final staleSync = delayed['100']!;
    final stalePage = delayed['20']!;
    final refreshing = repo.synchronize();
    await requested['100']!.future;
    final paging = repo.page(FlightFeed.shared, 1, '');
    await requested['20']!.future;
    await saveTerminalFlightAck(
      repo.api,
      flightId: 'worked',
      detail: _workedDetail(
        flight,
        version: 'AAAAAAAAAAI=',
        departure: '2026-12-10T03:59:59Z',
      ),
    );

    final refreshedFlight = {...flight, 'flightNumber': 'AUTH-NEW'};
    serverPost = {...post, 'flight': refreshedFlight};
    serverDetail = _workedDetail(refreshedFlight, version: 'AAAAAAAAAAM=');
    final freshPage = await repo.page(FlightFeed.shared, 1, '');
    expect(freshPage.items.single['message'], post['message']);
    expect(freshPage.items.single['flight']['flightNumber'], 'AUTH-NEW');
    await repo.detail('worked');

    stalePage.complete(_page([post], 'station'));
    expect((await paging).items, isEmpty);
    staleSync.complete(_page([post], 'station'));
    await refreshing;
    expect((await repo.cachedPage(FlightFeed.shared, 1, ''))?.items, isEmpty);
    expect(
      (await repo.cachedDetail('worked'))?.data['rowVersion'],
      'AAAAAAAAAAM=',
    );
    expect(
      repo.visibleRows(FlightFeed.shared, freshPage.items),
      freshPage.items,
    );

    await repo.synchronize();
    final updated = await repo.cachedPage(FlightFeed.shared, 1, '');
    expect(updated?.items.single['id'], post['id']);
    expect(updated?.items.single['message'], post['message']);
    expect(updated?.items.single['flight']['flightNumber'], 'AUTH-NEW');
  });

  test('station Search applies durable expiry to both offline sources without changing Scheduled membership', () async {
    final directory = await Directory.systemTemp.createTemp('nags-flights');
    addTearDown(() => directory.delete(recursive: true));
    final assigned = _openWorkedCard();
    final unassigned = {...assigned, 'id': 'unassigned'};
    final unaffected = _card('unaffected', 'station');
    final repo = await _signIn('employee', directory, (request) async {
      final path = request.url.path;
      if (path == flightsPath &&
          request.url.queryParameters['category'] == 'MyFlights') {
        return _page([assigned], 'station');
      }
      return switch (path) {
        '$flightsPath/search' => _page([assigned, unassigned], 'station'),
        '$flightsPath/search/offline' => _page([
          unassigned,
          unaffected,
        ], 'station'),
        '$flightsPath/details/batch' => _json({
          'items': [
            _workedDetail(assigned),
            _workedDetail(unassigned),
            unaffected,
          ],
          'missingFlightIds': [],
        }),
        _ => _page([], 'station'),
      };
    });
    await repo.synchronize();
    await repo.page(FlightFeed.search, 1, '123');
    for (final flight in [assigned, unassigned]) {
      await saveTerminalFlightAck(
        repo.api,
        flightId: flight['id'] as String,
        expectedStationId: 'station',
        detail: _workedDetail(
          flight,
          version: 'AAAAAAAAAAI=',
          departure: '2026-12-10T04:00:00Z',
        ),
      );
    }

    expect((await repo.preparationStatus()).counts[FlightFeed.search], 3);
    expect((await repo.cachedPage(FlightFeed.search, 1, '123'))?.items, [
      assigned,
      unassigned,
    ]);

    final restarted = FlightsRepository(
      OperationsApi(repo.api.session, dataDirectory: directory),
      now: () => _now.add(const Duration(microseconds: 1)),
    );
    addTearDown(restarted.dispose);
    final browse = await restarted.cachedPage(FlightFeed.search, 1, '');
    expect(browse?.fromCache, isTrue);
    expect(browse?.items, [unaffected]);
    expect(
      (await restarted.cachedPage(FlightFeed.search, 1, '123'))?.items,
      isEmpty,
    );
    expect((await restarted.preparationStatus()).counts[FlightFeed.search], 1);
    expect(await restarted.scheduledContains('worked'), isTrue);
    expect(await restarted.scheduledContains('unassigned'), isFalse);
    expect(
      (await restarted.cachedPage(FlightFeed.scheduled, 1, '123'))?.items,
      [assigned],
    );
  });

  test('station Search keeps the newer authorized query through delayed pages and offline sync', () async {
    final directory = await Directory.systemTemp.createTemp('nags-flights');
    addTearDown(() => directory.delete(recursive: true));
    final flight = {..._openWorkedCard(), 'flightNumber': 'NG204'};
    final beforeAck = Completer<http.Response>();
    final requestedBeforeAck = Completer<void>();
    final afterAck = Completer<http.Response>();
    final requestedAfterAck = Completer<void>();
    final staleIndex = Completer<http.Response>();
    final requestedIndex = Completer<void>();
    var queryReads = 0;
    var indexReads = 0;
    var authoritative = flight;
    final repo = await _signIn('employee', directory, (request) async {
      final path = request.url.path;
      if (path == '$flightsPath/search/offline') {
        if (++indexReads == 2) {
          requestedIndex.complete();
          return staleIndex.future;
        }
        return _page([authoritative], 'station');
      }
      if (path == '$flightsPath/search') {
        expect(request.url.queryParameters['flightNumber'], 'NG204');
        switch (++queryReads) {
          case 1:
            requestedBeforeAck.complete();
            return beforeAck.future;
          case 2:
            requestedAfterAck.complete();
            return afterAck.future;
          default:
            return _page([authoritative], 'station');
        }
      }
      if (path == '$flightsPath/details/batch') {
        return _json({
          'items': [_workedDetail(authoritative)],
          'missingFlightIds': [],
        });
      }
      return _page([], 'station');
    });

    await repo.synchronize();
    final oldPage = repo.page(FlightFeed.search, 1, 'NG204');
    await requestedBeforeAck.future;
    await saveTerminalFlightAck(
      repo.api,
      flightId: 'worked',
      detail: _workedDetail(
        flight,
        version: 'AAAAAAAAAAI=',
        departure: '2026-12-10T03:59:59Z',
      ),
    );
    final olderSync = repo.synchronize();
    await requestedIndex.future;
    final slowerPage = repo.page(FlightFeed.search, 1, 'NG204');
    await requestedAfterAck.future;
    authoritative = {...flight, 'customerName': 'Newly authorized'};
    final fresh = await repo.page(FlightFeed.search, 1, 'NG204');
    expect(fresh.items.single['customerName'], 'Newly authorized');

    beforeAck.complete(_page([flight], 'station'));
    expect((await oldPage).items, isEmpty);
    afterAck.complete(_page([flight], 'station'));
    await slowerPage;
    staleIndex.complete(_page([], 'station'));
    await olderSync;

    final restarted = FlightsRepository(
      OperationsApi(repo.api.session, dataDirectory: directory),
      now: () => _now,
    );
    addTearDown(restarted.dispose);
    final offline = await restarted.cachedPage(FlightFeed.search, 1, 'NG204');
    expect(offline?.fromCache, isTrue);
    expect(offline?.items.single['customerName'], 'Newly authorized');
    expect(
      (await restarted.cachedPage(FlightFeed.search, 1, ''))?.items,
      isEmpty,
    );
    expect(await restarted.scheduledContains('worked'), isFalse);
  });

  test('a permission denial invalidates reads that started before access was restored', () async {
    final directory = await Directory.systemTemp.createTemp('nags-flights');
    addTearDown(() => directory.delete(recursive: true));
    final old = Completer<http.Response>();
    final requested = Completer<void>();
    var station = 'station';
    final repo = await _signIn('employee', directory, (request) async {
      switch (request.url.queryParameters['category']) {
        case 'MyFlights':
          requested.complete();
          return old.future;
        case 'PerLanding':
          return http.Response('', 403);
        default:
          return _page([], station);
      }
    });
    await repo.page(FlightFeed.adHoc, 1, '');
    final firstGeneration = repo.stationGeneration;
    expect(firstGeneration, isNotNull);
    await repo.page(FlightFeed.adHoc, 1, '');
    expect(repo.stationGeneration, firstGeneration);
    station = 'another-station';
    await repo.page(FlightFeed.adHoc, 1, '');
    final anotherGeneration = repo.stationGeneration;
    expect(anotherGeneration, allOf(isNotNull, isNot(firstGeneration)));
    station = 'station';
    await repo.page(FlightFeed.adHoc, 1, '');
    final returnGeneration = repo.stationGeneration;
    expect(repo.stationId, station);
    expect(
      returnGeneration,
      allOf(isNotNull, isNot(firstGeneration), isNot(anotherGeneration)),
    );
    final beforeDenial = repo.page(FlightFeed.scheduled, 1, '');
    final failed = expectLater(
      beforeDenial,
      throwsA(isA<OperationsException>()),
    );
    await requested.future;
    await expectLater(
      repo.page(FlightFeed.perLanding, 1, ''),
      throwsA(isA<OperationsException>()),
    );
    expect(repo.stationGeneration, isNull);
    await repo.page(FlightFeed.adHoc, 1, '');
    expect(repo.stationGeneration, allOf(isNotNull, isNot(returnGeneration)));
    old.complete(_page([_card('revoked', 'station')], 'station'));
    await failed;
    expect(await repo.cachedPage(FlightFeed.scheduled, 1, ''), isNull);
  });

  test('an explicit profile denial revokes flight reads across restart and preserves saved work', () async {
    final directory = await Directory.systemTemp.createTemp(
      'nags-profile-denial',
    );
    addTearDown(() => directory.delete(recursive: true));
    final oldPage = Completer<http.Response>();
    final pageRequested = Completer<void>();
    final oldPreparation = Completer<http.Response>();
    final preparationRequested = Completer<void>();
    final oldMedia = Completer<http.Response>();
    final mediaRequested = Completer<void>();
    final requests = <Uri>[];
    final card = _openWorkedCard();
    final repo = await _signIn('employee', directory, (request) async {
      requests.add(request.url);
      if (request.url.path == '$flightsPath/worked') {
        return _json(_workedDetail(card));
      }
      if (request.url.path ==
          '$flightsPath/worked/departure-signatures/report') {
        mediaRequested.complete();
        return oldMedia.future;
      }
      if (request.url.queryParameters['search'] == 'older') {
        pageRequested.complete();
        return oldPage.future;
      }
      if (request.url.queryParameters['pageSize'] == '100') {
        preparationRequested.complete();
        return oldPreparation.future;
      }
      return _page([card], 'station');
    });
    await repo.applyProfileFlightViewPermission(allowed: true);
    final initialPage = await repo.page(FlightFeed.scheduled, 1, '');
    final initialDetail = (await repo.detail('worked')).data;
    final originalGeneration = repo.stationGeneration;
    const media = FlightMedia(
      route: 'departure-signatures/report',
      version: '2026-12-10T14:00:00Z',
      versionParameter: 'expectedUpdatedAt',
      name: 'Customer signature',
      contentType: 'image/png',
    );

    final queue = OperationsQueue(repo.api, autoSynchronize: false);
    addTearDown(queue.dispose);
    await queue.enqueue(
      id: 'saved-work',
      flightId: 'worked',
      label: 'Saved work',
      method: 'PUT',
      path: '/api/v1/operations/flights/worked/tasks/work',
      body: {},
    );
    await repo.api.saveDraft('work', {'remarks': 'Saved on this device'});

    final discardedPage = expectLater(
      repo.page(FlightFeed.scheduled, 1, 'older'),
      throwsA(isA<OperationsException>()),
    );
    final discardedMedia = expectLater(
      repo.fetchMedia(initialDetail, media),
      throwsA(isA<OperationsException>()),
    );
    final discardedPreparation = expectLater(
      repo.synchronize(),
      throwsA(isA<OperationsException>()),
    );
    await Future.wait([
      pageRequested.future,
      preparationRequested.future,
      mediaRequested.future,
    ]);

    final revision = repo.cacheRevision.value;
    await repo.applyProfileFlightViewPermission(allowed: false);
    expect(repo.cacheRevision.value, greaterThan(revision));
    expect(repo.isFlightViewDenied, isTrue);
    expect(repo.stationGeneration, isNull);
    expect(repo.visibleRows(FlightFeed.scheduled, initialPage.items), isEmpty);
    expect(repo.canReadCachedDetail(initialDetail), isFalse);
    expect(await repo.cachedPage(FlightFeed.scheduled, 1, ''), isNull);
    expect(await repo.cachedDetail('worked'), isNull);

    final restarted = FlightsRepository(
      OperationsApi(repo.api.session, dataDirectory: directory),
      now: () => _now,
    );
    addTearDown(restarted.dispose);
    final readsBeforeDenied = requests.length;
    final denied = throwsA(
      isA<OperationsException>().having(
        (error) => error.statusCode,
        'status',
        403,
      ),
    );
    await expectLater(repo.synchronize(), denied);
    final restoredRevision = restarted.cacheRevision.value;
    await expectLater(restarted.page(FlightFeed.scheduled, 1, ''), denied);
    expect(restarted.isFlightViewDenied, isTrue);
    expect(restarted.cacheRevision.value, greaterThan(restoredRevision));
    await expectLater(restarted.detail('worked'), denied);
    await expectLater(restarted.fetchMedia(initialDetail, media), denied);
    await expectLater(restarted.synchronize(), denied);
    expect(requests, hasLength(readsBeforeDenied));
    expect(await restarted.api.savedDraft('work'), {
      'remarks': 'Saved on this device',
    });
    final restoredQueue = OperationsQueue(
      restarted.api,
      autoSynchronize: false,
    );
    addTearDown(restoredQueue.dispose);
    expect((await restoredQueue.entries()).single.id, 'saved-work');

    await repo.applyProfileFlightViewPermission(allowed: true);
    expect(repo.isFlightViewDenied, isFalse);
    expect(await repo.cachedPage(FlightFeed.scheduled, 1, ''), isNull);
    expect(
      (await repo.page(FlightFeed.scheduled, 1, '')).items.single['id'],
      'worked',
    );
    expect(repo.stationGeneration, isNot(originalGeneration));
    oldPage.complete(_page([_card('old-only', 'station')], 'station'));
    oldPreparation.complete(
      _page([_card('old-preparation', 'station')], 'station'),
    );
    oldMedia.complete(
      http.Response.bytes([1], 200, headers: {'content-type': 'image/png'}),
    );
    await discardedPage;
    await discardedMedia;
    await discardedPreparation;
    expect(await repo.cachedPage(FlightFeed.scheduled, 1, 'older'), isNull);
    expect((await repo.preparationStatus()).isReady, isFalse);
  });

  test('queued AdHoc and Non-Flight cards survive restart under the expected station only', () async {
    final directory = await Directory.systemTemp.createTemp('nags-local-adhoc');
    addTearDown(() => directory.delete(recursive: true));
    var station = 'original';
    final repo = await _signIn(
      'employee',
      directory,
      (_) async => _page([], station),
    );
    final queue = OperationsQueue(repo.api, autoSynchronize: false);
    addTearDown(queue.dispose);
    await repo.page(FlightFeed.adHoc, 1, '');
    await repo.api.cache('$flightsPath/adhoc/context', {
      'stationId': station,
      'stationIata': 'ORD',
      'stationName': 'Chicago',
      'stationTimeZoneId': 'America/Chicago',
      'canCreate': true,
    });
    await repo.api.cache(SharedCatalog.customers.cacheKey, [
      {'id': 'customer', 'iataCode': 'NG', 'name': 'NAGS'},
    ]);

    for (final (id, isFlight) in [('planned', true), ('no-schedule', false)]) {
      await queue.enqueue(
        id: id,
        label: 'New AdHoc',
        method: 'PUT',
        path: '$flightsPath/adhoc/$id',
        flightId: id,
        expectedStationId: station,
        body: {
          'customerId': 'customer',
          'isFlight': isFlight,
          if (isFlight) ...{
            'flightNumber': '42',
            'scheduledArrivalUtc': '2026-12-10T14:00:00Z',
            'scheduledDepartureUtc': '2026-12-10T17:00:00Z',
          },
        },
      );
    }

    final reopened = FlightsRepository(repo.api, now: () => _now);
    addTearDown(reopened.dispose);
    final reopenedQueue = OperationsQueue(repo.api, autoSynchronize: false);
    addTearDown(reopenedQueue.dispose);
    final entries = await reopenedQueue.entries();
    final planned = await reopened.pendingAdHoc(
      entries.first,
      await reopenedQueue.bodyFor(entries.first.id) as FlightData,
    );
    final nonFlight = await reopened.pendingAdHoc(
      entries.last,
      await reopenedQueue.bodyFor(entries.last.id) as FlightData,
    );
    expect(planned?['customerName'], 'NAGS');
    expect(planned?['localOnly'], isTrue);
    expect(nonFlight?['scheduledArrivalUtc'], isNull);
    expect(
      reopened.visiblePendingAdHoc(FlightFeed.adHoc, planned!, 'NG-42'),
      isTrue,
    );
    expect(
      reopened.visiblePendingAdHoc(FlightFeed.scheduled, planned, ''),
      isFalse,
    );
    expect(
      reopened.visiblePendingAdHoc(FlightFeed.myWork, nonFlight!, ''),
      isTrue,
    );
    expect(
      reopened.visiblePendingAdHoc(FlightFeed.nonFlights, nonFlight, ''),
      isTrue,
    );

    // An accepted creation remains visible locally until the station register catches up.
    final published = QueuedOperation.fromJson({
      ...entries.last.toJson(),
      'path': '/api/v1/operations/flights/no-schedule/operations-batch',
      'hasAdHocWork': true,
    });
    final originalPlanning =
        await reopenedQueue.bodyFor(entries.last.id) as FlightData;
    await repo.api.cache('$flightsPath/adhoc/context', {
      'stationId': station,
      'stationIata': 'ORD',
      'stationTimeZoneId': 'America/Chicago',
      'canCreate': false,
    });
    expect(await reopened.pendingAdHoc(entries.last, originalPlanning), isNull);
    final pendingWork = await reopened.pendingAdHoc(
      published,
      originalPlanning,
    );
    expect(
      reopened.visiblePendingAdHoc(FlightFeed.nonFlights, pendingWork!, ''),
      isTrue,
    );

    station = 'different';
    await reopened.page(FlightFeed.adHoc, 1, '');
    expect(
      reopened.visiblePendingAdHoc(FlightFeed.adHoc, planned, ''),
      isFalse,
    );
    expect(await reopened.pendingAdHoc(published, originalPlanning), isNull);
    expect(
      await reopened.pendingAdHoc(
        entries.first,
        await reopenedQueue.bodyFor(entries.first.id) as FlightData,
      ),
      isNull,
    );
  });
}

class _StopBeforePreparationReceipt extends OperationsApi {
  _StopBeforePreparationReceipt(super.session, {required super.dataDirectory});

  bool interrupt = false;

  @override
  Future<void> cache(String key, Object? value) {
    if (interrupt && key.startsWith('flights-complete:')) {
      interrupt = false;
      throw const OperationsException('Interrupted before publishing receipt.');
    }
    return super.cache(key, value);
  }
}

Future<FlightsRepository> _signIn(
  String subject,
  Directory directory,
  Future<http.Response> Function(http.Request) onRead, {
  String host = 'operations.example.test',
}) async {
  final session = OperationsSession(
    baseUrl: Uri.https(host),
    client: MockClient((request) async {
      if (request.url.path == '/api/v1/identity/auth/mobile/login') {
        final claims = base64Url
            .encode(utf8.encode(jsonEncode({'sub': subject})))
            .replaceAll('=', '');
        return _json({
          'accessToken': 'e30.$claims.fixture',
          'accessTokenExpiresAtUtc': '2099-03-08T08:00:00Z',
          'refreshToken': 'fixture-refresh-token',
          'refreshTokenExpiresAtUtc': '2099-03-09T08:00:00Z',
        });
      }
      return onRead(request);
    }),
  );
  addTearDown(session.dispose);
  await session.signIn('staff@example.test', 'fixture-password');
  final repository = FlightsRepository(
    OperationsApi(session, dataDirectory: directory),
    now: () => _now,
  );
  addTearDown(repository.dispose);
  return repository;
}

FlightData _card(String id, String station) => {
  'id': id,
  'stationId': station,
  'stationTimeZoneId': 'America/Chicago',
  'flightNumber': '123',
  'scheduledArrivalUtc': '2026-12-10T14:00:00Z',
  'scheduledDepartureUtc': '2026-12-10T17:00:00Z',
  'visibilityPolicyVersion': 1,
  'hasArrivalSubmission': false,
  'hasDepartureSubmission': false,
  'hasCancellationSubmission': false,
  'hasOpenReturnToRamp': false,
};

FlightData _openWorkedCard() => {
  ..._card('worked', 'station'),
  'scheduledArrivalUtc': '2026-12-07T13:00:00Z',
  'scheduledDepartureUtc': '2026-12-07T14:00:00Z',
  'hasArrivalSubmission': true,
  'lastInteractionAtUtc': '2026-12-08T07:00:00Z',
};

FlightData _sharePost(String id, FlightData flight) => {
  'id': id,
  'flightId': flight['id'],
  'authorFullName': 'Fixture coordinator',
  'message': 'Station handover $id',
  'isStationWide': true,
  'recipients': [],
  'createdAtUtc': '2026-12-10T12:00:00Z',
  'flight': flight,
};

FlightData _workedDetail(
  FlightData card, {
  String version = 'AAAAAAAAAAE=',
  String? departure,
}) => {
  ...card,
  'rowVersion': version,
  'isFlight': true,
  'isAutoClosed': false,
  'arrivalSubmissions': [
    {'ata': '2026-12-07T13:30:00Z'},
  ],
  'departureSubmissions': [
    if (departure != null) {'atd': departure},
  ],
  'cancellationSubmissions': [],
  'returnToRamps': [],
};

http.Response _page(List<FlightData> items, String station) => _json({
  'page': 1,
  'hasNextPage': false,
  'totalCount': items.length,
  'items': items,
  'stationId': station,
  'asOfUtc': _now.toIso8601String(),
  'windowStartUtc': _now.subtract(const Duration(hours: 12)).toIso8601String(),
  'windowEndUtc': _now.add(const Duration(hours: 12)).toIso8601String(),
});

http.Response _json(Object data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);
