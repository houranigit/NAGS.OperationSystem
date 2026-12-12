import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/operations_queue.dart';
import 'package:operations_system_flutter/features/work/flight_work.dart';
import 'package:operations_system_flutter/features/work/work_projection.dart';
import 'package:timezone/data/latest.dart' as tz;

const _flightId = 'a2dc7939-fcdb-46a5-a5c4-bca923a8e331';
const _employee = '5febb27d-6ca2-4a28-8374-c4a6f01b0d5d';
const _ownId = '452b7b5a-940f-4bc8-8c97-27428bae6aef';
const _otherId = '378e7ebf-f526-4e42-a5bc-75f8a3fc401c';
const _flightPath = '/api/v1/operations/flights';
const _cancelPath = '$_flightPath/$_flightId/cancellation';

const _own = {
  'id': _ownId,
  'submittedByEmployee': {'staffMemberId': _employee},
  'canceledAtUtc': '2026-12-10T15:09:00Z',
  'cancellationType': 'Planned',
  'remarks': 'Own report for review',
};
const _other = {
  'id': _otherId,
  'submittedByEmployee': {'staffMemberId': 'different-employee'},
  'canceledAtUtc': '2026-12-10T15:14:00Z',
  'cancellationType': 'Unplanned',
  'remarks': 'Another employee’s report',
};
const _flight = {
  'id': _flightId,
  'flightNumber': 'NG201',
  'rowVersion': 'AAAAAAAAAAI=',
  'stationTimeZoneId': 'America/Chicago',
  'currentStaffMemberId': _employee,
  'canSaveCancellation': true,
  'cancellationSubmissions': [_other],
};

