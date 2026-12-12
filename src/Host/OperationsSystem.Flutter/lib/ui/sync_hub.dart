import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:cupertino_ui/cupertino_ui.dart' as cupertino;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../data/catalog_channel.dart';
import '../data/catalogs.dart';
import '../data/operations_queue.dart';
import '../data/session.dart';
import '../features/flights/flight_labels.dart';
import '../features/flights/flight_visibility.dart' show FlightData;
import '../features/flights/flights_repository.dart';
import '../features/work/flight_work.dart'
    show canOpenPendingAdHocWork, showPendingAdHocWork;
import '../features/work/work_projection.dart' show returnWaitingForEarlierWork;
import 'account_screen.dart';

class SyncHub extends StatefulWidget {
  const SyncHub({
    super.key,
    required this.queue,
    required this.catalogs,
    required this.channel,
    required this.onSync,
    required this.onReview,
    required this.registerStatus,
    this.flights,
  });

  final OperationsQueue queue;
  final Catalogs catalogs;
  final CatalogChannel channel;
  final Future<void> Function() onSync;
  final ValueChanged<QueuedOperation> onReview;
  final ValueListenable<String> registerStatus;
  final FlightsRepository? flights;

  @override
  State<SyncHub> createState() => _SyncHubState();
}

class _SyncHubState extends State<SyncHub> {
  var _refreshing = false;
  var _loading = true;
  var _openingAdHoc = false;
  bool? _online;
  String? _error;
  String? _loadError;
  List<QueuedOperation> _operations = [];
  StreamSubscription<List<ConnectivityResult>>? _connection;
  Future<FlightPreparationStatus>? _preparation;

  @override
  void initState() {
    super.initState();
    widget.queue.addListener(_load);
    _preparation = widget.flights?.preparationStatus();
    widget.flights?.cacheRevision.addListener(_reloadPreparation);
    final connectivity = Connectivity();
    _connection = connectivity.onConnectivityChanged.listen(
      _updateConnection,
      onError: (Object _) {},
    );
    unawaited(
      connectivity.checkConnectivity().then(
        _updateConnection,
        onError: (Object _) {},
      ),
    );
    unawaited(_load());
    unawaited(widget.catalogs.restoreStatuses());
  }

