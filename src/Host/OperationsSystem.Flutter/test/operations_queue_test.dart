import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:operations_system_flutter/data/flight_lifecycle_ack.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/operations_queue.dart';
import 'package:operations_system_flutter/data/session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory appDirectory;
  const path = '/api/v1/operations/flights/one/operations-batch';
  const creationPath = '/api/v1/operations/flights/mobile/adhoc/one';
  const correctionPath = '$creationPath/details';
  const detailPath = '/api/v1/operations/flights/mobile/one';
  const rtrId = '592d45e3-864d-4039-8db7-fc5f6cf3e901';
  const rtrPath = '/api/v1/operations/flights/one/returns-to-ramp/$rtrId';
  const rtrArrival = '2026-12-10T10:05:00.1234567-06:00';
  const rtrDeparture = '2026-12-10T11:05:00-06:00';
  const rtrOccurrence = {
    'id': rtrId,
    'sequence': 1,
    'arrivedAtUtc': '2026-12-10T16:05:00.1234567Z',
    'isOpen': true,
    'departedAtUtc': null,
  };
  const createVersion = 'AAAAAAAAAAE=';
  const workVersion = 'AAAAAAAAAAI=';
  const cancellationPath = '/api/v1/operations/flights/one/cancellation';
  const cancellationStaff = '3fbab865-32dc-427b-9288-a479906a301a';
  const foreignStaff = '3fbab865-32dc-427b-9288-a479906a301b';
  const cancellationId = '592d45e3-864d-4039-8db7-fc5f6cf3e904';
  const foreignId = '592d45e3-864d-4039-8db7-fc5f6cf3e905';
  const cancellationRevertPath = '$cancellationPath/$cancellationId';
  const cancellationBody = {
    'canceledAtUtc': '2026-12-10T09:00:00.1234567-06:00',
    'cancellationType': 'Planned',
    'remarks': '  Fixture cancellation  ',
    'acknowledgeConflictingSubmission': true,
  };
  const ownCancellation = {
    'id': cancellationId,
    'submittedByEmployee': {'staffMemberId': cancellationStaff},
    'canceledAtUtc': '2026-12-10T15:00:00.1234567+00:00',
    'remarks': 'Fixture cancellation',
    'cancellationType': 'Planned',
  };
  const foreignCancellation = {
    'id': foreignId,
    'submittedByEmployee': {'staffMemberId': foreignStaff},
    'canceledAtUtc': '2026-12-10T15:09:00Z',
    'cancellationType': 'Unplanned',
  };
  const planning = {
    'isFlight': true,
    'customerId': 'customer',
    'flightNumber': '  ad123 ',
    'scheduledArrivalUtc': '2026-12-10T09:00:00.1234567-06:00',
    'scheduledDepartureUtc': '2026-12-10T16:00:00Z',
  };
  const amendment = {
    'isFlight': true,
    'customerId': 'revised-customer',
    'flightNumber': '  ad456 ',
    'scheduledArrivalUtc': '2026-12-10T09:00:00.1234567-06:00',
    'scheduledDepartureUtc': '2026-12-10T16:00:00Z',
  };
  const firstWork = {
    'taskChanges': [
      {
        'recordId': 'stable-task',
        'input': {
          'startUtc': '2026-12-10T15:00:00Z',
          'attachments': [
            {'id': 'stable-media', 'content': 'Zml4dHVyZQ=='},
          ],
        },
      },
    ],
  };
  const changedWork = {
    'taskChanges': [
      {
        'recordId': 'stable-task',
        'input': {
          'startUtc': '2026-12-10T15:04:00Z',
          'attachments': [
            {'id': 'stable-media', 'content': 'cmV2aXNlZA=='},
          ],
        },
      },
    ],
  };

  http.Response receipt([Map<String, Object?> overrides = const {}]) =>
      http.Response(
        jsonEncode({
          'id': 'one',
          'stationId': 'station',
          'isAdHocFlight': true,
          'isFlight': true,
          'createdByUserId': 'employee-first',
          'currentStaffMemberId': 'staff',
          'customerId': 'CUSTOMER',
          'flightNumber': 'AD123',
          'scheduledArrivalUtc': '2026-12-10T15:00:00.1234567+00:00',
          'scheduledDepartureUtc': '2026-12-10T16:00:00.000Z',
          'hasCancellationSubmission': false,
          'canEditFlightDetails': true,
          'canSaveTasks': true,
          'rowVersion': createVersion,
          for (final section in [
            'arrivalSubmissions',
            'departureSubmissions',
            'cancellationSubmissions',
            'services',
            'tasks',
            'returnToRamps',
            'tools',
            'materials',
            'generalSupports',
          ])
            section: [],
          ...overrides,
        }),
        200,
      );

  http.Response contextResponse({String staff = 'staff'}) => http.Response(
    jsonEncode({
      'stationId': 'station',
      'canCreate': true,
      'currentStaffMemberId': staff,
    }),
    200,
  );

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    appDirectory = await Directory.systemTemp.createTemp('nags-outbox-test-');
  });

  tearDown(() => appDirectory.delete(recursive: true));

  OperationsSession createSession({
    String subject = 'employee-first',
    String origin = 'local.test',
    Future<http.Response> Function(http.Request)? handle,
  }) {
    final claims = base64UrlEncode(utf8.encode(jsonEncode({'sub': subject})));
    final session = OperationsSession(
      baseUrl: Uri.https(origin),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/login')) {
          return http.Response(
            jsonEncode({
              'accessToken': 'fixture.$claims.signature',
              'refreshToken': 'fixture-refresh',
              'accessTokenExpiresAtUtc': '2099-01-01T00:00:00Z',
              'refreshTokenExpiresAtUtc': '2099-02-01T00:00:00Z',
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/logout')) return http.Response('', 204);
        if (handle == null) throw StateError('Unexpected request');
        return handle(request);
      }),
    );
    addTearDown(session.dispose);
    return session;
  }

  OperationsQueue outbox(OperationsSession session) {
    final queue = OperationsQueue(
      OperationsApi(session, dataDirectory: appDirectory),
      autoSynchronize: false,
    );
    addTearDown(queue.dispose);
    return queue;
  }

  Future<void> enqueue(
    OperationsQueue queue, {
    String id = 'change-one',
    String? replaces,
    OperationDraftUpdate? draft,
  }) => queue.enqueue(
    id: id,
    label: 'Scheduled 100 · Operational work',
    method: 'PUT',
    path: path,
    flightId: 'one',
    ifMatch: '"AAAAAAAAAAE="',
    body: {
      'arrival': {'clientSubmissionId': 'stable-arrival'},
      'tasks': [
        {'id': 'stable-task', 'attachmentContentBase64': 'Zml4dHVyZQ=='},
      ],
    },
    replacesReviewedId: replaces,
    draft: draft,
  );

  http.Response lifecycleReceipt({
    String version = createVersion,
    List<Map<String, Object?>> returns = const [],
    String station = 'station',
  }) => receipt({
    'id': 'one',
    'stationId': station,
    'stationTimeZoneId': 'America/Chicago',
    'isAutoClosed': false,
    'rowVersion': version,
    'arrivalSubmissions': [
      {'ata': '2026-12-10T14:00:00Z'},
    ],
    'departureSubmissions': [
      {'atd': '2026-12-10T15:00:00Z'},
    ],
    'returnToRamps': returns,
  });

  Future<void> enqueueReturnToRamp(
    OperationsQueue queue, {
    bool close = false,
  }) => queue.enqueue(
    id: close ? 'close-rtr' : 'open-rtr',
    label: 'Return to ramp',
    method: 'PUT',
    path: rtrPath,
    flightId: 'one',
    expectedStationId: 'station',
    ifMatch: close ? workVersion : createVersion,
    body: {
      'arrival': {'arrivedAtUtc': rtrArrival},
      if (close) 'departure': {'departedAtUtc': rtrDeparture},
      'services': [],
      'tasks': [],
    },
  );

  test('opening RTR supersedes expired history and closing sets a new durable cutoff', () async {
    const closedVersion = 'AAAAAAAAAAM=';
    final writes = <(String?, String)>[];
    final session = createSession(
      handle: (request) async {
        final url = request.url.path;
        if (url.endsWith('/adhoc/context')) return contextResponse();
        if (url == path) return lifecycleReceipt();
        expect(url, rtrPath);
        writes.add((request.headers['if-match'], request.body));
        return writes.length == 1
            ? lifecycleReceipt(version: workVersion, returns: [rtrOccurrence])
            : lifecycleReceipt(
                version: closedVersion,
                returns: [
                  {
                    ...rtrOccurrence,
                    'isOpen': false,
                    'departedAtUtc': '2026-12-10T17:05:00Z',
                  },
                ],
              );
      },
    );
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await enqueue(queue);
    await queue.synchronize();
    final initial = FlightTerminalAcks.of(queue.api);
    await initial.ready;
    final pastOriginalCutoff = DateTime.utc(2026, 12, 11, 3, 1);
    expect(
      initial.snapshot[('one', 'station')]?.excludes(pastOriginalCutoff),
      isTrue,
    );

    await enqueueReturnToRamp(queue);
    await queue.synchronize();
    expect(await queue.entries(), isEmpty);
    final reopened = outbox(session);
    final opened = FlightTerminalAcks.of(reopened.api);
    await opened.ready;
    expect(opened.snapshot[('one', 'station')]?.rowVersion, workVersion);
    expect(opened.snapshot[('one', 'station')]?.terminalAt, isNull);
    expect(
      opened.snapshot[('one', 'station')]?.excludes(pastOriginalCutoff),
      isFalse,
    );

    await enqueueReturnToRamp(reopened, close: true);
    await reopened.synchronize();
    expect(await reopened.entries(), isEmpty);
    final closed = FlightTerminalAcks.of(outbox(session).api);
    await closed.ready;
    final evidence = closed.snapshot[('one', 'station')];
    expect(evidence?.rowVersion, closedVersion);
    expect(evidence?.terminalAt, DateTime.utc(2026, 12, 10, 17, 5));
    final newCutoff = DateTime.utc(2026, 12, 11, 5, 5);
    expect(evidence?.excludes(newCutoff), isFalse);
    expect(
      evidence?.excludes(newCutoff.add(const Duration(milliseconds: 1))),
      isTrue,
    );
    expect(writes.map((write) => write.$1), [
      '"$createVersion"',
      '"$workVersion"',
    ]);
  });

  test('an RTR success needs the exact, complete occurrence before replacing history evidence', () async {
    final responses = [
      lifecycleReceipt(
        version: workVersion,
        returns: [
          {...rtrOccurrence, 'id': foreignId},
        ],
      ),
      lifecycleReceipt(
        version: workVersion,
        returns: [rtrOccurrence, rtrOccurrence],
      ),
      lifecycleReceipt(
        version: workVersion,
        returns: [
          {...rtrOccurrence, 'arrivedAtUtc': '2026-12-10T16:05:00.1234568Z'},
        ],
      ),
      lifecycleReceipt(
        version: workVersion,
        returns: [
          {...rtrOccurrence, 'isOpen': false, 'departedAtUtc': rtrDeparture},
        ],
      ),
      lifecycleReceipt(
        version: workVersion,
        returns: [
          {...rtrOccurrence, 'sequence': 0},
        ],
      ),
      lifecycleReceipt(version: 'AAAAAAAAAAA=', returns: [rtrOccurrence]),
      http.Response(
        jsonEncode({
          'id': 'one',
          'stationId': 'station',
          'rowVersion': workVersion,
          'isFlight': true,
          'returnToRamps': [rtrOccurrence],
        }),
        200,
      ),
    ];
    var sent = 0;
    final session = createSession(
      handle: (request) async {
        final url = request.url.path;
        if (url.endsWith('/adhoc/context')) return contextResponse();
        if (url == path) return lifecycleReceipt();
        expect(url, rtrPath);
        return responses[sent++];
      },
    );
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await enqueue(queue);
    await queue.synchronize();
    for (var index = 0; index < responses.length; index++) {
      await enqueueReturnToRamp(queue);
      await queue.synchronize();
      expect(await queue.entries(), isEmpty, reason: 'response ${index + 1}');
    }
    expect(sent, responses.length);
    final acknowledgments = FlightTerminalAcks.of(outbox(session).api);
    await acknowledgments.ready;
    expect(
      acknowledgments.snapshot[('one', 'station')]?.rowVersion,
      createVersion,
    );
    expect(
      acknowledgments.snapshot[('one', 'station')]?.terminalAt,
      DateTime.utc(2026, 12, 10, 15),
    );
  });

  test('an RTR response for another station keeps the exact attempt', () async {
    final writes = <(String?, String)>[];
    final session = createSession(
      handle: (request) async {
        if (request.url.path.endsWith('/adhoc/context')) {
          return contextResponse();
        }
        expect(request.url.path, rtrPath);
        writes.add((request.headers['if-match'], request.body));
        return lifecycleReceipt(
          station: writes.length == 1 ? 'another-station' : 'station',
          version: workVersion,
          returns: [rtrOccurrence],
        );
      },
    );
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await enqueueReturnToRamp(queue);
    await queue.synchronize();
    final waiting = (await queue.entries()).single;
    expect(waiting.attempted, isTrue);
    expect(waiting.state, QueuedOperationState.pending);
    final reopened = outbox(session);
    await reopened.synchronize();
    expect(await reopened.entries(), isEmpty);
    expect(writes, hasLength(2));
    expect(writes.first, writes.last);
    final acknowledgments = FlightTerminalAcks.of(reopened.api);
    await acknowledgments.ready;
    expect(acknowledgments.snapshot, isEmpty);
  });

  Future<void> enqueueCreation(
    OperationsQueue queue, {
    Map<String, Object?>? work = firstWork,
    Map<String, Object?> body = planning,
    OperationDraftUpdate? draft,
  }) => queue.enqueue(
    id: 'creation',
    label: 'AdHoc',
    method: 'PUT',
    path: creationPath,
    flightId: 'one',
    expectedStationId: 'station',
    body: body,
    adHocWork: work,
    draft: draft,
  );

  test(
    'normal actuals keep a scoped review base with the frozen request',
    () async {
      final session = createSession(
        handle: (_) async => http.Response('', 412),
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      const originalArrival = {
        'ata': '2026-12-10T15:00:00.1234567Z',
        'aircraftTypeId': 'AIRCRAFT-PREVIOUS',
        'aircraftTailNumber': 'N100',
        'customerWorkReferenceNumber': 'PREVIOUS',
        'remarks': 'Old remark',
        'targetSubmissionId': 'arrival-report',
      };
      const originalDeparture = {
        'atd': '2026-12-10T16:00:00Z',
        'remarks': 'Old departure',
        'targetSubmissionId': 'departure-report',
      };
      final savedArrival = {
        ...originalArrival,
        'ata': '2026-12-10T09:00:00.1234567-06:00',
        'aircraftTailNumber': ' n100 ',
        'remarks': null,
        'acknowledgeConflictingSubmission': true,
      };
      final savedDeparture = {
        ...originalDeparture,
        'remarks': 'Saved departure',
      };
      final body = {'arrival': savedArrival, 'departure': savedDeparture};
      const base = {
        'flightId': 'one',
        'stationId': 'station',
        'staffMemberId': 'employee',
        'rowVersion': createVersion,
        'arrival': originalArrival,
        'departure': {
          ...originalDeparture,
          'signatureContent': 'exclude from basis',
        },
      };
      Future<void> save(Map<String, dynamic> basis) => queue.enqueue(
        id: 'actuals',
        label: 'Flight actuals',
        method: 'PUT',
        path: path,
        flightId: 'one',
        ifMatch: '"$createVersion"',
        body: body,
        actualsReviewBase: basis,
      );
      await expectLater(
        save({...base, 'rowVersion': workVersion}),
        throwsArgumentError,
      );
      await expectLater(
        save({
          ...base,
          'arrival': {
            ...originalArrival,
            'targetSubmissionId': 'another-report',
          },
        }),
        throwsArgumentError,
      );
      expect(await queue.entries(), isEmpty);
      await save(base);
      await queue.synchronize();
      final reopened = outbox(session);
      final entry = (await reopened.entries()).single;
      expect(entry.state, QueuedOperationState.review);
      expect(entry.actualsReviewBase, {
        ...base,
        'departure': originalDeparture,
      });
      expect(await reopened.bodyFor(entry.id), body);

      final currentArrival = {
        ...originalArrival,
        'ata': '2026-12-10T15:01:00.1234567Z',
        'aircraftTypeId': 'AIRCRAFT-CURRENT',
        'aircraftTailNumber': 'N300',
        'customerWorkReferenceNumber': 'CURRENT',
        'remarks': 'Recorded remark',
      };
      expect(
        reopened.mergeReviewedActual(
          'arrival',
          base: entry.actualsReviewBase!['arrival'],
          saved: savedArrival,
          recorded: currentArrival,
        ),
        {...currentArrival, 'remarks': null},
      );

      final currentDeparture = {
        ...originalDeparture,
        'atd': '2026-12-10T16:20:00Z',
      };
      expect(
        reopened.mergeReviewedActual(
          'departure',
          base: entry.actualsReviewBase!['departure'],
          saved: savedDeparture,
          recorded: currentDeparture,
        ),
        {...currentDeparture, 'remarks': 'Saved departure'},
      );
      expect(
        reopened.mergeReviewedActual(
          'departure',
          base: entry.actualsReviewBase!['departure'],
          saved: {
            ...savedDeparture,
            'signatureContent': 'Zml4dHVyZQ==',
            'signatureSignedAtUtc': '2026-12-10T16:10:00Z',
          },
          recorded: currentDeparture,
        ),
        {
          ...currentDeparture,
          'remarks': 'Saved departure',
          'signatureContent': 'Zml4dHVyZQ==',
          'signatureSignedAtUtc': '2026-12-10T16:10:00Z',
        },
      );
    },
  );

  test(
    'Return to Ramp review fences the original occurrence and attempt',
    () async {
      var status = 503;
      final requests = <http.Request>[];
      final session = createSession(
        handle: (request) async {
          requests.add(request);
          return http.Response('', status);
        },
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      const body = {
        'arrival': {'arrivedAtUtc': rtrArrival, 'remarks': 'Saved return'},
        'services': <Object>[],
        'tasks': <Object>[],
      };
      const newer = {
        ...body,
        'departure': {'departedAtUtc': rtrDeparture},
      };
      Future<void> save({
        required String id,
        String? replaces,
        String route = rtrPath,
        String version = createVersion,
      }) => queue.enqueue(
        id: id,
        label: 'Return to ramp',
        method: 'PUT',
        path: route,
        flightId: 'one',
        ifMatch: '"$version"',
        body: replaces == null ? body : newer,
        replacesReviewedId: replaces,
      );

      await save(id: 'original');
      await expectLater(
        save(id: 'unsent-replacement', replaces: 'original'),
        throwsA(isA<OperationsException>()),
      );
      await queue.synchronize();
      expect((await queue.entries()).single.attempted, isTrue);
      await expectLater(
        save(id: 'unknown-replacement', replaces: 'original'),
        throwsA(isA<OperationsException>()),
      );
      status = 412;
      await queue.synchronize();
      expect(requests, hasLength(2));
      expect(requests.first.bodyBytes, requests.last.bodyBytes);
      expect(
        requests.first.headers['if-match'],
        requests.last.headers['if-match'],
      );
      final held = (await queue.entries()).single;
      expect(held.state, QueuedOperationState.review);
      expect(held.returnToRampOccurrenceId, rtrId);

      await expectLater(
        save(
          id: 'different-target',
          version: workVersion,
          replaces: held.id,
          route: '/api/v1/operations/flights/one/returns-to-ramp/$foreignId',
        ),
        throwsA(isA<OperationsException>()),
      );
      await expectLater(
        save(
          id: 'not-rtr',
          version: workVersion,
          replaces: held.id,
          route: path,
        ),
        throwsA(isA<OperationsException>()),
      );
      expect(await queue.bodyFor(held.id), body);
      await save(id: 'reviewed', version: workVersion, replaces: held.id);
      final reviewed = (await queue.entries()).single;
      expect(reviewed.id, 'reviewed');
      expect(reviewed.path, rtrPath);
      expect(reviewed.ifMatch, '"$workVersion"');
      expect(reviewed.attempted, isFalse);
      expect(await queue.bodyFor(reviewed.id), newer);
    },
  );

  const newReturnFlight = {
    'id': 'one',
    'stationId': 'station',
    'currentStaffMemberId': 'employee',
    'rowVersion': createVersion,
    'isFlight': true,
    'canSaveReturnsToRamp': true,
    'hasCancellationSubmission': false,
    'cancellationSubmissions': <Object>[],
    'departureSubmissions': [
      {'atd': '2026-12-10T16:00:00Z'},
      {'atd': '2026-12-10T16:05:00.1234566Z'},
    ],
    'returnToRamps': <Object>[],
    'lastReturnToRampSequence': 0,
  };

  const secondReturnId = '592d45e3-864d-4039-8db7-fc5f6cf3e902';
  const secondReturnPath =
      '/api/v1/operations/flights/one/returns-to-ramp/$secondReturnId';
  const secondArrival = '2026-12-10T18:15:00Z';
  const closedReturn = {
    'id': rtrId,
    'sequence': 1,
    'arrivedAtUtc': rtrArrival,
    'isOpen': false,
    'departedAtUtc': rtrDeparture,
    'createdByUserId': 'employee-first',
  };
  const firstReturnBody = {
    'arrival': {'arrivedAtUtc': rtrArrival},
    'departure': {'departedAtUtc': rtrDeparture},
    'services': [
      {
        'recordId': 'service-id',
        'input': {'startUtc': rtrArrival, 'endUtc': rtrDeparture},
      },
    ],
    'tasks': <Object>[],
  };
  const secondReturnBody = {
    'arrival': {'arrivedAtUtc': secondArrival},
    'services': <Object>[],
    'tasks': <Object>[],
  };
  const projectedFirstReturn = {
    'lastReturnToRampSequence': 1,
    'returnToRamps': [closedReturn],
  };

  const firstSavedReturn = {
    'arrival': {'arrivedAtUtc': rtrArrival, 'remarks': 'First saved note'},
    'services': <Object>[],
    'tasks': <Object>[],
  };
  const editedSavedReturn = {
    'arrival': {
      'arrivedAtUtc': rtrArrival,
      'remarks': 'Correction while sending',
    },
    'services': <Object>[],
    'tasks': <Object>[],
  };
  const finalSavedReturn = {
    'arrival': {'arrivedAtUtc': rtrArrival, 'remarks': 'Latest correction'},
    'services': <Object>[],
    'tasks': <Object>[],
  };
  const savedReturnId = 'saved-return';
  const returnDraft = 'saved-return-draft';

  Future<void> stageEditableReturn(OperationsQueue queue) => queue.enqueue(
    id: savedReturnId,
    label: 'Return to ramp',
    method: 'PUT',
    path: rtrPath,
    flightId: 'one',
    ifMatch: createVersion,
    body: firstSavedReturn,
    returnToRampCreation: ReturnToRampCreation.fromDetail(
      newReturnFlight,
      rtrId,
    ),
    draft: const OperationDraftUpdate(returnDraft, {
      'draft-note': 'Original draft',
    }),
  );

  Map<String, dynamic> recordedReturn(String version, Object? remarks) => {
    ...newReturnFlight,
    'rowVersion': version,
    'lastReturnToRampSequence': 1,
    'returnToRamps': [
      {
        ...rtrOccurrence,
        'createdByUserId': 'employee-first',
        'arrivalRemarks': remarks,
        'canEdit': true,
        'services': <Object>[],
        'tasks': <Object>[],
      },
    ],
  };

  test(
    'an unsent return edit replaces just its desired body and draft',
    () async {
      final requests = <http.Request>[];
      final session = createSession(
        handle: (request) async {
          requests.add(request);
          return http.Response(
            jsonEncode(
              request.method == 'GET'
                  ? newReturnFlight
                  : recordedReturn(workVersion, 'Correction while sending'),
            ),
            200,
          );
        },
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await stageEditableReturn(queue);
      final initial = (await queue.pendingReturnFor(savedReturnId))!;
      expect(initial.entry.returnRevision, 0);
      expect(initial.desired, firstSavedReturn);
      await queue.updatePendingReturn(
        initial.entry.id,
        expectedRevision: initial.entry.returnRevision,
        desired: editedSavedReturn,
        draft: const OperationDraftUpdate(returnDraft, {
          'draft-note': 'New draft',
        }),
      );
      await expectLater(
        queue.updatePendingReturn(
          savedReturnId,
          expectedRevision: initial.entry.returnRevision,
          desired: firstSavedReturn,
          draft: const OperationDraftUpdate(returnDraft, null),
        ),
        throwsA(isA<OperationsException>()),
      );
      expect(requests, isEmpty);
      expect(await queue.bodyFor(savedReturnId), editedSavedReturn);
      expect(await queue.savedDraft(returnDraft), {'draft-note': 'New draft'});
      await queue.synchronize();
      expect(await queue.entries(), isEmpty);
      expect(requests.map((request) => request.method), ['GET', 'PUT']);
      expect(requests.last.headers['if-match'], '"$createVersion"');
      expect(jsonDecode(requests.last.body), editedSavedReturn);
      expect(await queue.savedDraft(returnDraft), {'draft-note': 'New draft'});
    },
  );

  test(
    'an edited attempted return keeps exact replay and survives both restarts',
    () async {
      final calls = <http.Request>[];
      final writes = <http.Request>[];
      final inFlight = Completer<void>();
      final responseLost = Completer<http.Response>();
      var stopAfterReplay = false;
      var returnNewerRemark = false;
      Future<http.Response> respond(http.Request request) async {
        calls.add(request);
        if (request.method == 'GET') {
          expect(request.url.path, detailPath);
          return http.Response(
            jsonEncode(recordedReturn(workVersion, 'First saved note')),
            200,
          );
        }
        writes.add(request);
        if (writes.length == 1) {
          inFlight.complete();
          return responseLost.future;
        }
        if (writes.length == 2) return http.Response('', 503);
        if (request.headers['if-match'] == '"$createVersion"') {
          stopAfterReplay = !returnNewerRemark;
          return http.Response(
            jsonEncode(
              recordedReturn(
                workVersion,
                returnNewerRemark ? 'Unrelated remark' : 'First saved note',
              ),
            ),
            200,
          );
        }
        expect(request.headers['if-match'], '"$workVersion"');
        return http.Response(
          jsonEncode(recordedReturn('AAAAAAAAAAM=', 'Latest correction')),
          200,
        );
      }

      final session = createSession(handle: respond);
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await stageEditableReturn(queue);
      final sending = queue.synchronize();
      await inFlight.future;
      final original = (await queue.pendingReturnFor(savedReturnId))!;
      expect(original.entry.attempted, isTrue);
      await queue.updatePendingReturn(
        savedReturnId,
        expectedRevision: original.entry.returnRevision,
        desired: editedSavedReturn,
        draft: const OperationDraftUpdate(returnDraft, null),
      );
      final edit = (await queue.pendingReturnFor(savedReturnId))!;
      await queue.updatePendingReturn(
        savedReturnId,
        expectedRevision: edit.entry.returnRevision,
        desired: finalSavedReturn,
        draft: const OperationDraftUpdate(returnDraft, {
          'draft-note': 'Retain',
        }),
      );
      responseLost.complete(http.Response('', 503));
      await sending;
      await expectLater(
        queue.discard(savedReturnId),
        throwsA(isA<OperationsException>()),
      );
      await queue.retry(savedReturnId);
      expect(writes[0].bodyBytes, writes[1].bodyBytes);
      expect(writes[0].headers['if-match'], writes[1].headers['if-match']);

      final restored = createSession(handle: respond);
      await restored.restore();
      final afterRestart = outbox(restored);
      final pending = (await afterRestart.pendingReturnFor(savedReturnId))!;
      expect(pending.desired, finalSavedReturn);
      expect(pending.draft, {'draft-note': 'Retain'});
      returnNewerRemark = true;
      await afterRestart.synchronize();
      expect((await afterRestart.entries()).single.attempted, isTrue);
      expect(writes, hasLength(3));
      expect(writes[2].bodyBytes, writes[0].bodyBytes);
      returnNewerRemark = false;
      await afterRestart.synchronize(shouldStop: () => stopAfterReplay);
      final accepted = (await afterRestart.pendingReturnFor(savedReturnId))!;
      expect(accepted.entry.attempted, isFalse);
      expect(accepted.entry.returnToRampCreation, isNull);
      expect(accepted.entry.returnToRampReviewBase?['rowVersion'], workVersion);
      expect(
        accepted.entry.returnRevision,
        greaterThan(pending.entry.returnRevision),
      );
      expect(accepted.desired, finalSavedReturn);
      expect(writes, hasLength(4));
      expect(writes[3].bodyBytes, writes[0].bodyBytes);

      final secondRestore = createSession(handle: respond);
      await secondRestore.restore();
      final afterAccepted = outbox(secondRestore);
      await afterAccepted.synchronize();
      expect(await afterAccepted.entries(), isEmpty);
      expect(calls.map((request) => request.method), [
        'PUT',
        'GET',
        'PUT',
        'GET',
        'PUT',
        'GET',
        'PUT',
        'GET',
        'PUT',
      ]);
      expect(
        calls
            .where((request) => request.method == 'PUT')
            .map((request) => request.url.path),
        everyElement(rtrPath),
      );
      expect(jsonDecode(calls.last.body), finalSavedReturn);
      expect(await afterAccepted.savedDraft(returnDraft), {
        'draft-note': 'Retain',
      });
    },
  );

  for (final frozen in [false, true]) {
    test(
      'an employee relink fences an edited return (frozen=$frozen)',
      () async {
        final requests = <http.Request>[];
        final session = createSession(
          handle: (request) async {
            requests.add(request);
            return request.method == 'PUT'
                ? http.Response('', 503)
                : http.Response(
                    jsonEncode({
                      ...newReturnFlight,
                      'currentStaffMemberId': 'different-employee',
                    }),
                    200,
                  );
          },
        );
        await session.signIn('employee@example.test', 'fixture');
        final queue = outbox(session);
        await stageEditableReturn(queue);
        if (frozen) await queue.synchronize();
        await queue.updatePendingReturn(
          savedReturnId,
          expectedRevision: 0,
          desired: editedSavedReturn,
          draft: const OperationDraftUpdate(returnDraft, null),
        );
        await queue.synchronize();
        expect(requests.map((request) => request.method), [
          if (frozen) 'PUT',
          'GET',
        ]);
        final held = (await queue.entries()).single;
        expect(held.attempted, frozen);
        expect(held.canDiscard, !frozen);
        expect(
          held.state,
          frozen ? QueuedOperationState.pending : QueuedOperationState.review,
        );
        expect(await queue.bodyFor(held.id), editedSavedReturn);
      },
    );
  }

  test('a replay can acknowledge a changed inherited signature and preserve the newer edit for review', () async {
    const service = {
      'serviceId': 'ramp-inspection',
      'startUtc': rtrArrival,
      'endUtc': rtrDeparture,
      'performers': [
        {
          'id': 'performer-period',
          'staffMemberId': 'employee',
          'startUtc': rtrArrival,
          'endUtc': rtrDeparture,
        },
      ],
      'attachments': <Object>[],
    };
    Map<String, dynamic> closedDetail(
      String version,
      String remarks,
      String signedAt,
    ) => {
      ...newReturnFlight,
      'rowVersion': version,
      'lastReturnToRampSequence': 1,
      'returnToRamps': [
        {
          ...closedReturn,
          'arrivalRemarks': remarks,
          'hasSignature': true,
          'signatureSignedAtUtc': signedAt,
          'canEdit': true,
          'services': [
            {'id': 'return-service', ...service},
          ],
          'tasks': <Object>[],
        },
      ],
    };
    const oldSignature = '2026-12-10T17:00:00Z';
    const colleagueSignature = '2026-12-10T17:10:00Z';
    final recorded = closedDetail(createVersion, 'Original note', oldSignature);
    final latest = closedDetail(
      workVersion,
      'First saved note',
      colleagueSignature,
    );
    final original = {
      ...firstSavedReturn,
      'departure': {'departedAtUtc': rtrDeparture},
      'services': [
        {'recordId': 'return-service', 'input': service},
      ],
    };
    final desired = {...original, 'arrival': editedSavedReturn['arrival']};
    final writes = <http.Request>[];
    final session = createSession(
      handle: (request) async {
        if (request.method == 'PUT') {
          writes.add(request);
          if (writes.length == 1) return http.Response('', 503);
        }
        return http.Response(jsonEncode(latest), 200);
      },
    );
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await queue.enqueue(
      id: savedReturnId,
      label: 'Return to ramp',
      method: 'PUT',
      path: rtrPath,
      flightId: 'one',
      ifMatch: createVersion,
      body: original,
      returnToRampReviewBase: queue.captureReturnToRampReviewBase(
        recorded,
        rtrId,
      ),
    );
    await queue.synchronize();
    await queue.updatePendingReturn(
      savedReturnId,
      expectedRevision: 0,
      desired: desired,
      draft: const OperationDraftUpdate(returnDraft, null),
    );
    await queue.synchronize();
    final held = (await queue.entries()).single;
    expect(writes, hasLength(2));
    expect(writes[0].bodyBytes, writes[1].bodyBytes);
    expect(held.state, QueuedOperationState.review);
    expect(held.attempted, isFalse);
    expect(held.ifMatch, workVersion);
    expect(
      held.returnToRampReviewBase?['occurrence']['signatureSignedAtUtc'],
      colleagueSignature,
    );
    expect(await queue.bodyFor(held.id), desired);
  });

  Future<void> stageReturnChain(OperationsQueue queue) async {
    const normal = {
      'departure': {
        'atd': '2026-12-10T16:05:00.1234566Z',
        'remarks': 'Ramp cleared',
        'targetSubmissionId': 'departure-one',
      },
    };
    await queue.enqueue(
      id: 'normal',
      label: 'Flight work',
      method: 'PUT',
      path: path,
      flightId: 'one',
      ifMatch: createVersion,
      body: normal,
      actualsReviewBase: const {
        'flightId': 'one',
        'stationId': 'station',
        'staffMemberId': 'employee',
        'rowVersion': createVersion,
        'departure': {
          'targetSubmissionId': 'departure-one',
          'atd': '2026-12-10T16:05:00.1234566Z',
          'remarks': null,
        },
      },
    );
    await queue.enqueue(
      id: 'first-return',
      label: 'Return to ramp 1',
      method: 'PUT',
      path: rtrPath,
      flightId: 'one',
      ifMatch: createVersion,
      body: firstReturnBody,
      returnToRampCreation: ReturnToRampCreation.fromDetail(
        newReturnFlight,
        rtrId,
      ),
      waitsForOperationId: 'normal',
    );
    await queue.enqueue(
      id: 'second-return',
      label: 'Return to ramp 2',
      method: 'PUT',
      path: secondReturnPath,
      flightId: 'one',
      ifMatch: createVersion,
      body: secondReturnBody,
      returnToRampCreation: ReturnToRampCreation.fromDetail({
        ...newReturnFlight,
        ...projectedFirstReturn,
      }, secondReturnId),
      waitsForOperationId: 'first-return',
    );
  }

  test('dependent returns resume in occurrence order after exact retry across restart', () async {
    const closedVersion = 'AAAAAAAAAAM=';
    final timeline = {...newReturnFlight};
    final calls = <http.Request>[];
    var dropFirstResponse = true;
    Future<http.Response> respond(http.Request request) async {
      calls.add(request);
      if (request.method == 'PUT') {
        switch (request.url.path) {
          case path:
            timeline['rowVersion'] = workVersion;
            if (dropFirstResponse) {
              dropFirstResponse = false;
              return http.Response('', 503);
            }
          case rtrPath:
            timeline.addAll({
              ...projectedFirstReturn,
              'rowVersion': closedVersion,
            });
          case secondReturnPath:
            timeline.addAll({
              'rowVersion': 'AAAAAAAAAAQ=',
              'lastReturnToRampSequence': 2,
              'returnToRamps': [
                closedReturn,
                {
                  'id': secondReturnId,
                  'sequence': 2,
                  'isOpen': true,
                  'arrivedAtUtc': secondArrival,
                  'departedAtUtc': null,
                  'createdByUserId': 'employee-first',
                },
              ],
            });
          default:
            fail('Unexpected operational request');
        }
      } else {
        expect(request.url.path, detailPath);
      }
      return http.Response(jsonEncode(timeline), 200);
    }

    final session = createSession(handle: respond);
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await stageReturnChain(queue);
    await queue.synchronize();
    expect(calls.map((request) => request.url.path), [path]);
    final pending = await queue.entries();
    expect(pending.map((entry) => entry.canSynchronize), [true, false, false]);
    expect(pending.map((entry) => entry.attempted), [true, false, false]);
    final restored = createSession(handle: respond);
    await restored.restore();
    final recovered = outbox(restored);
    await recovered.synchronize();
    expect(await recovered.entries(), isEmpty);
    expect(calls.map((request) => request.url.path), [
      path,
      path,
      detailPath,
      rtrPath,
      detailPath,
      secondReturnPath,
    ]);
    final writes = calls.where((request) => request.method == 'PUT').toList();
    expect(writes.map((request) => request.headers['if-match']), [
      '"$createVersion"',
      '"$createVersion"',
      '"$workVersion"',
      '"$closedVersion"',
    ]);
    expect(writes[0].bodyBytes, writes[1].bodyBytes);
    expect(jsonDecode(writes[2].body), firstReturnBody);
    expect(jsonDecode(writes[3].body), secondReturnBody);
  });

  test('a newer live version holds a return without attempting it', () async {
    final writes = <String>[];
    final session = createSession(
      handle: (request) async {
        if (request.method == 'PUT') writes.add(request.url.path);
        return http.Response(
          jsonEncode({
            ...newReturnFlight,
            'rowVersion': request.method == 'PUT'
                ? workVersion
                : 'AAAAAAAAAAM=',
          }),
          200,
        );
      },
    );
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await stageReturnChain(queue);
    await queue.synchronize();
    expect(writes, [path]);
    final saved = await queue.entries();
    expect(saved[0].state, QueuedOperationState.review);
    expect(saved[0].attempted, isFalse);
    expect(saved[1].waitsForOperationId, saved[0].id);
    expect(saved.any((entry) => entry.canSynchronize), isFalse);
    expect(await queue.bodyFor(saved[0].id), firstReturnBody);
    await queue.discard(saved[0].id);
    final retained = (await queue.entries()).single;
    expect(retained.state, QueuedOperationState.review);
    expect(retained.waitsForOperationId, isNull);
    expect(await queue.bodyFor(retained.id), secondReturnBody);
  });

  test(
    'reviewing a rejected predecessor preserves its dependency and held bytes',
    () async {
      var rejected = true;
      final calls = <http.Request>[];
      final session = createSession(
        handle: (request) async {
          calls.add(request);
          if (request.url.path == path && rejected) {
            return http.Response('', 412);
          }
          if (request.url.path == detailPath) return http.Response('', 503);
          return http.Response(
            jsonEncode({...newReturnFlight, 'rowVersion': workVersion}),
            200,
          );
        },
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await stageReturnChain(queue);
      await queue.synchronize();
      var retained = await queue.entries();
      expect(retained[0].state, QueuedOperationState.review);
      expect(retained[1].waitsForOperationId, retained[0].id);
      expect(calls.map((request) => request.url.path), [path]);

      await queue.enqueue(
        id: 'reviewed-normal',
        label: 'Flight work',
        method: 'PUT',
        path: path,
        flightId: 'one',
        ifMatch: workVersion,
        body: const {
          'departure': {'atd': '2026-12-10T16:05:00.1234566Z'},
        },
        replacesReviewedId: retained[0].id,
        reviewedActuals: true,
      );
      retained = await queue.entries();
      expect(retained[1].waitsForOperationId, 'reviewed-normal');
      rejected = false;
      await queue.synchronize();
      retained = await queue.entries();
      expect(retained[0].ifMatch, workVersion);
      expect(retained[0].canSynchronize, isTrue);
      expect(retained[0].attempted, isFalse);
      expect(await queue.bodyFor(retained[0].id), firstReturnBody);
      expect(calls.map((request) => request.url.path), [
        path,
        path,
        detailPath,
      ]);
    },
  );

  test(
    'recorded return review provenance survives restart and fences replacement',
    () async {
      final session = createSession(
        handle: (_) async => http.Response('', 412),
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      final flight = {
        ...newReturnFlight,
        'lastReturnToRampSequence': 1,
        'returnToRamps': [
          {
            ...rtrOccurrence,
            'hasSignature': false,
            'services': <Object>[],
            'tasks': <Object>[],
          },
        ],
      };
      final base = queue.captureReturnToRampReviewBase(flight, rtrId)!;
      const body = {
        'arrival': {'arrivedAtUtc': rtrArrival, 'remarks': 'Saved arrival'},
        'services': <Object>[],
        'tasks': <Object>[],
      };
      await queue.enqueue(
        id: 'return-original',
        label: 'Return to ramp',
        method: 'PUT',
        path: rtrPath,
        flightId: 'one',
        ifMatch: '"$createVersion"',
        body: body,
        returnToRampReviewBase: base,
      );
      await queue.synchronize();

      final reopened = outbox(session);
      final held = (await reopened.entries()).single;
      expect(held.returnToRampReviewBase, base);
      expect(held.state, QueuedOperationState.review);
      Future<void> replace(Map<String, dynamic> reviewed) => reopened.enqueue(
        id: 'return-reviewed',
        label: 'Return to ramp',
        method: 'PUT',
        path: rtrPath,
        flightId: 'one',
        ifMatch: '"$workVersion"',
        body: body,
        replacesReviewedId: held.id,
        returnToRampReviewBase: {...reviewed, 'rowVersion': workVersion},
      );
      await expectLater(
        replace({...base, 'staffMemberId': 'different employee'}),
        throwsA(isA<OperationsException>()),
      );
      expect(await reopened.bodyFor(held.id), body);
      await replace(base);
      final saved = (await reopened.entries()).single;
      expect(saved.returnToRampReviewBase?['rowVersion'], workVersion);
      expect(saved.returnToRampReviewBase?['occurrence'], base['occurrence']);
      expect(saved.attempted, isFalse);
    },
  );

  test(
    'new return provenance requires authorized absence and exact chronology',
    () {
      final creation = ReturnToRampCreation.fromDetail(newReturnFlight, rtrId)!;
      expect(
        creation.allowsArrival('2026-12-10T09:05:00.1234566-07:00'),
        isFalse,
      );
      expect(creation.allowsArrival(rtrArrival), isTrue);
      final malformed = [
        {...newReturnFlight, 'returnToRamps': null},
        {...newReturnFlight, 'lastReturnToRampSequence': 1},
        {...newReturnFlight, 'canSaveReturnsToRamp': false},
        {...newReturnFlight, 'hasCancellationSubmission': true},
        {...newReturnFlight, 'currentStaffMemberId': null},
        {...newReturnFlight, 'departureSubmissions': <Object>[]},
        {
          ...newReturnFlight,
          'returnToRamps': [rtrOccurrence],
          'lastReturnToRampSequence': 1,
        },
        {
          ...newReturnFlight,
          'returnToRamps': [rtrOccurrence, rtrOccurrence],
          'lastReturnToRampSequence': 1,
        },
      ];
      for (final flight in malformed) {
        expect(ReturnToRampCreation.fromDetail(flight, rtrId), isNull);
      }
    },
  );

  test('proven new return keeps its origin and frozen body through conflict and recovery', () async {
    var response = http.Response('', 503);
    final requests = <http.Request>[];
    Future<http.Response> respond(http.Request request) async {
      expect(request.url.path, rtrPath);
      requests.add(request);
      return response;
    }

    final session = createSession(handle: respond);
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    final original = ReturnToRampCreation.fromDetail(newReturnFlight, rtrId)!;
    const body = {
      'arrival': {'arrivedAtUtc': rtrArrival, 'remarks': 'Original'},
      'services': <Object>[],
      'tasks': <Object>[],
    };
    Future<void> save(
      OperationsQueue target,
      String id,
      ReturnToRampCreation? creation, {
      String? replace,
      String version = createVersion,
    }) => target.enqueue(
      id: id,
      label: 'Return to ramp',
      method: 'PUT',
      path: rtrPath,
      flightId: 'one',
      ifMatch: version,
      body: body,
      replacesReviewedId: replace,
      returnToRampCreation: creation,
    );

    await save(queue, 'original-return', original);
    await queue.synchronize();
    final restored = createSession(handle: respond);
    await restored.restore();
    final reopened = outbox(restored);
    final pending = (await reopened.entries()).single;
    expect(pending.state, QueuedOperationState.pending);
    expect(pending.attempted, isTrue);
    expect(pending.returnToRampCreation?.matchesScope(original), isTrue);
    await expectLater(
      save(reopened, 'attempted-edit', original, replace: pending.id),
      throwsA(isA<OperationsException>()),
    );
    response = http.Response('', 412);
    await reopened.synchronize();
    final held = (await reopened.entries()).single;
    expect(held.state, QueuedOperationState.review);
    expect(held.returnToRampCreation?.rowVersion, createVersion);
    expect(requests.first.bodyBytes, requests.last.bodyBytes);
    expect(
      requests.first.headers['if-match'],
      requests.last.headers['if-match'],
    );

    final currentFlight = {...newReturnFlight, 'rowVersion': workVersion};
    final current = ReturnToRampCreation.fromDetail(currentFlight, rtrId)!;
    final wrongActor = ReturnToRampCreation.fromDetail({
      ...currentFlight,
      'currentStaffMemberId': 'another-employee',
    }, rtrId)!;
    await expectLater(
      save(
        reopened,
        'wrong-version',
        original,
        replace: held.id,
        version: workVersion,
      ),
      throwsArgumentError,
    );
    await expectLater(
      save(
        reopened,
        'wrong-actor',
        wrongActor,
        replace: held.id,
        version: workVersion,
      ),
      throwsA(isA<OperationsException>()),
    );
    await expectLater(
      save(
        reopened,
        'unproved-replacement',
        null,
        replace: held.id,
        version: workVersion,
      ),
      throwsA(isA<OperationsException>()),
    );
    expect(await reopened.bodyFor(held.id), body);
    await save(
      reopened,
      'reviewed-return',
      current,
      replace: held.id,
      version: workVersion,
    );
    final reviewed = (await reopened.entries()).single;
    expect(reviewed.returnToRampOccurrenceId, rtrId);
    expect(reviewed.returnToRampCreation?.rowVersion, workVersion);
    expect(reviewed.attempted, isFalse);
    response = receipt({'rowVersion': 'AAAAAAAAAAM='});
    await reopened.synchronize();
    expect((await reopened.entries()).single.attempted, isTrue);

    response = receipt({
      'id': 'one',
      'isFlight': true,
      'stationId': 'station',
      'currentStaffMemberId': 'employee',
      'rowVersion': 'AAAAAAAAAAM=',
      'returnToRamps': [
        {...rtrOccurrence, 'createdByUserId': 'employee-first'},
      ],
    });
    await reopened.synchronize();
    expect(await reopened.entries(), isEmpty);
    expect(requests[2].bodyBytes, requests[3].bodyBytes);
    expect(requests[2].headers['if-match'], '"$workVersion"');
    expect(requests[3].headers['if-match'], '"$workVersion"');
  });

  const recordedStart = '2026-12-10T15:00:00.1234567Z';
  const recordedAttachment = {
    'id': 'downloaded-attachment',
    'kind': 1,
    'fileName': 'recorded.pdf',
    'contentType': 'application/pdf',
    'uploadedAtUtc': recordedStart,
  };
  const recordedPerformer = {
    'id': 'performer-id',
    'staffMemberId': 'employee',
    'startUtc': recordedStart,
    'endUtc': null,
  };
  const recordedService = {
    'id': 'service-row',
    'serviceId': 'cabin-service',
    'serviceName': 'Cabin service',
    'startUtc': recordedStart,
    'endUtc': null,
    'notes': 'Recorded service notes',
    'performers': [
      {...recordedPerformer, 'fullName': 'Employee Fixture'},
    ],
    'attachments': [
      {...recordedAttachment, 'content': 'downloaded bytes are not provenance'},
    ],
    'canEdit': true,
  };
  const recordedTask = {
    'id': 'task-row',
    'taskType': 1,
    'ataChapterId': 'ata-chapter',
    'startUtc': recordedStart,
    'endUtc': null,
    'notes': 'Recorded task notes',
    'performers': [recordedPerformer],
    'tools': [
      {
        'id': 'tool-row',
        'resourceId': 'tool-id',
        'quantity': '2.00',
        'startUtc': null,
        'endUtc': null,
        'notes': 'Recorded tool notes',
        'name': 'Recorded tool',
      },
    ],
    'materials': <Map<String, dynamic>>[],
    'generalSupports': <Map<String, dynamic>>[],
    'attachments': <Map<String, dynamic>>[],
  };
  final recordedFlight = {
    'id': 'one',
    'stationId': 'station',
    'currentStaffMemberId': 'employee',
    'rowVersion': createVersion,
    'services': [
      recordedService,
      {...recordedService, 'id': 'service-to-delete'},
    ],
    'tasks': [recordedTask],
  };
  const savedRecords = {
    'serviceChanges': [
      {
        'recordId': 'SERVICE-ROW',
        'input': {
          'serviceId': 'cabin-service',
          'startUtc': recordedStart,
          'notes': 'Edited service',
          'performers': [recordedPerformer],
          'attachments': [
            {
              'id': 'new-attachment',
              'kind': 1,
              'fileName': 'saved.pdf',
              'contentType': 'application/pdf',
              'content': 'Zml4dHVyZQ==',
            },
          ],
        },
      },
      {'recordId': 'service-to-delete', 'input': null},
    ],
    'taskChanges': [
      {
        'recordId': 'task-row',
        'input': {
          'taskType': 1,
          'startUtc': recordedStart,
          'notes': 'Edited task',
          'performers': [recordedPerformer],
          'tools': <Map<String, dynamic>>[],
          'materials': <Map<String, dynamic>>[],
          'generalSupports': <Map<String, dynamic>>[],
        },
      },
      {
        'recordId': 'new-task-row',
        'input': {
          'taskType': 2,
          'startUtc': recordedStart,
          'performers': [recordedPerformer],
          'tools': <Map<String, dynamic>>[],
          'materials': <Map<String, dynamic>>[],
          'generalSupports': <Map<String, dynamic>>[],
        },
      },
    ],
  };

  test(
    'record review provenance persists with an exact replay across restart',
    () async {
      final requests = <http.Request>[];
      var status = 503;
      Future<http.Response> respond(http.Request request) async {
        expect(request.url.path, path);
        requests.add(request);
        return http.Response(
          status == 200
              ? jsonEncode({'id': 'one', 'rowVersion': 'AAAAAAAAAAM='})
              : '',
          status,
        );
      }

      final session = createSession(handle: respond);
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      final original = queue.captureRecordReviewBase(
        recordedFlight,
        savedRecords,
      )!;
      Future<void> save(
        OperationsQueue target, {
        String id = 'record-group',
        String version = createVersion,
        Map<String, dynamic>? base,
        String? replaces,
      }) => target.enqueue(
        id: id,
        label: 'Service and Task work',
        method: 'PUT',
        path: path,
        flightId: 'one',
        ifMatch: '"$version"',
        body: savedRecords,
        recordReviewBase: base ?? original,
        replacesReviewedId: replaces,
        reviewedRecords: replaces != null,
      );

      await save(queue);
      await queue.synchronize();
      expect(requests, hasLength(1));
      final restored = createSession(handle: respond);
      await restored.restore();
      final reopened = outbox(restored);
      var entry = (await reopened.entries()).single;
      expect(entry.attempted, isTrue);
      expect(entry.state, QueuedOperationState.pending);
      expect(entry.recordReviewBase, original);
      await expectLater(
        save(reopened, id: 'stale-review', replaces: entry.id),
        throwsA(isA<OperationsException>()),
      );
      expect((await reopened.entries()).single.id, 'record-group');

      status = 412;
      await reopened.synchronize();
      expect(requests, hasLength(2));
      expect(requests.first.bodyBytes, requests.last.bodyBytes);
      expect(
        requests.first.headers['if-match'],
        requests.last.headers['if-match'],
      );
      entry = (await reopened.entries()).single;
      expect(entry.state, QueuedOperationState.review);
      expect(entry.recordReviewBase, original);
      expect(await reopened.bodyFor(entry.id), savedRecords);
      final serviceRows = entry.recordReviewBase!['serviceChanges'] as Map;
      final projected = serviceRows['SERVICE-ROW'] as Map;
      expect(projected['id'], 'service-row');
      expect(projected, isNot(contains('canEdit')));
      expect(projected, isNot(contains('serviceName')));
      expect(projected['performers'], [recordedPerformer]);
      expect(projected['attachments'], [recordedAttachment]);
      expect(
        serviceRows['service-to-delete'],
        containsPair('id', 'service-to-delete'),
      );
      final taskRows = entry.recordReviewBase!['taskChanges'] as Map;
      expect(taskRows, containsPair('new-task-row', null));
      expect((taskRows['task-row'] as Map)['tools'], [
        {
          'id': 'tool-row',
          'resourceId': 'tool-id',
          'quantity': '2.00',
          'startUtc': null,
          'endUtc': null,
          'notes': 'Recorded tool notes',
        },
      ]);
      final latest = {
        ...recordedFlight,
        'rowVersion': workVersion,
        'tasks': [
          {...recordedTask, 'notes': 'Fresh task notes'},
        ],
      };
      final refreshed = reopened.captureRecordReviewBase(latest, savedRecords)!;
      await expectLater(
        save(
          reopened,
          id: 'different-actor',
          version: workVersion,
          base: {...refreshed, 'staffMemberId': 'different-employee'},
          replaces: entry.id,
        ),
        throwsA(isA<OperationsException>()),
      );
      expect((await reopened.entries()).single.id, entry.id);
      await save(
        reopened,
        id: 'reviewed-records',
        version: workVersion,
        base: refreshed,
        replaces: entry.id,
      );
      final reviewed = (await reopened.entries()).single;
      expect(reviewed.id, 'reviewed-records');
      expect(reviewed.recordReviewBase, refreshed);
      expect(reviewed.attempted, isFalse);
      status = 200;
      await reopened.synchronize();
      expect(requests.last.headers['if-match'], '"$workVersion"');
      expect(await reopened.entries(), isEmpty);
    },
  );

  test(
    'only proven scoped record IDs and absence can enter a review base',
    () async {
      final session = createSession();
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      final base = queue.captureRecordReviewBase(recordedFlight, savedRecords)!;
      final foreignBases = <Map<String, dynamic>>[
        {...base, 'flightId': 'different-flight'},
        {...base, 'rowVersion': workVersion},
        {...base, 'staffMemberId': ''},
        {
          ...base,
          'serviceChanges': {'unknown': recordedService},
        },
        {
          ...base,
          'serviceChanges': {
            'service-row': {...recordedService, 'id': 'different'},
          },
        },
        {
          ...base,
          'serviceChanges': {'service-to-delete': null},
        },
        {
          ...base,
          'serviceChanges': {
            'service-row': recordedService,
            'SERVICE-ROW': recordedService,
          },
        },
        {
          ...base,
          'serviceChanges': {
            'service-row': {
              ...recordedService,
              'attachments': [recordedAttachment, recordedAttachment],
            },
          },
        },
      ];
      Future<void> save(
        Map<String, dynamic> reviewBase, {
        String route = path,
        String? expectedStation,
      }) => queue.enqueue(
        id: 'invalid-record-review',
        label: 'Invalid record review',
        method: 'PUT',
        path: route,
        flightId: 'one',
        ifMatch: '"$createVersion"',
        body: savedRecords,
        expectedStationId: expectedStation,
        recordReviewBase: reviewBase,
      );
      for (final foreign in foreignBases) {
        await expectLater(save(foreign), throwsArgumentError);
      }
      await expectLater(save(base, route: rtrPath), throwsArgumentError);
      await expectLater(
        save(base, expectedStation: 'different-station'),
        throwsArgumentError,
      );
      expect(await queue.entries(), isEmpty);
    },
  );

  Map<String, dynamic> batchDetail({
    String version = createVersion,
    String staff = 'employee',
    bool flight = true,
    List<Map<String, dynamic>> services = const [],
    List<Map<String, dynamic>> tasks = const [],
  }) => {
    ...recordedFlight,
    'currentStaffMemberId': staff,
    'rowVersion': version,
    'isFlight': flight,
    'canSaveServices': true,
    'canSaveTasks': true,
    'canSaveFlightResources': !flight,
    'services': services,
    'tasks': tasks,
  };

  Future<void> savePendingBatch(
    OperationsQueue queue,
    Map<String, dynamic> detail,
    Map<String, dynamic> body,
  ) => queue.enqueue(
    id: 'ordinary-work',
    label: 'Flight work',
    method: 'PUT',
    path: path,
    flightId: 'one',
    expectedStationId: 'station',
    ifMatch: createVersion,
    batchIsFlight: detail['isFlight'] as bool,
    body: body,
    recordReviewBase: queue.captureRecordReviewBase(detail, body),
    draft: const OperationDraftUpdate('flight-draft', null),
  );

  test(
    'editing unsent flight work clears its staged creation and draft',
    () async {
      final session = createSession();
      await session.signIn('fixture@example.test', 'fixture');
      final queue = outbox(session);
      await queue.saveDraft(
        const OperationDraftUpdate('flight-draft', {'notes': 'old draft'}),
      );
      await savePendingBatch(queue, batchDetail(), firstWork);
      final pending = (await queue.pendingBatchFor('ordinary-work'))!;
      expect(pending.desired, firstWork);
      await queue.updatePendingBatch(
        pending.entry.id,
        expectedRevision: pending.entry.batchRevision,
        desired: {},
        draft: const OperationDraftUpdate('flight-draft', null),
      );
      expect(await outbox(session).entries(), isEmpty);
      expect(await queue.savedDraft('flight-draft'), isNull);
    },
  );

  test('an empty saved Non-Flight still submits after editing', () async {
    final detail = batchDetail(flight: false);
    final sends = <http.Request>[];
    final session = createSession(
      handle: (request) async {
        if (request.method == 'GET') {
          return http.Response(jsonEncode(detail), 200);
        }
        sends.add(request);
        return http.Response(
          jsonEncode({
            ...detail,
            'rowVersion': workVersion,
            'nonFlightWorkOrderSubmittedAtUtc': recordedStart,
          }),
          200,
        );
      },
    );
    await session.signIn('fixture@example.test', 'fixture');
    final queue = outbox(session);
    await savePendingBatch(queue, detail, firstWork);
    await queue.updatePendingBatch(
      'ordinary-work',
      expectedRevision: 0,
      desired: {},
      draft: const OperationDraftUpdate('flight-draft', null),
    );
    await outbox(session).synchronize();
    expect(sends.single.body, '{}');
    expect(await queue.entries(), isEmpty);
  });

  test(
    'latest batch survives restart and deletes only its frozen creation',
    () async {
      final detail = batchDetail();
      final afterSave = batchDetail(
        version: workVersion,
        tasks: [
          {...recordedTask, 'id': 'stable-task'},
          {...recordedTask, 'id': 'unrelated-task'},
        ],
      );
      final requests = <http.Request>[];
      final session = createSession(
        handle: (request) async {
          if (request.method == 'GET') {
            return http.Response(jsonEncode(afterSave), 200);
          }
          requests.add(request);
          if (requests.length == 1) {
            throw const SocketException('Lost response');
          }
          return http.Response(
            jsonEncode(
              requests.length == 2
                  ? afterSave
                  : {
                      ...afterSave,
                      'rowVersion': 'AAAAAAAAAAM=',
                      'tasks': [
                        {...recordedTask, 'id': 'unrelated-task'},
                      ],
                    },
            ),
            200,
          );
        },
      );
      await session.signIn('fixture@example.test', 'fixture');
      final queue = outbox(session);
      await savePendingBatch(queue, detail, firstWork);
      await queue.synchronize();
      final first = (await queue.pendingBatchFor('ordinary-work'))!;
      expect(first.entry.attempted, isTrue);
      await queue.updatePendingBatch(
        first.entry.id,
        expectedRevision: first.entry.batchRevision,
        desired: changedWork,
        draft: const OperationDraftUpdate('flight-draft', {'version': 1}),
      );
      await expectLater(
        queue.updatePendingBatch(
          first.entry.id,
          expectedRevision: first.entry.batchRevision,
          desired: firstWork,
          draft: const OperationDraftUpdate('flight-draft', null),
        ),
        throwsA(isA<OperationsException>()),
      );
      final restarted = outbox(session);
      final revised = (await restarted.pendingBatchFor(first.entry.id))!;
      expect(revised.desired, changedWork);
      expect(revised.draft, {'version': 1});
      await restarted.updatePendingBatch(
        first.entry.id,
        expectedRevision: revised.entry.batchRevision,
        desired: {},
        draft: const OperationDraftUpdate('flight-draft', null),
      );
      expect(await queue.bodyFor(first.entry.id), {});
      await restarted.synchronize();
      expect(requests, hasLength(3));
      expect(requests[0].body, requests[1].body);
      expect(requests[1].headers['if-match'], '"$createVersion"');
      expect(requests[2].headers['if-match'], '"$workVersion"');
      expect(jsonDecode(requests[2].body), {
        'taskChanges': [
          {'recordId': 'stable-task', 'input': null},
        ],
      });
      expect(await restarted.entries(), isEmpty);
    },
  );

  test('new service edits stay for review if the old receipt includes an online edit', () async {
    final detail = batchDetail(services: [recordedService]);
    final afterSave = batchDetail(
      version: workVersion,
      services: [
        {...recordedService, 'notes': 'Changed by another operator'},
      ],
    );
    final requests = <http.Request>[];
    final session = createSession(
      handle: (request) async {
        if (request.method == 'GET') {
          return http.Response(jsonEncode(afterSave), 200);
        }
        requests.add(request);
        if (requests.length == 1) throw const SocketException('Lost response');
        return http.Response(jsonEncode(afterSave), 200);
      },
    );
    await session.signIn('fixture@example.test', 'fixture');
    final queue = outbox(session);
    await savePendingBatch(queue, detail, firstWork);
    await queue.synchronize();
    final changed = {
      ...firstWork,
      'serviceChanges': [(savedRecords['serviceChanges'] as List).first],
    };
    await queue.updatePendingBatch(
      'ordinary-work',
      expectedRevision: 0,
      desired: changed,
      draft: const OperationDraftUpdate('flight-draft', null),
      recordReviewBase: queue.captureRecordReviewBase(detail, changed),
    );
    final restarted = outbox(session);
    await restarted.synchronize();
    expect(requests, hasLength(2));
    expect(requests.last.body, requests.first.body);
    final pending = (await restarted.entries()).single;
    expect(pending.state, QueuedOperationState.review);
    expect(await restarted.bodyFor(pending.id), {
      'serviceChanges': changed['serviceChanges'],
    });
    expect(
      pending.recordReviewBase?['serviceChanges'],
      contains('SERVICE-ROW'),
    );
  });

  test(
    'a relinked station employee cannot replay or send the edited batch',
    () async {
      final detail = batchDetail(staff: 'employee');
      final requests = <http.Request>[];
      final session = createSession(
        handle: (request) async {
          if (request.method == 'GET') {
            return http.Response(
              jsonEncode(batchDetail(staff: 'relinked')),
              200,
            );
          }
          requests.add(request);
          throw const SocketException('Lost response');
        },
      );
      await session.signIn('fixture@example.test', 'fixture');
      final queue = outbox(session);
      await savePendingBatch(queue, detail, firstWork);
      await queue.synchronize();
      await queue.updatePendingBatch(
        'ordinary-work',
        expectedRevision: 0,
        desired: changedWork,
        draft: const OperationDraftUpdate('flight-draft', null),
      );
      final restarted = outbox(session);
      await restarted.synchronize();
      expect(requests, hasLength(1));
      final pending = (await restarted.pendingBatchFor('ordinary-work'))!;
      expect(pending.entry.attempted, isTrue);
      expect(pending.desired, changedWork);
    },
  );

  test(
    'a departure edit after its first save targets the confirmed report',
    () async {
      const submitted = {
        'departure': {
          'atd': recordedStart,
          'remarks': 'First instruction',
          'signatureContent': 'Zml4dHVyZQ==',
          'signatureSignedAtUtc': recordedStart,
        },
      };
      const edited = {
        'departure': {'atd': recordedStart, 'remarks': 'Updated instruction'},
      };
      final detail = {
        ...batchDetail(version: workVersion),
        'canSaveDeparture': true,
        'departureSubmissions': [
          {
            'id': 'new-departure',
            'atd': recordedStart,
            'remarks': 'First instruction',
            'hasSignature': true,
            'signatureVersion': 'signature-version',
            'submittedByEmployee': {'staffMemberId': 'employee'},
          },
        ],
      };
      final requests = <http.Request>[];
      final session = createSession(
        handle: (request) async {
          if (request.method == 'GET') {
            return http.Response(jsonEncode(detail), 200);
          }
          requests.add(request);
          if (requests.length == 1) {
            throw const SocketException('Lost response');
          }
          return http.Response(
            jsonEncode({
              ...detail,
              if (requests.length > 2) 'rowVersion': 'AAAAAAAAAAM=',
            }),
            200,
          );
        },
      );
      await session.signIn('fixture@example.test', 'fixture');
      final queue = outbox(session);
      await queue.enqueue(
        id: 'ordinary-work',
        label: 'Flight work',
        method: 'PUT',
        path: path,
        flightId: 'one',
        expectedStationId: 'station',
        ifMatch: createVersion,
        batchIsFlight: true,
        body: submitted,
        actualsReviewBase: {
          'flightId': 'one',
          'stationId': 'station',
          'staffMemberId': 'employee',
          'rowVersion': createVersion,
          'departure': null,
        },
      );
      await queue.synchronize();
      await expectLater(
        queue.updatePendingBatch(
          'ordinary-work',
          expectedRevision: 0,
          desired: {},
          draft: const OperationDraftUpdate('flight-draft', null),
        ),
        throwsA(isA<OperationsException>()),
      );
      await queue.updatePendingBatch(
        'ordinary-work',
        expectedRevision: 0,
        desired: edited,
        draft: const OperationDraftUpdate('flight-draft', null),
      );
      await queue.synchronize();
      expect(requests, hasLength(3));
      expect(requests[0].body, requests[1].body);
      expect(requests.last.headers['if-match'], '"$workVersion"');
      expect(jsonDecode(requests.last.body), {
        'departure': {
          'atd': recordedStart,
          'remarks': 'Updated instruction',
          'targetSubmissionId': 'new-departure',
        },
      });
      expect(await queue.entries(), isEmpty);
    },
  );

  test(
    'a re-added arrival keeps its fresh base after a task-only replay',
    () async {
      const arrivalId = 'recorded-arrival';
      const originalRemarks = 'Original arrival';
      const acknowledgedRemarks = 'First arrival correction';
      const newestRemarks = 'Follow-up arrival correction';
      const taskVersion = 'AAAAAAAAAAM=';
      const onlineReversionVersion = 'AAAAAAAAAAQ=';
      Map<String, dynamic> arrival(String remarks) => {
        'targetSubmissionId': arrivalId,
        'ata': recordedStart,
        'aircraftTypeId': 'aircraft-type',
        'aircraftTailNumber': 'NAGS1',
        'customerWorkReferenceNumber': null,
        'remarks': remarks,
      };
      Map<String, dynamic> arrivalBase(String version, String remarks) => {
        'flightId': 'one',
        'stationId': 'station',
        'staffMemberId': 'employee',
        'rowVersion': version,
        'arrival': arrival(remarks),
      };
      Map<String, dynamic> detail(
        String version,
        String remarks, {
        bool taskRecorded = false,
      }) => {
        ...batchDetail(
          version: version,
          tasks: [
            if (taskRecorded) {...recordedTask, 'id': 'stable-task'},
          ],
        ),
        'canSaveArrival': true,
        'arrivalSubmissions': [
          {
            ...arrival(remarks),
            'id': arrivalId,
            'submittedByEmployee': {'staffMemberId': 'employee'},
          },
        ],
      };
      final firstSave = {'arrival': arrival(acknowledgedRemarks)};
      final afterArrival = detail(workVersion, acknowledgedRemarks);
      final newestArrival = arrival(newestRemarks);
      final requests = <http.Request>[];
      var online = detail(createVersion, originalRemarks);
      final session = createSession(
        handle: (request) async {
          if (request.method == 'GET') {
            expect(request.url.path, detailPath);
          } else {
            expect(request.url.path, path);
            requests.add(request);
            if (requests.length == 1) {
              online = afterArrival;
              throw const SocketException('Lost arrival response');
            }
            if (requests.length == 3) {
              online = detail(
                taskVersion,
                acknowledgedRemarks,
                taskRecorded: true,
              );
              throw const SocketException('Lost task response');
            }
          }
          return http.Response(jsonEncode(online), 200);
        },
      );
      await session.signIn('fixture@example.test', 'fixture');
      final queue = outbox(session);
      const draft = OperationDraftUpdate('flight-draft', null);
      await queue.enqueue(
        id: 'ordinary-work',
        label: 'Flight work',
        method: 'PUT',
        path: path,
        flightId: 'one',
        ifMatch: createVersion,
        batchIsFlight: true,
        body: firstSave,
        actualsReviewBase: arrivalBase(createVersion, originalRemarks),
        draft: draft,
      );
      await queue.synchronize();
      final firstAttempt = (await queue.pendingBatchFor('ordinary-work'))!;
      await queue.updatePendingBatch(
        firstAttempt.entry.id,
        expectedRevision: firstAttempt.entry.batchRevision,
        desired: {...firstSave, ...firstWork},
        draft: draft,
        recordReviewBase: queue.captureRecordReviewBase(
          detail(createVersion, originalRemarks),
          firstWork,
        ),
      );
      await queue.synchronize();
      final taskAttempt = (await queue.pendingBatchFor('ordinary-work'))!;
      expect(taskAttempt.entry.attempted, isTrue);
      expect(taskAttempt.desired, firstWork);
      expect(taskAttempt.entry.ifMatch, workVersion);

      await queue.updatePendingBatch(
        taskAttempt.entry.id,
        expectedRevision: taskAttempt.entry.batchRevision,
        desired: {...firstWork, 'arrival': newestArrival},
        draft: draft,
        actualsReviewBase: arrivalBase(workVersion, acknowledgedRemarks),
      );
      online = detail(
        onlineReversionVersion,
        originalRemarks,
        taskRecorded: true,
      );
      final restarted = outbox(session);
      await restarted.synchronize();

      expect(requests, hasLength(4));
      expect(requests[1].body, requests[0].body);
      expect(requests[3].body, requests[2].body);
      final review = (await restarted.entries()).single;
      expect(review.state, QueuedOperationState.review);
      expect(review.ifMatch, onlineReversionVersion);
      expect(await restarted.bodyFor(review.id), {'arrival': newestArrival});
    },
  );

  test(
    'a cleared Non-Flight tool category survives earlier task replay',
    () async {
      const tool = {
        'id': 'borrowed-tool',
        'resourceId': 'resource',
        'quantity': 2,
        'notes': null,
        'startUtc': null,
        'endUtc': null,
      };
      final detail = {
        ...batchDetail(flight: false),
        'tools': [tool],
        'materials': [],
      };
      final applied = {
        ...detail,
        'rowVersion': workVersion,
        'nonFlightWorkOrderSubmittedAtUtc': recordedStart,
      };
      final requests = <http.Request>[];
      final session = createSession(
        handle: (request) async {
          if (request.method == 'GET') {
            return http.Response(jsonEncode(applied), 200);
          }
          requests.add(request);
          if (requests.length == 1) {
            throw const SocketException('Lost response');
          }
          return http.Response(
            jsonEncode({...applied, if (requests.length > 2) 'tools': []}),
            200,
          );
        },
      );
      await session.signIn('fixture@example.test', 'fixture');
      final queue = outbox(session);
      await savePendingBatch(queue, detail, firstWork);
      await queue.synchronize();
      const changed = {...firstWork, 'tools': <Map<String, dynamic>>[]};
      await queue.updatePendingBatch(
        'ordinary-work',
        expectedRevision: 0,
        desired: changed,
        draft: const OperationDraftUpdate('flight-draft', null),
        recordReviewBase: queue.captureRecordReviewBase(detail, changed),
      );
      await queue.synchronize();
      expect(requests, hasLength(3));
      expect(requests[0].body, requests[1].body);
      expect(requests.last.headers['if-match'], '"$workVersion"');
      expect(jsonDecode(requests.last.body), {'tools': []});
      expect(await queue.entries(), isEmpty);
    },
  );

  test(
    'partial details and old saved requests do not assert a record base',
    () async {
      final session = createSession();
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      expect(
        queue.captureRecordReviewBase(
          {...recordedFlight}
            ..remove('services')
            ..remove('tasks'),
          savedRecords,
        ),
        isNull,
      );
      final partial = queue.captureRecordReviewBase({
        ...recordedFlight,
        'tasks': [
          recordedTask,
          {'id': 'TASK-ROW'},
        ],
      }, savedRecords);
      expect(partial, contains('serviceChanges'));
      expect(partial, isNot(contains('taskChanges')));
      await queue.enqueue(
        id: 'legacy-record-save',
        label: 'Legacy record Save',
        method: 'PUT',
        path: path,
        flightId: 'one',
        ifMatch: '"$createVersion"',
        body: savedRecords,
      );
      final reopened = outbox(session);
      final legacy = (await reopened.entries()).single;
      expect(legacy.recordReviewBase, isNull);
      expect(await reopened.bodyFor(legacy.id), savedRecords);
    },
  );

  test(
    'direct resource review retains the original station and employee',
    () async {
      final session = createSession(
        handle: (_) async => http.Response('', 412),
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      const change = {'tools': <Map<String, dynamic>>[]};
      final flight = {...recordedFlight, 'isFlight': false};
      final base = queue.captureRecordReviewBase(flight, change)!;
      await queue.enqueue(
        id: 'saved-resources',
        label: 'Tools',
        method: 'PUT',
        path: path,
        flightId: 'one',
        ifMatch: '"$createVersion"',
        body: change,
        recordReviewBase: base,
      );
      await queue.synchronize();
      final reopened = outbox(session);
      final rejected = (await reopened.entries()).single;
      expect(rejected.state, QueuedOperationState.review);
      expect(rejected.recordReviewBase, {
        'flightId': 'one',
        'stationId': 'station',
        'staffMemberId': 'employee',
        'rowVersion': createVersion,
      });
      await expectLater(
        reopened.enqueue(
          id: 'different-employee',
          label: 'Tools',
          method: 'PUT',
          path: path,
          flightId: 'one',
          ifMatch: '"$createVersion"',
          body: change,
          recordReviewBase: {...base, 'staffMemberId': 'another employee'},
          replacesReviewedId: rejected.id,
          reviewedRecords: true,
        ),
        throwsA(isA<OperationsException>()),
      );
      expect((await reopened.entries()).single.id, rejected.id);
    },
  );

  Future<void> stageExistingPlanning(
    OperationsQueue queue, {
    String id = 'existing-plan',
    Map<String, Object?>? work = firstWork,
    Map<String, Object?> baselineFields = const {},
    String station = 'station',
  }) => queue.enqueue(
    id: id,
    label: 'AD456 · Planning details',
    method: 'PUT',
    path: correctionPath,
    flightId: 'one',
    ifMatch: '"$createVersion"',
    expectedStationId: station,
    body: amendment,
    adHocPlanningBaseline:
        jsonDecode(receipt(baselineFields).body) as Map<String, dynamic>,
    adHocWork: work,
    draft: const OperationDraftUpdate('draft', {'task': 'unstarted'}),
  );

  test('existing planning and first work replay both exact attempts', () async {
    const batchVersion = 'AAAAAAAAAAM=';
    final planningWrites = <(String?, String)>[];
    final workWrites = <(String?, String)>[];
    final planned = {...amendment, 'rowVersion': workVersion};
    var staff = 'staff';
    var wrongReceiptActor = true;
    Future<http.Response> respond(http.Request request) async {
      final requestPath = request.url.path;
      if (requestPath.endsWith('/adhoc/context')) {
        return contextResponse(staff: staff);
      }
      if (requestPath == detailPath) {
        return planningWrites.isEmpty ? receipt() : receipt(planned);
      }
      final write = (request.headers['if-match'], request.body);
      if (requestPath == correctionPath) {
        planningWrites.add(write);
        if (planningWrites.length == 1) return http.Response('', 503);
        return receipt({
          ...planned,
          if (wrongReceiptActor) 'currentStaffMemberId': 'different-staff',
        });
      }
      expect(requestPath, path);
      workWrites.add(write);
      if (workWrites.length == 1) return http.Response('', 503);
      return receipt({
        ...planned,
        'canEditFlightDetails': false,
        'rowVersion': batchVersion,
      });
    }

    final session = createSession(handle: respond);
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await stageExistingPlanning(queue);
    final staged = (await queue.entries()).single;
    expect(staged.isExistingAdHocPlanning, isTrue);
    expect(await queue.creationBodyFor(staged.id), {
      'customerId': 'CUSTOMER',
      'flightNumber': 'AD123',
      'scheduledArrivalUtc': '2026-12-10T15:00:00.1234567+00:00',
      'scheduledDepartureUtc': '2026-12-10T16:00:00.000Z',
      'isFlight': true,
    });
    expect((await queue.pendingAdHocFor(staged.id))?.planning, amendment);
    await expectLater(
      stageExistingPlanning(queue, id: 'duplicate'),
      throwsA(isA<OperationsException>()),
    );
    await queue.synchronize();
    expect(workWrites, isEmpty);
    expect((await queue.entries()).single.canDiscard, isFalse);
    await expectLater(
      queue.discardAdHocPlanning(
        staged.id,
        expectedRevision: staged.adHocRevision,
      ),
      throwsA(isA<OperationsException>()),
    );

    final restoredSession = createSession(handle: respond);
    await restoredSession.restore();
    final restored = outbox(restoredSession);
    staff = 'another-employee';
    await restored.synchronize();
    expect(planningWrites, hasLength(1));
    expect((await restored.entries()).single.canDiscard, isFalse);
    staff = 'staff';
    await restored.synchronize();
    expect(planningWrites, hasLength(2));
    expect(workWrites, isEmpty);
    expect((await restored.entries()).single.canDiscard, isFalse);
    wrongReceiptActor = false;
    await restored.synchronize();
    expect(planningWrites, [
      for (var attempt = 0; attempt < 3; attempt++)
        ('"$createVersion"', jsonEncode(amendment)),
    ]);
    expect(workWrites, [('"$workVersion"', jsonEncode(firstWork))]);
    final promoted = (await restored.entries()).single;
    expect(promoted.id, staged.id);
    expect(promoted.path, path);
    expect(promoted.isExistingAdHocPlanning, isFalse);
    expect(promoted.canDiscard, isFalse);
    expect(promoted.createdAt, staged.createdAt);
    expect(await restored.bodyFor(staged.id), firstWork);
    await expectLater(
      restored.discardAdHocPlanning(
        staged.id,
        expectedRevision: staged.adHocRevision,
      ),
      throwsA(isA<OperationsException>()),
    );

    final reopened = outbox(restoredSession);
    await reopened.synchronize();
    expect(workWrites, [workWrites.first, workWrites.first]);
    expect(await reopened.entries(), isEmpty);
    expect(await reopened.savedDraft('draft'), {'task': 'unstarted'});
  });

  for (final rejectsPlanning in [false, true]) {
    test(
      'discarding ${rejectsPlanning ? 'rejected' : 'unsent'} existing planning retains first work at its original version',
      () async {
        var planningCalls = 0;
        var newerFlight = false;
        final work = <(String?, String)>[];
        final session = createSession(
          handle: (request) async {
            final requestPath = request.url.path;
            if (requestPath.endsWith('/adhoc/context')) {
              return contextResponse();
            }
            if (requestPath == detailPath) {
              return receipt({if (newerFlight) 'rowVersion': workVersion});
            }
            if (requestPath == correctionPath) {
              planningCalls++;
              return http.Response('', 412);
            }
            expect(requestPath, path);
            work.add((request.headers['if-match'], request.body));
            return receipt({'rowVersion': workVersion});
          },
        );
        await session.signIn('employee@example.test', 'fixture');
        final queue = outbox(session);
        await stageExistingPlanning(queue);
        if (rejectsPlanning) await queue.synchronize();
        final staged = (await queue.entries()).single;
        expect(staged.canDiscard, isTrue);
        expect(staged.isGroupedAdHocPlanningReview, rejectsPlanning);
        expect(await queue.adHocWorkBodyFor(staged.id), firstWork);
        await expectLater(
          queue.discardAdHocPlanning(
            staged.id,
            expectedRevision: staged.adHocRevision + 1,
          ),
          throwsA(isA<OperationsException>()),
        );
        expect((await queue.entries()).single.path, correctionPath);
        await queue.discardAdHocPlanning(
          staged.id,
          expectedRevision: staged.adHocRevision,
        );
        expect(work, isEmpty);

        final reopened = outbox(session);
        final retained = (await reopened.entries()).single;
        expect(retained.path, path);
        expect(retained.ifMatch, createVersion);
        expect(retained.canEditPendingBatch, isTrue);
        expect(retained.recordReviewBase?['taskChanges'], {
          'stable-task': null,
        });
        expect(await reopened.savedDraft('draft'), {'task': 'unstarted'});
        newerFlight = rejectsPlanning;
        await reopened.synchronize();
        expect(planningCalls, rejectsPlanning ? 1 : 0);
        if (rejectsPlanning) {
          expect(work, isEmpty);
          final review = (await reopened.entries()).single;
          expect(review.state, QueuedOperationState.review);
          expect(review.attempted, isFalse);
          expect(await reopened.bodyFor(review.id), firstWork);
        } else {
          expect(work, [('"$createVersion"', jsonEncode(firstWork))]);
          expect(await reopened.entries(), isEmpty);
        }
      },
    );
  }

  test('existing planning conflicts require explicit reviewed version before first work', () async {
    const reviewedVersion = 'AAAAAAAAAAM=';
    const acknowledgedVersion = 'AAAAAAAAAAQ=';
    final planningWrites = <String?>[];
    final batchWrites = <String?>[];
    var detail = <String, Object?>{};
    final session = createSession(
      handle: (request) async {
        final requestPath = request.url.path;
        if (requestPath.endsWith('/adhoc/context')) return contextResponse();
        if (requestPath == detailPath) return receipt(detail);
        if (requestPath == correctionPath) {
          planningWrites.add(request.headers['if-match']);
          expect(request.body, jsonEncode(amendment));
          if (planningWrites.length == 1) {
            detail = {'rowVersion': reviewedVersion, 'flightNumber': 'LATEST'};
            return http.Response('', 412);
          }
          detail = {...amendment, 'rowVersion': acknowledgedVersion};
          return receipt(detail);
        }
        expect(requestPath, path);
        batchWrites.add(request.headers['if-match']);
        expect(request.body, jsonEncode(firstWork));
        return receipt({...detail, 'rowVersion': 'AAAAAAAAAAU='});
      },
    );
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await stageExistingPlanning(queue);
    await queue.synchronize();
    final held = (await queue.entries()).single;
    expect(held.isGroupedAdHocPlanningReview, isTrue);
    expect(planningWrites, ['"$createVersion"']);
    expect(batchWrites, isEmpty);
    final current = await queue.readAdHocPlanningReview(
      held.id,
      expectedRevision: held.adHocRevision,
    );
    expect(current?.detail['rowVersion'], reviewedVersion);
    expect(current?.canKeepSavedPlanning, isTrue);
    await expectLater(
      queue.resumeReviewedAdHocAmendment(
        held.id,
        expectedRevision: held.adHocRevision,
        expectedRowVersion: createVersion,
      ),
      throwsA(isA<OperationsException>()),
    );
    await queue.resumeReviewedAdHocAmendment(
      held.id,
      expectedRevision: held.adHocRevision,
      expectedRowVersion: reviewedVersion,
    );
    await queue.synchronize();
    expect(planningWrites, ['"$createVersion"', '"$reviewedVersion"']);
    expect(batchWrites, ['"$acknowledgedVersion"']);
    expect(await queue.entries(), isEmpty);
  });

  for (final alreadyRecorded in [false, true]) {
    test(
      'field review ${alreadyRecorded ? 'releases work without a planning write' : 'replays the selected plan and preserves first work'}',
      () async {
        const reviewedVersion = 'AAAAAAAAAAM=';
        const savedVersion = 'AAAAAAAAAAQ=';
        const latestDeparture = '2026-12-10T17:30:00Z';
        final plannedWrites = <(String?, String)>[];
        final workWrites = <(String?, String)>[];
        var detail = <String, Object?>{};
        final session = createSession(
          handle: (request) async {
            final requestPath = request.url.path;
            if (requestPath.endsWith('/adhoc/context')) {
              return contextResponse();
            }
            if (requestPath == detailPath) return receipt(detail);
            final write = (request.headers['if-match'], request.body);
            if (requestPath == correctionPath) {
              plannedWrites.add(write);
              if (plannedWrites.length == 1) {
                detail = {
                  'rowVersion': reviewedVersion,
                  'flightNumber': 'LATEST',
                  'scheduledDepartureUtc': latestDeparture,
                  if (alreadyRecorded) 'customerId': 'revised-customer',
                };
                return http.Response('', 412);
              }
              if (plannedWrites.length == 2) {
                detail = {
                  ...jsonDecode(request.body) as Map<String, dynamic>,
                  'rowVersion': savedVersion,
                };
                throw const SocketException(
                  'Lost response for reviewed planning',
                );
              }
              return receipt(detail);
            }
            expect(requestPath, path);
            workWrites.add(write);
            return receipt({...detail, 'rowVersion': 'AAAAAAAAAAU='});
          },
        );
        await session.signIn('employee@example.test', 'fixture');
        final queue = outbox(session);
        await stageExistingPlanning(queue);
        await queue.synchronize();
        final held = (await queue.entries()).single;
        expect(held.isGroupedAdHocPlanningReview, isTrue);
        final read = (await queue.readAdHocPlanningReview(
          held.id,
          expectedRevision: held.adHocRevision,
        ))!;
        final fields = read.comparison!.fields;
        expect(fields[AdHocPlanningField.flightNumber]!.useSaved, isNull);
        expect(
          fields[AdHocPlanningField.scheduledDepartureUtc]!.useSaved,
          isFalse,
        );
        expect(
          fields[AdHocPlanningField.customerId]!.useSaved,
          !alreadyRecorded,
        );
        await expectLater(
          queue.resumeReviewedAdHocAmendment(
            held.id,
            expectedRevision: held.adHocRevision,
            expectedRowVersion: reviewedVersion,
            planningChoices: const {},
          ),
          throwsA(isA<OperationsException>()),
        );
        expect((await queue.entries()).single.id, held.id);
        expect(plannedWrites.single, (
          '"$createVersion"',
          jsonEncode(amendment),
        ));
        expect(workWrites, isEmpty);

        await queue.resumeReviewedAdHocAmendment(
          held.id,
          expectedRevision: held.adHocRevision,
          expectedRowVersion: reviewedVersion,
          planningChoices: const {AdHocPlanningField.flightNumber: false},
        );
        final reopened = outbox(session);
        expect((await reopened.entries()).single.id, held.id);
        expect(await reopened.savedDraft('draft'), {'task': 'unstarted'});
        await reopened.synchronize();
        if (alreadyRecorded) {
          expect(plannedWrites, hasLength(1));
          expect(workWrites, [('"$reviewedVersion"', jsonEncode(firstWork))]);
        } else {
          expect(plannedWrites, hasLength(2));
          expect(workWrites, isEmpty);
          expect(jsonDecode(plannedWrites.last.$2), {
            ...amendment,
            'flightNumber': 'LATEST',
            'scheduledArrivalUtc': '2026-12-10T15:00:00.1234567+00:00',
            'scheduledDepartureUtc': latestDeparture,
          });
          await outbox(session).synchronize();
          expect(plannedWrites, [
            plannedWrites.first,
            plannedWrites[1],
            plannedWrites[1],
          ]);
          expect(workWrites, [('"$savedVersion"', jsonEncode(firstWork))]);
        }
        expect(await reopened.entries(), isEmpty);
      },
    );
  }

  test('a crossed schedule offers both date fields and rejects an invalid combined choice', () {
    const arrival = AdHocPlanningField.scheduledArrivalUtc;
    const departure = AdHocPlanningField.scheduledDepartureUtc;
    final review = AdHocPlanningComparison.fromPlans(
      original: planning,
      saved: {...planning, 'scheduledArrivalUtc': '2026-12-10T15:45:00Z'},
      recorded: {...planning, 'scheduledDepartureUtc': '2026-12-10T15:30:00Z'},
      work: firstWork,
    )!;
    expect(review.scheduleNeedsChoices, isTrue);
    expect(review.resolve({}), isNull);
    expect(
      review.validate(review.resolve({arrival: true, departure: false})!),
      'STD cannot precede STA.',
    );
    expect(
      review.validate(review.resolve({arrival: false, departure: false})!),
      isNull,
    );
    expect(
      review.validate(review.resolve({arrival: true, departure: true})!),
      isNull,
    );
  });

  for (final registrationChanged in [false, true]) {
    test(
      'discarding a materialized scratch amendment ${registrationChanged ? 'holds' : 'releases'} retained first work',
      () async {
        final creationWrites = <(String?, String)>[];
        final correctionWrites = <(String?, String)>[];
        final workWrites = <(String?, String)>[];
        final registration = {
          if (registrationChanged) 'flightNumber': 'LATEST',
        };
        final session = createSession(
          handle: (request) async {
            final requestPath = request.url.path;
            if (requestPath.endsWith('/adhoc/context')) {
              return contextResponse();
            }
            if (requestPath == detailPath) return receipt(registration);
            final write = (request.headers['if-match'], request.body);
            if (requestPath == creationPath) {
              creationWrites.add(write);
              return creationWrites.length == 1
                  ? http.Response('', 503)
                  : receipt(registration);
            }
            if (requestPath == correctionPath) {
              correctionWrites.add(write);
              return http.Response('', 412);
            }
            expect(requestPath, path);
            workWrites.add(write);
            return receipt({'rowVersion': workVersion});
          },
        );
        await session.signIn('employee@example.test', 'fixture');
        final queue = outbox(session);
        await enqueueCreation(queue, work: null);
        await queue.synchronize();
        final initial = (await queue.entries()).single;
        expect(initial.attempted, isTrue);
        await queue.updatePendingAdHoc(
          initial.id,
          expectedRevision: initial.adHocRevision,
          planning: amendment,
          adHocWork: firstWork,
          draft: const OperationDraftUpdate('draft', {'task': 'unstarted'}),
        );
        await queue.synchronize();
        expect(creationWrites, [creationWrites.first, creationWrites.first]);
        expect(correctionWrites, [
          if (!registrationChanged) ('"$createVersion"', jsonEncode(amendment)),
        ]);
        expect(workWrites, isEmpty);
        final materialized = (await queue.entries()).single;
        expect(materialized.adHocAmendmentMaterialized, isTrue);
        expect(materialized.isExistingAdHocPlanning, isFalse);
        expect(materialized.state, QueuedOperationState.review);
        await expectLater(
          queue.discard(materialized.id),
          throwsA(isA<OperationsException>()),
        );
        await queue.discardAdHocPlanning(
          materialized.id,
          expectedRevision: materialized.adHocRevision,
        );

        final reopened = outbox(session);
        final retained = (await reopened.entries()).single;
        expect(retained.path, path);
        expect(retained.ifMatch, createVersion);
        expect(
          retained.state,
          registrationChanged
              ? QueuedOperationState.review
              : QueuedOperationState.pending,
        );
        expect(await reopened.bodyFor(retained.id), firstWork);
        expect(await reopened.savedDraft('draft'), {'task': 'unstarted'});
        await reopened.synchronize();
        if (registrationChanged) {
          expect(workWrites, isEmpty);
          expect((await reopened.entries()).single.id, retained.id);
        } else {
          expect(workWrites, [('"$createVersion"', jsonEncode(firstWork))]);
          expect(await reopened.entries(), isEmpty);
        }
      },
    );
  }

  Future<QueuedOperation> stageGroupedPlanningReview(
    OperationsQueue queue,
  ) async {
    await enqueueCreation(queue, work: null);
    await queue.synchronize();
    final initial = (await queue.entries()).single;
    expect(initial.attempted, isTrue);
    await queue.updatePendingAdHoc(
      initial.id,
      expectedRevision: initial.adHocRevision,
      planning: amendment,
      adHocWork: firstWork,
      draft: const OperationDraftUpdate('draft', {'reserved': 'offline'}),
    );
    await queue.synchronize();
    final review = (await queue.entries()).single;
    expect(review.isGroupedAdHocPlanningReview, isTrue);
    return review;
  }

  test('explicit planning review rebases the same correction and keeps exact first work', () async {
    const reviewedVersion = 'AAAAAAAAAAM=';
    const correctedVersion = 'AAAAAAAAAAQ=';
    var createCalls = 0;
    final corrections = <(String?, String)>[];
    final batches = <(String?, String)>[];
    const recorded = {'rowVersion': reviewedVersion, 'flightNumber': 'CURRENT'};
    const corrected = {
      'rowVersion': correctedVersion,
      'customerId': 'revised-customer',
      'flightNumber': 'AD456',
    };
    Future<http.Response> respond(http.Request request) async {
      final url = request.url.path;
      if (url.endsWith('/adhoc/context')) return contextResponse();
      if (url == creationPath) {
        expect(request.body, jsonEncode(planning));
        return ++createCalls == 1 ? http.Response('', 503) : receipt();
      }
      if (url == detailPath) {
        return switch (corrections.length) {
          0 => receipt(),
          1 || 2 => receipt(recorded),
          _ => receipt(corrected),
        };
      }
      final write = (request.headers['if-match'], request.body);
      if (url == correctionPath) {
        corrections.add(write);
        return switch (corrections.length) {
          1 => http.Response('', 412),
          2 => http.Response('', 503),
          _ => receipt(corrected),
        };
      }
      expect(url, path);
      batches.add(write);
      return receipt({...corrected, 'rowVersion': 'AAAAAAAAAAU='});
    }

    final session = createSession(handle: respond);
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    final entry = await stageGroupedPlanningReview(queue);
    expect(entry.attempted, isTrue);
    expect(entry.state, QueuedOperationState.review);
    final review = await queue.readAdHocPlanningReview(
      entry.id,
      expectedRevision: entry.adHocRevision,
    );
    expect(review?.detail, containsPair('flightNumber', 'CURRENT'));
    expect(review?.canKeepSavedPlanning, isTrue);
    await queue.resumeReviewedAdHocAmendment(
      entry.id,
      expectedRevision: entry.adHocRevision,
      expectedRowVersion: reviewedVersion,
    );
    final resumed = (await queue.pendingAdHocFor(entry.id))!;
    expect(resumed.entry.id, entry.id);
    expect(resumed.entry.flightId, entry.flightId);
    expect(resumed.entry.attempted, isFalse);
    expect(resumed.acknowledgment, containsPair('rowVersion', reviewedVersion));
    expect(await queue.creationBodyFor(entry.id), planning);
    expect(resumed.planning, amendment);
    expect(resumed.work, firstWork);
    expect(resumed.draft, {'reserved': 'offline'});

    final restart = outbox(session);
    await restart.synchronize();
    final uncertain = (await restart.entries()).single;
    expect(uncertain.attempted, isTrue);
    expect(uncertain.state, QueuedOperationState.pending);
    expect(
      await restart.readAdHocPlanningReview(
        uncertain.id,
        expectedRevision: uncertain.adHocRevision,
      ),
      isNull,
    );
    await expectLater(
      restart.resumeReviewedAdHocAmendment(
        uncertain.id,
        expectedRevision: uncertain.adHocRevision,
        expectedRowVersion: reviewedVersion,
      ),
      throwsA(isA<OperationsException>()),
    );
    await outbox(session).synchronize();
    expect(await queue.entries(), isEmpty);
    expect(corrections, [
      ('"$createVersion"', jsonEncode(amendment)),
      ...List.filled(2, ('"$reviewedVersion"', jsonEncode(amendment))),
    ]);
    expect(batches, [('"$correctedVersion"', jsonEncode(firstWork))]);
    expect(await queue.savedDraft('draft'), {'reserved': 'offline'});
  });

  test(
    'an already-matching reviewed plan only releases eligible first work',
    () async {
      const reviewedVersion = 'AAAAAAAAAAM=';
      var createCalls = 0;
      final writes = <(String, String?, String)>[];
      var live = <String, Object?>{
        'rowVersion': workVersion,
        'flightNumber': 'UNEXPECTED',
      };
      final session = createSession(
        handle: (request) async {
          final url = request.url.path;
          if (url.endsWith('/adhoc/context')) return contextResponse();
          if (url == detailPath) return receipt(live);
          writes.add((url, request.headers['if-match'], request.body));
          if (url == creationPath) {
            return ++createCalls == 1 ? http.Response('', 503) : receipt(live);
          }
          return receipt({...live, 'rowVersion': 'AAAAAAAAAAQ='});
        },
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      final entry = await stageGroupedPlanningReview(queue);
      const desired = {
        'rowVersion': reviewedVersion,
        'customerId': 'revised-customer',
        'flightNumber': 'AD456',
      };

      for (final blocker in [
        {'canSaveTasks': false},
        {
          'tasks': [
            {'id': 'recorded'},
          ],
        },
        {'canEditFlightDetails': false},
      ]) {
        live = {...desired, ...blocker};
        final blocked = await queue.readAdHocPlanningReview(
          entry.id,
          expectedRevision: entry.adHocRevision,
        );
        expect(blocked?.alreadyCurrent, isTrue);
        expect(blocked?.canKeepSavedPlanning, isFalse);
        await expectLater(
          queue.resumeReviewedAdHocAmendment(
            entry.id,
            expectedRevision: entry.adHocRevision,
            expectedRowVersion: reviewedVersion,
          ),
          throwsA(isA<OperationsException>()),
        );
        expect(await queue.adHocWorkBodyFor(entry.id), firstWork);
      }

      live = desired;
      expect(
        (await queue.readAdHocPlanningReview(
          entry.id,
          expectedRevision: entry.adHocRevision,
        ))?.canKeepSavedPlanning,
        isTrue,
      );
      await queue.resumeReviewedAdHocAmendment(
        entry.id,
        expectedRevision: entry.adHocRevision,
        expectedRowVersion: reviewedVersion,
      );
      final ready = (await queue.pendingAdHocFor(entry.id))!;
      expect(ready.entry.path, path);
      expect(ready.acknowledgment, containsPair('rowVersion', reviewedVersion));
      final published = outbox(session);
      await published.synchronize();
      expect(writes, [
        ...List.filled(2, (creationPath, null, jsonEncode(planning))),
        (path, '"$reviewedVersion"', jsonEncode(firstWork)),
      ]);
      expect(await queue.entries(), isEmpty);
    },
  );

  test('a repeated planning review rejects stale or incomplete updates without changing its saved base', () async {
    const initialReviewVersion = 'AAAAAAAAAAM=';
    const nextReviewVersion = 'AAAAAAAAAAQ=';
    var createCalls = 0;
    final corrections = <String?>[];
    var live = <String, Object?>{
      'rowVersion': initialReviewVersion,
      'flightNumber': 'CURRENT',
    };
    final session = createSession(
      handle: (request) async {
        final url = request.url.path;
        if (url.endsWith('/adhoc/context')) return contextResponse();
        if (url == creationPath) {
          return ++createCalls == 1 ? http.Response('', 503) : receipt();
        }
        if (url == detailPath) return receipt(live);
        expect(url, correctionPath);
        corrections.add(request.headers['if-match']);
        return http.Response('', 409);
      },
    );
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    final entry = await stageGroupedPlanningReview(queue);
    await queue.resumeReviewedAdHocAmendment(
      entry.id,
      expectedRevision: entry.adHocRevision,
      expectedRowVersion: initialReviewVersion,
    );
    await queue.synchronize();
    final rejected = (await queue.entries()).single;
    expect(rejected.isGroupedAdHocPlanningReview, isTrue);

    const next = {'rowVersion': nextReviewVersion, 'flightNumber': 'NEXT'};
    for (final invalid in [
      {'id': 'wrong'},
      {'stationId': 'wrong'},
      {'createdByUserId': 'wrong'},
      {'currentStaffMemberId': 'wrong'},
      {'isFlight': false},
      {'rowVersion': 'not-a-canonical-version'},
    ]) {
      live = {...next, ...invalid};
      expect(
        await queue.readAdHocPlanningReview(
          rejected.id,
          expectedRevision: rejected.adHocRevision,
        ),
        isNull,
      );
    }
    live = next;
    await expectLater(
      queue.resumeReviewedAdHocAmendment(
        rejected.id,
        expectedRevision: rejected.adHocRevision,
        expectedRowVersion: initialReviewVersion,
      ),
      throwsA(isA<OperationsException>()),
    );
    await expectLater(
      queue.resumeReviewedAdHocAmendment(
        rejected.id,
        expectedRevision: entry.adHocRevision,
        expectedRowVersion: nextReviewVersion,
      ),
      throwsA(isA<OperationsException>()),
    );

    final directory = await queue.api.queueDirectory();
    final obstruction = await Directory('${directory.path}/changes.json.tmp')
        .create();
    await expectLater(
      queue.resumeReviewedAdHocAmendment(
        rejected.id,
        expectedRevision: rejected.adHocRevision,
        expectedRowVersion: nextReviewVersion,
      ),
      throwsA(isA<FileSystemException>()),
    );
    await obstruction.delete();

    final recovered = outbox(session);
    expect(
      await recovered.adHocAcknowledgmentFor(entry.id),
      containsPair('rowVersion', initialReviewVersion),
    );
    expect(await recovered.creationBodyFor(entry.id), planning);
    final saved = (await recovered.pendingAdHocFor(
      entry.id,
      forEditing: false,
    ))!;
    expect(saved.entry.adHocRevision, rejected.adHocRevision);
    expect(saved.planning, amendment);
    expect(saved.work, firstWork);
    expect(await recovered.savedDraft('draft'), {'reserved': 'offline'});
    expect(corrections, ['"$initialReviewVersion"']);
  });

  test(
    'an amended planning-only create replays each frozen request after restart',
    () async {
      final creates = <(String?, String)>[];
      final corrections = <(String?, String)>[];
      var freshReads = 0;
      Future<http.Response> respond(http.Request request) async {
        final url = request.url.path;
        final write = (request.headers['if-match'], request.body);
        if (url.endsWith('/adhoc/context')) return contextResponse();
        if (url == detailPath) {
          freshReads++;
          return receipt();
        }
        if (url == creationPath) {
          creates.add(write);
          return creates.length == 1 ? http.Response('', 503) : receipt();
        }
        expect(url, correctionPath);
        corrections.add(write);
        return corrections.length == 1
            ? http.Response('', 503)
            : receipt({
                'rowVersion': workVersion,
                'customerId': 'revised-customer',
                'flightNumber': 'AD456',
                'canEditFlightDetails': false,
                'services': [
                  {'id': 'subsequent-work'},
                ],
              });
      }

      final session = createSession(handle: respond);
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await enqueueCreation(
        queue,
        work: null,
        draft: const OperationDraftUpdate('draft', {'unstarted': true}),
      );
      await queue.synchronize();
      final initial = (await queue.pendingAdHocFor('creation'))!;
      expect(initial.entry.canEditAdHocPlanning, isTrue);
      expect(initial.entry.attempted, isTrue);
      await queue.updatePendingAdHoc(
        'creation',
        expectedRevision: initial.entry.adHocRevision,
        planning: amendment,
        draft: const OperationDraftUpdate('draft', {'unstarted': 'saved once'}),
      );
      final restored = createSession(handle: respond);
      await restored.restore();
      final recovered = outbox(restored);
      expect(
        (await recovered.pendingAdHocFor('creation'))?.planning,
        amendment,
      );
      expect(await recovered.creationBodyFor('creation'), planning);
      expect(await recovered.savedDraft('draft'), {'unstarted': 'saved once'});
      await recovered.synchronize();
      final pending = (await recovered.entries()).single;
      expect(pending.path, correctionPath);
      expect(pending.id, initial.entry.id);
      expect(pending.flightId, initial.entry.flightId);
      expect(pending.attempted, isTrue);
      expect(pending.canDiscard, isFalse);
      expect(await recovered.creationBodyFor(pending.id), planning);
      expect(await recovered.bodyFor(pending.id), amendment);
      final editing = (await recovered.pendingAdHocFor(pending.id))!;
      expect(editing.entry.canEditAdHocPlanning, isFalse);
      expect(editing.entry.canEditAdHocWork, isTrue);
      await expectLater(
        recovered.updatePendingAdHoc(
          pending.id,
          expectedRevision: pending.adHocRevision,
          planning: planning,
        ),
        throwsA(isA<OperationsException>()),
      );

      await outbox(restored).synchronize();
      expect(await recovered.entries(), isEmpty);
      expect(creates, List.filled(2, (null, jsonEncode(planning))));
      expect(
        corrections,
        List.filled(2, ('"$createVersion"', jsonEncode(amendment))),
      );
      expect(freshReads, 1);
      expect(await recovered.savedDraft('draft'), {'unstarted': 'saved once'});
    },
  );

  test(
    'amendment and first work replay all three frozen steps after restart',
    () async {
      final writes = <(String, String?, String)>[];
      final calls = <String, int>{};
      final comparisons = <String>[];
      const desiredDetail = {
        'customerId': 'revised-customer',
        'flightNumber': 'AD456',
        'rowVersion': workVersion,
      };
      Future<http.Response> respond(http.Request request) async {
        final url = request.url.path;
        if (url.endsWith('/adhoc/context')) return contextResponse();
        if (url == detailPath) {
          final afterCorrection = (calls[correctionPath] ?? 0) == 2;
          comparisons.add(afterCorrection ? workVersion : createVersion);
          return afterCorrection ? receipt(desiredDetail) : receipt();
        }
        writes.add((url, request.headers['if-match'], request.body));
        final count = calls.update(
          url,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
        if (count == 1) return http.Response('', 503);
        return switch (url) {
          creationPath => receipt(),
          correctionPath => receipt(desiredDetail),
          path => receipt({
            ...desiredDetail,
            'rowVersion': 'AAAAAAAAAAM=',
            'tasks': [
              {'id': 'stable-task'},
            ],
          }),
          _ => throw StateError('Unexpected write'),
        };
      }

      final session = createSession(handle: respond);
      await session.signIn('employee@example.test', 'fixture');
      final initialQueue = outbox(session);
      await enqueueCreation(initialQueue, work: null);
      await initialQueue.synchronize();
      await initialQueue.updatePendingAdHoc(
        'creation',
        expectedRevision: 0,
        planning: amendment,
        adHocWork: firstWork,
        draft: const OperationDraftUpdate('draft', {'unstarted': 'keep'}),
      );
      final revised = (await initialQueue.pendingAdHocFor('creation'))!;
      expect(revised.entry.canEditAdHocPlanning, isFalse);
      expect(revised.planning, amendment);
      expect(revised.work, firstWork);
      expect(await initialQueue.creationBodyFor('creation'), planning);

      final restoredSession = createSession(handle: respond);
      await restoredSession.restore();
      final correction = outbox(restoredSession);
      await correction.synchronize();
      final frozenCorrection = (await correction.pendingAdHocFor('creation'))!;
      expect(frozenCorrection.entry.path, correctionPath);
      expect(frozenCorrection.acknowledgment?['rowVersion'], createVersion);
      expect(
        frozenCorrection.entry.adHocRevision,
        greaterThan(revised.entry.adHocRevision),
      );

      await expectLater(
        correction.updatePendingAdHoc(
          'creation',
          expectedRevision: revised.entry.adHocRevision,
          adHocWork: changedWork,
        ),
        throwsA(isA<OperationsException>()),
      );
      await correction.updatePendingAdHoc(
        'creation',
        expectedRevision: frozenCorrection.entry.adHocRevision,
        adHocWork: changedWork,
      );
      final working = outbox(restoredSession);
      await working.synchronize();
      final frozenWork = (await working.entries()).single;
      expect(frozenWork.id, 'creation');
      expect(frozenWork.path, path);
      expect(frozenWork.attempted, isTrue);
      expect(frozenWork.adHocAmendmentPending, isFalse);
      expect(
        await working.adHocAcknowledgmentFor('creation'),
        containsPair('rowVersion', workVersion),
      );
      expect(await working.creationBodyFor('creation'), planning);
      expect(await working.adHocWorkBodyFor('creation'), changedWork);
      expect(await working.savedDraft('draft'), {'unstarted': 'keep'});

      await outbox(restoredSession).synchronize();
      expect(await initialQueue.entries(), isEmpty);
      expect(await working.savedDraft('draft'), {'unstarted': 'keep'});
      expect(comparisons, [createVersion, workVersion]);
      expect(writes, [
        ...List.filled(2, (creationPath, null, jsonEncode(planning))),
        ...List.filled(2, (
          correctionPath,
          '"$createVersion"',
          jsonEncode(amendment),
        )),
        ...List.filled(2, (path, '"$workVersion"', jsonEncode(changedWork))),
      ]);
    },
  );

  for (final hasRemoteWork in [false, true]) {
    test(
      'a create replay with the amended plan ${hasRemoteWork ? 'holds work for review' : 'releases work without a correction'}',
      () async {
        final writes = <String>[];
        var createCalls = 0;
        const desiredDetail = {
          'rowVersion': workVersion,
          'customerId': 'revised-customer',
          'flightNumber': 'AD456',
        };
        final session = createSession(
          handle: (request) async {
            final url = request.url.path;
            if (url.endsWith('/adhoc/context')) return contextResponse();
            if (url == detailPath) return receipt(desiredDetail);
            writes.add(url);
            if (url == creationPath) {
              if (++createCalls == 1) return http.Response('', 503);
              return receipt({
                ...desiredDetail,
                if (hasRemoteWork) 'canEditFlightDetails': false,
                if (hasRemoteWork)
                  'tasks': [
                    {'id': 'other-task'},
                  ],
              });
            }
            expect(request.headers['if-match'], '"$workVersion"');
            return receipt(desiredDetail);
          },
        );
        await session.signIn('employee@example.test', 'fixture');
        final queue = outbox(session);
        await enqueueCreation(queue, work: null);
        await queue.synchronize();
        await queue.updatePendingAdHoc(
          'creation',
          expectedRevision: 0,
          planning: amendment,
          adHocWork: firstWork,
          draft: const OperationDraftUpdate('draft', {'unstarted': true}),
        );
        await queue.synchronize();

        expect(writes, [creationPath, creationPath, if (!hasRemoteWork) path]);
        expect(await queue.savedDraft('draft'), {'unstarted': true});
        if (!hasRemoteWork) {
          expect(await queue.entries(), isEmpty);
          return;
        }
        final recovered = (await queue.pendingAdHocFor(
          'creation',
          forEditing: false,
        ))!;
        expect(recovered.entry.state, QueuedOperationState.review);
        expect(recovered.entry.adHocPlanningPublished, isTrue);
        expect(recovered.planning, amendment);
        expect(recovered.work, firstWork);
        expect(await queue.pendingAdHocFor('creation'), isNull);
        await expectLater(
          enqueue(queue, replaces: 'creation'),
          throwsA(isA<OperationsException>()),
        );
        expect(await queue.adHocWorkBodyFor('creation'), firstWork);
      },
    );
  }

  test('interrupted correction handoff keeps the registration receipt and exact work', () async {
    var creationCalls = 0;
    final corrections = <(String?, String)>[];
    final batches = <(String?, String)>[];
    late Directory obstruction;
    const desiredDetail = {
      'rowVersion': workVersion,
      'customerId': 'revised-customer',
      'flightNumber': 'AD456',
    };
    final session = createSession(
      handle: (request) async {
        final url = request.url.path;
        if (url.endsWith('/adhoc/context')) return contextResponse();
        if (url == creationPath) {
          return ++creationCalls == 1 ? http.Response('', 503) : receipt();
        }
        if (url == detailPath) {
          return corrections.length == 2 ? receipt(desiredDetail) : receipt();
        }
        final write = (request.headers['if-match'], request.body);
        if (url == correctionPath) {
          corrections.add(write);
          if (corrections.length == 1) await obstruction.create();
          return receipt(desiredDetail);
        }
        expect(url, path);
        batches.add(write);
        return receipt(desiredDetail);
      },
    );
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await enqueueCreation(queue, work: null);
    await queue.synchronize();
    await queue.updatePendingAdHoc(
      'creation',
      expectedRevision: 0,
      planning: amendment,
      adHocWork: firstWork,
      draft: const OperationDraftUpdate('draft', {'unstarted': true}),
    );
    final directory = await queue.api.queueDirectory();
    obstruction = Directory('${directory.path}/changes.json.tmp');
    await queue.synchronize();
    expect(queue.storageError, isNotNull);
    expect(batches, isEmpty);

    final recovered = outbox(session);
    final pending = (await recovered.pendingAdHocFor('creation'))!;
    expect(pending.entry.path, correctionPath);
    expect(pending.entry.attempted, isTrue);
    expect(pending.acknowledgment?['rowVersion'], createVersion);
    expect(pending.acknowledgment?['flightNumber'], 'AD123');
    expect(pending.planning, amendment);
    expect(pending.work, firstWork);
    expect(pending.draft, {'unstarted': true});

    await obstruction.delete();
    await recovered.synchronize();
    expect(
      corrections,
      List.filled(2, ('"$createVersion"', jsonEncode(amendment))),
    );
    expect(batches, [('"$workVersion"', jsonEncode(firstWork))]);
    expect(await recovered.entries(), isEmpty);
  });

  for (final (label, overrides, live, review) in [
    (
      'already has desired planning',
      {
        'customerId': 'revised-customer',
        'flightNumber': 'AD456',
        'canEditFlightDetails': false,
      },
      <String, Object?>{},
      false,
    ),
    (
      'returns different planning',
      {'flightNumber': 'THIRD PLAN'},
      <String, Object?>{},
      true,
    ),
    (
      'returns locked planning',
      {'canEditFlightDetails': false},
      <String, Object?>{},
      true,
    ),
    (
      'fresh detail changed after ACK',
      <String, Object?>{},
      {'rowVersion': workVersion},
      true,
    ),
  ]) {
    test(
      'create receipt that $label never sends the amended planning automatically',
      () async {
        final visits = <String>[];
        final session = createSession(
          handle: (request) async {
            final url = request.url.path;
            if (url.endsWith('/adhoc/context')) return contextResponse();
            visits.add(url);
            if (url == detailPath) return receipt(live);
            if (visits.length == 1) return http.Response('', 503);
            expect(url, creationPath);
            return receipt(overrides);
          },
        );
        await session.signIn('employee@example.test', 'fixture');
        final queue = outbox(session);
        await enqueueCreation(queue, work: null);
        await queue.synchronize();
        await queue.updatePendingAdHoc(
          'creation',
          expectedRevision: 0,
          planning: amendment,
        );
        await queue.synchronize();
        expect(visits, [
          creationPath,
          creationPath,
          if (live.isNotEmpty) detailPath,
        ]);
        final entries = await queue.entries();
        if (!review) {
          expect(entries, isEmpty);
          return;
        }
        final saved = entries.single;
        expect(saved.state, QueuedOperationState.review);
        expect(saved.adHocAmendmentMaterialized, isTrue);
        expect(saved.attempted, isFalse);
        expect(await queue.bodyFor(saved.id), amendment);
        expect(await queue.creationBodyFor(saved.id), planning);
      },
    );
  }

  test('competing amendment editors and an interrupted manifest keep the latest accepted input', () async {
    final session = createSession(handle: (_) async => http.Response('', 503));
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await enqueueCreation(
      queue,
      work: null,
      draft: const OperationDraftUpdate('draft', {'first': true}),
    );
    // Let the context succeed so the queue freezes the create before simulating a lost response.
    final replaySession = createSession(
      handle: (request) async => request.url.path.endsWith('/adhoc/context')
          ? contextResponse()
          : http.Response('', 503),
    );
    await replaySession.restore();
    final replay = outbox(replaySession);
    await replay.synchronize();
    await replay.updatePendingAdHoc(
      'creation',
      expectedRevision: 0,
      planning: amendment,
    );
    await expectLater(
      replay.updatePendingAdHoc(
        'creation',
        expectedRevision: 0,
        planning: {...planning, 'flightNumber': 'STALE'},
      ),
      throwsA(isA<OperationsException>()),
    );
    final directory = await replay.api.queueDirectory();
    final obstruction = await Directory('${directory.path}/changes.json.tmp')
        .create();
    await expectLater(
      replay.updatePendingAdHoc(
        'creation',
        expectedRevision: 1,
        planning: {...planning, 'flightNumber': 'INTERRUPTED'},
        adHocWork: firstWork,
        draft: const OperationDraftUpdate('draft', {'interrupted': true}),
      ),
      throwsA(isA<FileSystemException>()),
    );
    await obstruction.delete();
    final recovered = outbox(replaySession);
    final snapshot = (await recovered.pendingAdHocFor('creation'))!;
    expect(snapshot.entry.adHocRevision, 1);
    expect(snapshot.planning, amendment);
    expect(snapshot.work, isNull);
    expect(snapshot.draft, {'first': true});
    expect(await recovered.creationBodyFor('creation'), planning);
  });

  Future<void> enqueueCancellation(
    OperationsQueue queue, {
    String? existingId,
  }) => queue.enqueue(
    id: 'cancellation',
    label: 'Cancellation',
    method: 'PUT',
    path: cancellationPath,
    flightId: 'one',
    ifMatch: createVersion,
    cancellationStaffMemberId: cancellationStaff,
    expectedCancellationSubmissionId: existingId,
    body: cancellationBody,
  );

  Future<void> requestReversion(OperationsQueue queue) =>
      queue.requestCancellationReversion(
        'cancellation',
        staffMemberId: cancellationStaff,
        label: 'Revert cancellation',
      );

  http.Response cancellationAck({
    String rowVersion = workVersion,
    Map<String, Object?> report = ownCancellation,
  }) => http.Response(
    jsonEncode({'rowVersion': rowVersion, 'submission': report}),
    200,
  );

  http.Response reversionAck([
    List<Map<String, Object?>> remaining = const [foreignCancellation],
  ]) => http.Response(
    jsonEncode({
      'rowVersion': 'AAAAAAAAAAM=',
      'cancellationSubmissions': remaining,
    }),
    200,
  );

  Map<String, dynamic> reviewedFlight(List<Map<String, Object?>> reports) => {
    'id': 'one',
    'currentStaffMemberId': cancellationStaff,
    'approvalStatus': 'NotApproved',
    'rowVersion': 'AAAAAAAAAAQ=',
    'cancellationSubmissions': reports,
  };

  test('reviewed amendment requires the scoped desired planning and a canonical ACK', () async {
    var creates = 0;
    final corrected = <(String?, String)>[];
    const accepted = {
      'customerId': 'revised-customer',
      'flightNumber': 'AD456',
    };
    Future<http.Response> respond(http.Request request) async {
      final url = request.url.path;
      if (url.endsWith('/adhoc/context')) return contextResponse();
      if (url == creationPath) {
        return ++creates == 1
            ? http.Response('', 503)
            : receipt({'flightNumber': 'THIRD PLAN'});
      }
      expect(url, correctionPath);
      corrected.add((request.headers['if-match'], request.body));
      return switch (corrected.length) {
        1 => receipt({...accepted, 'id': 'different-flight'}),
        2 => receipt({...accepted, 'rowVersion': 'AAAAAAAAAAA='}),
        3 => receipt({...accepted, 'flightNumber': 'UNRELATED'}),
        _ => receipt({...accepted, 'rowVersion': workVersion}),
      };
    }

    final session = createSession(handle: respond);
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await enqueueCreation(
      queue,
      work: null,
      draft: const OperationDraftUpdate('draft', {'unstarted': true}),
    );
    await queue.synchronize();
    await queue.updatePendingAdHoc(
      'creation',
      expectedRevision: 0,
      planning: amendment,
    );
    await queue.synchronize();
    expect((await queue.entries()).single.state, QueuedOperationState.review);

    await queue.enqueue(
      id: 'reviewed',
      label: 'Review planning',
      method: 'PUT',
      path: correctionPath,
      flightId: 'one',
      ifMatch: '"$createVersion"',
      body: amendment,
      replacesReviewedId: 'creation',
    );
    final restored = createSession(handle: respond);
    await restored.restore();
    final recovered = outbox(restored);
    final marked = (await recovered.entries()).single;
    expect(marked.hasAdHocAmendment, isTrue);
    expect(marked.adHocAmendmentMaterialized, isTrue);
    expect(marked.expectedStationId, 'station');
    expect(await recovered.pendingAdHocFor(marked.id), isNull);
    expect(
      (await recovered.pendingAdHocFor(marked.id, forEditing: false))?.planning,
      amendment,
    );
    for (var attempt = 0; attempt < 3; attempt++) {
      await recovered.synchronize();
      expect((await recovered.entries()).single.canDiscard, isFalse);
    }
    await recovered.synchronize();
    expect(await recovered.entries(), isEmpty);
    expect(await recovered.savedDraft('draft'), {'unstarted': true});
    expect(
      corrected,
      List.filled(4, ('"$createVersion"', jsonEncode(amendment))),
    );
  });

  test('reopening retains ordered cancellation and reversion retries with exact bodies', () async {
    final canceled = <(String?, String)>[];
    final reverted = <(String?, String)>[];
    Future<http.Response> respond(http.Request request) async {
      final write = (request.headers['if-match'], request.body);
      if (request.method == 'PUT') {
        expect(request.url.path, cancellationPath);
        canceled.add(write);
        return canceled.length == 1
            ? http.Response('', 503)
            : cancellationAck();
      }
      expect(request.method, 'DELETE');
      expect(request.url.path, cancellationRevertPath);
      reverted.add(write);
      return switch (reverted.length) {
        1 => http.Response('', 503),
        2 => reversionAck([ownCancellation, foreignCancellation]),
        _ => reversionAck(),
      };
    }

    final session = createSession(handle: respond);
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await enqueueCancellation(queue);
    await expectLater(
      requestReversion(queue),
      throwsA(isA<OperationsException>()),
    );
    await queue.synchronize();
    await requestReversion(queue);
    final restored = createSession(handle: respond);
    await restored.restore();
    final reopened = outbox(restored);
    final staged = (await reopened.entries()).single;
    expect(staged.cancellationReversionRequested, isTrue);
    expect(staged.isCancellationSave, isTrue);
    expect(staged.canDiscard, isFalse);
    expect(await reopened.cancellationBodyFor(staged.id), cancellationBody);
    await reopened.synchronize();
    final pending = (await reopened.entries()).single;
    expect(pending.id, staged.id);
    expect(pending.method, 'DELETE');
    expect(pending.cancellationReversionTargetId, cancellationId);
    expect(await reopened.cancellationBodyFor(pending.id), cancellationBody);
    expect(await reopened.bodyFor(pending.id), isNull);
    expect(pending.canDiscard, isFalse);
    final again = outbox(restored);
    await again.synchronize();
    expect((await again.entries()).single.canDiscard, isFalse);
    await again.synchronize();
    expect(await reopened.entries(), isEmpty);
    expect(
      canceled,
      List.filled(2, ('"$createVersion"', jsonEncode(cancellationBody))),
    );
    expect(reverted, List.filled(3, ('"$workVersion"', '')));
  });

  test(
    'reversion can be staged while the original cancellation is in flight',
    () async {
      final sent = Completer<void>();
      final reply = Completer<http.Response>();
      var deletes = 0;
      final session = createSession(
        handle: (request) async {
          if (request.method == 'PUT') {
            sent.complete();
            return reply.future;
          }
          expect(request.url.path, cancellationRevertPath);
          expect(request.headers['if-match'], '"$workVersion"');
          deletes++;
          return reversionAck();
        },
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await enqueueCancellation(queue);
      final sync = queue.synchronize();
      await sent.future;
      await requestReversion(queue);
      reply.complete(cancellationAck());
      await sync;
      expect(deletes, 1);
      expect(await queue.entries(), isEmpty);
    },
  );

  for (final (name, response) in [
    ('another employee', cancellationAck(report: foreignCancellation)),
    (
      'a different own report ID',
      cancellationAck(report: {...ownCancellation, 'id': foreignId}),
    ),
    ('an unusable version', cancellationAck(rowVersion: 'AAAAAAAAAAA=')),
    (
      'changed cancellation time',
      cancellationAck(
        report: {
          ...ownCancellation,
          'canceledAtUtc': '2026-12-10T15:00:00.1234568Z',
        },
      ),
    ),
  ]) {
    test('$name cannot advance a saved cancellation reversion', () async {
      var attempts = 0;
      final session = createSession(
        handle: (request) async {
          expect(request.url.path, cancellationPath);
          return ++attempts == 1 ? http.Response('', 503) : response;
        },
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await enqueueCancellation(queue, existingId: cancellationId);
      await queue.synchronize();
      await requestReversion(queue);
      await queue.synchronize();
      final retained = (await queue.entries()).single;
      expect(retained.isCancellationSave, isTrue);
      expect(retained.attempted, isTrue);
      expect(retained.canDiscard, isFalse);
      expect(await queue.cancellationBodyFor(retained.id), cancellationBody);
    });
  }

  test(
    'a conflicting reversion can only be reviewed against its exact report',
    () async {
      var saves = 0;
      final versions = <String?>[];
      final session = createSession(
        handle: (request) async {
          if (request.method == 'PUT') {
            return ++saves == 1 ? http.Response('', 503) : cancellationAck();
          }
          expect(request.url.path, cancellationRevertPath);
          versions.add(request.headers['if-match']);
          return versions.length == 1 ? http.Response('', 412) : reversionAck();
        },
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await enqueueCancellation(queue);
      await queue.synchronize();
      await requestReversion(queue);
      await queue.synchronize();
      expect((await queue.entries()).single.state, QueuedOperationState.review);
      final newer = {...ownCancellation, 'id': foreignId};
      await expectLater(
        queue.saveReviewedCancellationReversion(
          'cancellation',
          reviewedFlight([newer]),
        ),
        throwsA(isA<OperationsException>()),
      );
      await queue.saveReviewedCancellationReversion(
        'cancellation',
        reviewedFlight([ownCancellation, foreignCancellation]),
      );
      await queue.synchronize();
      expect(versions, ['"$workVersion"', '"AAAAAAAAAAQ="']);
      expect(await queue.entries(), isEmpty);
    },
  );

  test('review of a rejected save closes a reversion when only a foreign report remains', () async {
    var sends = 0;
    final session = createSession(
      handle: (request) async {
        expect(request.method, 'PUT');
        return ++sends == 1 ? http.Response('', 503) : http.Response('', 409);
      },
    );
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await enqueueCancellation(queue);
    await queue.synchronize();
    await requestReversion(queue);
    await queue.synchronize();
    expect((await queue.entries()).single.state, QueuedOperationState.review);
    await queue.saveReviewedCancellationReversion(
      'cancellation',
      reviewedFlight([foreignCancellation]),
    );
    await queue.synchronize();
    expect(sends, 2);
    expect(await queue.entries(), isEmpty);
  });

  test(
    'grouped AdHoc keeps one entry and exactly replays either frozen phase',
    () async {
      final creates = <(String?, String)>[];
      final batches = <(String?, String)>[];
      var freshReads = 0;
      Future<http.Response> respond(http.Request request) async {
        final url = request.url.path;
        if (url.endsWith('/adhoc/context')) return contextResponse();
        if (url == detailPath) {
          freshReads++;
          return receipt();
        }
        final write = (request.headers['if-match'], request.body);
        if (url == creationPath) {
          creates.add(write);
          return creates.length == 1 ? http.Response('', 503) : receipt();
        }
        expect(url, path);
        batches.add(write);
        return batches.length == 1
            ? http.Response('', 503)
            : receipt({
                'rowVersion': workVersion,
                'canEditFlightDetails': false,
              });
      }

      final session = createSession(handle: respond);
      await session.signIn('employee@example.test', 'fixture');
      final first = outbox(session);
      await enqueueCreation(
        first,
        draft: const OperationDraftUpdate('draft', {'task': 'unstarted'}),
      );
      expect((await first.entries()).single.hasAdHocWork, isTrue);
      await first.synchronize();
      expect((await first.entries()).single.canDiscard, isFalse);
      expect(batches, isEmpty);

      final restored = createSession(handle: respond);
      await restored.restore();
      final second = outbox(restored);
      expect(await second.creationBodyFor('creation'), planning);
      expect(await second.adHocWorkBodyFor('creation'), firstWork);
      expect(await second.savedDraft('draft'), {'task': 'unstarted'});
      await second.synchronize();
      final active = (await second.entries()).single;
      expect(active.id, 'creation');
      expect(active.path, path);
      expect(active.expectedStationId, 'station');
      expect(active.adHocPlanningPublished, isTrue);
      expect(active.canDiscard, isFalse);
      expect(active.canEditAdHocWork, isFalse);
      expect(await second.pendingAdHocFor(active.id), isNull);
      final readOnly = (await second.pendingAdHocFor(
        active.id,
        forEditing: false,
      ))!;
      expect(readOnly.planning, planning);
      expect(readOnly.work, firstWork);
      expect(readOnly.draft, isNull);
      expect(readOnly.acknowledgment, isNull);
      await expectLater(
        second.updatePendingAdHoc(
          active.id,
          expectedRevision: active.adHocRevision,
          adHocWork: changedWork,
        ),
        throwsA(isA<OperationsException>()),
      );
      expect(
        (await second.adHocAcknowledgmentFor('creation'))?['rowVersion'],
        createVersion,
      );
      expect(await second.bodyFor('creation'), firstWork);
      expect(await second.creationBodyFor('creation'), planning);
      expect(creates, [
        (null, jsonEncode(planning)),
        (null, jsonEncode(planning)),
      ]);
      expect(batches, [('"$createVersion"', jsonEncode(firstWork))]);

      final third = outbox(restored);
      await third.synchronize();
      expect(await third.entries(), isEmpty);
      expect(freshReads, 1);
      expect(batches, [batches.first, batches.first]);
      expect(await third.savedDraft('draft'), {'task': 'unstarted'});
    },
  );

  test('attaching work while a planning-only create is in flight preserves its request', () async {
    final sent = Completer<http.Request>();
    final acknowledge = Completer<http.Response>();
    final session = createSession(
      handle: (request) async {
        final url = request.url.path;
        if (url.endsWith('/adhoc/context')) return contextResponse();
        if (url == detailPath) return receipt();
        if (url == creationPath) {
          sent.complete(request);
          return acknowledge.future;
        }
        expect(url, path);
        expect(request.headers['if-match'], '"$createVersion"');
        expect(request.body, jsonEncode(firstWork));
        return receipt({'rowVersion': workVersion});
      },
    );
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await enqueueCreation(
      queue,
      work: null,
      draft: const OperationDraftUpdate('draft', {'before': true}),
    );
    final sync = queue.synchronize();
    final request = await sent.future;
    expect(request.body, jsonEncode(planning));
    await queue.attachAdHocWork(
      'creation',
      draft: const OperationDraftUpdate('draft', {'edited': true}),
    );
    expect(await queue.savedDraft('draft'), {'edited': true});
    await queue.attachAdHocWork(
      'creation',
      adHocWork: firstWork,
      draft: const OperationDraftUpdate('draft', null),
    );
    final entry = (await queue.entries()).single;
    expect(entry.attempted, isTrue);
    expect(entry.hasAdHocWork, isTrue);
    expect(await queue.creationBodyFor(entry.id), planning);
    expect(await queue.savedDraft('draft'), isNull);
    acknowledge.complete(receipt());
    await sync;
    expect(await queue.entries(), isEmpty);
    await expectLater(
      queue.attachAdHocWork('creation', adHocWork: firstWork),
      throwsA(isA<OperationsException>()),
    );
  });

  test(
    'pending planning corrections retain identity and reject a stale editor',
    () async {
      final writes = <String>[];
      final session = createSession(
        handle: (request) async {
          if (request.url.path.endsWith('/adhoc/context')) {
            return contextResponse();
          }
          expect(request.url.path, creationPath);
          writes.add(request.body);
          return receipt({'flightNumber': 'AD456'});
        },
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await enqueueCreation(
        queue,
        work: null,
        draft: const OperationDraftUpdate('draft', {'ready': true}),
      );
      final initial = (await queue.pendingAdHocFor('creation'))!;
      expect(initial.entry.adHocRevision, 0);
      expect(initial.entry.canEditAdHocPlanning, isTrue);
      expect(initial.draft, {'ready': true});
      final correction = {...planning, 'flightNumber': 'AD456'};
      await queue.updatePendingAdHoc(
        'creation',
        expectedRevision: initial.entry.adHocRevision,
        planning: correction,
        label: 'AD456 · New AdHoc',
      );
      await expectLater(
        queue.updatePendingAdHoc(
          'creation',
          expectedRevision: initial.entry.adHocRevision,
          planning: planning,
        ),
        throwsA(isA<OperationsException>()),
      );

      final recovered = outbox(session);
      final latest = (await recovered.pendingAdHocFor('creation'))!;
      expect(latest.entry.adHocRevision, 1);
      expect(latest.entry.id, initial.entry.id);
      expect(latest.entry.flightId, initial.entry.flightId);
      expect(latest.entry.label, 'AD456 · New AdHoc');
      expect(latest.planning, correction);
      expect(latest.draft, initial.draft);
      await recovered.synchronize();
      expect(writes, [jsonEncode(correction)]);
    },
  );

  test(
    'a first-work rewrite during an attempted create leaves planning frozen',
    () async {
      final sent = Completer<String>();
      final createAck = Completer<http.Response>();
      final writes = <String>[];
      final session = createSession(
        handle: (request) async {
          final url = request.url.path;
          if (url.endsWith('/adhoc/context')) return contextResponse();
          if (url == creationPath) {
            sent.complete(request.body);
            return createAck.future;
          }
          if (url == detailPath) return receipt();
          expect(url, path);
          expect(request.headers['if-match'], '"$createVersion"');
          writes.add(request.body);
          return receipt({'rowVersion': workVersion});
        },
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await enqueueCreation(queue);
      final sync = queue.synchronize();
      expect(await sent.future, jsonEncode(planning));
      final editing = (await queue.pendingAdHocFor('creation'))!;
      expect(editing.entry.attempted, isTrue);
      expect(editing.entry.canEditAdHocPlanning, isFalse);
      expect(editing.work, firstWork);
      await expectLater(
        queue.updatePendingAdHoc(
          'creation',
          expectedRevision: editing.entry.adHocRevision,
          planning: {...planning, 'flightNumber': 'AD456'},
        ),
        throwsA(isA<OperationsException>()),
      );
      await queue.updatePendingAdHoc(
        'creation',
        expectedRevision: editing.entry.adHocRevision,
        adHocWork: changedWork,
        draft: const OperationDraftUpdate('draft', {'refreshed': true}),
      );
      expect(await queue.creationBodyFor('creation'), planning);
      createAck.complete(receipt());
      await sync;
      expect(writes, [jsonEncode(changedWork)]);
      expect(await queue.entries(), isEmpty);
      expect(await queue.savedDraft('draft'), {'refreshed': true});
    },
  );

  test(
    'a rewrite racing the first live check gets its own fresh check',
    () async {
      final startedLiveRead = Completer<void>();
      final finishLiveRead = Completer<http.Response>();
      var freshReads = 0;
      final writes = <String>[];
      final session = createSession(
        handle: (request) async {
          final url = request.url.path;
          if (url.endsWith('/adhoc/context')) return contextResponse();
          if (url == creationPath) return receipt();
          if (url == detailPath) {
            if (++freshReads == 1) {
              startedLiveRead.complete();
              return finishLiveRead.future;
            }
            return receipt();
          }
          writes.add(request.body);
          return receipt({'rowVersion': workVersion});
        },
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await enqueueCreation(queue);
      final editorOpenedBeforeAck = (await queue.pendingAdHocFor('creation'))!;
      final sync = queue.synchronize();
      await startedLiveRead.future;
      final afterAck = (await queue.pendingAdHocFor('creation'))!;
      expect(
        afterAck.entry.adHocRevision,
        editorOpenedBeforeAck.entry.adHocRevision,
      );
      expect(afterAck.entry.canEditAdHocPlanning, isFalse);
      expect(afterAck.entry.canEditAdHocWork, isTrue);
      expect(afterAck.acknowledgment?['rowVersion'], createVersion);
      await queue.updatePendingAdHoc(
        'creation',
        expectedRevision: editorOpenedBeforeAck.entry.adHocRevision,
        adHocWork: changedWork,
      );
      finishLiveRead.complete(receipt({'canSaveTasks': false}));
      await sync;
      expect(freshReads, 2);
      expect(writes, [jsonEncode(changedWork)]);
      expect(await queue.entries(), isEmpty);
    },
  );

  test(
    'an interrupted rewrite still opens the prior first work and draft',
    () async {
      final session = createSession();
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await enqueueCreation(
        queue,
        draft: const OperationDraftUpdate('draft', {'original': true}),
      );
      final directory = await queue.api.queueDirectory();
      final obstruction = await Directory('${directory.path}/changes.json.tmp')
          .create();
      await expectLater(
        queue.updatePendingAdHoc(
          'creation',
          expectedRevision: 0,
          adHocWork: changedWork,
          draft: const OperationDraftUpdate('draft', {'revised': true}),
        ),
        throwsA(isA<FileSystemException>()),
      );
      await obstruction.delete();
      final recovered = outbox(session);
      final saved = (await recovered.pendingAdHocFor('creation'))!;
      expect(saved.entry.adHocRevision, 0);
      expect(saved.planning, planning);
      expect(saved.work, firstWork);
      expect(saved.draft, {'original': true});
    },
  );

  test('clearing unsent work after acknowledgment settles the revised draft offline', () async {
    var reads = 0;
    final writes = <String>[];
    final session = createSession(
      handle: (request) async {
        final url = request.url.path;
        if (url.endsWith('/adhoc/context')) return contextResponse();
        if (url == detailPath) {
          reads++;
          return http.Response('', 503);
        }
        writes.add(url);
        return receipt();
      },
    );
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await enqueueCreation(
      queue,
      draft: const OperationDraftUpdate('draft', {'original': true}),
    );
    await queue.synchronize();
    final acknowledged = (await queue.pendingAdHocFor('creation'))!;
    expect(acknowledged.entry.adHocPlanningPublished, isTrue);
    await queue.updatePendingAdHoc(
      'creation',
      expectedRevision: acknowledged.entry.adHocRevision,
      clearAdHocWork: true,
      draft: const OperationDraftUpdate('draft', {'draftOnly': true}),
    );
    final recovered = outbox(session);
    expect(await recovered.pendingAdHocFor('creation'), isNull);
    expect(await recovered.savedDraft('draft'), {'draftOnly': true});
    await recovered.synchronize();
    expect(await recovered.entries(), isEmpty);
    expect(await recovered.savedDraft('draft'), {'draftOnly': true});
    expect(reads, 1);
    expect(writes, [creationPath]);
  });

  test('interrupted first-work attachment keeps the previous draft and planning only', () async {
    final session = createSession();
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await enqueueCreation(
      queue,
      work: null,
      draft: const OperationDraftUpdate('draft', {'before': true}),
    );
    final directory = await queue.api.queueDirectory();
    final obstruction = await Directory('${directory.path}/changes.json.tmp')
        .create();
    await expectLater(
      queue.attachAdHocWork(
        'creation',
        adHocWork: firstWork,
        draft: const OperationDraftUpdate('draft', {'interrupted': true}),
      ),
      throwsA(isA<FileSystemException>()),
    );
    await obstruction.delete();
    expect((await queue.entries()).single.hasAdHocWork, isFalse);
    expect(await queue.creationBodyFor('creation'), planning);
    expect(await queue.adHocWorkBodyFor('creation'), isNull);
    expect(await queue.savedDraft('draft'), {'before': true});
    expect(
      (await directory.list().toList()).map((file) => file.path),
      isNot(anyElement(contains('.adhoc-'))),
    );
  });

  for (final (name, overrides, live, phaseAdvanced) in [
    ('wrong station', {'stationId': 'other'}, <String, Object?>{}, false),
    ('wrong AdHoc type', {'isFlight': false}, <String, Object?>{}, false),
    ('wrong creator', {'createdByUserId': 'other'}, <String, Object?>{}, false),
    (
      'zero acknowledgment version',
      {'rowVersion': 'AAAAAAAAAAA='},
      <String, Object?>{},
      false,
    ),
    (
      'changed planning by one server tick',
      {'scheduledArrivalUtc': '2026-12-10T15:00:00.1234568Z'},
      <String, Object?>{},
      true,
    ),
    (
      'fresh online edit',
      <String, Object?>{},
      {'rowVersion': workVersion},
      true,
    ),
    (
      'fresh existing work',
      <String, Object?>{},
      {
        'services': [
          {'id': 'other'},
        ],
      },
      true,
    ),
    ('work access revoked', <String, Object?>{}, {'canSaveTasks': false}, true),
  ]) {
    test('$name retains staged work without sending the batch', () async {
      final attempted = <String>[];
      final session = createSession(
        handle: (request) async {
          final url = request.url.path;
          if (url.endsWith('/adhoc/context')) return contextResponse();
          attempted.add(url);
          return url == detailPath ? receipt(live) : receipt(overrides);
        },
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await enqueueCreation(queue);
      await queue.synchronize();
      expect(attempted, [creationPath, if (live.isNotEmpty) detailPath]);
      final entry = (await queue.entries()).single;
      expect(entry.adHocPlanningPublished, phaseAdvanced);
      expect(
        entry.state,
        phaseAdvanced
            ? QueuedOperationState.review
            : QueuedOperationState.pending,
      );
      expect(entry.canDiscard, phaseAdvanced);
      expect(await queue.creationBodyFor('creation'), planning);
      expect(await queue.adHocWorkBodyFor('creation'), firstWork);
    });
  }

  test(
    'explicit empty Non-Flight work order sends an empty versioned batch',
    () async {
      var batchWrites = 0;
      final session = createSession(
        handle: (request) async {
          final url = request.url.path;
          if (url.endsWith('/adhoc/context')) return contextResponse();
          final nonFlight = {
            'isFlight': false,
            'canSaveFlightResources': true,
            'flightNumber': null,
            'scheduledArrivalUtc': null,
            'scheduledDepartureUtc': null,
          };
          if (url == creationPath || url == detailPath) {
            return receipt(nonFlight);
          }
          expect(url, path);
          expect(request.headers['if-match'], '"$createVersion"');
          expect(request.body, '{}');
          batchWrites++;
          return receipt({
            ...nonFlight,
            'rowVersion': workVersion,
            'nonFlightWorkOrderSubmittedAtUtc': '2026-12-10T15:00:00Z',
          });
        },
      );
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await enqueueCreation(
        queue,
        body: const {'isFlight': false, 'customerId': 'customer'},
        work: const {},
      );
      await queue.synchronize();
      expect(batchWrites, 1);
      expect(await queue.entries(), isEmpty);
    },
  );

  for (final isAdHoc in [false, true]) {
    test(
      'interrupted ${isAdHoc ? 'staged AdHoc' : 'combined'} Save leaves the previous draft',
      () async {
        final session = createSession();
        await session.signIn('employee@example.test', 'fixture');
        final queue = outbox(session);
        await queue.saveDraft(
          const OperationDraftUpdate('draft', {'remarks': 'previous'}),
        );
        final directory = await queue.api.queueDirectory();
        final obstruction = await Directory(
          '${directory.path}/changes.json.tmp',
        ).create(recursive: true);
        const draft = OperationDraftUpdate('draft', {'remarks': 'unsaved'});
        await expectLater(
          isAdHoc
              ? enqueueCreation(queue, draft: draft)
              : enqueue(queue, draft: draft),
          throwsA(isA<FileSystemException>()),
        );
        expect(await queue.savedDraft('draft'), {'remarks': 'previous'});
        expect(await queue.entries(), isEmpty);
        expect(
          await queue.bodyFor(isAdHoc ? 'creation' : 'change-one'),
          isNull,
        );
        await obstruction.delete();
        final files = await directory.list().toList();
        expect(files, isEmpty);
      },
    );
  }

  test('a waiting return cannot reopen across its saved successor', () async {
    final session = createSession();
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await stageReturnChain(queue);
    final pending = (await queue.pendingReturnFor('first-return'))!;
    await expectLater(
      queue.updatePendingReturn(
        pending.entry.id,
        expectedRevision: pending.entry.returnRevision,
        desired: firstSavedReturn,
        draft: const OperationDraftUpdate(returnDraft, null),
      ),
      throwsA(isA<OperationsException>()),
    );
    expect(await queue.bodyFor(pending.entry.id), firstReturnBody);

    final corrected = {
      ...firstReturnBody,
      'arrival': firstSavedReturn['arrival'],
    };
    await queue.updatePendingReturn(
      pending.entry.id,
      expectedRevision: pending.entry.returnRevision,
      desired: corrected,
      draft: const OperationDraftUpdate(returnDraft, null),
    );
    final [normal, first, second] = await queue.entries();
    expect(first.waitsForOperationId, normal.id);
    expect(second.waitsForOperationId, first.id);
    expect(await queue.bodyFor(first.id), corrected);
    expect(await queue.bodyFor(second.id), secondReturnBody);
  });

  test(
    'draft and request restore together and a confirmed upload keeps the draft',
    () async {
      final sent = <String>[];
      Future<http.Response> respond(http.Request request) async {
        sent.add(request.body);
        return http.Response('{"rowVersion":"AAAAAAAAAAI="}', 200);
      }

      final session = createSession(handle: respond);
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await queue.saveDraft(
        const OperationDraftUpdate('draft', {'remarks': 'previous'}),
      );
      await enqueue(
        queue,
        draft: const OperationDraftUpdate('draft', {
          'remarks': 'new local draft',
        }),
      );
      expect(await queue.api.savedDraft('draft'), {'remarks': 'previous'});

      final restored = createSession(handle: respond);
      await restored.restore();
      final recovered = outbox(restored);
      expect(await recovered.bodyFor('change-one'), isA<Map>());
      expect(await recovered.savedDraft('draft'), {
        'remarks': 'new local draft',
      });
      await recovered.synchronize();
      expect(await recovered.entries(), isEmpty);
      expect(await recovered.api.savedDraft('draft'), {
        'remarks': 'new local draft',
      });
      expect(sent, hasLength(1));
      expect(sent.single, isNot(contains('new local draft')));
    },
  );

  test(
    'replacing a queued draft with explicit removal survives discard',
    () async {
      final session = createSession();
      await session.signIn('employee@example.test', 'fixture');
      final queue = outbox(session);
      await queue.saveDraft(
        const OperationDraftUpdate('draft', {'remarks': 'previous'}),
      );
      await enqueue(
        queue,
        draft: const OperationDraftUpdate('draft', {
          'remarks': 'new local draft',
        }),
      );
      await enqueue(
        queue,
        id: 'change-two',
        replaces: 'change-one',
        draft: const OperationDraftUpdate('draft', null),
      );
      expect(await queue.savedDraft('draft'), isNull);
      expect(await queue.api.savedDraft('draft'), {'remarks': 'previous'});
      await queue.discard('change-two');
      expect(await queue.entries(), isEmpty);
      expect(await queue.api.savedDraft('draft'), isNull);
    },
  );

  test(
    'a lost response keeps exact grouped bytes across a fresh session instance',
    () async {
      final received = <(String?, String)>[];
      Future<http.Response> respond(http.Request request) async {
        received.add((request.headers['if-match'], request.body));
        return received.length == 1
            ? http.Response('', 503)
            : http.Response('{"rowVersion":"AAAAAAAAAAI="}', 200);
      }

      final session = createSession(handle: respond);
      await session.signIn('employee@example.test', 'fixture');
      final first = outbox(session);
      await enqueue(first);
      expect(received, isEmpty);
      await first.synchronize();
      expect((await first.entries()).single.attempted, isTrue);
      await expectLater(
        first.discard('change-one'),
        throwsA(isA<OperationsException>()),
      );
      await expectLater(
        enqueue(first, id: 'another-change', replaces: 'change-one'),
        throwsA(isA<OperationsException>()),
      );

      final restored = createSession(handle: respond);
      await restored.restore();
      final recovered = outbox(restored);
      final retained = await recovered.bodyFor('change-one') as Map;
      expect(retained['arrival'], {'clientSubmissionId': 'stable-arrival'});
      await recovered.synchronize();
      expect(received, hasLength(2));
      expect(received[1], received[0]);
      expect(await recovered.entries(), isEmpty);
    },
  );

  test('a conflict is held for explicit review and can be replaced by a fresh change', () async {
    var attempts = 0;
    final session = createSession(
      handle: (_) async {
        attempts++;
        return attempts == 1
            ? http.Response('{"detail":"Flight was changed."}', 409)
            : http.Response('{"rowVersion":"AAAAAAAAAAI="}', 200);
      },
    );
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await enqueue(queue);
    await queue.synchronize();
    expect((await queue.entries()).single.state, QueuedOperationState.review);
    await queue.synchronize();
    expect(attempts, 1);
    await expectLater(
      queue.retry('change-one'),
      throwsA(isA<OperationsException>()),
    );
    await enqueue(queue, id: 'reviewed-change', replaces: 'change-one');
    await queue.synchronize();
    expect(attempts, 2);
    expect(await queue.entries(), isEmpty);
  });

  test('a new station does not discard an already transmitted AdHoc of unknown outcome', () async {
    var station = 'original';
    var createRequests = 0;
    final session = createSession(
      handle: (request) async {
        if (request.url.path.endsWith('/adhoc/context')) {
          return http.Response(jsonEncode({'stationId': station}), 200);
        }
        createRequests++;
        return http.Response('', 503);
      },
    );
    await session.signIn('employee@example.test', 'fixture');
    final queue = outbox(session);
    await queue.enqueue(
      id: 'creation',
      label: 'AdHoc',
      method: 'PUT',
      flightId: 'ad-hoc',
      path: '/api/v1/operations/flights/mobile/adhoc/ad-hoc',
      expectedStationId: 'original',
      body: {'customerId': 'fixture'},
    );
    await queue.synchronize();
    station = 'new';
    await queue.synchronize();
    final saved = (await queue.entries()).single;
    expect(createRequests, 1);
    expect(saved.attempted, isTrue);
    expect(saved.state, QueuedOperationState.pending);
    expect(saved.canDiscard, isFalse);
    await expectLater(
      queue.discard(saved.id),
      throwsA(isA<OperationsException>()),
    );
  });

  test('drafts, cached reads and operational saves are isolated by owner and origin', () async {
    final owner = createSession();
    await owner.signIn('owner@example.test', 'fixture');
    final queue = outbox(owner);
    await queue.api.cache('flight', {'flightNumber': 'fixture'});
    await queue.api.saveDraft('draft', {'remarks': 'fixture'});
    await enqueue(queue);
    await owner.requireSignInAfterPasswordChange();
    await expectLater(queue.entries(), throwsA(isA<OperationsException>()));

    final other = createSession(subject: 'employee-second');
    await other.signIn('other@example.test', 'fixture');
    final otherQueue = outbox(other);
    expect(await otherQueue.api.cached('flight'), isNull);
    expect(await otherQueue.api.savedDraft('draft'), isNull);
    expect(await otherQueue.entries(), isEmpty);

    final differentOrigin = createSession(origin: 'other.test');
    await differentOrigin.signIn('owner@example.test', 'fixture');
    final differentQueue = outbox(differentOrigin);
    expect(await differentQueue.api.cached('flight'), isNull);
    expect(await differentQueue.api.savedDraft('draft'), isNull);
    expect(await differentQueue.entries(), isEmpty);

    final returnedOwner = createSession();
    await returnedOwner.signIn('owner@example.test', 'fixture');
    final returnedQueue = outbox(returnedOwner);
    expect((await returnedQueue.api.cached('flight'))?.value, {
      'flightNumber': 'fixture',
    });
    expect(await returnedQueue.api.savedDraft('draft'), {'remarks': 'fixture'});
    expect((await returnedQueue.entries()).single.id, 'change-one');
  });
}
