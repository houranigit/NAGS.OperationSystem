import '../../data/operations_queue.dart';
import '../work/work_projection.dart' show queuedWorkStatus;
import 'flight_visibility.dart';

class FlightLocalActivity {
  const FlightLocalActivity(
    this.entry, {
    required this.hasArrival,
    required this.hasDeparture,
    required this.canceledAtUtc,
    required this.visibleDetail,
    this.activeCount,
    this.closedCount,
    this.rampSequence,
    this.localCreation,
    this.projectedOpenReturn,
    this.includesNormalWork,
    this.localNotice,
  });

  final QueuedOperation entry;
  final bool hasArrival;
  final bool hasDeparture;
  final Object? canceledAtUtc;
  final FlightData? visibleDetail;
  final int? activeCount;
  final int? closedCount;
  final int? rampSequence;
  final FlightData? localCreation;
  final bool? projectedOpenReturn;
  final bool? includesNormalWork;
  final String? localNotice;

  String get notice => localNotice ?? queuedWorkStatus(entry);

  FlightData projectCard(FlightData card) {
    final canceled =
        canceledAtUtc != null &&
        (entry.isCancellationSave || entry.cancellationReversionRequested);
    final batch =
        includesNormalWork ??
        (entry.hasAdHocWork || entry.path.endsWith('/operations-batch'));
    final ramp =
        projectedOpenReturn != null || entry.returnToRampOccurrenceId != null;
    return {
      ...card,
      if (canceled) ...{
        'hasCancellationSubmission': true,
        'latestCancellationAtUtc': canceledAtUtc,
      },
      if (batch && hasArrival) 'hasArrivalSubmission': true,
      if (batch && hasDeparture) 'hasDepartureSubmission': true,
      if (projectedOpenReturn case final open?)
        'hasOpenReturnToRamp': open
      else if (ramp && hasArrival)
        'hasOpenReturnToRamp': !hasDeparture,
      if ((batch || ramp) && activeCount != null)
        'activeWorkCount': activeCount,
      if ((batch || ramp) && closedCount != null)
        'completedWorkCount': closedCount,
      if (ramp && rampSequence != null)
        'latestReturnToRampSequence': rampSequence,
    };
  }

  FlightData? historyCard() {
    final data = visibleDetail;
    if (data == null) return null;
    return projectCard({
      ...data,
      'lastInteractionAtUtc': entry.createdAt.toIso8601String(),
      'hasArrivalSubmission': flightRecords(data['arrivalSubmissions'])
          .isNotEmpty,
      'hasDepartureSubmission': flightRecords(data['departureSubmissions'])
          .isNotEmpty,
      'hasOpenReturnToRamp': flightRecords(data['returnToRamps'])
          .any((item) => item['departedAtUtc'] == null),
    });
  }
}
