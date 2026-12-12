import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';

import '../data/account.dart' show AccountRepository;
import '../data/notifications.dart';
import '../data/operations_api.dart';
import '../data/session.dart';
import 'account_screen.dart';

class NotificationInbox extends StatefulWidget {
  const NotificationInbox({
    super.key,
    required this.api,
    required this.controller,
    required this.scheduledContains,
    required this.onOpenFlight,
    this.accountRepository,
    this.active = true,
    this.scheduledRevision = 0,
  });

  final OperationsApi api;
  final NotificationsController controller;
  final AccountRepository? accountRepository;
  final Future<bool> Function(String id) scheduledContains;
  final ValueChanged<String> onOpenFlight;
  final bool active;
  final int scheduledRevision;

  @override
  State<NotificationInbox> createState() => _NotificationInboxState();
}

class _NotificationInboxState extends State<NotificationInbox> {
  final _scroll = ScrollController();
  final _newIds = <String>{};
  final _checkedFlightIds = <String, Future<bool>>{};
  DateTime _now = DateTime.now();
  Object _visit = Object();
  Timer? _clock;
  AppLifecycleListener? _lifecycle;
  bool _firstLoad = true;
  bool _loading = false;
  bool _prefetchScheduled = false;
  bool _ackScheduled = false;
  String? _lastSeenCutoff;
  bool _archivingAll = false;
  String? _error;
  String? _pageError;
  String? _actionError;
  String? _revealedId;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_itemsChanged);
    _scroll.addListener(_onScroll);
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (widget.active) unawaited(_refresh());
      },
    );
    if (widget.active) _beginVisit();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reportVisibility();
  }

  @override
  void didUpdateWidget(covariant NotificationInbox oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controllerChanged = oldWidget.controller != widget.controller;
    if (controllerChanged) {
      oldWidget.controller.removeListener(_itemsChanged);
      oldWidget.controller.setInboxVisible(false);
      widget.controller.addListener(_itemsChanged);
    }
    _reportVisibility();
    if (oldWidget.scheduledRevision != widget.scheduledRevision ||
        oldWidget.scheduledContains != widget.scheduledContains) {
      _checkedFlightIds.clear();
    }
    if (widget.active && (!oldWidget.active || controllerChanged)) {
      _beginVisit();
    } else if (!widget.active && oldWidget.active) {
      _clock?.cancel();
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    _lifecycle?.dispose();
    widget.controller.removeListener(_itemsChanged);
    widget.controller.setInboxVisible(false);
    _scroll.dispose();
    super.dispose();
  }

  void _reportVisibility() => widget.controller.setInboxVisible(
    widget.active && ModalRoute.isCurrentOf(context) != false,
  );

  void _beginVisit() {
    _visit = Object();
    _newIds.clear();
    _checkedFlightIds.clear();
    _lastSeenCutoff = null;
    _actionError = null;
    _revealedId = null;
    _firstLoad = widget.controller.items.isEmpty;
    _clock?.cancel();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.active) setState(() => _now = DateTime.now());
    });
    unawaited(_refresh());
  }

  Future<void> _refresh({bool more = false}) async {
    if (!widget.active || _loading || _archivingAll) return;
    setState(() {
      _loading = true;
      _pageError = null;
      if (!more) _error = null;
    });
    try {
      if (!more) _checkedFlightIds.clear();
      await widget.controller.refresh(nextPage: more);
    } on OperationsException catch (failure) {
      if (!mounted) return;
      setState(() {
        if (more && failure.statusCode != 401 && failure.statusCode != 403) {
          _pageError = failure.message;
        } else {
          _error = failure.message;
        }
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _firstLoad = false;
        });
      }
    }
    if (!more) {
      try {
        await widget.controller.refreshUnreadCount();
      } on OperationsException {
        // The last synchronized count is retained during a network outage.
      }
    }
  }

  void _itemsChanged() {
    if (!mounted || !widget.active) return;
    setState(() {
      final items = widget.controller.items;
      if (_revealedId != null && !items.any((row) => row.id == _revealedId)) {
        _revealedId = null;
      }
      for (final row in items) {
        if (!row.isRead ||
            widget.controller.wasReadDuringVisit(_visit, row.readAt)) {
          _newIds.add(row.id);
        }
      }
    });
  }

  void _queueAcknowledgement(List<InboxNotification> rendered) {
    if (_ackScheduled || !widget.active || rendered.isEmpty) {
      return;
    }
    final cutoff = rendered.first.createdAtWire;
    if (_lastSeenCutoff == cutoff) return;
    final visit = _visit;
    _ackScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _ackScheduled = false;
      if (!mounted ||
          !widget.active ||
          !identical(_visit, visit) ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      try {
        _lastSeenCutoff = cutoff;
        await widget.controller.acknowledge(rendered, visit: visit);
      } on OperationsException catch (failure) {
        if (mounted && widget.active && identical(_visit, visit)) {
          setState(() {
            _lastSeenCutoff = null;
            _error = failure.message;
          });
        }
      }
    });
  }

  bool get _canPrefetch =>
      widget.active &&
      !_loading &&
      !_archivingAll &&
      widget.controller.hasNextPage &&
      _error == null &&
      _pageError == null;

  void _onScroll() {
    if (_canPrefetch &&
        _scroll.hasClients &&
        _scroll.position.hasContentDimensions &&
        _scroll.position.extentAfter < 360 &&
        ModalRoute.isCurrentOf(context) != false) {
      unawaited(_refresh(more: true));
    }
  }

  void _prefetchAfterLayout() {
    if (!_canPrefetch || _prefetchScheduled) return;
    // A page can overlap cached history without moving the scroll position.
    _prefetchScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _prefetchScheduled = false;
      if (mounted) _onScroll();
    });
  }

  Future<void> _archive(String id) async {
    setState(() => _actionError = null);
    try {
      await widget.controller.archive(id);
    } on OperationsException catch (failure) {
      if (mounted) setState(() => _actionError = failure.message);
      rethrow;
    }
  }

  void _changeReveal(String id, bool reveal) {
    final next = reveal ? id : (_revealedId == id ? null : _revealedId);
    if (next != _revealedId) setState(() => _revealedId = next);
  }

  Future<void> _archiveAll() async {
    if (_archivingAll ||
        !await confirmAccountAction(
          context,
          title: _inboxLabel(context, 'Delete all messages?'),
          message: _inboxLabel(
            context,
            'The inbox will be cleared on your devices.',
          ),
          action: _inboxLabel(context, 'Delete all'),
        )) {
      return;
    }
    if (!mounted || _archivingAll) return;
    setState(() {
      _archivingAll = true;
      _actionError = null;
    });
    try {
      await widget.controller.archiveAll();
    } on OperationsException catch (failure) {
      if (mounted) setState(() => _actionError = failure.message);
    } finally {
      if (mounted) setState(() => _archivingAll = false);
    }
  }

  Future<bool>? _canOpen(InboxNotification row) {
    final id = row.flightId;
    return id == null
        ? null
        : _checkedFlightIds.putIfAbsent(id, () => widget.scheduledContains(id));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final items = widget.controller.items;
    _queueAcknowledgement(items);
    _prefetchAfterLayout();
    final grouped = <({String? heading, InboxNotification? row})>[];
    String? lastHeading;
    final newRows = items.where(
      (row) => _newIds.contains(row.id) || !row.isRead,
    );
    final older = items.where((row) => !_newIds.contains(row.id) && row.isRead);
    for (final row in [...newRows, ...older]) {
      final heading = _newIds.contains(row.id) || !row.isRead
          ? _inboxLabel(context, 'New')
          : _dateHeading(context, row.createdAt.toLocal(), _now);
      if (heading != lastHeading) {
        grouped.add((heading: heading, row: null));
        lastHeading = heading;
      }
      grouped.add((heading: null, row: row));
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: 8,
            children: [
              IconButton(
                tooltip: _inboxLabel(context, 'Notification settings'),
                icon: const Icon(Icons.tune_outlined),
                color: colors.onSurfaceVariant,
                onPressed: () => openNotificationSettings(
                  context,
                  widget.api,
                  repository: widget.accountRepository,
                ),
              ),
              if (items.isNotEmpty)
                IconButton(
                  tooltip: _inboxLabel(context, 'Delete all messages'),
                  icon: const Icon(Icons.delete_outline),
                  color: colors.error,
                  onPressed: _archivingAll ? null : _archiveAll,
                ),
            ],
          ),
        ),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      items.isEmpty
                          ? error
                          : '$error ${_inboxLabel(context, 'Showing saved messages.')}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.error,
                      ),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _refresh,
                  child: Text(_inboxLabel(context, 'Retry')),
                ),
              ],
            ),
          ),
        if (_actionError case final error?)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.error,
                ),
              ),
            ),
          ),
        if (_archivingAll)
          LinearProgressIndicator(
            semanticsLabel: _inboxLabel(context, 'Deleting messages…'),
          ),
        Expanded(
          child: RefreshIndicator.adaptive(
            onRefresh: _refresh,
            child: ListView.builder(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 82),
              itemCount: grouped.length + 1,
              itemBuilder: (context, index) {
                if (index == grouped.length) {
                  return _footer(context, items.isEmpty);
                }
                final entry = grouped[index];
                final row = entry.row;
                if (row == null) {
                  return Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      12,
                      13,
                      12,
                      8,
                    ),
                    child: Semantics(
                      header: true,
                      child: Text(
                        entry.heading!,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  );
                }
                return _NotificationRow(
                  key: ValueKey(row.id),
                  notification: row,
                  highlight: _newIds.contains(row.id) || !row.isRead,
                  age: relativeNotificationAge(row.createdAt, _now),
                  canOpen: _canOpen(row),
                  onOpen: row.flightId == null
                      ? null
                      : () => widget.onOpenFlight(row.flightId!),
                  onArchive: _archivingAll ? null : () => _archive(row.id),
                  revealed: _revealedId == row.id,
                  onRevealChanged: (reveal) => _changeReveal(row.id, reveal),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _footer(BuildContext context, bool empty) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator.adaptive()),
      );
    }
    if (empty &&
        !_firstLoad &&
        _error == null &&
        !widget.controller.hasNextPage) {
      final theme = Theme.of(context);
      return Padding(
        padding: const EdgeInsets.fromLTRB(18, 42, 18, 24),
        child: Column(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: theme.colorScheme.surfaceContainer,
              foregroundColor: theme.colorScheme.onSurfaceVariant,
              child: const Icon(Icons.inbox_outlined),
            ),
            const SizedBox(height: 16),
            Text(
              _inboxLabel(context, 'No notifications'),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _inboxLabel(
                context,
                'Flight invitations, reminders and updates appear here.',
              ),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }
    if (widget.controller.hasNextPage) {
      final error = _pageError;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (error != null)
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          TextButton(
            onPressed: () => _refresh(more: true),
            child: Text(
              _inboxLabel(
                context,
                error == null
                    ? 'Load earlier messages'
                    : 'Retry earlier messages',
              ),
            ),
          ),
        ],
      );
    }
    return const SizedBox.shrink();
  }
}

