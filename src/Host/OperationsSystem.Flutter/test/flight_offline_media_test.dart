import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/features/flights/flight_media.dart';
import 'package:operations_system_flutter/features/flights/flights_repository.dart';
import 'package:operations_system_flutter/features/work/flight_work.dart';
import 'package:operations_system_flutter/features/work/work_media.dart';
import 'package:timezone/data/latest.dart' as timezone;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  timezone.initializeTimeZones();

  test('prepares media for flight details and both kinds of offline work editor', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp(
      'nags-flight-media',
    );
    addTearDown(() => directory.delete(recursive: true));
    final mediaReads = <Uri>[];
    var connected = true;
    final session = OperationsSession(
      baseUrl: Uri.https('operations.example.test'),
      client: MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/v1/identity/auth/mobile/login') {
          final claims = base64Url.encode(
            utf8.encode('{"sub":"fixture-employee"}'),
          );
          return _json({
            'accessToken': 'e30.$claims.fixture',
            'accessTokenExpiresAtUtc': '2099-03-08T08:00:00Z',
            'refreshToken': 'fixture-refresh-token',
            'refreshTokenExpiresAtUtc': '2099-03-09T08:00:00Z',
          });
        }
        if (!connected) fail('Offline reads must use saved media.');
        if (path == '$flightsPath/details/batch') {
          expect(jsonDecode(request.body), {
            'flightIds': ['signed-flight'],
          });
          return _json({
            'items': [
              {
                ..._detail,
                'returnToRamps': [
                  {
                    'id': 'exact-return',
                    'sequence': 1,
                    'arrivedAtUtc': '2026-12-10T15:18:00Z',
                    'departedAtUtc': '2026-12-10T15:38:00Z',
                    'hasSignature': true,
                    'updatedAtUtc': _rampSignatureUpdatedAt,
                    'tasks': [
                      {
                        'id': 'ramp-inspection',
                        'attachments': [_rampAttachment],
                      },
                    ],
                  },
                ],
              },
            ],
            'missingFlightIds': [],
          });
        }
        if (path == '$_flightPath/departure-signatures/departure' ||
            path == '$_flightPath/returns-to-ramp/exact-return/signature' ||
            path == '$_flightPath/tasks/inspection/attachments/evidence' ||
            path ==
                '$_flightPath/tasks/ramp-inspection/attachments/ramp-evidence') {
          mediaReads.add(request.url);
          return http.Response.bytes(
            _png,
            200,
            headers: {'content-type': 'image/png'},
          );
        }
        if (path == flightsPath ||
            path == '$flightsPath/search/offline' ||
            path == '$flightsPath/shares' ||
            path == '$flightsPath/history') {
          final items = request.url.queryParameters['category'] == 'MyFlights'
              ? [_card]
              : const [];
          return _json({
            'page': 1,
            'hasNextPage': false,
            'totalCount': items.length,
            'items': items,
            'stationId': 'station',
            'asOfUtc': _now.toIso8601String(),
            'windowStartUtc': _now
                .subtract(const Duration(hours: 12))
                .toIso8601String(),
            'windowEndUtc': _now
                .add(const Duration(hours: 12))
                .toIso8601String(),
          });
        }
        fail('Unexpected route $path');
      }),
    );
    addTearDown(session.dispose);
    await session.signIn('staff@example.test', 'fixture-password');
    final api = OperationsApi(session, dataDirectory: directory);
    final repository = FlightsRepository(api, now: () => _now);
    addTearDown(repository.dispose);

    await repository.synchronize();
    expect((await repository.preparationStatus()).isReady, isTrue);
    expect(mediaReads.map((uri) => uri.queryParameters), [
      {'expectedUpdatedAt': _updatedAt},
      {'expectedUpdatedAt': _rampSignatureUpdatedAt},
      {'expectedUploadedAt': _rampUploadedAt},
      {'expectedUploadedAt': _uploadedAt},
    ]);

    connected = false;
    final reopened = FlightsRepository(api, now: () => _now);
    addTearDown(reopened.dispose);
    final detail = await reopened.cachedDetail('signed-flight');
    expect(detail?.fromCache, isTrue);
    final media = flightMedia(detail!.data).toList();
    expect(media.map((item) => item.name), [
      'Customer signature',
      'Customer signature',
      'ramp-evidence.png',
      'evidence.png',
    ]);
    expect(media.first.version, _signatureVersion);
    for (final item in media) {
      final saved = await reopened.fetchMedia(detail.data, item);
      expect(saved.contentType, 'image/png');
      expect(saved.bytes, _png);
    }
    final departure = (detail.data['departureSubmissions'] as List)
        .cast<Map<String, dynamic>>()
        .single;
    final occurrence = (detail.data['returnToRamps'] as List)
        .cast<Map<String, dynamic>>()
        .single;
    expect(
      await recordedFlightSignature(
        reopened,
        detail.data,
        departure,
        ramp: false,
      ),
      _png,
    );
    expect(
      await recordedFlightSignature(
        reopened,
        detail.data,
        occurrence,
        ramp: true,
      ),
      _png,
    );
    for (final (flight, report, ramp) in [
      ({...detail.data, 'stationId': 'other'}, departure, false),
      ({...detail.data, 'currentStaffMemberId': 'other'}, departure, false),
      (detail.data, {...departure, 'signatureVersion': 'obsolete'}, false),
      (
        detail.data,
        {...departure, 'updatedAtUtc': '2026-12-10T15:10:00.1234568Z'},
        false,
      ),
      (detail.data, {...occurrence, 'id': 'another-return'}, true),
      (detail.data, occurrence, false),
    ]) {
      expect(
        await recordedFlightSignature(reopened, flight, report, ramp: ramp),
        isNull,
      );
    }
    expect(
      await recordedWorkAttachment(
        reopened,
        detail.data,
        task: true,
        recordId: 'inspection',
        occurrenceId: null,
        attachment: _attachment,
      ),
      _png,
    );
    expect(
      await recordedWorkAttachment(
        reopened,
        detail.data,
        task: true,
        recordId: 'ramp-inspection',
        occurrenceId: 'exact-return',
        attachment: _rampAttachment,
      ),
      _png,
    );
    for (final (flight, task, record, occurrence, attachment) in [
      (
        {...detail.data, 'stationId': 'other'},
        true,
        'inspection',
        null,
        _attachment,
      ),
      (
        {...detail.data, 'currentStaffMemberId': 'other'},
        true,
        'inspection',
        null,
        _attachment,
      ),
      (detail.data, false, 'inspection', null, _attachment),
      (detail.data, true, 'ramp-inspection', null, _rampAttachment),
      (detail.data, true, 'ramp-inspection', 'another-return', _rampAttachment),
      (
        detail.data,
        true,
        'inspection',
        null,
        {..._attachment, 'id': 'another-attachment'},
      ),
      (
        detail.data,
        true,
        'inspection',
        null,
        {..._attachment, 'contentType': 'image/jpeg'},
      ),
      (
        detail.data,
        true,
        'inspection',
        null,
        {..._attachment, 'uploadedAtUtc': '2026-12-10T15:02:00.1234568Z'},
      ),
    ]) {
      expect(
        await recordedWorkAttachment(
          reopened,
          flight,
          task: task,
          recordId: record,
          occurrenceId: occurrence,
          attachment: attachment,
        ),
        isNull,
      );
    }
    expect(mediaReads, hasLength(4));
  });

  test(
    'legacy signature cache requires a matching timestamp and active access',
    () async {
      const legacyDeparture = {
        'id': 'legacy-departure',
        'atd': '2026-12-10T15:05:00Z',
        'updatedAtUtc': _updatedAt,
        'hasSignature': true,
      };
      final opaqueDeparture = {
        ...legacyDeparture,
        'id': 'opaque-departure',
        'signatureVersion': _signatureVersion,
      };
      const occurrence = {
        'id': 'exact-return',
        'sequence': 1,
        'arrivedAtUtc': '2026-12-10T15:18:00Z',
        'departedAtUtc': '2026-12-10T15:38:00Z',
        'updatedAtUtc': _rampSignatureUpdatedAt,
        'hasSignature': true,
      };
      final flight = {
        ..._detail,
        'departureSubmissions': [legacyDeparture, opaqueDeparture],
        'returnToRamps': [occurrence],
      };
      final mediaRequests = <Uri>[];
      var mediaStatus = 503;
      var detailDenied = false;
      final fixture = _ReplacementFixture();
      final repo = await _mediaRepository((request) async {
        final path = request.url.path;
        if (path == _flightPath) {
          return detailDenied ? http.Response('', 403) : _json(flight);
        }
        if (path.startsWith('$_flightPath/')) {
          mediaRequests.add(request.url);
          return http.Response('', mediaStatus);
        }
        return fixture.read(request);
      });
      await repo.page(FlightFeed.scheduled, 1, '');
      final authorized = (await repo.detail('signed-flight')).data;
      for (final (route, timestamp) in [
        ('departure-signatures/legacy-departure', _updatedAt),
        ('departure-signatures/opaque-departure', _updatedAt),
        ('returns-to-ramp/exact-return/signature', _rampSignatureUpdatedAt),
      ]) {
        final query = jsonEncode({'expectedUpdatedAt': timestamp});
        await repo.api.cache(
          'work-media:$_flightPath/$route:$query',
          base64Encode(_png),
        );
      }
      expect(
        await recordedFlightSignature(
          repo,
          authorized,
          legacyDeparture,
          ramp: false,
        ),
        _png,
      );
      expect(
        await recordedFlightSignature(repo, authorized, occurrence, ramp: true),
        _png,
      );
      expect(
        await recordedFlightSignature(
          repo,
          authorized,
          opaqueDeparture,
          ramp: false,
        ),
        isNull,
      );
      expect(mediaRequests.map((uri) => uri.queryParameters), [
        {'expectedUpdatedAt': _updatedAt},
        {'expectedUpdatedAt': _rampSignatureUpdatedAt},
        {'expectedUpdatedAt': _updatedAt},
      ]);

      mediaStatus = 403;
      await expectLater(
        recordedFlightSignature(repo, authorized, legacyDeparture, ramp: false),
        throwsA(
          isA<OperationsException>().having(
            (error) => error.statusCode,
            'status',
            403,
          ),
        ),
      );
      detailDenied = true;
      await expectLater(
        repo.detail('signed-flight'),
        throwsA(isA<OperationsException>()),
      );
      expect(
        await recordedFlightSignature(repo, authorized, occurrence, ramp: true),
        isNull,
      );
      expect(mediaRequests, hasLength(4));
    },
  );

  test(
    'failed replacement media retains the complete prepared detail set',
    () async {
      final fixture = _ReplacementFixture();
      final repository = await _mediaRepository(fixture.read);
      await repository.synchronize();
      final receipt = await repository.preparationStatus();
      expect(receipt.isReady, isTrue);

      fixture
        ..updated = true
        ..rejectLastMedia = true;
      await expectLater(
        repository.synchronize(),
        throwsA(isA<OperationsException>()),
      );
      fixture.offline = true;
      final reopened = FlightsRepository(repository.api, now: () => _now);
      addTearDown(reopened.dispose);
      expect(
        (await reopened.preparationStatus()).preparedAt,
        receipt.preparedAt,
      );
      for (final id in _preparedIds) {
        final saved = await reopened.cachedDetail(id);
        expect(saved?.data['rowVersion'], 'previous');
        final attachment = flightMedia(saved!.data).last;
        expect(attachment.version, _uploadedAt);
        expect((await reopened.fetchMedia(saved.data, attachment)).bytes, _png);
      }

      fixture
        ..offline = false
        ..rejectLastMedia = false;
      await reopened.synchronize();
      for (final id in _preparedIds) {
        final saved = await reopened.cachedDetail(id);
        expect(saved?.data['rowVersion'], 'replacement');
        final attachment = flightMedia(saved!.data).last;
        expect(attachment.version, _replacementUploadedAt);
        expect((await reopened.fetchMedia(saved.data, attachment)).bytes, _png);
      }
    },
  );

  test(
    'a live denial fences staged media until new detail is fully prepared',
    () async {
      final fixture = _ReplacementFixture();
      final repository = await _mediaRepository(fixture.read);
      await repository.synchronize();
      final receipt = await repository.preparationStatus();
      final previousFlight = (await repository.cachedDetail(_tailFlight))!.data;
      final requested = Completer<void>();
      final release = Completer<void>();
      fixture
        ..updated = true
        ..lastMediaRequested = requested
        ..lastMediaRelease = release;

      final refreshing = repository.synchronize();
      final rejected = expectLater(
        refreshing,
        throwsA(isA<OperationsException>()),
      );
      await requested.future;
      try {
        await expectLater(
          repository.detail(_tailFlight),
          throwsA(isA<OperationsException>()),
        );
      } finally {
        release.complete();
      }
      await rejected;
      expect(await repository.cachedDetail(_tailFlight), isNull);
      expect(
        await recordedWorkAttachment(
          repository,
          previousFlight,
          task: true,
          recordId: 'inspection',
          occurrenceId: null,
          attachment: _attachment,
        ),
        isNull,
      );
      expect(
        (await repository.preparationStatus()).preparedAt,
        receipt.preparedAt,
      );
      expect(
        (await repository.cachedDetail('signed-flight'))?.data['rowVersion'],
        'previous',
      );

      fixture
        ..lastMediaRequested = null
        ..lastMediaRelease = null;
      await repository.synchronize();
      final authorized = await repository.cachedDetail(_tailFlight);
      expect(authorized?.data['rowVersion'], 'replacement');
      expect(
        await recordedWorkAttachment(
          repository,
          previousFlight,
          task: true,
          recordId: 'inspection',
          occurrenceId: null,
          attachment: _attachment,
        ),
        isNull,
      );
      expect(
        await recordedWorkAttachment(
          repository,
          authorized!.data,
          task: true,
          recordId: 'inspection',
          occurrenceId: null,
          attachment: {..._attachment, 'uploadedAtUtc': _replacementUploadedAt},
        ),
        _png,
      );
      expect(
        (await repository.preparationStatus()).counts[FlightFeed.scheduled],
        2,
      );
    },
  );
}

