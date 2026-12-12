import 'package:flutter_test/flutter_test.dart';
import 'package:operations_system_flutter/features/work/work_record_review.dart';
import 'package:operations_system_flutter/features/work/work_rules.dart';

const _id = 'rtr-id';
const _arrival = '2026-12-10T14:00:00Z';
const _halfway = '2026-12-10T14:30:00Z';
const _departure = '2026-12-10T15:00:00Z';
const _later = '2026-12-10T15:05:00Z';
const _signed = '2026-12-10T14:59:59Z';
const _bytes = 'Zml4dHVyZQ==';

void main() {
  test(
    'local clears and authoritative timestamp ticks merge independently',
    () {
      final base = _occurrence(
        arrivalAt: '2026-12-10T14:00:00.0000001Z',
        signedAt: _signed,
      );
      final latest = {
        ...base,
        'arrivedAtUtc': '2026-12-10T14:00:00.0000002Z',
        'departedAtUtc': _later,
        'departureRemarks': 'Latest departure',
        'tasks': [_task('recorded-new')],
      };
      final saved = _input(base)
        ..['arrival'] = {
          'arrivedAtUtc': '2026-12-10T08:00:00.0000001-06:00',
          'remarks': null,
        };
      final result = _merge(base, saved, latest);
      expect(result.problem, isNull);
      expect(result.body, {
        'arrival': {'arrivedAtUtc': latest['arrivedAtUtc'], 'remarks': null},
        'departure': {'departedAtUtc': _later, 'remarks': 'Latest departure'},
        'services': [],
        'tasks': [_change(_task('recorded-new'), task: true)],
      });
    },
  );

  test(
    'parent field overlaps require an explicit saved or recorded choice',
    () {
      final base = _occurrence();
      final latest = {
        ...base,
        'arrivalRemarks': 'Recorded arrival',
        'departedAtUtc': _later,
      };
      final saved = _input({
        ...base,
        'arrivalRemarks': 'Saved arrival',
        'departureRemarks': 'Saved departure',
      });
      expect(
        _merge(base, saved, latest).problem,
        WorkRecordReviewProblem.concurrentEdit,
      );
      expect(_merge(base, saved, latest, preferSaved: true).body!['arrival'], {
        'arrivedAtUtc': _arrival,
        'remarks': 'Saved arrival',
      });
      final retain = _merge(base, saved, latest, preferRecorded: true);
      expect(retain.problem, isNull);
      expect(retain.body!['arrival'], {
        'arrivedAtUtc': _arrival,
        'remarks': 'Recorded arrival',
      });
      expect(retain.body!['departure'], {
        'departedAtUtc': _later,
        'remarks': 'Saved departure',
      });
      expect(
        _merge(
          base,
          saved,
          latest,
          preferSaved: true,
          preferRecorded: true,
        ).problem,
        WorkRecordReviewProblem.invalidInput,
      );
    },
  );

  test('an untouched open departure preserves a close made online', () {
    final base = _occurrence(departureAt: null);
    final recorded = _occurrence(signedAt: _signed);
    final saved = _input({...base, 'arrivalRemarks': 'Saved arrival'})
      ..remove('departure');
    expect(_merge(base, saved, recorded).body!['departure'], {
      'departedAtUtc': _departure,
      'remarks': 'Original departure',
    });
  });

  test('clearing a modified departure requires deletion consent', () {
    final base = _occurrence(signedAt: _signed);
    final recorded = {...base, 'signatureSignedAtUtc': _departure};
    final saved = _input({...base, 'arrivalRemarks': 'Saved arrival'})
      ..['departure'] = null;
    expect(
      _merge(base, saved, recorded).problem,
      WorkRecordReviewProblem.changedDeletion,
    );
    final confirmed = _merge(base, saved, recorded, allowChangedDeletion: true);
    expect(confirmed.problem, isNull);
    expect(confirmed.body, containsPair('departure', null));
    expect(
      _merge(base, saved, recorded, preferRecorded: true).body!['departure'],
      {'departedAtUtc': _departure, 'remarks': 'Original departure'},
    );
  });

  test(
    'a recorded reopen stays open unless the operator resolves a saved edit',
    () {
      final base = _occurrence();
      final recorded = _occurrence(departureAt: null);
      final saved = _input({
        ...base,
        'arrivalRemarks': 'Saved arrival',
        'departureRemarks': 'Saved departure',
      });
      expect(_merge(base, _input(base), recorded), (body: null, problem: null));
      expect(
        _merge(base, saved, recorded).problem,
        WorkRecordReviewProblem.concurrentEdit,
      );
      expect(
        _merge(base, saved, recorded, preferSaved: true).body!['departure'],
        {'departedAtUtc': _departure, 'remarks': 'Saved departure'},
      );
      expect(
        _merge(base, saved, recorded, preferRecorded: true).body!['departure'],
        isNull,
      );
    },
  );

  test('signature commands require real local intent and resolve overlaps', () {
    final base = _occurrence(signedAt: _signed);
    final latest = {...base, 'signatureSignedAtUtc': _departure};
    final saved = _input({...base, 'arrivalRemarks': 'Saved arrival'});
    final departure = saved['departure'] as WorkJson;
    departure['signatureContent'] = _bytes;
    departure['signatureSignedAtUtc'] = _later;
    expect(
      _merge(base, saved, latest).problem,
      WorkRecordReviewProblem.concurrentEdit,
    );
    expect(_merge(base, saved, latest, preferSaved: true).body!['departure'], {
      'departedAtUtc': _departure,
      'remarks': 'Original departure',
      'signatureContent': _bytes,
      'signatureSignedAtUtc': _later,
      'signatureFileName': 'signature.png',
      'signatureContentType': 'image/png',
    });
    expect(
      _merge(base, saved, latest, preferRecorded: true).body!['departure'],
      {'departedAtUtc': _departure, 'remarks': 'Original departure'},
    );
    departure['removeSignature'] = true;
    expect(
      _merge(base, saved, base).problem,
      WorkRecordReviewProblem.invalidInput,
    );
    departure.remove('signatureContent');
    expect(
      _merge(base, saved, base).problem,
      WorkRecordReviewProblem.invalidInput,
    );
    departure.remove('signatureSignedAtUtc');
    expect(
      _merge(base, saved, latest).problem,
      WorkRecordReviewProblem.concurrentEdit,
    );
    expect(_merge(base, saved, latest, preferSaved: true).body!['departure'], {
      'departedAtUtc': _departure,
      'remarks': 'Original departure',
      'removeSignature': true,
    });
    expect(_merge(base, saved, _occurrence()).body!['departure'], {
      'departedAtUtc': _departure,
      'remarks': 'Original departure',
    });
  });

  test('exact performer IDs distinguish periods for the same employee', () {
    final first = _person('first');
    final second = _person('second', start: _halfway, end: _departure);
    final row = _service('main', people: [first, second]);
    final base = _occurrence(services: [row]);
    final savedRow = {
      ...row,
      'notes': 'Local work note',
      'performers': [
        first,
        {...second, 'endUtc': _later},
      ],
    };
    final recordedRow = {
      ...row,
      'customerReferenceNumber': 'RECORDED-REF',
      'performers': [
        second,
        {...first, 'endUtc': _halfway},
      ],
    };
    final saved = _input({
      ...base,
      'services': [savedRow],
    });
    final latest = {
      ...base,
      'departedAtUtc': _later,
      'services': [recordedRow, _service('recorded-new')],
    };
    final result = _merge(base, saved, latest);
    expect(result.problem, isNull);
    final input = (result.body!['services'] as List).first['input'] as WorkJson;
    expect(input['notes'], 'Local work note');
    expect(input['customerReferenceNumber'], 'RECORDED-REF');
    expect(input['performers'], [
      {...second, 'endUtc': _later},
      {...first, 'endUtc': _halfway},
    ]);
    expect(
      (result.body!['services'] as List).last,
      _change(_service('recorded-new')),
    );
  });

  test(
    'whole collections drop only saved deletions and retain online additions',
    () {
      final removed = _service('removed');
      final added = _service('recorded-new');
      final base = _occurrence(services: [removed]);
      final saved = _input({
        ...base,
        'arrivalRemarks': 'Saved arrival',
        'services': [],
      });
      final recorded = {
        ...base,
        'services': [removed, added],
      };
      expect(_merge(base, saved, recorded).body!['services'], [_change(added)]);
      final changed = {...removed, 'notes': 'Changed online'};
      recorded['services'] = [changed, added];
      expect(
        _merge(base, saved, recorded).problem,
        WorkRecordReviewProblem.changedDeletion,
      );
      expect(
        _merge(
          base,
          saved,
          recorded,
          allowChangedDeletion: true,
        ).body!['services'],
        [_change(added)],
      );
      expect(
        _merge(base, saved, recorded, preferRecorded: true).body!['services'],
        [_change(changed), _change(added)],
      );
    },
  );

  test('a remotely removed row cannot be silently resurrected', () {
    final row = _service('recorded');
    final base = _occurrence(services: [row]);
    final recorded = _occurrence();
    expect(_merge(base, _input(base), recorded), (body: null, problem: null));
    final local = _input({
      ...base,
      'arrivalRemarks': 'Saved arrival',
      'services': [
        {...row, 'notes': 'Saved change'},
      ],
    });
    expect(
      _merge(base, local, recorded).problem,
      WorkRecordReviewProblem.missingTarget,
    );
    expect(
      _merge(base, local, recorded, preferSaved: true).problem,
      WorkRecordReviewProblem.missingTarget,
    );
    expect(
      _merge(base, local, recorded, preferRecorded: true).body!['services'],
      isEmpty,
    );
  });

  test(
    'preserves retained media and sends bytes only for new immutable IDs',
    () {
      final keep = _file('retained');
      final remove = _file('remove');
      final remote = _file('recorded');
      final row = _service('work', files: [keep, remove]);
      final base = _occurrence(services: [row]);
      final recorded = {
        ...base,
        'services': [
          {
            ...row,
            'attachments': [keep, remove, remote],
          },
        ],
      };
      final newFile = {..._file('saved-new'), 'content': _bytes};
      final saved = _input({
        ...base,
        'services': [
          {...row, 'notes': 'Saved'},
        ],
      });
      final delta = (saved['services'] as List).single['input'] as WorkJson;
      final omitted = _merge(base, saved, recorded).body!;
      expect(
        (omitted['services'] as List).single['input'].containsKey(
          'attachments',
        ),
        isFalse,
      );
      delta['attachments'] = [keep, newFile];
      final result = _merge(base, saved, recorded);
      expect(result.problem, isNull);
      final media =
          (result.body!['services'] as List).single['input']['attachments']
              as List;
      expect(media.map((file) => file['id']), [
        'retained',
        'recorded',
        'saved-new',
      ]);
      expect(media.map((file) => file['content']), [null, null, _bytes]);
      delta['attachments'] = [
        {...keep, 'content': _bytes},
      ];
      expect(
        _merge(base, saved, recorded).problem,
        WorkRecordReviewProblem.identityConflict,
      );
    },
  );

  test('a calculation-mode conflict resolves the usage tuple as one unit', () {
    final quantityTool = _resource('equipment', quantity: 2);
    final task = _task('work', tools: [quantityTool]);
    final base = _occurrence(tasks: [task]);
    final recorded = {
      ...base,
      'tasks': [
        {
          ...task,
          'tools': [
            {...quantityTool, 'quantity': 3, 'notes': 'Recorded equipment'},
          ],
        },
      ],
    };
    final saved = _input({
      ...base,
      'arrivalRemarks': 'Saved arrival',
      'tasks': [
        {
          ...task,
          'tools': [
            {
              ..._resource('equipment', start: _arrival, end: _halfway),
              'resourceId': 'duration-metered-item',
            },
          ],
        },
      ],
    });
    expect(
      _merge(base, saved, recorded).problem,
      WorkRecordReviewProblem.concurrentEdit,
    );
    final kept = _merge(base, saved, recorded, preferSaved: true);
    final row = (kept.body!['tasks'] as List).single['input']['tools'][0];
    expect(row, {
      'id': 'equipment',
      'resourceId': 'duration-metered-item',
      'quantity': null,
      'startUtc': _arrival,
      'endUtc': _halfway,
      'notes': 'Recorded equipment',
    });
    final retained = _merge(base, saved, recorded, preferRecorded: true);
    expect((retained.body!['tasks'] as List).single['input']['tools'][0], {
      ...quantityTool,
      'quantity': 3,
      'notes': 'Recorded equipment',
    });
  });

  test(
    'rejects foreign occurrences, missing sets, and reparented child IDs',
    () {
      final attachment = _file('recorded-media');
      final original = _service('original', files: [attachment]);
      final newRow = _service('new');
      final base = _occurrence(services: [original]);
      final valid = _input(base);
      expect(
        _merge(base, valid, {...base, 'id': 'different'}).problem,
        WorkRecordReviewProblem.identityConflict,
      );
      expect(
        _merge(base, valid, {...base, 'sequence': 3}).problem,
        WorkRecordReviewProblem.identityConflict,
      );
      expect(
        _merge(base, {...valid}..remove('tasks'), base).problem,
        WorkRecordReviewProblem.invalidInput,
      );
      final doubleId = {
        ...valid,
        'services': [
          _change(original),
          _change({...original, 'id': 'ORIGINAL'}),
        ],
      };
      expect(
        _merge(base, doubleId, base).problem,
        WorkRecordReviewProblem.invalidInput,
      );
      final movedMedia = {
        ...valid,
        'services': [
          _change({
            ...newRow,
            'attachments': [
              {...attachment, 'content': _bytes},
            ],
          }, includeAttachments: true),
        ],
      };
      expect(
        _merge(base, movedMedia, base).problem,
        WorkRecordReviewProblem.identityConflict,
      );
      final movedPeriod = {
        ...valid,
        'services': [
          _change({...newRow, 'performers': original['performers']}),
        ],
      };
      expect(
        _merge(base, movedPeriod, base).problem,
        WorkRecordReviewProblem.identityConflict,
      );
    },
  );

  test(
    'cannot combine independent edits into backwards occurrence chronology',
    () {
      final base = _occurrence();
      final saved = _input({...base, 'arrivedAtUtc': _halfway});
      final recorded = {...base, 'departedAtUtc': '2026-12-10T14:20:00Z'};
      expect(
        _merge(base, saved, recorded).problem,
        WorkRecordReviewProblem.concurrentEdit,
      );
    },
  );

  test('semantic equality and reordered records need no submission', () {
    final first = _task('first', tools: [_resource('tool', quantity: '2.00')]);
    final second = _task('second');
    final base = _occurrence(tasks: [first, second]);
    final saved = _input({
      ...base,
      'arrivedAtUtc': '2026-12-10T08:00:00-06:00',
      'tasks': [
        second,
        {
          ...first,
          'id': 'FIRST',
          'tools': [_resource('tool', quantity: 2)],
        },
      ],
    });
    expect(_merge(base, saved, base), (body: null, problem: null));
  });
}