void main() {
  setUpAll(tz.initializeTimeZones);

  testWidgets(
    'reopening an attempted cancellation offers a durable reversion',
    (tester) async {
      final api = _CancellationApi(_flight);
      final queue = _CancellationQueue(api, _save());
      addTearDown(queue.dispose);
      await tester.pumpWidget(_launch(api, queue));
      await tester.tap(find.text('Open cancellation'));
      await tester.pumpAndSettle();
      expect(find.text('Revert cancellation?'), findsOneWidget);
      await tester.tap(find.text('Save reversion'));
      await tester.pumpAndSettle();
      expect(queue.reversionRequests, [('change', _employee, null)]);
      await tester.tap(find.text('Open cancellation'));
      await tester.pumpAndSettle();
      expect(find.text('Revert cancellation?'), findsNothing);
      expect(queue.reversionRequests, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reviewing a reversion shows only the exact owned report', (
    tester,
  ) async {
    final current = {
      ..._flight,
      'cancellationSubmissions': const [_own, _other],
    };
    final api = _CancellationApi(current);
    final queue = _CancellationQueue(
      api,
      _reversion(QueuedOperationState.review),
    );
    addTearDown(queue.dispose);
    await tester.pumpWidget(_launch(api, queue));
    await tester.tap(find.text('Open cancellation'));
    await tester.pumpAndSettle();
    expect(find.text('Revert the recorded cancellation?'), findsOneWidget);
    expect(find.textContaining('Own report for review'), findsOneWidget);
    expect(find.textContaining('Another employee’s report'), findsNothing);
    expect(find.text('Flight cancellation'), findsNothing);
    await tester.tap(find.text('Save reversion'));
    await tester.pumpAndSettle();
    expect(api.reads, ['$_flightPath/mobile/$_flightId']);
    expect(queue.review, ('change', current));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic reversion confirmation and exact-report review use RTL', (
    tester,
  ) async {
    final current = {
      ..._flight,
      'cancellationSubmissions': const [_own, _other],
    };
    final api = _CancellationApi(current);
    final queue = _CancellationQueue(api, _save());
    addTearDown(queue.dispose);
    await tester.pumpWidget(_launch(api, queue, locale: const Locale('ar')));

    await tester.tap(find.text('Open cancellation'));
    await tester.pumpAndSettle();
    final confirmation = find.text('هل تريد التراجع عن الإلغاء؟');
    expect(confirmation, findsOneWidget);
    expect(Directionality.of(tester.element(confirmation)), TextDirection.rtl);
    expect(
      find.text(
        'سيتحقق التطبيق من الإلغاء المحفوظ قبل إزالة ذلك التقرير تحديدًا.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('حفظ التراجع عن الإلغاء'));
    await tester.pumpAndSettle();
    expect(queue.reversionRequests, [('change', _employee, null)]);

    queue.entry = _reversion(QueuedOperationState.review);
    await tester.tap(find.text('Open cancellation'));
    await tester.pumpAndSettle();
    final review = find.text('هل تريد التراجع عن الإلغاء المسجّل؟');
    expect(review, findsOneWidget);
    expect(Directionality.of(tester.element(review)), TextDirection.rtl);
    expect(
      find.textContaining('راجع تقرير الإلغاء المسجّل قبل إزالته.'),
      findsOneWidget,
    );
    expect(find.textContaining('مخطط · Own report for review'), findsOneWidget);
    expect(find.textContaining('Another employee’s report'), findsNothing);
    expect(
      find.textContaining('Review the recorded cancellation'),
      findsNothing,
    );
    await tester.tap(find.text('حفظ التراجع عن الإلغاء'));
    await tester.pumpAndSettle();
    expect(queue.review, ('change', current));
    expect(tester.takeException(), isNull);
  });

  test(
    'a pending reversion retains cancellation display and neighboring reports',
    () {
      final projected = applyFlightWorkProjection(
        _flight,
        _reversion(QueuedOperationState.pending),
        {
          'canceledAtUtc': _own['canceledAtUtc'],
          'cancellationType': 'Planned',
          'remarks': 'Own report for review',
        },
      );
      expect(projected['localWorkStatus'], 'Reversion pending');
      expect(projected['hasCancellationSubmission'], isTrue);
      expect((projected['cancellationSubmissions'] as List).last, _other);
      expect(
        (projected['cancellationSubmissions'] as List)
            .first['submittedByEmployee'],
        {'staffMemberId': _employee},
      );
    },
  );
}

Widget _launch(
  OperationsApi api,
  OperationsQueue queue, {
  Locale locale = const Locale('en'),
}) => MaterialApp(
  locale: locale,
  supportedLocales: const [Locale('en'), Locale('ar')],
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ],
  home: Builder(
    builder: (context) => Scaffold(
      body: TextButton(
        onPressed: () => showFlightCancellation(
          context,
          api: api,
          queue: queue,
          flight: _flight,
        ),
        child: const Text('Open cancellation'),
      ),
    ),
  ),
);

QueuedOperation _save({bool reverting = false}) => QueuedOperation(
  id: 'change',
  label: 'NG201',
  method: 'PUT',
  path: _cancelPath,
  createdAt: DateTime.utc(2026, 12, 10),
  flightId: _flightId,
  attempted: true,
  cancellationStaffMemberId: _employee,
  cancellationReversionRequested: reverting,
);

QueuedOperation _reversion(QueuedOperationState state) => QueuedOperation(
  id: 'change',
  label: 'NG201',
  method: 'DELETE',
  path: '$_cancelPath/$_ownId',
  createdAt: DateTime.utc(2026, 12, 10),
  flightId: _flightId,
  attempted: true,
  state: state,
  cancellationStaffMemberId: _employee,
  cancellationReversionRequested: true,
);

class _CancellationApi extends Fake implements OperationsApi {
  _CancellationApi(this.detail);
  final Map<String, dynamic> detail;
  final reads = <String>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
  }) async {
    expect(method, 'GET');
    reads.add(path);
    return detail;
  }
}

class _CancellationQueue extends OperationsQueue {
  _CancellationQueue(super.api, this.entry);
  QueuedOperation entry;
  final reversionRequests = <(String, String, String?)>[];
  (String, Map<String, dynamic>)? review;

  @override
  Future<List<QueuedOperation>> entries() async => [entry];

  @override
  Future<Object?> bodyFor(String id) async => null;

  @override
  Future<void> requestCancellationReversion(
    String id, {
    required String staffMemberId,
    required String label,
    String? recordedSubmissionId,
  }) async {
    reversionRequests.add((id, staffMemberId, recordedSubmissionId));
    entry = _save(reverting: true);
  }

  @override
  Future<void> saveReviewedCancellationReversion(
    String id,
    Map<String, dynamic> flight,
  ) async {
    review = (id, flight);
  }
}
