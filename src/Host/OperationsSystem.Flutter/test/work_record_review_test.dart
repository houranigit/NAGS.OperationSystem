import 'package:flutter_test/flutter_test.dart';
import 'package:operations_system_flutter/features/work/work_record_review.dart';
import 'package:operations_system_flutter/features/work/work_rules.dart';

const _start = '2026-12-10T14:00:00Z';
const _end = '2026-12-10T15:00:00Z';
const _earlier = '2026-12-10T14:30:00Z';
const _later = '2026-12-10T15:05:00Z';
const _fileData = 'Zml4dHVyZQ==';

void main() {
  test(
    'service edits inherit live fields and performers outside the local change',
    () {
      final base = _service(performers: [_person('p1', 'employee-1')]);
      final recorded = {
        ...base,
        'startUtc': '2026-12-10T08:00:00-06:00',
        'customerReferenceNumber': 'NEW-ORDER',
        'performers': [
          {..._person('p1', 'employee-1'), 'startUtc': _earlier},
          _person('p2', 'employee-2'),
        ],
        'attachments': [_file('remote')],
      };
      final saved = workRecordInput(base, task: false)
        ..['notes'] = null
        ..['performers'] = [_person('p1', 'employee-1', end: _end)];

      final result = _merge(base: base, recorded: recorded, saved: saved);
      expect(result.problem, isNull);
      final merged = result.change!['input'] as WorkJson;
      expect(merged['notes'], isNull);
      expect(merged['startUtc'], '2026-12-10T08:00:00-06:00');
      expect(merged['customerReferenceNumber'], 'NEW-ORDER');
      expect(merged['performers'], [
        {..._person('p1', 'employee-1', end: _end), 'startUtc': _earlier},
        _person('p2', 'employee-2'),
      ]);
      expect(merged.containsKey('attachments'), isFalse);
    },
  );

  test(
    'task changes preserve current children and decimal-equivalent quantities',
    () {
      final quantity = _resource('tool-1', 'equipment-1', quantity: '2.00');
      final duration = _resource('mat-1', 'material-1', start: _start);
      final base = _task(tools: [quantity], materials: [duration]);
      final recorded = {
        ...base,
        'tools': [
          {...quantity, 'quantity': '2', 'notes': 'Observed by ramp'},
          _resource('tool-2', 'equipment-2', quantity: '3'),
        ],
        'generalSupports': [_resource('support-2', 'labor-2', start: _start)],
        'customerReferenceNumber': 'LIVE-REF',
      };
      final saved = workRecordInput(base, task: true)
        ..['materials'] = [
          {...duration, 'endUtc': _end},
        ]
        ..['tools'] = [
          {...quantity, 'quantity': '2.0'},
        ];

      final result = _merge(
        task: true,
        base: base,
        recorded: recorded,
        saved: saved,
      );
      expect(result.problem, isNull);
      final merged = result.change!['input'] as WorkJson;
      expect(merged['tools'], recorded['tools']);
      expect(merged['materials'], [
        {...duration, 'endUtc': _end},
      ]);
      expect(merged['generalSupports'], recorded['generalSupports']);
      expect(merged['customerReferenceNumber'], 'LIVE-REF');
    },
  );

  test('simultaneous edits require a fresh deliberate choice and retain unrelated live fields', () {
    final base = _service(performers: [_person('p1', 'employee-1')]);
    final live = {...base, 'notes': 'Recorded change', 'endUtc': _later};
    final saved = workRecordInput(base, task: false)
      ..['notes'] = 'Local change';
    expect(
      _merge(base: base, recorded: live, saved: saved).problem,
      WorkRecordReviewProblem.concurrentEdit,
    );
    final deliberate = _merge(
      base: base,
      recorded: live,
      saved: saved,
      preferSaved: true,
    );
    expect(deliberate.problem, isNull);
    expect(
      deliberate.change!['input'],
      allOf(
        containsPair('notes', 'Local change'),
        containsPair('endUtc', _later),
      ),
    );
  });

  test(
    'record and child deletions require consent if the server changed them',
    () {
      final person = _person('p1', 'employee-1');
      final base = _service(performers: [person], files: [_file('original')]);
      final live = {
        ...base,
        'performers': [
          {...person, 'endUtc': _end},
          _person('p2', 'employee-2'),
        ],
        'attachments': [_file('original'), _file('remote')],
      };
      expect(
        _merge(base: base, recorded: live, saved: null).problem,
        WorkRecordReviewProblem.changedDeletion,
      );
      expect(
        _merge(
          base: base,
          recorded: live,
          saved: null,
          allowChangedDeletion: true,
        ).change,
        {'recordId': 'record', 'input': null},
      );
      final saved = workRecordInput(base, task: false)..['performers'] = [];
      expect(
        _merge(base: base, recorded: live, saved: saved).problem,
        WorkRecordReviewProblem.changedDeletion,
      );
      final confirmed = _merge(
        base: base,
        recorded: live,
        saved: saved,
        allowChangedDeletion: true,
      );
      expect(confirmed.change!['input']['performers'], [
        _person('p2', 'employee-2'),
      ]);
      expect(
        (confirmed.change!['input'] as WorkJson).containsKey('attachments'),
        isFalse,
      );
      expect(_merge(base: base, recorded: null, saved: null).change, isNull);
    },
  );

  test(
    'removed and foreign targets cannot be silently recreated or retargeted',
    () {
      final person = _person('p1', 'employee-1');
      final base = _service(performers: [person]);
      final saved = workRecordInput(base, task: false)
        ..['performers'] = [
          {...person, 'endUtc': _end},
        ];
      final remoteReplacement = {
        ...base,
        'performers': [_person('replacement', 'employee-1')],
      };
      expect(
        _merge(base: base, recorded: null, saved: saved).problem,
        WorkRecordReviewProblem.missingTarget,
      );
      expect(
        _merge(base: base, recorded: remoteReplacement, saved: saved).problem,
        WorkRecordReviewProblem.missingTarget,
      );
      expect(
        _merge(
          base: base,
          recorded: {...base, 'id': 'foreign'},
          saved: saved,
        ).problem,
        WorkRecordReviewProblem.identityConflict,
      );
      expect(
        _merge(base: null, recorded: base, saved: saved).problem,
        WorkRecordReviewProblem.identityConflict,
      );
      final unchangedChild = workRecordInput(base, task: false)
        ..['notes'] = 'Local notes';
      final preserved = _merge(
        base: base,
        recorded: remoteReplacement,
        saved: unchangedChild,
      );
      expect(
        preserved.change!['input']['performers'],
        remoteReplacement['performers'],
      );
    },
  );

  test(
    'keeps immutable media, remote additions, and bytes for only new files',
    () {
      final base = _service(files: [_file('published'), _file('deleted')]);
      final recorded = {
        ...base,
        'attachments': [_file('published'), _file('deleted'), _file('remote')],
      };
      final saved = workRecordInput(base, task: false)
        ..['attachments'] = [
          {
            ..._file('published'),
            'fileName': 'pretend-replacement.pdf',
            'content': _fileData,
          },
          {..._file('new'), 'content': _fileData},
        ];
      final result = _merge(base: base, recorded: recorded, saved: saved);
      expect(result.problem, isNull);
      final files = workRows(result.change!['input']['attachments']);
      expect(files.map((row) => row['id']), ['published', 'remote', 'new']);
      expect(files.first['fileName'], 'published.pdf');
      expect(files.first.containsKey('content'), isFalse);
      expect(files.first.containsKey('uploadedAtUtc'), isFalse);
      expect(files.last['content'], _fileData);
      final unavailable = workRecordInput(base, task: false)
        ..['attachments'] = [_file('unverified')];
      expect(
        _merge(base: base, recorded: recorded, saved: unavailable).problem,
        WorkRecordReviewProblem.unavailableAttachment,
      );
    },
  );

  test('legacy sparse review inherits server fields and maps known semantic child identities', () {
    final base = _task(
      tools: [_resource('current-tool', 'equipment', quantity: '3.25')],
      files: [_file('published')],
    );
    final recorded = {
      ...base,
      'performers': [
        _person('known', 'employee-1', notes: 'Recorded person'),
        _person('remote', 'employee-2'),
      ],
    };
    final sparse = {
      'taskType': -1,
      'notes': '  ',
      'endUtc': _end,
      'performers': [_person('old-local-id', 'employee-1', end: _end)],
      'tools': [
        {'id': 'old-tool', 'resourceId': 'equipment', 'quantity': '4.25'},
      ],
      'attachments': [
        {
          ..._file('published'),
          'fileName': 'ignored.pdf',
          'content': _fileData,
        },
      ],
    };
    final result = _merge(
      task: true,
      base: null,
      recorded: recorded,
      saved: sparse,
      legacy: true,
    );
    expect(result.problem, isNull);
    final merged = result.change!['input'] as WorkJson;
    expect(merged['notes'], 'Original note');
    expect(merged['taskType'], 0);
    expect(merged['performers'], [
      _person('known', 'employee-1', end: _end, notes: 'Recorded person'),
      {..._person('remote', 'employee-2'), 'notes': null},
    ]);
    expect(merged['tools'], [
      _resource('current-tool', 'equipment', quantity: '4.25'),
    ]);
    expect(merged.containsKey('attachments'), isFalse);
    expect(
      _merge(
        task: true,
        base: null,
        recorded: null,
        saved: sparse,
        legacy: true,
      ).problem,
      WorkRecordReviewProblem.missingTarget,
    );
  });

  test('new work keeps its identity and does not claim a different existing record', () {
    final live = _service(performers: [_person('one', 'employee')]);
    final saved = workRecordInput(live, task: false);
    final create = _merge(base: null, recorded: null, saved: saved);
    expect(create.change, {'recordId': 'record', 'input': saved});
    expect(_merge(base: null, recorded: live, saved: saved), (
      change: null,
      problem: null,
    ));
    expect(
      _merge(
        base: null,
        recorded: {...live, 'serviceId': 'other'},
        saved: saved,
      ).problem,
      WorkRecordReviewProblem.identityConflict,
    );
    final privateAttachment = {
      ...saved,
      'attachments': [_file('reference')],
    };
    expect(
      _merge(base: null, recorded: null, saved: privateAttachment).problem,
      WorkRecordReviewProblem.unavailableAttachment,
    );
  });

  test('different offset representations do not hide distinct server timestamp ticks', () {
    final base = {..._service(), 'startUtc': '2026-12-10T14:00:00.0000001Z'};
    final recorded = {...base, 'startUtc': '2026-12-10T14:00:00.0000002Z'};
    final input = workRecordInput(base, task: false)
      ..['startUtc'] = '2026-12-10T08:00:00.0000001-06:00'
      ..['notes'] = 'Local note';
    final inherited = _merge(base: base, recorded: recorded, saved: input);
    expect(inherited.change!['input']['startUtc'], recorded['startUtc']);
    input['startUtc'] = '2026-12-10T08:00:00.0000003-06:00';
    expect(
      _merge(base: base, recorded: recorded, saved: input).problem,
      WorkRecordReviewProblem.concurrentEdit,
    );
  });

  test('close-only may fill missing Ends but cannot change content or existing periods', () {
    final tool = _resource('tool-1', 'equipment-1', start: _start);
    final recorded = _task(
      tools: [
        tool,
        _resource('tool-2', 'equipment-2', quantity: '2'),
      ],
      performers: [
        _person('open', 'employee-1'),
        _person('closed', 'employee-2', end: _earlier),
      ],
      files: [_file('retained')],
    );
    final desired = workRecordInput(recorded, task: true)
      ..['endUtc'] = _end
      ..['performers'] = [
        _person('open', 'employee-1', end: _end),
        _person('closed', 'employee-2', end: _earlier),
      ]
      ..['tools'] = [
        {...tool, 'endUtc': _earlier},
        _resource('tool-2', 'equipment-2', quantity: '2.00'),
      ];
    bool closes(WorkJson input, {bool closeOnly = true, WorkJson? live}) =>
        isWorkRecordCompletion(
          task: true,
          recorded: live ?? recorded,
          input: input,
          closeOnly: closeOnly,
        );
    expect(closes(desired), isTrue);
    expect(closes(desired, closeOnly: false), isFalse);
    expect(closes({...desired, 'attachments': []}), isFalse);
    expect(closes({...desired, 'notes': 'New note'}), isFalse);
    expect(closes({...desired, 'endUtc': null}), isFalse);
    expect(closes({...desired, 'tools': recorded['tools']}), isFalse);
    expect(
      closes({
        ...desired,
        'performers': [
          _person('open', 'employee-1', end: _end),
          _person('closed', 'employee-2', end: _later),
        ],
      }),
      isFalse,
    );
    expect(closes(desired, live: {...recorded, 'endUtc': _earlier}), isFalse);
    expect(
      closes({
        ...workRecordInput(recorded, task: true),
        'endUtc': _end,
      }, closeOnly: false),
      isTrue,
    );
  });
}