  @override
  void didUpdateWidget(covariant SyncHub oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.catalogs != widget.catalogs) {
      unawaited(widget.catalogs.restoreStatuses());
    }
    if (oldWidget.flights == widget.flights) return;
    oldWidget.flights?.cacheRevision.removeListener(_reloadPreparation);
    _preparation = widget.flights?.preparationStatus();
    widget.flights?.cacheRevision.addListener(_reloadPreparation);
  }

  void _reloadPreparation() {
    final preparation = widget.flights?.preparationStatus();
    setState(() {
      _preparation = preparation;
    });
  }

  @override
  void dispose() {
    widget.queue.removeListener(_load);
    widget.flights?.cacheRevision.removeListener(_reloadPreparation);
    unawaited(_connection?.cancel());
    super.dispose();
  }

  void _updateConnection(List<ConnectivityResult> results) {
    if (!mounted) return;
    final online = !results.contains(ConnectivityResult.none);
    if (online != _online) setState(() => _online = online);
  }

  Future<void> _load() async {
    try {
      final operations = await widget.queue.entries();
      if (mounted) {
        setState(() {
          _operations = operations;
          _loading = false;
          _loadError = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadError = 'Saved changes could not be read.';
          _loading = false;
        });
      }
    }
  }

  Future<void> _sync() async {
    if (_refreshing || _online == false) return;
    setState(() {
      _refreshing = true;
      _error = null;
    });
    try {
      await widget.onSync();
      await _load();
    } on OperationsException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _discard(QueuedOperation operation) async {
    final planningOnly = operation.adHocAmendmentMaterialized;
    final (title, message) = switch ((
      planningOnly,
      operation.hasAdHocWork,
      operation.adHocPlanningPublished,
    )) {
      (true, true, _) => (
        'Discard saved planning?',
        'The planning change will be removed. The saved work stays on this device for syncing or review.',
      ),
      (_, false, _) => (
        'Discard saved change?',
        'This removes the saved input from this device.',
      ),
      (_, true, false) => (
        'Discard saved planning and work?',
        'This removes both saved steps from this device. Any registered record stays online.',
      ),
      (_, true, true) => (
        'Discard saved work?',
        'This removes the saved work from this device. The registered record stays online.',
      ),
    };
    final confirmed = await confirmAccountAction(
      context,
      title: _syncLabel(context, title),
      message: _syncLabel(context, message),
      action: _syncLabel(context, _discardAction(operation)),
    );
    if (confirmed && mounted) {
      await _act(
        () => planningOnly
            ? widget.queue.discardAdHocPlanning(
                operation.id,
                expectedRevision: operation.adHocRevision,
              )
            : widget.queue.discard(operation.id),
      );
    }
  }

  bool _canOpenFlightOperation(QueuedOperation entry) =>
      widget.flights?.isFlightViewDenied != true ||
      (entry.method == 'PUT' &&
          entry.flightId != null &&
          !entry.hasAdHocAmendment &&
          entry.path == '$flightsPath/adhoc/${entry.flightId}');

  void _reviewFlightOperation(QueuedOperation entry) {
    if (_canOpenFlightOperation(entry)) widget.onReview(entry);
  }

  Future<void> _editSavedAdHoc(
    FlightsRepository repository,
    QueuedOperation operation,
  ) async {
    if (_openingAdHoc || !_canOpenFlightOperation(operation)) return;
    setState(() => _openingAdHoc = true);
    try {
      await _act(() async {
        final saved = await widget.queue.pendingAdHocFor(operation.id);
        final entry = saved?.entry;
        if (entry != null && !_canOpenFlightOperation(entry)) return;
        final flightId = entry?.flightId;
        FlightData? flight;
        if (saved != null && entry != null && flightId != null) {
          if (entry.adHocPlanningPublished ||
              entry.adHocAmendmentMaterialized) {
            flight = (await repository.cachedDetail(flightId))?.data;
          }
          flight ??= await repository.pendingAdHoc(entry, saved.planning);
        }
        if (!mounted ||
            !repository.api.isActive ||
            (entry != null && !_canOpenFlightOperation(entry))) {
          return;
        }
        if (entry == null ||
            flight == null ||
            !canOpenPendingAdHocWork(entry, flight)) {
          throw OperationsException(
            flightLabel(context, 'Could not open saved work.'),
          );
        }
        await showPendingAdHocWork(
          context,
          api: repository.api,
          queue: widget.queue,
          entry: entry,
          flight: flight,
        );
      });
    } finally {
      if (mounted) setState(() => _openingAdHoc = false);
    }
  }

  Future<void> _act(Future<void> Function() action) async {
    setState(() => _error = null);
    try {
      await action();
      await _load();
    } on OperationsException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not update this change on the device.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canRetry = _online != false && !widget.queue.syncing;
    final localizations = MaterialLocalizations.of(context);
    String label(String english) => _syncLabel(context, english);
    String dateTime(DateTime date) {
      final local = date.toLocal();
      return '${localizations.formatShortDate(local)} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
    }

    return Scaffold(
      appBar: theme.platform == TargetPlatform.iOS
          ? cupertino.CupertinoNavigationBar(
              middle: Text(label('Sync Hub')),
              transitionBetweenRoutes: false,
            )
          : AppBar(title: Text(label('Sync Hub'))),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListenableBuilder(
              listenable: Listenable.merge([
                widget.catalogs,
                widget.queue,
                widget.channel,
                widget.registerStatus,
              ]),
              builder: (context, _) => ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  _QueueOverview(
                    operations: _operations,
                    loading: _loading,
                    online: _online,
                    refreshing: _refreshing || widget.queue.syncing,
                    error: _error ?? _loadError ?? widget.queue.storageError,
                    onSync: _sync,
                    preparation: _preparation == null
                        ? null
                        : FutureBuilder<FlightPreparationStatus>(
                            future: _preparation,
                            builder: (context, snapshot) => _OfflineReadiness(
                              snapshot: snapshot,
                              registerStatus: widget.registerStatus.value,
                              flightAccessDenied:
                                  widget.flights?.isFlightViewDenied == true,
                              catalogStatuses: widget.catalogs.statuses,
                            ),
                          ),
                  ),
                  if (_operations.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    _SectionHeading(label('Saved changes')),
                  ],
                  for (final operation in _operations)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _SyncGroup(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _savedTitle(context, operation),
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  _savedStatus(context, operation),
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: switch (operation.state) {
                                      QueuedOperationState.pending =>
                                        theme.colorScheme.onSurfaceVariant,
                                      QueuedOperationState.review =>
                                        theme.colorScheme.tertiary,
                                      QueuedOperationState.failed =>
                                        theme.colorScheme.error,
                                    },
                                  ),
                                ),
                                Text(
                                  dateTime(operation.createdAt),
                                  style: theme.textTheme.bodySmall,
                                ),
                                if (operation.error case final String error)
                                  Text(
                                    (_isCancellationReversion(operation) ||
                                            operation.hasAdHocAmendment ||
                                            operation.returnRevision != 0 ||
                                            operation
                                                .requiresReturnTimelineCheck)
                                        ? flightLabel(context, error)
                                        : error,
                                  ),
                                Wrap(
                                  spacing: 6,
                                  children: [
                                    if (operation.state ==
                                            QueuedOperationState.review &&
                                        operation.flightId != null)
                                      TextButton(
                                        onPressed:
                                            _canOpenFlightOperation(operation)
                                            ? () => _reviewFlightOperation(
                                                operation,
                                              )
                                            : null,
                                        child: Text(
                                          _isCancellationReversion(operation)
                                              ? flightLabel(
                                                  context,
                                                  'Review reversion',
                                                )
                                              : operation.adHocAmendmentPending
                                              ? flightLabel(
                                                  context,
                                                  'Review saved details',
                                                )
                                              : operation.hasAdHocWork
                                              ? flightLabel(
                                                  context,
                                                  operation
                                                          .adHocPlanningPublished
                                                      ? 'Review saved work'
                                                      : 'Review saved details',
                                                )
                                              : label('Review flight'),
                                        ),
                                      ),
                                    if (widget.flights
                                        case final FlightsRepository repository
                                        when operation.canEditAdHocPlanning ||
                                            operation.canEditAdHocWork)
                                      TextButton(
                                        onPressed:
                                            _openingAdHoc ||
                                                !_canOpenFlightOperation(
                                                  operation,
                                                )
                                            ? null
                                            : () => _editSavedAdHoc(
                                                repository,
                                                operation,
                                              ),
                                        child: Text(
                                          flightLabel(
                                            context,
                                            operation.hasAdHocWork
                                                ? 'Edit saved work'
                                                : operation.canEditAdHocPlanning
                                                ? 'Edit saved details'
                                                : 'Add first work',
                                          ),
                                        ),
                                      ),
                                    if (operation.state !=
                                            QueuedOperationState.review &&
                                        operation.waitsForOperationId == null)
                                      TextButton(
                                        onPressed: canRetry
                                            ? () => _act(
                                                () => widget.queue.retry(
                                                  operation.id,
                                                ),
                                              )
                                            : null,
                                        child: Text(
                                          label('Retry'),
                                          style: canRetry
                                              ? null
                                              : TextStyle(
                                                  color: theme
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                        ),
                                      ),
                                    if (operation.canDiscard)
                                      TextButton(
                                        onPressed: () => _discard(operation),
                                        style: TextButton.styleFrom(
                                          foregroundColor:
                                              theme.colorScheme.error,
                                        ),
                                        child: Text(
                                          label(_discardAction(operation)),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 20),
                  _SectionHeading(label('Flight data')),
                  FutureBuilder<FlightPreparationStatus>(
                    future: _preparation,
                    builder: (context, snapshot) {
                      final flightAccessDenied =
                          widget.flights?.isFlightViewDenied == true;
                      final checking =
                          snapshot.connectionState == ConnectionState.waiting;
                      final preparation = checking || flightAccessDenied
                          ? null
                          : snapshot.data;
                      final searchable = preparation?.counts[FlightFeed.search];
                      return _SyncGroup(
                        children: [
                          if (widget.flights != null) ...[
                            _FlightPreparationTile(
                              registerStatus: widget.registerStatus.value,
                              snapshot: snapshot,
                              preparation: preparation,
                              flightAccessDenied: flightAccessDenied,
                            ),
                            ListTile(
                              leading: const Icon(Icons.manage_search_outlined),
                              title: Text(label('Offline station search')),
                              subtitle: Text(switch ((
                                flightAccessDenied,
                                checking,
                                snapshot.hasError,
                                searchable,
                              )) {
                                (true, _, _, _) => label('Access denied'),
                                (_, true, _, _) => label(
                                  'Checking prepared flight data…',
                                ),
                                (_, _, true, _) => label(
                                  'Could not read saved search coverage.',
                                ),
                                (_, _, _, 0) => label(
                                  'No flights available offline',
                                ),
                                (_, _, _, int()) => label(
                                  'Flights available offline',
                                ),
                                _
                                    when _registerRefreshFailed(
                                      widget.registerStatus.value,
                                    ) =>
                                  label('Could not prepare offline search.'),
                                _ => label(
                                  'Sync while online to prepare offline search.',
                                ),
                              }),
                              trailing: searchable != null && searchable > 0
                                  ? Text(
                                      localizations.formatDecimal(searchable),
                                    )
                                  : null,
                            ),
                          ] else
                            ListTile(
                              leading: const Icon(Icons.flight_outlined),
                              title: Text(label('Flight register')),
                              subtitle: Text(
                                label(widget.registerStatus.value),
                              ),
                            ),
                          ListTile(
                            leading: const Icon(Icons.cell_tower),
                            title: Text(label('Live updates')),
                            subtitle: Text(
                              [
                                label(switch (widget.channel.state) {
                                  CatalogChannelState.disconnected =>
                                    'Disconnected',
                                  CatalogChannelState.connecting =>
                                    'Connecting',
                                  CatalogChannelState.connected => 'Connected',
                                  CatalogChannelState.reconnecting =>
                                    'Reconnecting',
                                }),
                                if (widget.channel.lastEvent
                                    case final DateTime stamp)
                                  '${label('Last change received')} ${dateTime(stamp)}',
                              ].join('\n'),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 20),
                  _SectionHeading(label('Reference data')),
                  _SyncGroup(
                    children: [
                      for (final catalog in SharedCatalog.values)
                        _ReferenceCatalogTile(
                          catalog: catalog,
                          status: widget.catalogs.statuses[catalog],
                          dateTime: dateTime,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QueueOverview extends StatelessWidget {
  const _QueueOverview({
    required this.operations,
    required this.loading,
    required this.online,
    required this.refreshing,
    required this.onSync,
    this.error,
    this.preparation,
  });

  final List<QueuedOperation> operations;
  final bool loading;
  final bool? online;
  final bool refreshing;
  final VoidCallback onSync;
  final String? error;
  final Widget? preparation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    String label(String english) => _syncLabel(context, english);
    final canSync = !refreshing && online != false;
    final disabledColor = canSync ? null : colors.onSurfaceVariant;
    int count(QueuedOperationState state) =>
        operations.where((operation) => operation.state == state).length;
    final review = count(QueuedOperationState.review);
    final failed = count(QueuedOperationState.failed);
    final pending = count(QueuedOperationState.pending);
    final title = switch ((loading, error, review, failed, pending)) {
      (true, _, _, _, _) => label('Checking saved changes…'),
      (_, final String failure, _, _, _) => label(failure),
      (_, _, > 0, _, _) => label('Saved work needs review'),
      (_, _, _, > 0, _) => label('Some changes could not sync'),
      (_, _, _, _, > 0) => label('Changes saved on this device'),
      _ => label('No saved changes to send'),
    };
    final (connectionIcon, connectionLabel) = switch (online) {
      true => (Icons.network_check, 'Network available'),
      false => (Icons.cloud_off_outlined, 'Offline'),
      null => (Icons.wifi_find_outlined, 'Checking network'),
    };
    final counts = [
      (pending, 'Waiting to send', colors.onSurfaceVariant),
      (review, 'Needs review', colors.tertiary),
      (failed, 'Could not sync', colors.error),
    ];

    return _SyncGroup(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Icon(
                    connectionIcon,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                  Expanded(
                    child: Text(
                      label(connectionLabel),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              Semantics(
                liveRegion: true,
                child: Text(
                  title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: error == null ? colors.onSurface : colors.error,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (!loading && operations.isNotEmpty)
                Wrap(
                  spacing: 16,
                  runSpacing: 6,
                  children: [
                    for (final (count, state, color) in counts)
                      if (count > 0)
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: MaterialLocalizations.of(context)
                                    .formatDecimal(count),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              TextSpan(text: ' ${label(state)}'),
                            ],
                          ),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: color,
                          ),
                        ),
                  ],
                ),
              if (preparation case final Widget readiness) readiness,
              FilledButton.icon(
                onPressed: canSync ? onSync : null,
                icon: Icon(Icons.sync, size: 19, color: disabledColor),
                label: Text(
                  label(refreshing ? 'Synchronizing…' : 'Sync now'),
                  style: disabledColor == null
                      ? null
                      : TextStyle(color: disabledColor),
                ),
              ),
            ],
          ),
        ),
        if (refreshing) const LinearProgressIndicator(),
      ],
    );
  }
}

class _SyncGroup extends StatelessWidget {
  const _SyncGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var index = 0; index < children.length; index++) ...[
            if (index > 0 &&
                (children[index] is ListTile ||
                    children[index] is _ReferenceCatalogTile))
              const Divider(height: 1, indent: 16, endIndent: 16),
            children[index],
          ],
        ],
      ),
    );
  }
}

class _ReferenceCatalogTile extends StatelessWidget {
  const _ReferenceCatalogTile({
    required this.catalog,
    required this.status,
    required this.dateTime,
  });

  final SharedCatalog catalog;
  final CatalogStatus? status;
  final String Function(DateTime) dateTime;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final locale = MaterialLocalizations.of(context);
    String label(String english) => _syncLabel(context, english);
    final denied = status?.denied == true;
    final error = status?.error;
    final stamp = status?.lastSync;
    final issue = denied || error != null;
    final title = Text(label(catalog.label));
    final lastSync = stamp == null
        ? null
        : '${label('Last synced')} ${dateTime(stamp)}';
    final subtitle = Text(
      denied
          ? label('Access denied')
          : issue
          ? label('Latest sync unavailable')
          : lastSync ?? label('Waiting for first sync'),
      style: theme.textTheme.bodySmall?.copyWith(
        color: issue ? colors.error : colors.onSurfaceVariant,
      ),
    );
    final icon = Icon(
      denied
          ? Icons.lock_outline
          : issue
          ? Icons.info_outline
          : stamp == null
          ? Icons.download_outlined
          : Icons.check_circle_outline,
      color: issue ? colors.error : colors.onSurfaceVariant,
      size: 20,
    );
    final details = [
      if (status?.count case final int count)
        '${locale.formatDecimal(count)} ${label('records')}',
      if (issue && lastSync != null) lastSync,
      if (status?.duration case final Duration duration)
        '${label('Last sync duration')} '
            '${locale.formatDecimal(duration.inMilliseconds)} ${label('ms')}',
      if (error != null) label(error),
    ];
    if (details.isEmpty) {
      return ListTile(leading: icon, title: title, subtitle: subtitle);
    }
    return ExpansionTile(
      key: ValueKey((catalog, issue)),
      initiallyExpanded: issue,
      title: title,
      subtitle: subtitle,
      leading: icon,
      shape: const Border(),
      collapsedShape: const Border(),
      expandedAlignment: AlignmentDirectional.centerStart,
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      childrenPadding: const EdgeInsetsDirectional.fromSTEB(56, 0, 16, 14),
      expansionAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? const AnimationStyle(duration: Duration.zero)
          : null,
      children: [
        for (final detail in details)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(detail, style: theme.textTheme.bodySmall),
          ),
      ],
    );
  }
}

class _OfflineReadiness extends StatelessWidget {
  const _OfflineReadiness({
    required this.snapshot,
    required this.registerStatus,
    required this.flightAccessDenied,
    required this.catalogStatuses,
  });

  final AsyncSnapshot<FlightPreparationStatus> snapshot;
  final String registerStatus;
  final bool flightAccessDenied;
  final Map<SharedCatalog, CatalogStatus> catalogStatuses;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final preparation =
        snapshot.connectionState == ConnectionState.done && !flightAccessDenied
        ? snapshot.data
        : null;
    final savedCatalogs = catalogStatuses.values.where(
      (status) => !status.denied && status.lastSync != null,
    );
    final hasSavedData =
        preparation?.preparedAt != null || savedCatalogs.isNotEmpty;
    final hasProblem =
        flightAccessDenied ||
        snapshot.hasError ||
        _registerRefreshFailed(registerStatus) ||
        catalogStatuses.values.any(
          (status) => status.denied || status.error != null,
        );
    final ready =
        !hasProblem &&
        preparation?.isReady == true &&
        savedCatalogs.length == SharedCatalog.values.length;
    final (icon, title, hint) = switch ((hasProblem, ready, hasSavedData)) {
      (true, _, true) => (
        Icons.info_outline,
        'Offline data needs attention',
        'Saved data is still available.',
      ),
      (true, _, false) => (
        Icons.info_outline,
        'Offline data needs attention',
        null,
      ),
      (_, true, _) => (Icons.download_done, 'Data saved for offline use', null),
      (_, _, true) => (Icons.download_outlined, 'Saved data available', null),
      _ when snapshot.connectionState == ConnectionState.waiting => (
        Icons.download_outlined,
        'Checking offline data…',
        null,
      ),
      _ => (Icons.download_outlined, 'Offline data not prepared', null),
    };
    final color = hasProblem ? colors.tertiary : colors.onSurfaceVariant;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Icon(icon, color: color, size: 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                _syncLabel(context, title),
                style: theme.textTheme.bodyMedium?.copyWith(color: color),
              ),
              if (hint != null)
                Text(
                  _syncLabel(context, hint),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FlightPreparationTile extends StatelessWidget {
  const _FlightPreparationTile({
    required this.registerStatus,
    required this.snapshot,
    required this.preparation,
    required this.flightAccessDenied,
  });

  final String registerStatus;
  final AsyncSnapshot<FlightPreparationStatus> snapshot;
  final FlightPreparationStatus? preparation;
  final bool flightAccessDenied;

  @override
  Widget build(BuildContext context) {
    final locale = MaterialLocalizations.of(context);
    String label(String english) => _syncLabel(context, english);
    final stamp = preparation?.preparedAt?.toLocal();
    final lines = [
      if (flightAccessDenied)
        label('Access denied')
      else ...[
        label(registerStatus),
        if (snapshot.connectionState == ConnectionState.waiting)
          label('Checking prepared flight data…')
        else if (snapshot.hasError)
          label('Could not read flight preparation status.')
        else if (preparation?.isReady != true)
          label('Waiting for complete offline flight data')
        else ...[
          if (preparation?.registerCount case final int count)
            '${locale.formatDecimal(count)} ${label('register flights saved')}',
          if (stamp != null)
            '${label('Prepared on this device')} ${locale.formatShortDate(stamp)} '
                '${locale.formatTimeOfDay(TimeOfDay.fromDateTime(stamp))}',
          if (preparation?.duration case final Duration elapsed)
            '${label('Preparation time')} ${locale.formatDecimal(elapsed.inMilliseconds)} ${label('ms')}',
        ],
      ],
    ];
    final counts = preparation?.counts ?? const <FlightFeed, int>{};
    final description = Text(lines.join('\n'));
    if (!counts.keys.any((feed) => feed != FlightFeed.search)) {
      return ListTile(
        leading: const Icon(Icons.flight_outlined),
        title: Text(label('Flight register')),
        subtitle: description,
      );
    }
    return ExpansionTile(
      leading: const Icon(Icons.flight_outlined),
      title: Text(label('Flight register')),
      subtitle: description,
      children: [
        for (final entry in counts.entries)
          if (entry.key != FlightFeed.search)
            ListTile(
              title: Text(flightLabel(context, entry.key.label)),
              trailing: Text(locale.formatDecimal(entry.value)),
            ),
      ],
    );
  }
}

String _discardAction(QueuedOperation operation) =>
    operation.adHocAmendmentMaterialized &&
        operation.adHocAmendmentPending &&
        operation.hasAdHocWork
    ? 'Discard planning'
    : 'Discard';

bool _registerRefreshFailed(String status) =>
    status != 'Register refreshed' && status != 'Waiting for first refresh';

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 4, 8),
      child: Text(label, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}

String _savedStatus(BuildContext context, QueuedOperation operation) {
  if (operation.state == QueuedOperationState.pending &&
      operation.waitsForOperationId != null) {
    return flightLabel(context, returnWaitingForEarlierWork);
  }
  if (operation.adHocAmendmentPending &&
      operation.state == QueuedOperationState.pending) {
    return flightLabel(
      context,
      operation.hasAdHocWork
          ? 'First work will sync after the planning amendment.'
          : operation.adHocAmendmentMaterialized
          ? 'Planning amendment is waiting to sync.'
          : 'The planning amendment will sync after registration is confirmed.',
    );
  }
  if (_isCancellationReversion(operation) &&
      operation.state == QueuedOperationState.pending) {
    return flightLabel(context, 'Reversion pending');
  }
  if (!operation.hasAdHocWork) {
    return _syncLabel(context, switch (operation.state) {
      QueuedOperationState.pending => 'Saved on this device',
      QueuedOperationState.review => 'Needs review',
      QueuedOperationState.failed => 'Could not sync',
    });
  }
  final published = operation.adHocPlanningPublished;
  return switch (operation.state) {
    QueuedOperationState.pending => flightLabel(
      context,
      published
          ? 'Planning synced. Work is waiting to sync.'
          : 'Work will sync after the planning record.',
    ),
    QueuedOperationState.review => _syncLabel(
      context,
      published ? 'Planning synced. The saved work needs review.' : 'Review the saved planning details first. The work is still saved on this device.',
    ),
    QueuedOperationState.failed => _syncLabel(
      context,
      published
          ? 'Planning synced. The saved work could not sync.'
          : 'Planning could not sync. The work is still saved on this device.',
    ),
  };
}

bool _isCancellationReversion(QueuedOperation operation) =>
    operation.cancellationReversionRequested ||
    operation.cancellationReversionTargetId != null;

String _savedTitle(BuildContext context, QueuedOperation operation) {
  final title = operation.label;
  if (!_isCancellationReversion(operation)) return title;
  const action = 'Revert cancellation';
  const suffix = ' · $action';
  final localizedAction = flightLabel(context, action);
  if (title.endsWith(suffix)) {
    return '${title.substring(0, title.length - suffix.length)} · $localizedAction';
  }
  return flightLabel(context, title);
}

String _syncLabel(BuildContext context, String english) =>
    Localizations.localeOf(context).languageCode == 'ar'
    ? _arabicSync[english] ?? english
    : english;

const _arabicSync = {
  'Sync Hub': 'مركز المزامنة',
  'Sync now': 'زامن الآن',
  'Synchronizing…': 'جارٍ المزامنة…',
  'Checking saved changes…': 'جارٍ التحقق من التغييرات المحفوظة…',
  'Saved changes': 'التغييرات المحفوظة',
  'Saved work needs review': 'العمل المحفوظ يتطلب مراجعة',
  'No saved changes to send': 'لا توجد تغييرات محفوظة لإرسالها',
  'Changes saved on this device': 'التغييرات محفوظة على هذا الجهاز',
  'Saved on this device': 'محفوظ على هذا الجهاز',
  'Needs review': 'يتطلب مراجعة',
  'Could not sync': 'تعذرت المزامنة',
  'Some changes could not sync': 'تعذرت مزامنة بعض التغييرات',
  'Waiting to send': 'بانتظار الإرسال',
  'Network available': 'الاتصال بالشبكة متاح',
  'Offline': 'غير متصل بالإنترنت',
  'Checking network': 'جارٍ التحقق من الشبكة',
  'Saved changes could not be read.': 'تعذّرت قراءة التغييرات المحفوظة.',
  'Could not update this change on the device.':
      'تعذّر تحديث هذا التغيير على الجهاز.',
  'The saved planning changed. Reopen Sync Hub before discarding it.':
      'تغيّر التخطيط المحفوظ. أعد فتح مركز المزامنة قبل تجاهله.',
  'Sync this change before removing it. The server may already have received it.':
      'زامن هذا التغيير قبل حذفه. ربما تلقّاه الخادم بالفعل.',
  'Discard saved change?': 'هل تريد تجاهل التغيير المحفوظ؟',
  'This removes the saved input from this device.':
      'سيؤدي ذلك إلى حذف البيانات المحفوظة من هذا الجهاز.',
  'Discard planning': 'تجاهل التخطيط',
  'Discard saved planning?': 'هل تريد تجاهل التخطيط المحفوظ؟',
  'The planning change will be removed. The saved work stays on this device for syncing or review.': 'سيُحذف تعديل التخطيط. يبقى العمل المحفوظ على هذا الجهاز للمزامنة أو المراجعة.',
  'Discard saved planning and work?':
      'هل تريد تجاهل تفاصيل التخطيط والعمل المحفوظين؟',
  'This removes both saved steps from this device. Any registered record stays online.': 'سيؤدي ذلك إلى حذف تفاصيل التخطيط والعمل المحفوظين من هذا الجهاز. تبقى السجلات المسجّلة على الخادم.',
  'Discard saved work?': 'هل تريد تجاهل العمل المحفوظ؟',
  'This removes the saved work from this device. The registered record stays online.': 'سيؤدي ذلك إلى حذف العمل المحفوظ من هذا الجهاز. يبقى السجل المسجّل على الخادم.',
  'Planning synced. The saved work needs review.':
      'تمت مزامنة التخطيط. العمل المحفوظ يتطلب مراجعة.',
  'Review the saved planning details first. The work is still saved on this device.': 'راجع تفاصيل التخطيط المحفوظة أولًا. العمل ما زال محفوظًا على هذا الجهاز.',
  'Planning synced. The saved work could not sync.':
      'تمت مزامنة التخطيط. تعذّرت مزامنة العمل المحفوظ.',
  'Planning could not sync. The work is still saved on this device.':
      'تعذّرت مزامنة التخطيط. العمل ما زال محفوظًا على هذا الجهاز.',
  'Review flight': 'راجع الرحلة',
  'Retry': 'أعد المحاولة',
  'Discard': 'تجاهل',
  'Flight data': 'بيانات الرحلات',
  'Flight register': 'سجل الرحلات',
  'Register refreshed': 'تم تحديث سجل الرحلات',
  'Waiting for first refresh': 'بانتظار التحديث الأول',
  'Data saved for offline use': 'البيانات محفوظة للاستخدام دون اتصال',
  'Saved data available': 'تتوفر بيانات محفوظة',
  'Checking offline data…': 'جارٍ التحقق من البيانات المتاحة دون اتصال…',
  'Offline data not prepared': 'لم تُجهَّز البيانات للعمل دون اتصال',
  'Offline data needs attention': 'بيانات العمل دون اتصال تحتاج إلى متابعة',
  'Saved data is still available.': 'لا تزال البيانات المحفوظة متاحة.',
  'Offline station search': 'البحث في رحلات المحطة دون اتصال',
  'No flights available offline': 'لا توجد رحلات متاحة دون اتصال',
  'Flights available offline': 'الرحلات المتاحة دون اتصال',
  'Sync while online to prepare offline search.':
      'زامن أثناء الاتصال لتجهيز البحث دون اتصال.',
  'Could not read saved search coverage.': 'تعذّرت قراءة حالة البحث دون اتصال.',
  'Could not prepare offline search.': 'تعذّر تجهيز البحث دون اتصال.',
  'Checking prepared flight data…': 'جارٍ التحقق من بيانات الرحلات المحضّرة…',
  'Could not read flight preparation status.':
      'تعذّرت قراءة حالة تحضير الرحلات.',
  'Waiting for complete offline flight data':
      'بانتظار اكتمال بيانات الرحلات دون اتصال',
  'register flights saved': 'رحلات محفوظة في السجل',
  'Prepared on this device': 'تم التحضير على هذا الجهاز',
  'Preparation time': 'مدة التحضير',
  'Live updates': 'التحديثات المباشرة',
  'Disconnected': 'غير متصل',
  'Connecting': 'جارٍ الاتصال',
  'Connected': 'متصل',
  'Reconnecting': 'جارٍ إعادة الاتصال',
  'Reference data': 'البيانات المرجعية',
  'Waiting for first sync': 'بانتظار المزامنة الأولى',
  'Access denied': 'الوصول مرفوض',
  'Catalog access is not permitted.': 'الوصول إلى هذه البيانات غير مسموح به.',
  'Last synced': 'آخر مزامنة',
  'Latest sync unavailable': 'تعذّرت المزامنة الأخيرة',
  'Last sync duration': 'مدة المزامنة الأخيرة',
  'Options are available online but could not be stored on this device.':
      'تتوفر الخيارات عبر الإنترنت وتعذّر حفظها على هذا الجهاز.',
  'The catalog response was unreadable.':
      'تعذّرت قراءة استجابة البيانات المرجعية.',
  'The catalog could not be refreshed.': 'تعذّر تحديث البيانات المرجعية.',
  'Last change received': 'آخر تغيير تم استلامه',
  'records': 'سجلات',
  'ms': 'مللي ثانية',
  'Customers': 'العملاء',
  'Aircraft types': 'أنواع الطائرات',
  'Services': 'الخدمات',
  'Tools': 'الأدوات',
  'Materials': 'المواد',
  'General support': 'الدعم العام',
  'ATA chapters': 'فصول ATA',
  'Station staff': 'موظفو المحطة',
};
