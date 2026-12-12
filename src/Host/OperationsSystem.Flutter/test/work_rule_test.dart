import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:operations_system_flutter/data/operations_queue.dart';
import 'package:operations_system_flutter/features/work/work_media.dart';
import 'package:operations_system_flutter/features/work/work_projection.dart';
import 'package:operations_system_flutter/features/work/work_rules.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

void main() {
  setUpAll(tz.initializeTimeZones);

  test(
    'voice notes keep the flight attachment contract and original bytes',
    () {
      final container = Uint8List.fromList([
        0,
        0,
        0,
        20,
        ...'ftyp'.codeUnits,
        ...'M4A '.codeUnits,
      ]);
      final attachment = createWorkAttachment('voice-note.m4a', container);
      expect(attachment['kind'], 1);
      expect(attachment['contentType'], 'audio/mp4');
      expect(workAttachmentBytes(attachment), orderedEquals(container));
      expect(
        () => createWorkAttachment('voice-note.m4a', Uint8List(12)),
        throwsFormatException,
      );
    },
  );

  test(
    'station-local conversion preserves an unchanged ambiguous time only',
    () {
      final zone = tz.getLocation('America/Chicago');
      final repeated = DateTime.utc(2026, 11, 1, 1, 30);
      final original = DateTime.utc(2026, 11, 1, 7, 30, 14);
      expect(stationTimeToUtc(zone, repeated, original: original), original);
      expect(stationTimeToUtc(zone, repeated), isNull);
      expect(stationTimeToUtc(zone, DateTime.utc(2026, 3, 8, 2, 30)), isNull);
      expect(
        stationTimeToUtc(zone, DateTime.utc(2026, 11, 1, 2, 30)),
        DateTime.utc(2026, 11, 1, 8, 30),
      );
    },
  );

  test(
    'work rules permit adjacent periods and reject open or exact overlaps',
    () {
      final first = DateTime.utc(2026, 12, 10, 9);
      final next = DateTime.utc(2026, 12, 10, 10);
      expect(workPeriodsOverlap(first, next, next, null), isFalse);
      expect(workPeriodsOverlap(first, null, next, null), isTrue);
      expect(workPeriodsOverlap(first, first, first, first), isTrue);
      expect(workPeriodsOverlap(first, first, first, next), isFalse);
    },
  );

  test('combined request sends only changed records and exact deletes', () {
    const original = <WorkJson>[
      {
        'id': 'keep',
        'serviceId': 'service',
        'startUtc': '2026-12-10T12:00:00Z',
      },
      {
        'id': 'remove',
        'serviceId': 'other',
        'startUtc': '2026-12-10T12:00:00Z',
      },
    ];
    const edited = <WorkJson>[
      {
        'id': 'keep',
        'serviceId': 'service',
        'startUtc': '2026-12-10T12:00:00Z',
      },
      {'id': 'draft', 'serviceId': 'service'},
      {
        'id': 'new',
        'serviceId': 'service',
        'startUtc': '2026-12-10T13:00:00Z',
        '_attachmentsEdited': true,
        'attachments': [
          {
            'id': 'media',
            'kind': 2,
            'fileName': 'work.pdf',
            'contentType': 'application/pdf',
            'content': 'JVBERi0=',
          },
        ],
      },
    ];
    final changes = workRecordChanges(original, edited, task: false);
    expect(changes.map((item) => item['recordId']), ['new', 'remove']);
    final input = asWorkJson(changes.first['input'])!;
    final attachment = workRows(input['attachments']).single;
    expect(attachment['id'], 'media');
    expect(attachment['content'], 'JVBERi0=');
    expect(changes.last['input'], isNull);
  });

  test(
    'retained attachment references and deliberate removal are distinct',
    () {
      const row = <String, dynamic>{
        'id': 'row',
        'serviceId': 'service',
        'startUtc': '2026-12-10T12:00:00Z',
        'attachments': [
          {
            'id': 'a',
            'kind': 0,
            'fileName': 'a.png',
            'contentType': 'image/png',
          },
        ],
      };
      expect(
        workRecordInput(row, task: false).containsKey('attachments'),
        isFalse,
      );
      final input = workRecordInput({
        ...row,
        '_attachmentsEdited': true,
        'attachments': [],
      }, task: false);
      expect(input['attachments'], isEmpty);
      final rtrInput = workRecordInput(
        row,
        task: false,
        preserveAttachments: true,
      );
      expect(workRows(rtrInput['attachments']).single['id'], 'a');
      expect(
        workRows(rtrInput['attachments']).single.containsKey('content'),
        isFalse,
      );
    },
  );

  test('closing parent work requires staff and duration resources to end', () {
    const start = '2026-12-10T12:00:00Z';
    const end = '2026-12-10T13:00:00Z';
    final row = <String, dynamic>{
      'taskType': 0,
      'startUtc': start,
      'endUtc': end,
      'performers': <WorkJson>[
        {'id': 'one', 'staffMemberId': 'operator', 'startUtc': start},
      ],
    };
    String? validate() =>
        validateWorkRecord(row, task: true, arrival: null, departure: null);
    expect(validate(), contains('every performer'));
    workRows(row['performers']).first['endUtc'] = end;
    row['tools'] = <WorkJson>[
      {'id': 'tool', 'resourceId': 'tool-catalog', 'startUtc': start},
    ];
    expect(validate(), contains('duration resource'));
    row['tools'] = <WorkJson>[
      {
        'id': 'tool',
        'resourceId': 'tool-catalog',
        'quantity': '9999999999999999.99',
      },
    ];
    expect(validate(), isNull);
    expect(validWorkQuantity('9999999999999999.999'), isFalse);
    expect(validWorkQuantity('0.00'), isFalse);
  });

  test('only own reports or server-authorized peers can target actuals', () {
    final flight = <String, dynamic>{
      'currentStaffMemberId': 'me',
      'canSaveArrival': true,
      'approvalStatus': 'NotApproved',
    };
    final foreign = <String, dynamic>{
      'id': 'report',
      'submittedByEmployee': {'staffMemberId': 'someone-else'},
    };
    expect(mayEditActual(flight, foreign, arrival: true), isFalse);
    flight['isAdHocFlight'] = true;
    expect(mayEditActual(flight, foreign, arrival: true), isTrue);
    flight['approvalStatus'] = 'PendingRtr';
    expect(mayEditActual(flight, foreign, arrival: true), isFalse);
  });

  test('pending projection replaces records for display without mutating server data', () {
    final server = <String, dynamic>{
      'id': 'flight',
      'currentStaffMemberId': 'me',
      'services': <WorkJson>[
        {'id': 'service', 'startUtc': '2026-12-10T12:00:00Z'},
      ],
    };
    final queued = QueuedOperation(
      id: 'save',
      label: 'Flight',
      method: 'PUT',
      path: '/api/v1/operations/flights/flight/operations-batch',
      createdAt: DateTime.utc(2026, 12, 10),
    );
    final projected = applyFlightWorkProjection(server, queued, {
      'arrival': {'ata': '2026-12-10T11:50:00Z'},
      'serviceChanges': [
        {
          'recordId': 'service',
          'input': {'endUtc': '2026-12-10T13:00:00Z'},
        },
      ],
    });
    expect(projected['localWorkStatus'], 'Saved on this device');
    expect(projected['completedWorkCount'], 1);
    expect(projected['hasArrivalSubmission'], isTrue);
    expect(workRows(server['services']).single['endUtc'], isNull);
    expect(server.containsKey('hasArrivalSubmission'), isFalse);
  });
}
