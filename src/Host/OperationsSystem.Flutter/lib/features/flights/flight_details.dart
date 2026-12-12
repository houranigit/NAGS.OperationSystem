import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show computeHitSlop;
import 'package:material_ui/material_ui.dart';

import '../../data/operations_queue.dart';
import '../../data/session.dart';
import '../../ui/pdf_preview.dart';
import '../work/flight_work.dart';
import '../work/work_voice.dart';
import 'flight_card.dart';
import 'flight_collaboration.dart';
import 'flight_export.dart';
import 'flight_labels.dart';
import 'flight_media.dart';
import 'flight_visibility.dart';
import 'flights_repository.dart';

Future<void> showFlightDetails(
  BuildContext context, {
  required String id,
  required FlightsRepository repository,
  required OperationsQueue queue,
  required bool canInvite,
  FlightData? preview,
  ValueListenable<bool?>? connection,
  Listenable? refreshDetails,
}) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  enableDrag: false,
  requestFocus: false,
  sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : null,
  backgroundColor: Colors.transparent,
  constraints: const BoxConstraints(maxWidth: 720),
  builder: (context) => _FlightDetails(
    id: id,
    repository: repository,
    queue: queue,
    canInvite: canInvite,
    preview: preview,
    connection: connection,
    refreshDetails: refreshDetails,
  ),
);

class _FlightDetails extends StatefulWidget {
  const _FlightDetails({
    required this.id,
    required this.repository,
    required this.queue,
    required this.canInvite,
    this.preview,
    this.connection,
    this.refreshDetails,
  });

  final String id;
  final FlightsRepository repository;
  final OperationsQueue queue;
  final bool canInvite;
  final FlightData? preview;
  final ValueListenable<bool?>? connection;
  final Listenable? refreshDetails;

  @override
  State<_FlightDetails> createState() => _FlightDetailsState();
}

class _FlightDetailsState extends State<_FlightDetails> {
  static const _minimumSize = .40;
  static const _compactSize = .79;
  static const _offlineCompactSize = .46;
  static const _expandedSize = .98;

  final _sheet = DraggableScrollableController();
  final _sheetPointers = <int>{};
  _FlightSheetHeaderDrag? _headerDrag;
  Timer? _clock;
  FlightRead? _read;
  FlightData? _display;
  QueuedOperation? _savedWork;
  Object? _error;
  String? _actionError;
  String? _actionProgress;
  String? _actionSuccess;
  bool _loading = true;
  bool _acting = false;
  bool _visibleRoute = true;
  bool _reconciling = false;
  bool _readRequested = false;
  bool _cacheChanged = false;
  int _request = 0;
  int _projectionRequest = 0;

  bool get _offline => widget.connection?.value == false;