({WorkJson? body, WorkRecordReviewProblem? problem}) _merge(
  WorkJson base,
  WorkJson saved,
  WorkJson recorded, {
  bool preferSaved = false,
  bool preferRecorded = false,
  bool allowChangedDeletion = false,
}) => mergeReturnToRampReview(
  occurrenceId: _id,
  base: base,
  saved: saved,
  recorded: recorded,
  preferSaved: preferSaved,
  preferRecorded: preferRecorded,
  allowChangedDeletion: allowChangedDeletion,
);

WorkJson _occurrence({
  String arrivalAt = _arrival,
  String? departureAt = _departure,
  String? signedAt,
  List<WorkJson> services = const [],
  List<WorkJson> tasks = const [],
}) => {
  'id': _id,
  'sequence': 2,
  'arrivedAtUtc': arrivalAt,
  'arrivalRemarks': 'Original arrival',
  'receivedByStaffMemberId': 'receiver',
  'departedAtUtc': departureAt,
  'departureRemarks': departureAt == null ? null : 'Original departure',
  'handledByStaffMemberId': departureAt == null ? null : 'handler',
  'hasSignature': signedAt != null,
  'signatureSignedAtUtc': signedAt,
  'isOpen': departureAt == null,
  'services': services,
  'tasks': tasks,
};