({WorkJson? change, WorkRecordReviewProblem? problem}) _merge({
  bool task = false,
  required WorkJson? base,
  required WorkJson? recorded,
  required WorkJson? saved,
  bool legacy = false,
  bool preferSaved = false,
  bool allowChangedDeletion = false,
}) => mergeWorkRecordReview(
  task: task,
  change: {'recordId': 'record', 'input': saved},
  base: base,
  recorded: recorded,
  legacy: legacy,
  preferSaved: preferSaved,
  allowChangedDeletion: allowChangedDeletion,
);

WorkJson _service({
  List<WorkJson> performers = const [],
  List<WorkJson> files = const [],
}) => {
  'id': 'record',
  'serviceId': 'service',
  'startUtc': _start,
  'endUtc': null,
  'notes': 'Original note',
  'performers': performers,
  'attachments': files,
};

WorkJson _task({
  List<WorkJson> performers = const [],
  List<WorkJson> tools = const [],
  List<WorkJson> materials = const [],
  List<WorkJson> files = const [],
}) => {
  ..._service(performers: performers, files: files)..remove('serviceId'),
  'taskType': 0,
  'tools': tools,
  'materials': materials,
  'generalSupports': <WorkJson>[],
};

WorkJson _person(String id, String staff, {String? end, String? notes}) => {
  'id': id,
  'staffMemberId': staff,
  'startUtc': _start,
  'endUtc': end,
  'notes': ?notes,
};

WorkJson _resource(
  String id,
  String resource, {
  String? quantity,
  String? start,
}) => {
  'id': id,
  'resourceId': resource,
  'quantity': quantity,
  'startUtc': start,
  'endUtc': null,
  'notes': null,
};

WorkJson _file(String id) => {
  'id': id,
  'kind': 2,
  'fileName': '$id.pdf',
  'contentType': 'application/pdf',
  'uploadedAtUtc': _start,
};