const _tailFlight = 'tail-flight';
const _preparedIds = ['signed-flight', _tailFlight];
const _replacementUploadedAt = '2026-12-10T15:55:00.1234567Z';

Future<FlightsRepository> _mediaRepository(
  Future<http.Response> Function(http.Request) read,
) async {
  FlutterSecureStorage.setMockInitialValues({});
  final directory = await Directory.systemTemp.createTemp(
    'nags-preparation-replacement',
  );
  addTearDown(() => directory.delete(recursive: true));
  final session = OperationsSession(
    baseUrl: Uri.https('operations.example.test'),
    client: MockClient(read),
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

class _ReplacementFixture {
  bool offline = false;
  bool updated = false;
  bool rejectLastMedia = false;
  Completer<void>? lastMediaRequested;
  Completer<void>? lastMediaRelease;

  Future<http.Response> read(http.Request request) async {
    final path = request.url.path;
    if (path == '/api/v1/identity/auth/mobile/login') {
      final claims = base64Url.encode(
        utf8.encode('{"sub":"replacement-owner"}'),
      );
      return _json({
        'accessToken': 'e30.$claims.fixture',
        'accessTokenExpiresAtUtc': '2099-03-08T08:00:00Z',
        'refreshToken': 'fixture-refresh-token',
        'refreshTokenExpiresAtUtc': '2099-03-09T08:00:00Z',
      });
    }
    if (offline) fail('Offline reads must use the previously prepared files.');
    if (path == '$flightsPath/$_tailFlight') return http.Response('', 403);
    if (path == '$flightsPath/details/batch') {
      expect(jsonDecode(request.body), {'flightIds': _preparedIds});
      return _json({
        'items': [
          for (final id in _preparedIds)
            {
              ..._detail,
              'id': id,
              'rowVersion': updated ? 'replacement' : 'previous',
              'tasks': [
                {
                  'id': 'inspection',
                  'attachments': [
                    {
                      'id': 'evidence',
                      'fileName': 'evidence.png',
                      'contentType': 'image/png',
                      'uploadedAtUtc': updated
                          ? _replacementUploadedAt
                          : _uploadedAt,
                    },
                  ],
                },
              ],
            },
        ],
        'missingFlightIds': [],
      });
    }
    if (path.endsWith('/departure-signatures/departure') ||
        path.endsWith('/tasks/inspection/attachments/evidence')) {
      if (path.startsWith('$flightsPath/$_tailFlight/') &&
          request.url.queryParameters['expectedUploadedAt'] ==
              _replacementUploadedAt) {
        lastMediaRequested?.complete();
        await lastMediaRelease?.future;
        if (rejectLastMedia) return http.Response('', 503);
      }
      return http.Response.bytes(
        _png,
        200,
        headers: {'content-type': 'image/png'},
      );
    }
    final items = request.url.queryParameters['category'] == 'MyFlights'
        ? [
            for (final id in _preparedIds) {..._card, 'id': id},
          ]
        : const [];
    return _json({
      'page': 1,
      'hasNextPage': false,
      'totalCount': items.length,
      'items': items,
      'stationId': 'station',
      'asOfUtc': _now.toIso8601String(),
      'windowStartUtc': _now
          .subtract(const Duration(hours: 12))
          .toIso8601String(),
      'windowEndUtc': _now.add(const Duration(hours: 12)).toIso8601String(),
    });
  }
}

const _flightPath = '$flightsPath/signed-flight';
final _now = DateTime.utc(2026, 12, 10, 16);
const _updatedAt = '2026-12-10T15:10:00.1234567Z';
const _rampSignatureUpdatedAt = '2026-12-10T15:40:00.1234567Z';
const _uploadedAt = '2026-12-10T15:02:00.1234567Z';
const _rampUploadedAt = '2026-12-10T15:35:00.1234567Z';
const _signatureVersion =
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFElEQVR4nGOQVNb9n6Ih958BxgAAMb0GIw11JEEAAAAASUVORK5CYII=',
);

const _card = <String, dynamic>{
  'id': 'signed-flight',
  'stationId': 'station',
  'stationTimeZoneId': 'America/Chicago',
  'flightNumber': 'NG221',
  'scheduledArrivalUtc': '2026-12-10T14:00:00Z',
  'scheduledDepartureUtc': '2026-12-10T15:00:00Z',
  'visibilityPolicyVersion': 1,
  'hasArrivalSubmission': true,
  'hasDepartureSubmission': true,
  'hasCancellationSubmission': false,
  'hasOpenReturnToRamp': false,
  'latestDepartureAtUtc': '2026-12-10T15:05:00Z',
};

const _detail = <String, dynamic>{
  ..._card,
  'currentStaffMemberId': 'fixture-employee',
  'arrivalSubmissions': [
    {'ata': '2026-12-10T14:00:00Z'},
  ],
  'departureSubmissions': [
    {
      'id': 'departure',
      'atd': '2026-12-10T15:05:00Z',
      'hasSignature': true,
      'signatureVersion': _signatureVersion,
      'updatedAtUtc': _updatedAt,
      'createdAtUtc': '2026-12-10T15:05:00Z',
    },
  ],
  'tasks': [
    {
      'id': 'inspection',
      'attachments': [_attachment],
    },
  ],
};

const _attachment = {
  'id': 'evidence',
  'fileName': 'evidence.png',
  'contentType': 'image/png',
  'uploadedAtUtc': _uploadedAt,
};
const _rampAttachment = {
  'id': 'ramp-evidence',
  'fileName': 'ramp-evidence.png',
  'contentType': 'image/png',
  'uploadedAtUtc': _rampUploadedAt,
};

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);
