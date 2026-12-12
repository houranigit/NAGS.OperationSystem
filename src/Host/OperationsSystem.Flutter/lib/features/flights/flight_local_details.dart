import 'package:material_ui/material_ui.dart';

import '../../data/operations_queue.dart';
import '../work/flight_work.dart'
    show
        canOpenPendingAdHocWork,
        flightCanReviewWork,
        reviewFlightWork,
        showPendingAdHocWork;
import 'flight_card.dart';
import 'flight_labels.dart';
import 'flight_visibility.dart';
import 'flights_repository.dart';

typedef _PendingAdHocSnapshot = ({
  QueuedOperation entry,
  FlightData flight,
  FlightData? work,
});

class PendingAdHocDetails extends StatefulWidget {
  const PendingAdHocDetails({
    super.key,
    required this.repository,
    required this.queue,
    required this.flight,
    required this.entry,
  });

  final FlightsRepository repository;
  final OperationsQueue queue;
  final FlightData flight;
  final QueuedOperation entry;

  @override
  State<PendingAdHocDetails> createState() => _PendingAdHocDetailsState();
}

class _PendingAdHocDetailsState extends State<PendingAdHocDetails> {
  bool _opening = false;

  Future<_PendingAdHocSnapshot?> _load() async {
    final saved = await widget.queue.pendingAdHocFor(
      widget.entry.id,
      forEditing: false,
    );
    if (saved == null ||
        saved.entry.flightId != widget.entry.flightId ||
        saved.entry.expectedStationId != widget.entry.expectedStationId) {
      return null;
    }
    final flight = await widget.repository.pendingAdHoc(
      saved.entry,
      saved.planning,
    );
    if (flight == null) return null;
    return (entry: saved.entry, flight: flight, work: saved.work);
  }

  Future<void> _open(Future<void> Function() show) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      await show();
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: ListenableBuilder(
      listenable: Listenable.merge([
        widget.queue,
        widget.repository.cacheRevision,
      ]),
      builder: (context, _) => FutureBuilder<_PendingAdHocSnapshot?>(
        initialData: (entry: widget.entry, flight: widget.flight, work: null),
        future: _load(),
        builder: (context, snapshot) {
          final theme = Theme.of(context);
          final colors = theme.colorScheme;
          final repository = widget.repository;
          final saved = snapshot.data;
          final flight = saved?.flight ?? widget.flight;
          final isFlight = flight['isFlight'] != false;
          final retained = saved?.entry;
          final work = saved?.work;
          final visible =
              retained != null &&
              repository.visiblePendingAdHoc(FlightFeed.myWork, flight, '');
          final canEdit = visible && canOpenPendingAdHocWork(retained, flight);
          return SingleChildScrollView(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          flightLabel(
                            context,
                            isFlight
                                ? 'Saved AdHoc details'
                                : 'Saved work order details',
                          ),
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: flightLabel(context, 'Close details'),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                if (!visible)
                  Text(
                    flightLabel(
                      context,
                      snapshot.hasError
                          ? 'Could not open saved work.'
                          : 'This saved change is no longer available.',
                    ),
                  )
                else ...[
                  FlightCard(
                    flight: flight,
                    repository: repository,
                    now: DateTime.now(),
                    pendingNotice: switch (retained.state) {
                      QueuedOperationState.pending => 'Saved on this device',
                      QueuedOperationState.review => 'Needs review',
                      QueuedOperationState.failed => 'Could not sync',
                    },
                  ),
                  const SizedBox(height: 12),
                  if (retained.hasAdHocWork) ...[
                    if (work != null)
                      _SavedAdHocWork(
                        work: work,
                        flight: isFlight,
                        zone: flight['stationTimeZoneId'],
                      )
                    else if (snapshot.connectionState == ConnectionState.done)
                      Text(flightLabel(context, 'Could not open saved work.')),
                    if (retained.state == QueuedOperationState.pending)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          flightLabel(
                            context,
                            retained.adHocPlanningPublished
                                ? retained.attempted
                                      ? 'Waiting for the server to confirm the work.'
                                      : 'Planning synced. Work is waiting to sync.'
                                : retained.adHocAmendmentPending
                                ? 'First work will sync after the planning amendment.'
                                : 'Work will sync after the planning record.',
                          ),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ] else if (retained.adHocAmendmentPending &&
                      retained.state == QueuedOperationState.pending)
                    Text(
                      flightLabel(
                        context,
                        retained.adHocAmendmentMaterialized
                            ? 'Planning amendment is waiting to sync.'
                            : 'The planning amendment will sync after registration is confirmed.',
                      ),
                    )
                  else if (retained.state == QueuedOperationState.pending &&
                      !canEdit)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surfaceContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          flightLabel(context, 'Planning is waiting to sync.'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  if (canEdit) ...[
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed:
                          _opening ||
                              snapshot.connectionState != ConnectionState.done
                          ? null
                          : () => _open(
                              () => showPendingAdHocWork(
                                context,
                                api: repository.api,
                                queue: widget.queue,
                                entry: retained,
                                flight: flight,
                              ),
                            ),
                      icon: const Icon(Icons.assignment_outlined),
                      label: Text(
                        flightLabel(
                          context,
                          retained.hasAdHocWork
                              ? 'Edit saved work'
                              : retained.canEditAdHocPlanning
                              ? 'Edit saved details'
                              : 'Add first work',
                        ),
                      ),
                    ),
                  ],
                  if (retained.state != QueuedOperationState.pending) ...[
                    if (retained.error case final error?)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          retained.hasAdHocAmendment
                              ? flightLabel(context, error)
                              : error,
                          style: TextStyle(color: colors.error),
                        ),
                      ),
                    if (flightCanReviewWork(retained))
                      FilledButton(
                        onPressed: _opening
                            ? null
                            : () => _open(() async {
                                await reviewFlightWork(
                                  context,
                                  api: repository.api,
                                  queue: widget.queue,
                                  entry: retained,
                                );
                                if (context.mounted) {
                                  Navigator.of(context).pop();
                                }
                              }),
                        child: Text(
                          flightLabel(
                            context,
                            retained.adHocPlanningPublished
                                ? 'Review saved work'
                                : 'Review saved details',
                          ),
                        ),
                      ),
                  ],
                ],
              ],
            ),
          );
        },
      ),
    ),
  );
}