class _NotificationRow extends StatefulWidget {
  const _NotificationRow({
    super.key,
    required this.notification,
    required this.highlight,
    required this.age,
    required this.canOpen,
    required this.onOpen,
    required this.onArchive,
    required this.revealed,
    required this.onRevealChanged,
  });

  final InboxNotification notification;
  final bool highlight;
  final String age;
  final Future<bool>? canOpen;
  final VoidCallback? onOpen;
  final Future<void> Function()? onArchive;
  final bool revealed;
  final ValueChanged<bool> onRevealChanged;

  @override
  State<_NotificationRow> createState() => _NotificationRowState();
}

class _NotificationRowState extends State<_NotificationRow>
    with SingleTickerProviderStateMixin {
  static const _actionWidth = 96.0;
  late final _slide = AnimationController.unbounded(vsync: this);
  bool _busy = false;

  @override
  void didUpdateWidget(covariant _NotificationRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revealed && !widget.revealed && !_busy) _settle(0);
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  void _settle(double target, [double velocity = 0]) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _slide.value = target;
      return;
    }
    _slide.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 460, damping: 43),
        _slide.value,
        target,
        velocity.clamp(-1000, 1000).toDouble(),
      ),
    );
  }

  void _settleReveal(bool reveal, [double velocity = 0]) {
    widget.onRevealChanged(reveal);
    _settle(reveal ? -_actionWidth : 0, velocity);
  }

  Future<void> _archive({double velocity = 0}) async {
    final archive = widget.onArchive;
    if (archive == null || _busy) return;
    setState(() => _busy = true);
    widget.onRevealChanged(true);
    _settle(-(context.size?.width ?? _actionWidth), velocity);
    try {
      await archive();
    } on OperationsException {
      if (mounted) _settleReveal(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final canArchive = widget.onArchive != null && !_busy;
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;
    final (icon, tint) = _kindIcon(widget.notification.kind, theme.brightness);
    final age = Semantics(
      label: _accessibleAge(context, widget.age),
      excludeSemantics: true,
      child: Text(
        widget.age,
        textDirection: TextDirection.ltr,
        style: theme.textTheme.labelMedium?.copyWith(
          color: widget.highlight ? tint : colors.onSurfaceVariant,
          fontWeight: widget.highlight ? FontWeight.w700 : FontWeight.w500,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 1),
      child: LayoutBuilder(
        builder: (context, limits) => Semantics(
          customSemanticsActions: canArchive
              ? {
                  CustomSemanticsAction(
                    label: _inboxLabel(context, 'Delete message'),
                  ): _archive,
                }
              : null,
          child: ClipRect(
            child: AnimatedBuilder(
              animation: _slide,
              child: Material(
                color: widget.highlight
                    ? Color.alphaBlend(
                        tint.withValues(alpha: .09),
                        colors.surfaceContainerLowest,
                      )
                    : colors.surfaceContainerLowest,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: colors.outlineVariant),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(12, 9, 4, 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: _NotificationMark(
                            icon: icon,
                            tint: tint,
                            isNew: widget.highlight,
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (largeText) ...[
                                  age,
                                  const SizedBox(height: 3),
                                ],
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        widget.notification.title,
                                        textDirection: TextDirection.ltr,
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                              fontWeight: widget.highlight
                                                  ? FontWeight.w800
                                                  : FontWeight.w700,
                                            ),
                                      ),
                                    ),
                                    if (!largeText) ...[
                                      const SizedBox(width: 10),
                                      age,
                                    ],
                                  ],
                                ),
                                if (widget.notification.body.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text.rich(
                                    TextSpan(
                                      children: _messageSpans(
                                        widget.notification.body,
                                        widget.notification.flightNumber,
                                      ).toList(),
                                    ),
                                    textDirection: TextDirection.ltr,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: colors.onSurfaceVariant,
                                      height: 1.36,
                                    ),
                                  ),
                                ],
                                if (widget.canOpen case final eligible?)
                                  FutureBuilder<bool>(
                                    future: eligible,
                                    builder: (context, state) =>
                                        state.data == true
                                        ? TextButton.icon(
                                            style: TextButton.styleFrom(
                                              minimumSize: const Size(48, 48),
                                              padding:
                                                  const EdgeInsetsDirectional.only(
                                                    end: 8,
                                                  ),
                                              foregroundColor: colors.onSurface,
                                            ),
                                            onPressed: widget.onOpen,
                                            icon: Icon(
                                              rtl
                                                  ? Icons.chevron_left
                                                  : Icons.chevron_right,
                                              size: 18,
                                            ),
                                            iconAlignment: IconAlignment.end,
                                            label: Text(
                                              _inboxLabel(context, 'View'),
                                            ),
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: _inboxLabel(context, 'Message actions'),
                          onPressed: canArchive
                              ? () => _settleReveal(!widget.revealed)
                              : null,
                          icon: const Icon(Icons.more_horiz, size: 21),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              builder: (context, foreground) {
                final offset = _slide.value
                    .clamp(-limits.maxWidth, 0.0)
                    .toDouble();
                return Stack(
                  children: [
                    if (offset < -1)
                      Positioned.fill(
                        child: ColoredBox(
                          color: colors.errorContainer,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: SizedBox(
                              width: _actionWidth,
                              child: ExcludeSemantics(
                                excluding: offset > -_actionWidth * .8,
                                child: ExcludeFocus(
                                  excluding: offset > -_actionWidth * .8,
                                  child: TextButton(
                                    style: TextButton.styleFrom(
                                      foregroundColor: colors.onErrorContainer,
                                      minimumSize: const Size(44, 48),
                                    ),
                                    onPressed: canArchive ? _archive : null,
                                    child: _busy
                                        ? const SizedBox.square(
                                            dimension: 18,
                                            child:
                                                CircularProgressIndicator.adaptive(
                                                  strokeWidth: 2,
                                                ),
                                          )
                                        : Text(_inboxLabel(context, 'Delete')),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    GestureDetector(
                      onHorizontalDragStart: canArchive
                          ? (_) => _slide.stop()
                          : null,
                      onHorizontalDragUpdate: canArchive
                          ? (event) =>
                                _slide.value = (_slide.value + event.delta.dx)
                                    .clamp(-limits.maxWidth, 0.0)
                                    .toDouble()
                          : null,
                      onHorizontalDragCancel: canArchive
                          ? () => _settleReveal(false)
                          : null,
                      onHorizontalDragEnd: canArchive
                          ? (event) {
                              final distance = -_slide.value;
                              final velocity = event.primaryVelocity ?? 0;
                              if (velocity > 300) {
                                _settleReveal(
                                  distance > _actionWidth * 1.5,
                                  velocity,
                                );
                              } else if (distance >= limits.maxWidth * .65) {
                                unawaited(_archive(velocity: velocity));
                              } else {
                                _settleReveal(
                                  distance >= _actionWidth * .4 ||
                                      velocity < -500,
                                  velocity,
                                );
                              }
                            }
                          : null,
                      child: Transform.translate(
                        offset: Offset(offset, 0),
                        child: foreground,
                      ),
                    ),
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

class _NotificationMark extends StatelessWidget {
  const _NotificationMark({
    required this.icon,
    required this.tint,
    required this.isNew,
  });

  final IconData icon;
  final Color tint;
  final bool isNew;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    return Semantics(
      label: isNew ? _inboxLabel(context, 'New message') : null,
      excludeSemantics: true,
      child: Stack(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: Color.alphaBlend(tint.withValues(alpha: .13), surface),
              borderRadius: BorderRadius.circular(11),
            ),
            child: SizedBox.square(
              dimension: 38,
              child: Icon(icon, size: 20, color: tint),
            ),
          ),
          if (isNew)
            PositionedDirectional(
              end: 0,
              top: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: tint,
                  border: Border.all(color: surface, width: 1.5),
                ),
                child: const SizedBox.square(dimension: 10),
              ),
            ),
        ],
      ),
    );
  }
}

(IconData, Color) _kindIcon(String kind, Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final blue = dark ? const Color(0xFF93C2FF) : const Color(0xFF265D9A);
  final green = dark ? const Color(0xFF9DD2A7) : const Color(0xFF23663B);
  final amber = dark ? const Color(0xFFF5C17A) : const Color(0xFF8E510A);
  final plum = dark ? const Color(0xFFD7B1EB) : const Color(0xFF74478B);
  return switch (kind) {
    'StaffAssignedToFlight' => (Icons.assignment_ind_outlined, blue),
    'EmployeeInvitedToFlight' => (Icons.person_add_alt_outlined, green),
    'FlightReminder' => (Icons.schedule_outlined, amber),
    'FlightSharedWithEmployee' ||
    'FlightSharedWithStation' => (Icons.share_outlined, plum),
    'FlightSubmissionUpdated' => (Icons.edit_note_outlined, blue),
    _ => (Icons.event_note_outlined, blue),
  };
}

Iterable<InlineSpan> _messageSpans(String message, String? flightNumber) sync* {
  if (flightNumber == null) {
    yield TextSpan(text: message);
    return;
  }
  final pattern = RegExp(
    '(^|[^a-z0-9/])(${RegExp.escape(flightNumber)})(?=[^a-z0-9/]|\$)',
    caseSensitive: false,
  );
  var next = 0;
  for (final match in pattern.allMatches(message)) {
    final start = match.start + match.group(1)!.length;
    yield TextSpan(text: message.substring(next, start));
    yield TextSpan(
      text: match.group(2),
      style: const TextStyle(fontWeight: FontWeight.w700),
    );
    next = match.end;
  }
  yield TextSpan(text: message.substring(next));
}

String relativeNotificationAge(DateTime createdAt, DateTime now) {
  final seconds = math.max(0, now.difference(createdAt).inSeconds);
  if (seconds < 60) return '${seconds}s';
  if (seconds < 3600) return '${seconds ~/ 60}m';
  if (seconds < 86400) return '${seconds ~/ 3600}h';
  if (seconds < 604800) return '${seconds ~/ 86400}d';
  if (seconds < 2592000) return '${seconds ~/ 604800}w';
  return '${seconds ~/ 2592000}mo';
}

String _dateHeading(BuildContext context, DateTime date, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final yesterday = DateTime(now.year, now.month, now.day - 1);
  final day = DateTime(date.year, date.month, date.day);
  if (day == today) return _inboxLabel(context, 'Today');
  if (day == yesterday) return _inboxLabel(context, 'Yesterday');
  final localizations = MaterialLocalizations.of(context);
  return date.year == now.year
      ? localizations.formatMediumDate(date)
      : localizations.formatShortDate(date);
}

String _accessibleAge(BuildContext context, String age) {
  final match = RegExp(r'^(\d+)(s|m|h|d|w|mo)$').firstMatch(age);
  if (match == null) return age;
  final count = int.parse(match.group(1)!);
  final number = MaterialLocalizations.of(context).formatDecimal(count);
  final (english, arabic) = switch (match.group(2)) {
    's' => ('second', 'ثانية'),
    'm' => ('minute', 'دقيقة'),
    'h' => ('hour', 'ساعة'),
    'd' => ('day', 'يوم'),
    'w' => ('week', 'أسبوع'),
    _ => ('month', 'شهر'),
  };
  return Localizations.localeOf(context).languageCode == 'ar'
      ? 'منذ $number $arabic'
      : '$number $english${count == 1 ? '' : 's'} ago';
}

String _inboxLabel(BuildContext context, String text) =>
    Localizations.localeOf(context).languageCode == 'ar'
    ? _arabicInbox[text] ?? text
    : text;

const _arabicInbox = {
  'Notification settings': 'إعدادات الإشعارات',
  'Delete all messages?': 'هل تريد حذف جميع الرسائل؟',
  'The inbox will be cleared on your devices.':
      'سيتم مسح البريد الوارد على أجهزتك.',
  'Delete all': 'حذف الكل',
  'Delete all messages': 'حذف جميع الرسائل',
  'Deleting messages…': 'جارٍ حذف الرسائل…',
  'Showing saved messages.': 'يتم عرض الرسائل المحفوظة.',
  'New': 'جديد',
  'Today': 'اليوم',
  'Yesterday': 'أمس',
  'New message': 'رسالة جديدة',
  'Retry': 'أعد المحاولة',
  'Delete message': 'حذف الرسالة',
  'Delete': 'حذف',
  'View': 'عرض',
  'Message actions': 'إجراءات الرسالة',
  'No notifications': 'لا توجد إشعارات',
  'Flight invitations, reminders and updates appear here.':
      'تظهر هنا دعوات الرحلات والتذكيرات والتحديثات.',
  'Load earlier messages': 'تحميل الرسائل السابقة',
  'Retry earlier messages': 'إعادة محاولة تحميل الرسائل السابقة',
};