  @override
  void initState() {
    super.initState();
    _sheet.addListener(_dismissAtMinimum);
    widget.repository.cacheRevision.addListener(_scopeChanged);
    widget.queue.addListener(_queueChanged);
    widget.queue.acknowledged.addListener(_requestReload);
    widget.connection?.addListener(_connectionChanged);
    widget.refreshDetails?.addListener(_onPreparationFailed);
    unawaited(_load(cachedFirst: true));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visibleRoute = ModalRoute.isCurrentOf(context) != false;
    if (_visibleRoute) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_expireUnavailable()) _updateDetails();
      });
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    widget.repository.cacheRevision.removeListener(_scopeChanged);
    widget.queue.removeListener(_queueChanged);
    widget.queue.acknowledged.removeListener(_requestReload);
    widget.connection?.removeListener(_connectionChanged);
    widget.refreshDetails?.removeListener(_onPreparationFailed);
    _sheet.dispose();
    super.dispose();
  }

  void _setSheetSize(double size) {
    if (!_sheet.isAttached) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _sheet.jumpTo(size);
    } else {
      unawaited(
        _sheet.animateTo(
          size,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  void _trackHeaderDrag(PointerDownEvent event, double compactSize) {
    if (_sheetPointers.isNotEmpty || !_sheet.isAttached) return;
    _headerDrag = _FlightSheetHeaderDrag(
      event.position.dy,
      _sheet.size > (compactSize + _expandedSize) / 2
          ? _expandedSize
          : compactSize,
      computeHitSlop(event.kind, MediaQuery.gestureSettingsOf(context)),
    );
  }

  void _releaseSheetPointer(PointerEvent event, double compactSize) {
    _sheetPointers.remove(event.pointer);
    if (_sheetPointers.isNotEmpty) return;
    final drag = _headerDrag;
    _headerDrag = null;
    if (!_sheet.isAttached) return;
    if (drag != null && drag.reversing && _sheet.size < drag.openSize) {
      _setSheetSize(drag.openSize);
    } else if (event is PointerCancelEvent && _sheet.size < compactSize) {
      _setSheetSize(drag?.openSize ?? compactSize);
    } else {
      _dismissAtMinimum();
    }
  }

  bool get _canDismissAtMinimum =>
      mounted &&
      _sheetPointers.isEmpty &&
      _sheet.isAttached &&
      _sheet.size == _minimumSize &&
      ModalRoute.isCurrentOf(context) == true;

  void _dismissAtMinimum() {
    if (!_canDismissAtMinimum) return;
    // A pointer can reach the bottom anchor and reverse before release. Let
    // the scrollable own the movement and close only at a released anchor.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_canDismissAtMinimum) Navigator.of(context).pop();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool _expireUnavailable() {
    final read = _read;
    if (!mounted ||
        read == null ||
        widget.repository.canReadCachedDetail(read.data)) {
      return false;
    }
    _request++;
    _readRequested = _cacheChanged = false;
    _clock?.cancel();
    _clock = null;
    setState(() {
      _loading = false;
      _read = null;
      _display = null;
      _savedWork = null;
      _error = const OperationsException('This flight is no longer available.');
    });
    return true;
  }

  void _scopeChanged() {
    final expired = _expireUnavailable();
    if (mounted && widget.repository.isFlightViewDenied) {
      if (!expired) setState(() {});
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              widget.repository.isFlightViewDenied &&
              route.isActive) {
            route.navigator?.popUntil((candidate) => candidate == route);
          }
        });
      }
    }
    _cacheChanged = true;
    _updateDetails();
  }

  void _connectionChanged() {
    if (!_offline) {
      if (widget.connection?.value == true) _requestReload();
      return;
    }
    _request++;
    _readRequested = false;
    if (_expireUnavailable()) return;
    final read = _read;
    if (read == null) {
      unawaited(_load(cachedFirst: true));
    } else {
      setState(() {
        _read = FlightRead(read.data, fromCache: true);
        _loading = false;
        _error = null;
      });
      _queueChanged();
      _updateDetails();
    }
  }

  void _requestReload() {
    if (_offline) return;
    _readRequested = true;
    _updateDetails();
  }

  void _onPreparationFailed() {
    if (!_loading) _requestReload();
  }

  void _updateDetails() {
    if (!mounted || !_visibleRoute || _acting || _loading || _reconciling) {
      return;
    }
    final current = _read;
    if (_readRequested && !_offline) {
      _readRequested = _cacheChanged = false;
      unawaited(_load(cachedFirst: current == null));
    } else if (_cacheChanged) {
      _cacheChanged = false;
      unawaited(_readPreparedDetail(current));
    }
  }

  Future<void> _readPreparedDetail(FlightRead? current) async {
    _reconciling = true;
    try {
      final saved = await widget.repository.cachedDetail(widget.id);
      if (!mounted || !identical(current, _read) || _loading || saved == null) {
        return;
      }
      if (!_visibleRoute || _acting) {
        _cacheChanged = true;
      } else if (current != null &&
          current.fromCache &&
          !_offline &&
          saved.data['rowVersion'] != current.data['rowVersion']) {
        _requestReload();
      } else {
        _setRead(FlightRead(saved.data, fromCache: current?.fromCache ?? true));
      }
    } on Exception {
      // A prepared-detail read is optional. Keep the still-authorized record.
    } finally {
      _reconciling = false;
      _updateDetails();
    }
  }

  void _queueChanged() => unawaited(_refreshProjection());

  Future<void> _refreshProjection() async {
    final read = _read;
    if (read == null) return;
    final request = ++_projectionRequest;
    final projection = await flightWorkProjection(read.data, widget.queue);
    if (mounted && request == _projectionRequest && identical(_read, read)) {
      setState(() {
        _display = projection.flight;
        _savedWork = projection.entry;
      });
    }
  }

  void _setRead(FlightRead read) {
    _clock ??= Timer.periodic(const Duration(seconds: 30), (_) {
      _expireUnavailable();
    });
    setState(() {
      _read = read;
      _display = null;
      _savedWork = null;
      _error = null;
    });
    unawaited(_refreshProjection());
  }

  Future<void> _load({bool cachedFirst = false}) async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (cachedFirst) {
        final cached = await widget.repository.cachedDetail(widget.id);
        if (!mounted || request != _request) return;
        if (cached != null) _setRead(cached);
      }
      if (_offline) {
        if (_read == null) {
          throw const OperationsException(
            'No saved details for this flight. Reconnect to load them.',
          );
        }
        return;
      }
      final online = await widget.repository.detail(widget.id);
      if (mounted && request == _request) _setRead(online);
    } catch (error) {
      if (mounted && request == _request) {
        final previous = _read;
        final transient = isFlightTransient(error);
        // Register preparation and the selected flight share a read fence.
        // A newer authorized cache revision can finish a superseded refresh.
        final superseded =
            error is OperationsException &&
            error.statusCode == null &&
            const {
              'Station access changed. Refresh to continue.',
              'This flight changed. Refresh its details to continue.',
            }.contains(error.message);
        final retained =
            previous != null &&
                (transient || superseded) &&
                widget.repository.canReadCachedDetail(previous.data)
            ? (!transient || previous.fromCache
                  ? previous
                  : FlightRead(previous.data, fromCache: true))
            : null;
        setState(() {
          _error = error;
          _read = retained;
          if (retained == null) {
            _display = null;
            _savedWork = null;
          }
        });
        if (retained == null) {
          _clock?.cancel();
          _clock = null;
        } else if (!identical(retained, previous)) {
          unawaited(_refreshProjection());
        }
      }
    } finally {
      if (mounted && request == _request) {
        setState(() => _loading = false);
        _updateDetails();
      }
    }
  }

  Future<void> _perform(
    Future<void> Function() operation, {
    String? progress,
  }) async {
    if (_acting) return;
    setState(() {
      _acting = true;
      _actionError = null;
      _actionProgress = progress;
      _actionSuccess = null;
    });
    try {
      await operation();
    } catch (error) {
      if (mounted) {
        setState(() {
          _actionError = error is OperationsException
              ? error.message
              : 'Could not complete this action. Try again.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _acting = false;
          _actionProgress = null;
        });
        _updateDetails();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final read = _read;
    final accessDenied = widget.repository.isFlightViewDenied;
    final theme = Theme.of(context);
    final raw = read?.data;
    final flight = accessDenied ? null : _display ?? raw;
    final missingOffline =
        !accessDenied && _offline && flight == null && !_loading;
    final compactSize = missingOffline ? _offlineCompactSize : _compactSize;
    final previewAllowed =
        widget.preview != null &&
        widget.repository.visibleRows(FlightFeed.scheduled, [
          widget.preview!,
        ]).isNotEmpty;
    final sheet = DraggableScrollableSheet(
      controller: _sheet,
      expand: false,
      initialChildSize: compactSize,
      minChildSize: _minimumSize,
      maxChildSize: _expandedSize,
      shouldCloseOnMinExtent: false,
      snap: true,
      snapSizes: missingOffline
          ? const [_offlineCompactSize]
          : const [_compactSize],
      snapAnimationDuration: MediaQuery.disableAnimationsOf(context)
          ? const Duration(milliseconds: 1)
          : null,
      builder: (context, scroll) => Material(
        color: theme.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        clipBehavior: Clip.antiAlias,
        child: CustomScrollView(
          controller: scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            PinnedHeaderSliver(
              child: ColoredBox(
                color: theme.colorScheme.surface,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Listener(
                        onPointerDown: (event) =>
                            _trackHeaderDrag(event, compactSize),
                        child: ListenableBuilder(
                          listenable: _sheet,
                          builder: (context, _) {
                            final expanded =
                                _sheet.isAttached &&
                                _sheet.size > (compactSize + _expandedSize) / 2;
                            return _DetailsHeader(
                              expanded: expanded,
                              onToggleHeight: () => _setSheetSize(
                                expanded ? compactSize : _expandedSize,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    if (_actionProgress case final message?)
                      LinearProgressIndicator(
                        semanticsLabel: flightLabel(context, message),
                      ),
                    if (_actionError case final error?)
                      Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          16,
                          8,
                          16,
                          0,
                        ),
                        child: _DetailNotice(message: error),
                      ),
                    if (_actionSuccess case final message?)
                      Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          16,
                          8,
                          16,
                          0,
                        ),
                        child: _DetailNotice(
                          message: message,
                          icon: Icons.check_circle_outline,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(
                16,
                10,
                16,
                20 + MediaQuery.paddingOf(context).bottom,
              ),
              sliver: SliverList.list(
                children: [
                  if (accessDenied)
                    const _DetailNotice(
                      message: 'You do not have permission to view flights.',
                      icon: Icons.lock_outline,
                    )
                  else if (flight == null)
                    if (_loading) ...[
                      if (previewAllowed)
                        FlightCard(
                          flight: widget.preview!,
                          repository: widget.repository,
                          now: DateTime.now(),
                          compact: true,
                        ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: LinearProgressIndicator(),
                      ),
                    ] else
                      _DetailNotice(
                        message: _error is OperationsException
                            ? (_error as OperationsException).message
                            : 'Could not open flight details.',
                        onRetry: _offline
                            ? null
                            : () => _load(cachedFirst: true),
                        icon: _offline
                            ? Icons.cloud_off_outlined
                            : Icons.error_outline,
                      )
                  else ...[
                    if (read!.fromCache)
                      _DetailNotice(
                        message: 'Showing saved details. Connect to check for updates.',
                        onRetry: _loading || _offline ? null : _load,
                        icon: Icons.cloud_off_outlined,
                      ),
                    FlightCard(
                      flight: _cardProjection(flight, widget.preview),
                      repository: widget.repository,
                      now: DateTime.now(),
                      compact: true,
                      showSchedule: false,
                      pendingNotice: flightText(flight['localWorkStatus']),
                    ),
                    FlightApprovalNote(
                      flight: read.data,
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        12,
                        8,
                        12,
                        0,
                      ),
                    ),
                    AdHocCreationAttribution(
                      flight: read.data,
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        12,
                        8,
                        12,
                        0,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _actions(raw!, read.fromCache),
                    _schedule(flight),
                    _actuals(flight),
                    _work(flight, flight['stationTimeZoneId'], 'Work'),
                    for (final item in _orderedReturns(flight))
                      _ramp(item, flight['stationTimeZoneId']),
                    if (flight['isPerLanding'] != true &&
                        flight['isAdHocFlight'] != true &&
                        flight['isFlight'] != false)
                      _assigned(flight),
                    if (flight['isFlight'] == false) _resources(flight),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return Listener(
      onPointerDown: (event) {
        _sheetPointers.add(event.pointer);
        if (_sheetPointers.length > 1) _headerDrag = null;
      },
      onPointerMove: (event) => _headerDrag?.move(event.position.dy),
      onPointerUp: (event) => _releaseSheetPointer(event, compactSize),
      onPointerCancel: (event) => _releaseSheetPointer(event, compactSize),
      child: sheet,
    );
  }

  Widget _actions(FlightData flight, bool fromCache) {
    final online = !fromCache && !_offline && !_loading && !_acting;
    final ownCancellation = flightOwnCancellation(flight);
    final saved = _savedWork;
    final canCancel =
        saved?.hasAdHocAmendment != true &&
        flightCanCancel(flight, widget.queue);
    final canEditSaved =
        saved != null && canOpenPendingAdHocWork(saved, flight);
    final canReviewGrouped =
        saved != null &&
        saved.hasAdHocAmendment &&
        saved.hasAdHocWork &&
        flightCanReviewWork(saved);
    final canOperate =
        saved?.hasCancellationChange != true &&
        (canEditSaved ||
            flightCanOpenWork(flight, widget.queue, pending: saved));
    final reversionPending =
        saved?.state == QueuedOperationState.pending &&
        (saved?.cancellationReversionRequested == true ||
            saved?.cancellationReversionTargetId != null);
    final cancellationAction = switch (saved) {
      _ when reversionPending => 'Reversion pending',
      QueuedOperation(hasCancellationChange: true)
          when saved.state != QueuedOperationState.pending =>
        'Review cancellation',
      QueuedOperation(isCancellationSave: true) => 'Revert cancellation',
      _ when ownCancellation != null => 'Review cancellation',
      _ => 'Cancel flight',
    };
    final openLabel = switch (saved) {
      QueuedOperation(hasAdHocWork: true) when canEditSaved =>
        'Edit saved work',
      QueuedOperation(canEditAdHocPlanning: true) when canEditSaved =>
        'Edit saved details',
      _ when canEditSaved => 'Add first work',
      _ => flight['isFlight'] == false ? 'Open work order' : 'Open flight',
    };
    final canInvite =
        widget.canInvite &&
        flight['isPerLanding'] != true &&
        flight['isAdHocFlight'] != true &&
        flight['isFlight'] != false &&
        flight['isUnassignedSearchFlight'] != true &&
        !['Approved', 'PendingRtr'].contains(flight['approvalStatus']);
    final colors = Theme.of(context).colorScheme;
    final actionStyle = TextButton.styleFrom(
      foregroundColor: colors.onSurface,
      minimumSize: const Size(48, 48),
    );
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(0, 0, 0, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (canOperate)
            FilledButton.icon(
              onPressed: _acting
                  ? null
                  : () => _perform(() async {
                      if (canEditSaved) {
                        await showPendingAdHocWork(
                          context,
                          api: widget.repository.api,
                          queue: widget.queue,
                          entry: saved,
                          flight: flight,
                        );
                      } else {
                        await showFlightWork(
                          context,
                          api: widget.repository.api,
                          queue: widget.queue,
                          flight: flight,
                          flights: widget.repository,
                        );
                      }
                      if (mounted) await _load();
                    }),
              icon: const Icon(Icons.assignment_outlined),
              label: Text(flightLabel(context, openLabel)),
            ),
          if (canReviewGrouped)
            FilledButton.icon(
              onPressed: _acting
                  ? null
                  : () => _perform(
                      () => reviewFlightWork(
                        context,
                        api: widget.repository.api,
                        queue: widget.queue,
                        entry: saved,
                        flights: widget.repository,
                      ),
                    ),
              icon: const Icon(Icons.assignment_outlined),
              label: Text(
                flightLabel(
                  context,
                  saved.adHocAmendmentPending
                      ? 'Review saved details'
                      : 'Review saved work',
                ),
              ),
            ),
          if (canOperate || canReviewGrouped) const SizedBox(height: 5),
          Wrap(
            spacing: 4,
            runSpacing: 1,
            children: [
              if (canCancel)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: colors.error,
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: _acting || reversionPending
                      ? null
                      : () => _perform(() async {
                          await showFlightCancellation(
                            context,
                            api: widget.repository.api,
                            queue: widget.queue,
                            flight: flight,
                          );
                          if (mounted) await _load();
                        }),
                  icon: const Icon(Icons.cancel_outlined, size: 19),
                  label: Text(flightLabel(context, cancellationAction)),
                ),
              if (flight['canShare'] == true &&
                  _display?['hasCancellationSubmission'] != true)
                TextButton.icon(
                  style: actionStyle,
                  onPressed: !online
                      ? null
                      : () => _perform(() async {
                          if (await showFlightShare(
                                    context,
                                    widget.repository,
                                    flight,
                                  ) ==
                                  true &&
                              mounted) {
                            setState(() => _actionSuccess = 'Flight shared.');
                          }
                        }),
                  icon: const Icon(Icons.share_outlined),
                  label: Text(flightLabel(context, 'Share flight')),
                ),
              if (canInvite)
                TextButton.icon(
                  style: actionStyle,
                  onPressed: !online
                      ? null
                      : () => _perform(() async {
                          if (await showFlightInvitation(
                                    context,
                                    widget.repository,
                                    flight,
                                    connection: widget.connection,
                                  ) ==
                                  true &&
                              mounted) {
                            setState(
                              () => _actionSuccess = 'Employees invited.',
                            );
                            await _load();
                          }
                        }),
                  icon: const Icon(Icons.person_add_outlined),
                  label: Text(flightLabel(context, 'Invite')),
                ),
              TextButton.icon(
                style: actionStyle,
                onPressed: !online
                    ? null
                    : () => _perform(
                        () => showWorkOrderPdf(
                          context,
                          widget.repository,
                          flight,
                        ),
                      ),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: Text(flightLabel(context, 'Export Work Order')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  FlightData _cardProjection(FlightData flight, FlightData? preview) {
    final arrival = _preferred(flight, 'arrivalSubmissions');
    final departure = _preferred(flight, 'departureSubmissions');
    final cancellation = _preferred(flight, 'cancellationSubmissions');
    final ramps = _orderedReturns(flight);
    final latest = ramps.lastOrNull;
    final cycle = latest ?? flight;
    final work = [
      ...flightRecords(cycle['services']),
      ...flightRecords(cycle['tasks']),
    ].where((record) => record['startUtc'] != null);
    return {
      ...?preview,
      ...flight,
      'hasArrivalSubmission': arrival != null,
      'hasDepartureSubmission': departure != null,
      'hasCancellationSubmission':
          flight['hasCancellationSubmission'] == true || cancellation != null,
      'hasOpenReturnToRamp': ramps.any((ramp) => ramp['departedAtUtc'] == null),
      'latestReturnToRampSequence': latest?['sequence'],
      'latestCancellationAtUtc': cancellation?['canceledAtUtc'],
      'arrivalAircraftTypeModel': _actualAircraft(flight, arrival),
      'activeWorkCount': work
          .where((record) => record['endUtc'] == null)
          .length,
      'completedWorkCount': work
          .where((record) => record['endUtc'] != null)
          .length,
      'visibilityPolicyVersion': 1,
    };
  }

  FlightData? _preferred(FlightData flight, String field) {
    final records = flightRecords(flight[field]);
    final own = flightText(flight['currentStaffMemberId'])?.toLowerCase();
    return records
            .where((record) => flightText(record['localWorkStatus']) != null)
            .firstOrNull ??
        records.where((record) {
          final submitter = record['submittedByEmployee'];
          return own != null &&
              submitter is FlightData &&
              flightText(submitter['staffMemberId'])?.toLowerCase() == own;
        }).firstOrNull ??
        records.where((record) => record['isAccepted'] == true).firstOrNull ??
        records.firstOrNull;
  }

  String? _employee(Object? record) =>
      record is FlightData ? flightText(record['fullName']) : null;

  String? _actualAircraft(FlightData flight, FlightData? arrival) {
    if (arrival == null) return null;
    if (flightText(arrival['localWorkStatus']) == null) {
      return flightText(arrival['aircraftTypeModel']);
    }
    final selected = flightText(arrival['aircraftTypeId'])?.toLowerCase();
    if (selected == null) return null;
    final recorded = flightRecords(_read?.data['arrivalSubmissions']);
    for (final candidate in [...recorded, flight]) {
      if (flightText(candidate['aircraftTypeId'])?.toLowerCase() == selected) {
        if (flightText(candidate['aircraftTypeModel']) case final model?) {
          return model;
        }
      }
    }
    return null;
  }

  Iterable<Widget> _actualAttribution(FlightData report, Object? zone) sync* {
    final submitter =
        flightText(report['createdByDisplayName']) ??
        _employee(report['submittedByEmployee']);
    final updater = flightText(report['updatedByDisplayName']);
    for (final (label, person, timestamp) in [
      ('Submitted by', submitter, report['createdAtUtc']),
      ('Updated by', updater, report['updatedAtUtc']),
    ]) {
      if (person == null) continue;
      yield _Line(
        label,
        person,
        note: flightDateTimeLabel(context, timestamp, zone),
      );
    }
  }

  Widget _schedule(FlightData flight) {
    final zone = flight['stationTimeZoneId'];
    return _DetailGroup(
      title: 'Schedule',
      children: [
        if (flightText(flight['stationName']) case final station?)
          _Line('Station', station),
        if (flightDateTimeLabel(context, flight['scheduledArrivalUtc'], zone)
            case final sta?)
          _Line('STA', sta),
        if (flightDateTimeLabel(context, flight['scheduledDepartureUtc'], zone)
            case final std?)
          _Line('STD', std),
        if (flightText(flight['aircraftTypeModel']) case final aircraft?)
          _Line('Aircraft', aircraft),
        if (flight['isAdHocFlight'] != true)
          if (flightText(flight['createdByDisplayName']) case final author?)
            _Line('Created by', author),
        if (flight['scheduledArrivalUtc'] == null &&
            flight['scheduledDepartureUtc'] == null)
          _DetailHint(flightLabel(context, 'No schedule recorded')),
      ],
    );
  }

  Widget _actuals(FlightData flight) {
    final zone = flight['stationTimeZoneId'];
    final arrival = _preferred(flight, 'arrivalSubmissions');
    final departure = _preferred(flight, 'departureSubmissions');
    final cancellations = flightRecords(flight['cancellationSubmissions']);
    return _DetailGroup(
      title: 'Actual details',
      children: [
        if (arrival == null && departure == null && cancellations.isEmpty)
          _DetailHint(flightLabel(context, 'No actual times recorded')),
        if (arrival != null) ...[
          if (flightDateTimeLabel(context, arrival['ata'], zone)
              case final ata?)
            _Line('ATA', ata),
          if (flightText(arrival['localWorkStatus']) case final status?)
            _WorkReadbackStatus(status),
          if (_actualAircraft(flight, arrival) case final aircraft?)
            _Line('Arrival aircraft', aircraft),
          if (flightText(arrival['aircraftTailNumber']) case final tail?)
            _Line('Tail number', tail),
          if (flightText(arrival['customerWorkReferenceNumber'])
              case final ref?)
            _Line('W.PKG#', ref),
          if (_employee(arrival['receivedByEmployee']) case final person?)
            _Line('Received by', person),
          if (flightText(arrival['remarks']) case final remark?)
            _Line('Arrival remarks', remark),
          ..._actualAttribution(arrival, zone),
        ],
        if (departure != null) ...[
          if (arrival != null) const Divider(height: 20),
          if (flightDateTimeLabel(context, departure['atd'], zone)
              case final atd?)
            _Line('ATD', atd),
          if (flightText(departure['localWorkStatus']) case final status?)
            _WorkReadbackStatus(status),
          if (_employee(departure['handledByEmployee']) case final person?)
            _Line('Handled by', person),
          if (flightText(departure['remarks']) case final remark?)
            _Line('Departure remarks', remark),
          if (flightSignature(departure) case final signature?)
            _mediaButton(flight, signature),
          ..._actualAttribution(departure, zone),
        ],
        for (final (index, cancellation) in cancellations.indexed) ...[
          if (index != 0 || arrival != null || departure != null)
            const Divider(height: 20),
          if (flightText(cancellation['cancellationType']) case final type?)
            _Line('Cancellation type', flightLabel(context, type)),
          if (flightDateTimeLabel(context, cancellation['canceledAtUtc'], zone)
              case final canceled?)
            _Line('Canceled', canceled),
          if (flightText(cancellation['localWorkStatus']) case final status?)
            _WorkReadbackStatus(status),
          if (flightText(cancellation['remarks']) case final remark?)
            _Line('Remarks', remark),
          ..._actualAttribution(cancellation, zone),
        ],
      ],
    );
  }

  List<FlightData> _orderedReturns(FlightData flight) {
    final returns = [...flightRecords(flight['returnToRamps'])];
    return returns..sort((first, second) {
      final firstSequence = first['sequence'];
      final secondSequence = second['sequence'];
      return (firstSequence is int ? firstSequence : 0).compareTo(
        secondSequence is int ? secondSequence : 0,
      );
    });
  }

  Widget _work(
    FlightData cycle,
    Object? zone,
    String title, {
    Key? key,
    List<Widget> actuals = const [],
    bool localCycle = false,
  }) {
    final records =
        [
          for (final kind in ['services', 'tasks'])
            for (final row in flightRecords(cycle[kind]))
              if (flightText(row['startUtc']) case final start?)
                (row: row, kind: kind, start: flightInstant(start)),
        ]..sort((first, second) {
          final time = (first.start?.microsecondsSinceEpoch ?? double.infinity)
              .compareTo(
                second.start?.microsecondsSinceEpoch ?? double.infinity,
              );
          if (time != 0) return time;
          return '${first.kind}:${first.row['id'] ?? ''}'.compareTo(
            '${second.kind}:${second.row['id'] ?? ''}',
          );
        });
    final active = records
        .where((record) => flightText(record.row['endUtc']) == null)
        .toList();
    final closed = records
        .where((record) => flightText(record.row['endUtc']) != null)
        .toList();
    final numbers = MaterialLocalizations.of(context);
    return _DetailGroup(
      key: key,
      title: title,
      children: [
        if (actuals.isNotEmpty) ...[...actuals, const Divider(height: 20)],
        if (records.isEmpty)
          _DetailHint(flightLabel(context, 'No work recorded'))
        else
          Text(
            '${numbers.formatDecimal(active.length)} ${flightLabel(context, 'active')}'
            ' · ${numbers.formatDecimal(closed.length)} ${flightLabel(context, 'closed')}',
            style: Theme.of(context).textTheme.labelLarge,
          ),
        for (final (index, record) in active.indexed) ...[
          if (index != 0) const Divider(height: 1),
          _record(record.row, zone, record.kind, localCycle: localCycle),
        ],
        if (closed.isNotEmpty)
          ExpansionTile(
            title: Text(
              '${flightLabel(context, 'Closed work')} '
              '(${numbers.formatDecimal(closed.length)})',
            ),
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, record) in closed.indexed) ...[
                if (index != 0) const Divider(height: 1),
                _record(record.row, zone, record.kind, localCycle: localCycle),
              ],
            ],
          ),
      ],
    );
  }

  FlightData? _readbackSelection(FlightData record, String kind) {
    final flight = _read?.data;
    final field = kind == 'services' ? 'serviceId' : 'ataChapterId';
    final selected = flightText(record[field])?.toLowerCase();
    if (flight == null || selected == null) return null;
    // A local request can change the selection ID without supplying a display
    // name. Read the exact selection from authorized flight details.
    final matches = [
      ...flightRecords(flight[kind]),
      for (final occurrence in flightRecords(flight['returnToRamps']))
        ...flightRecords(occurrence[kind]),
    ].where((item) => flightText(item[field])?.toLowerCase() == selected);
    final id = flightText(record['id'])?.toLowerCase();
    final own = matches
        .where(
          (item) => id != null && flightText(item['id'])?.toLowerCase() == id,
        )
        .firstOrNull;
    if (own != null) return own;
    if (kind == 'services') {
      for (final planned in flightRecords(flight['plannedServices'])) {
        final name = flightText(planned['name']);
        if (name != null &&
            flightText(planned[field])?.toLowerCase() == selected) {
          return {'serviceName': name};
        }
      }
    }
    return matches.firstOrNull;
  }

  Widget _record(
    FlightData record,
    Object? zone,
    String kind, {
    required bool localCycle,
  }) {
    final theme = Theme.of(context);
    final metadata = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final type = kind == 'services'
        ? 'Service'
        : switch (record['taskType']) {
            0 => 'Major task',
            1 => 'Minor task',
            _ => 'Task',
          };
    final local = flightText(record['localWorkStatus']);
    final selection = localCycle || local != null
        ? _readbackSelection(record, kind)
        : record;
    final title = flightText(
      selection?[kind == 'services' ? 'serviceName' : 'ataChapterTitle'],
    );
    final ataCode = kind == 'tasks'
        ? flightText(selection?['ataChapterCode'])
        : null;
    final ata = ataCode == null
        ? null
        : flightLabel(context, 'ATA {code}').replaceFirst('{code}', ataCode);
    final start = flightDateTimeLabel(context, record['startUtc'], zone);
    final sameDay = DateUtils.isSameDay(
      flightLocalTime(record['startUtc'], zone),
      flightLocalTime(record['endUtc'], zone),
    );
    final end = sameDay
        ? flightTimeLabel(context, record['endUtc'], zone)
        : flightDateTimeLabel(context, record['endUtc'], zone);
    final people = <String, String?>{};
    for (final performer in flightRecords(record['performers'])) {
      final name = flightText(performer['fullName']);
      final id = flightText(performer['staffMemberId']) ?? name;
      if (id != null) people[id.toLowerCase()] ??= name;
    }
    final names = people.values.nonNulls.join(', ');
    final flight = _read?.data;
    final attachments = flight == null
        ? const <FlightMedia>[]
        : flightAttachments(record, kind);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 3,
        children: [
          Text(
            title ?? ata ?? flightLabel(context, type),
            style: theme.textTheme.titleSmall,
          ),
          if (title != null || ata != null)
            Wrap(
              spacing: 10,
              runSpacing: 3,
              children: [
                Text(flightLabel(context, type), style: metadata),
                if (title != null && ata != null) Text(ata, style: metadata),
              ],
            ),
          if (start != null)
            Text(
              end == null
                  ? flightLabel(
                      context,
                      'Started {time}',
                    ).replaceFirst('{time}', start)
                  : '$start – $end',
              style: metadata,
            ),
          if (people.isNotEmpty)
            Text(
              flightLabel(context, 'Employees · {count}').replaceFirst(
                '{count}',
                MaterialLocalizations.of(context).formatDecimal(people.length),
              ),
              style: metadata,
            ),
          if (names.isNotEmpty) Text(names, style: metadata),
          if (flightText(record['createdByDisplayName']) case final creator?)
            Text(
              flightLabel(
                context,
                'Recorded by {name}',
              ).replaceFirst('{name}', creator),
              style: metadata,
            ),
          if (local != null) _WorkReadbackStatus(local),
          if (flight != null)
            for (final item in attachments) _mediaButton(flight, item),
        ],
      ),
    );
  }

  Widget _ramp(FlightData cycle, Object? zone) {
    final id = flightText(cycle['id']);
    final sequence = cycle['sequence'];
    final title = sequence is int && sequence > 0
        ? flightLabel(context, 'Return to ramp {number}').replaceFirst(
            '{number}',
            MaterialLocalizations.of(context).formatDecimal(sequence),
          )
        : flightLabel(context, 'Return to ramp');
    final arrival = flightDateTimeLabel(context, cycle['arrivedAtUtc'], zone);
    final departure = flightDateTimeLabel(
      context,
      cycle['departedAtUtc'],
      zone,
    );
    final open = cycle['isOpen'];
    final status = flightText(cycle['localWorkStatus']);
    return _work(
      cycle,
      zone,
      title,
      key: id == null ? null : ValueKey('return:$id'),
      localCycle: status != null,
      actuals: [
        if (open is bool || arrival != null || departure != null)
          _WorkReadbackStatus(
            (open is bool ? open : departure == null) ? 'Open' : 'Closed',
          ),
        if (status != null) _WorkReadbackStatus(status),
        if (arrival != null) _Line('Arrival', arrival),
        if (flightText(cycle['receivedByFullName']) case final person?)
          _Line('Received by', person),
        if (departure != null) _Line('Departure', departure),
        if (flightText(cycle['handledByFullName']) case final person?)
          _Line('Handled by', person),
        if (_read?.data case final flight?)
          if (flightSignature(cycle, ramp: true) case final signature?)
            _mediaButton(flight, signature),
      ],
    );
  }

  Widget _mediaButton(FlightData flight, FlightMedia media) => TextButton.icon(
    onPressed: _acting
        ? null
        : () => _perform(() async {
            final contents = await widget.repository.fetchMedia(
              _read?.data ?? flight,
              media,
            );
            if (!mounted || widget.repository.isFlightViewDenied) return;
            setState(() => _actionProgress = null);
            if (media.isImage) {
              await showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(media.name),
                  content: InteractiveViewer(
                    child: Image.memory(
                      contents.bytes,
                      errorBuilder: (_, _, _) => Text(
                        flightLabel(context, 'Could not open the image.'),
                      ),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(flightLabel(context, 'Close')),
                    ),
                  ],
                ),
              );
            } else if (contents.contentType.startsWith('audio/')) {
              await showWorkAudio(
                context,
                contents.bytes,
                title: media.name,
                contentType: contents.contentType,
              );
            } else if (contents.contentType == 'application/pdf') {
              await showAttachmentPdf(
                context,
                bytes: contents.bytes,
                fileName: media.name,
                requireActive: () =>
                    requireFlightExportAccess(widget.repository),
              );
            } else {
              await FilePicker.saveFile(
                fileName: media.name,
                bytes: contents.bytes,
                mimeType: contents.contentType,
              );
            }
          }, progress: 'Opening attachment'),
    icon: Icon(
      media.isImage
          ? Icons.image_outlined
          : media.contentType.startsWith('audio/')
          ? Icons.play_circle_outline
          : media.contentType == 'application/pdf'
          ? Icons.picture_as_pdf_outlined
          : Icons.download_outlined,
    ),
    label: Text(media.name),
  );

  Widget _assigned(FlightData flight) {
    final services = flightRecords(flight['plannedServices']);
    final employees = flightRecords(flight['assignedEmployees']);
    return _DetailGroup(
      title: 'Planning',
      children: [
        _disclosure('Planned services', [
          for (final item in services) item['name'].toString(),
        ]),
        _disclosure('Assigned employees', [
          for (final item in employees) item['fullName'].toString(),
        ]),
      ],
    );
  }

  Widget _resources(FlightData flight) => _DetailGroup(
    title: 'Resources',
    children: [
      for (final type in {
        'tools': 'Tools',
        'materials': 'Materials',
        'generalSupports': 'General support',
      }.entries)
        _disclosure(type.value, [
          for (final record in flightRecords(flight[type.key]))
            [
              flightText(record['resourceName']),
              record['quantity']?.toString(),
            ].nonNulls.join(' · '),
        ]),
    ],
  );

  Widget _disclosure(String label, List<String> values) => ExpansionTile(
    title: Text('${flightLabel(context, label)} (${values.length})'),
    tilePadding: EdgeInsets.zero,
    childrenPadding: const EdgeInsets.only(bottom: 8),
    expandedCrossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (values.isEmpty)
        _DetailHint(flightLabel(context, 'None recorded'))
      else
        for (final value in values) Text(value),
    ],
  );
}

class _FlightSheetHeaderDrag {
  _FlightSheetHeaderDrag(this._start, this.openSize, this._slop)
    : _turningPoint = _start;

  final double _start;
  final double openSize;
  final double _slop;
  double _turningPoint;
  bool _movedDown = false;
  bool reversing = false;

  void move(double position) {
    if (reversing) {
      _turningPoint = math.min(_turningPoint, position);
      if (position - _turningPoint < _slop) return;
    } else {
      _turningPoint = math.max(_turningPoint, position);
      _movedDown = _movedDown || _turningPoint - _start >= _slop;
      if (!_movedDown || _turningPoint - position < _slop) return;
    }
    reversing = !reversing;
    _turningPoint = position;
  }
}

class _DetailsHeader extends StatelessWidget {
  const _DetailsHeader({required this.expanded, required this.onToggleHeight});

  final bool expanded;
  final VoidCallback onToggleHeight;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    void close() => Navigator.of(context).pop();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        children: [
          Semantics(
            key: const ValueKey('flight-details-sheet-handle'),
            label: flightLabel(
              context,
              expanded ? 'Collapse flight details' : 'Expand flight details',
            ),
            button: true,
            expanded: expanded,
            onTap: onToggleHeight,
            onExpand: expanded ? null : onToggleHeight,
            onCollapse: expanded ? onToggleHeight : null,
            onDismiss: close,
            child: InkWell(
              borderRadius: BorderRadius.circular(24),
              onTap: onToggleHeight,
              excludeFromSemantics: true,
              child: SizedBox(
                width: 76,
                height: 48,
                child: Center(
                  child: Container(
                    width: 32,
                    height: 4,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      color: color.withValues(alpha: .50),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    flightLabel(context, 'Flight details'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ),
              IconButton(
                tooltip: flightLabel(context, 'Close details'),
                onPressed: close,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DetailGroup extends StatelessWidget {
  const _DetailGroup({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: theme.colorScheme.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(13, 13, 13, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  flightLabel(context, title),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 5),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkReadbackStatus extends StatelessWidget {
  const _WorkReadbackStatus(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (icon, color) = switch (label) {
      'Needs review' => (Icons.warning_amber_rounded, colors.error),
      'Could not sync' => (Icons.sync_problem, colors.error),
      'Open' => (Icons.schedule_outlined, colors.primary),
      'Closed' => (Icons.check_circle_outline, colors.onSurfaceVariant),
      _ => (Icons.cloud_upload_outlined, colors.onSurfaceVariant),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Icon(icon, color: color, size: 17),
          Expanded(
            child: Text(
              flightLabel(context, label),
              style: theme.textTheme.labelLarge?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailHint extends StatelessWidget {
  const _DetailHint(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      message,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value, {this.note});

  final String label;
  final String value;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = Text(
      flightLabel(context, label),
      style: theme.textTheme.labelLarge?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    final primary = Text(
      value,
      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
    );
    final content = note == null
        ? primary
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              primary,
              Text(
                note!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 260 &&
              MediaQuery.textScalerOf(context).scale(14) <= 17.5) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 2, child: title),
                const SizedBox(width: 10),
                Expanded(flex: 3, child: content),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [title, const SizedBox(height: 2), content],
          );
        },
      ),
    );
  }
}

class _DetailNotice extends StatelessWidget {
  const _DetailNotice({
    required this.message,
    this.onRetry,
    this.icon = Icons.error_outline,
  });

  final String message;
  final VoidCallback? onRetry;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        liveRegion: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(11, 8, 6, 8),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final retry = onRetry == null
                    ? null
                    : TextButton(
                        onPressed: onRetry,
                        child: Text(flightLabel(context, 'Retry')),
                      );
                final inline =
                    constraints.maxWidth >= 260 &&
                    MediaQuery.textScalerOf(context).scale(14) <= 17.5;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(
                      spacing: 8,
                      children: [
                        ExcludeSemantics(
                          child: Icon(
                            icon,
                            size: 18,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        Expanded(child: Text(flightLabel(context, message))),
                        if (inline) ?retry,
                      ],
                    ),
                    if (!inline) ?retry,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