class _SavedAdHocWork extends StatelessWidget {
  const _SavedAdHocWork({required this.work, required this.flight, this.zone});

  final FlightData work;
  final bool flight;
  final Object? zone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final arrival = work['arrival'];
    final departure = work['departure'];
    final ata = arrival is FlightData
        ? flightDateTimeLabel(context, arrival['ata'], zone)
        : null;
    final atd = departure is FlightData
        ? flightDateTimeLabel(context, departure['atd'], zone)
        : null;
    final tail = arrival is FlightData
        ? flightText(arrival['aircraftTailNumber'])
        : null;
    final numbers = MaterialLocalizations.of(context);
    final services = flightRecords(work['serviceChanges']);
    final tasks = flightRecords(work['taskChanges']);
    final attachments = [...services, ...tasks].fold(0, (total, change) {
      final input = change['input'];
      return total +
          (input is FlightData
              ? flightRecords(input['attachments']).length
              : 0);
    });
    final facts = <(String, String)>[
      if (ata != null) ('Actual arrival', ata),
      if (atd != null) ('Actual departure', atd),
      if (tail != null) ('Tail number', tail),
      if (services.isNotEmpty)
        ('Services', numbers.formatDecimal(services.length)),
      if (tasks.isNotEmpty) ('Tasks', numbers.formatDecimal(tasks.length)),
      if (attachments > 0) ('Attachments', numbers.formatDecimal(attachments)),
      if (!flight)
        for (final (key, label) in [
          ('tools', 'Tools'),
          ('materials', 'Materials'),
          ('generalSupports', 'General support'),
        ])
          if (flightRecords(work[key]).length case final count when count > 0)
            (label, numbers.formatDecimal(count)),
    ];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Semantics(
            header: true,
            child: Text(
              flightLabel(context, 'Saved work'),
              style: theme.textTheme.titleSmall,
            ),
          ),
          if (facts.isEmpty)
            Text(flightLabel(context, 'Saved with no work items.')),
          for (final (label, value) in facts)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Expanded(child: Text(flightLabel(context, label))),
                Expanded(
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