WorkJson _input(WorkJson occurrence) => {
  'arrival': {
    'arrivedAtUtc': occurrence['arrivedAtUtc'],
    'remarks': occurrence['arrivalRemarks'],
  },
  'departure': occurrence['departedAtUtc'] == null
      ? null
      : {
          'departedAtUtc': occurrence['departedAtUtc'],
          'remarks': occurrence['departureRemarks'],
        },
  'services': [
    for (final row in workRows(occurrence['services'])) _change(row),
  ],
  'tasks': [
    for (final row in workRows(occurrence['tasks'])) _change(row, task: true),
  ],
};

WorkJson _change(
  WorkJson row, {
  bool task = false,
  bool includeAttachments = false,
}) => {
  'recordId': row['id'],
  'input': workRecordInput(
    row,
    task: task,
    preserveAttachments: includeAttachments,
  ),
};

WorkJson _service(
  String id, {
  List<WorkJson>? people,
  List<WorkJson> files = const [],
}) => {
  'id': id,
  'serviceId': 'service',
  'startUtc': _arrival,
  'endUtc': _departure,
  'notes': 'Original work',
  'performers': people ?? [_person('person-$id')],
  'attachments': files,
};

WorkJson _task(String id, {List<WorkJson> tools = const []}) => _service(id)
  ..remove('serviceId')
  ..addAll({
    'taskType': 0,
    'tools': tools,
    'materials': [],
    'generalSupports': [],
  });

WorkJson _person(String id, {String start = _arrival, String? end}) => {
  'id': id,
  'staffMemberId': 'same-staff',
  'startUtc': start,
  'endUtc': end,
};

WorkJson _resource(String id, {Object? quantity, String? start, String? end}) =>
    {
      'id': id,
      'resourceId': 'catalog-$id',
      'quantity': quantity,
      'startUtc': start,
      'endUtc': end,
      'notes': null,
    };

WorkJson _file(String id) => {
  'id': id,
  'kind': 2,
  'fileName': '$id.pdf',
  'contentType': 'application/pdf',
  'uploadedAtUtc': _arrival,
};
