import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/operations_queue.dart';
import '../../data/session.dart';
import '../work/work_projection.dart' show flightWorkProjection;
import 'flight_card.dart';
import 'flight_details.dart';
import 'flight_labels.dart';
import 'flight_local_activity.dart';
import 'flight_local_details.dart';
import 'flight_visibility.dart';
import 'flights_repository.dart';

enum FlightsDestination { flights, shared, search, myWork }

class FlightsWorkspace extends StatefulWidget {
  const FlightsWorkspace({
    super.key,
    required this.repository,
    required this.queue,
    required this.destination,
    this.openFlightId,
    this.openScheduled,
    this.refresh,
    this.connection,
    this.refreshDetails,
    this.onNavigationContextChanged,
    this.onCategorySearchChanged,
    this.canInvite = false,
  });

  final FlightsRepository repository;
  final OperationsQueue queue;
  final FlightsDestination destination;
  final ValueListenable<String?>? openFlightId;
  final Listenable? openScheduled;
  final Listenable? refresh;
  final ValueListenable<bool?>? connection;
  final Listenable? refreshDetails;
  final VoidCallback? onNavigationContextChanged;
  final ValueChanged<bool>? onCategorySearchChanged;
  final bool canInvite;

  @override
  State<FlightsWorkspace> createState() => _FlightsWorkspaceState();
}

class _FlightsWorkspaceState extends State<FlightsWorkspace>
    with SingleTickerProviderStateMixin {
  static const _categoryPadding = EdgeInsetsDirectional.fromSTEB(12, 0, 12, 5);
  static const _categoryCellPadding = EdgeInsets.all(2);
  static const _categoryButtonPadding = EdgeInsets.symmetric(
    horizontal: 6,
    vertical: 7,
  );
  static const _categories = [
    FlightFeed.scheduled,
    FlightFeed.perLanding,
    FlightFeed.adHoc,
    FlightFeed.nonFlights,
  ];

  late final TabController _tabs = TabController(
    length: _categories.length,
    vsync: this,
  );
  final _input = TextEditingController();
  final _searchFocus = FocusNode();
  final _queries = <FlightsDestination, String>{};
  Timer? _debounce;
  int _refreshRevision = 0;
  int _queueRevision = 0;
  int _previousCategory = 0;
  Map<String, FlightLocalActivity> _localActivity = {};
  bool _searchingFlights = false;
  bool _categoryMenuOpen = false;
  bool _showingDetails = false;
  String? _openedTarget;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(_updateTab);
    widget.repository.cacheRevision.addListener(_refresh);
    widget.queue.addListener(_refreshLocalActivity);
    widget.refresh?.addListener(_refresh);
    widget.connection?.addListener(_connectionChanged);
    widget.openFlightId?.addListener(_handleTarget);
    widget.openScheduled?.addListener(_showScheduled);
    WidgetsBinding.instance.addPostFrameCallback((_) => _handleTarget());
    _refreshLocalActivity();
  }

  @override
  void didUpdateWidget(FlightsWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.queue != widget.queue) {
      oldWidget.queue.removeListener(_refreshLocalActivity);
      widget.queue.addListener(_refreshLocalActivity);
      _localActivity = {};
      _refreshLocalActivity();
    }
    if (oldWidget.repository != widget.repository) {
      oldWidget.repository.cacheRevision.removeListener(_refresh);
      widget.repository.cacheRevision.addListener(_refresh);
      _refreshRevision++;
    }
    if (oldWidget.refresh != widget.refresh) {
      oldWidget.refresh?.removeListener(_refresh);
      widget.refresh?.addListener(_refresh);
    }
    if (oldWidget.connection != widget.connection) {
      oldWidget.connection?.removeListener(_connectionChanged);
      widget.connection?.addListener(_connectionChanged);
    }
    if (oldWidget.openFlightId != widget.openFlightId) {
      oldWidget.openFlightId?.removeListener(_handleTarget);
      widget.openFlightId?.addListener(_handleTarget);
      _openedTarget = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _handleTarget());
    }
    if (oldWidget.openScheduled != widget.openScheduled) {
      oldWidget.openScheduled?.removeListener(_showScheduled);
      widget.openScheduled?.addListener(_showScheduled);
    }
    if (oldWidget.destination != widget.destination) {
      _debounce?.cancel();
      _queries[oldWidget.destination] = _input.text.trim();
      _searchFocus.unfocus();
      _input.text = _queries[widget.destination] ?? '';
      WidgetsBinding.instance.addPostFrameCallback((_) => _handleTarget());
    }
  }

  @override
  void dispose() {
    widget.openFlightId?.removeListener(_handleTarget);
    widget.openScheduled?.removeListener(_showScheduled);
    widget.refresh?.removeListener(_refresh);
    widget.connection?.removeListener(_connectionChanged);
    widget.repository.cacheRevision.removeListener(_refresh);
    widget.queue.removeListener(_refreshLocalActivity);
    _debounce?.cancel();
    _tabs.dispose();
    _searchFocus.dispose();
    _input.dispose();
    super.dispose();
  }

  void _connectionChanged() => setState(() {});

  void _updateTab() {
    if (!mounted) return;
    if (_tabs.index != _previousCategory) {
      _previousCategory = _tabs.index;
      widget.onNavigationContextChanged?.call();
    }
    setState(() {});
  }

  void _refresh() {
    if (mounted) {
      setState(() => _refreshRevision++);
      _refreshLocalActivity();
    }
  }

  void _refreshLocalActivity() => unawaited(_loadLocalActivity());

  Future<void> _loadLocalActivity() async {
    final revision = ++_queueRevision;
    final queue = widget.queue;
    final repository = widget.repository;
    try {
      final activity = <String, FlightLocalActivity>{};
      final savedByFlight = <String, List<QueuedOperation>>{};
      for (final entry in await queue.entries()) {
        final id = entry.flightId;
        if (id == null) continue;
        savedByFlight.putIfAbsent(id.toLowerCase(), () => []).add(entry);
      }
      for (final group in savedByFlight.values) {
        final first = group.first;
        final id = first.flightId!;
        final detail = await repository.cachedDetail(id);
        if (detail == null &&
            (group.length > 1 || first.requiresReturnTimelineCheck)) {
          continue;
        }
        final adHoc =
            detail == null && (first.hasAdHocAmendment || first.hasAdHocWork)
            ? await queue.pendingAdHocFor(first.id, forEditing: false)
            : null;
        final value = detail != null
            ? null
            : adHoc?.work ??
                  (first.cancellationReversionRequested
                      ? await queue.cancellationBodyFor(first.id)
                      : await queue.bodyFor(first.id));
        final work = value is FlightData ? value : null;
        final planning = adHoc?.planning ?? work;
        final creation = detail == null
            ? await repository.pendingAdHoc(first, planning)
            : null;
        final source = detail?.data ?? creation;
        final saved = source == null
            ? null
            : await flightWorkProjection(source, queue, entries: group);
        if (saved != null && saved.entry == null) continue;
        final projection = saved?.flight;
        final entry = saved?.entry ?? first;
        final includesNormalWork = saved?.visibleEntries.any(
          (item) =>
              item.hasAdHocWork || item.path.endsWith('/operations-batch'),
        );
        final includesReturn = saved?.visibleEntries.any(
          (item) => item.returnToRampOccurrenceId != null,
        );
        activity[id.toLowerCase()] = FlightLocalActivity(
          entry,
          hasArrival:
              projection?['hasArrivalSubmission'] == true ||
              work?['arrival'] is FlightData,
          hasDeparture:
              projection?['hasDepartureSubmission'] == true ||
              work?['departure'] is FlightData,
          canceledAtUtc:
              projection?['lastLocalCancellationAtUtc'] ??
              work?['canceledAtUtc'],
          visibleDetail: detail?.data,
          activeCount: projection?['activeWorkCount'] as int?,
          closedCount: projection?['completedWorkCount'] as int?,
          rampSequence: projection?['latestReturnToRampSequence'] as int?,
          localCreation: creation,
          includesNormalWork: includesNormalWork,
          projectedOpenReturn: includesReturn == true
              ? (projection?['hasOpenReturnToRamp'] as bool?)
              : null,
          localNotice: flightText(projection?['localWorkStatus']),
        );
      }
      if (mounted && _queueRevision == revision) {
        setState(() => _localActivity = activity);
      }
    } on Exception {
      if (mounted && _queueRevision == revision) {
        setState(() => _localActivity = {});
      }
    }
  }

  void _setQuery(String text, {bool immediate = false}) {
    _debounce?.cancel();
    final destination = widget.destination;
    void apply() => setState(() => _queries[destination] = text.trim());
    if (immediate) {
      apply();
    } else {
      _debounce = Timer(const Duration(milliseconds: 250), apply);
    }
  }

  void _endCategorySearch() {
    _searchFocus.unfocus();
    _input.clear();
    _setQuery('', immediate: true);
    setState(() => _searchingFlights = false);
    widget.onCategorySearchChanged?.call(false);
  }

  void _handleTarget() {
    if (!mounted) return;
    final target = widget.openFlightId?.value;
    if (target == null) {
      _openedTarget = null;
      return;
    }
    if (widget.repository.isFlightViewDenied ||
        widget.destination != FlightsDestination.flights ||
        _showingDetails ||
        _openedTarget == target) {
      return;
    }
    _openedTarget = target;
    _showScheduled();
    unawaited(_open(target));
  }

  void _showScheduled() {
    if (_searchingFlights) _endCategorySearch();
    _tabs.index = 0;
  }

  Future<void> _open(String id, [FlightData? preview]) async {
    if (_showingDetails) return;
    widget.onNavigationContextChanged?.call();
    _searchFocus.unfocus();
    _showingDetails = true;
    try {
      if (preview != null && preview['localOnly'] == true) {
        final entry = _localActivity[id.toLowerCase()]?.entry;
        if (entry != null) await _showLocalAdHoc(preview, entry);
      } else {
        await showFlightDetails(
          context,
          id: id,
          repository: widget.repository,
          queue: widget.queue,
          canInvite: widget.canInvite,
          preview: preview,
          connection: widget.connection,
          refreshDetails: widget.refreshDetails,
        );
      }
    } finally {
      _showingDetails = false;
      if (mounted) {
        _refresh();
        _handleTarget();
      }
    }
  }

  Future<void> _showLocalAdHoc(FlightData flight, QueuedOperation entry) =>
      showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        constraints: const BoxConstraints(maxWidth: 720),
        builder: (context) => PendingAdHocDetails(
          repository: widget.repository,
          queue: widget.queue,
          flight: flight,
          entry: entry,
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (widget.repository.isFlightViewDenied) {
      return SingleChildScrollView(
        child: Center(
          child: Semantics(
            liveRegion: true,
            child: const _FeedState(
              icon: Icons.lock_outline,
              title: 'You do not have permission to view flights.',
              message: 'Ask your station administrator to review your access.',
            ),
          ),
        ),
      );
    }
    final destination = widget.destination;
    final isFlights = destination == FlightsDestination.flights;
    final searchAvailable =
        destination == FlightsDestination.search ||
        destination == FlightsDestination.myWork ||
        isFlights && _searchingFlights;
    return PopScope(
      canPop: !isFlights || !_searchingFlights,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && isFlights && _searchingFlights) _endCategorySearch();
      },
      child: Column(
        children: [
          if (searchAvailable)
            ColoredBox(
              color: Theme.of(context).colorScheme.surface,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 6),
                child: Row(
                  spacing: 4,
                  children: [
                    Expanded(child: _searchField(context)),
                    if (isFlights)
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: _endCategorySearch,
                        child: Text(flightLabel(context, 'Close')),
                      ),
                  ],
                ),
              ),
            )
          else if (isFlights)
            _searchLauncher(context),
          Expanded(
            child: IndexedStack(
              index: destination.index,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) => Column(
                    children: [
                      _categoryTabs(context, constraints.maxHeight),
                      Expanded(
                        child: TabBarView(
                          controller: _tabs,
                          children: [
                            for (
                              var index = 0;
                              index < _categories.length;
                              index++
                            )
                              IndexedStack(
                                index: _searchingFlights ? 1 : 0,
                                children: [
                                  _feed(
                                    feed: _categories[index],
                                    active:
                                        isFlights &&
                                        !_searchingFlights &&
                                        _tabs.index == index,
                                  ),
                                  _feed(
                                    feed: _categories[index],
                                    active:
                                        isFlights &&
                                        _searchingFlights &&
                                        _tabs.index == index,
                                    search:
                                        _queries[FlightsDestination.flights] ??
                                        '',
                                    key: ValueKey(
                                      'search:${_categories[index].name}',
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
                _feed(
                  feed: FlightFeed.shared,
                  active: destination == FlightsDestination.shared,
                ),
                _feed(
                  feed: FlightFeed.search,
                  active: destination == FlightsDestination.search,
                  search: _queries[FlightsDestination.search] ?? '',
                ),
                _feed(
                  feed: FlightFeed.myWork,
                  active: destination == FlightsDestination.myWork,
                  search: _queries[FlightsDestination.myWork] ?? '',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _searchLauncher(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 5),
      child: Semantics(
        button: true,
        child: Material(
          color: theme.colorScheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              setState(() => _searchingFlights = true);
              widget.onCategorySearchChanged?.call(true);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _searchFocus.requestFocus();
              });
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 7,
                ),
                child: Row(
                  children: [
                    ExcludeSemantics(
                      child: Icon(
                        Icons.search,
                        size: 20,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        flightLabel(context, 'Search flights'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _categoryTabs(BuildContext context, double availableHeight) {
    final theme = Theme.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final labels = [
      for (final category in _categories) flightLabel(context, category.label),
    ];
    return Material(
      color: theme.colorScheme.surface,
      child: Padding(
        padding: _categoryPadding,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Keep the popup's anchor mounted while its route holds focus,
            // including when the keyboard or viewport changes height.
            if (_categoryMenuOpen) return _categoryMenu(context, labels);
            final ink = theme.colorScheme.primary;
            final selection = ink.withValues(
              alpha: theme.brightness == Brightness.dark ? .16 : .09,
            );
            if (constraints.maxWidth < 326 * textScale) {
              final gridHeight = _categoryGridHeight(
                context,
                constraints.maxWidth,
                labels,
              );
              // Leave room to scroll the register beneath the category controls.
              if (availableHeight < gridHeight + 2 * kMinInteractiveDimension) {
                return _categoryMenu(context, labels);
              }
              return Column(
                children: [
                  for (var row = 0; row < 2; row++)
                    Row(
                      children: [
                        for (
                          var index = row * 2;
                          index < (row + 1) * 2;
                          index++
                        )
                          Expanded(
                            child: Semantics(
                              selected: _tabs.index == index,
                              inMutuallyExclusiveGroup: true,
                              child: Padding(
                                padding: _categoryCellPadding,
                                child: TextButton(
                                  onPressed: () => _tabs.animateTo(index),
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(
                                      0,
                                      kMinInteractiveDimension,
                                    ),
                                    padding: _categoryButtonPadding,
                                    foregroundColor: _tabs.index == index
                                        ? ink
                                        : theme.colorScheme.onSurfaceVariant,
                                    backgroundColor: _tabs.index == index
                                        ? selection
                                        : null,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                  child: Text(
                                    labels[index],
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                ],
              );
            }
            return TabBar(
              controller: _tabs,
              tabAlignment: TabAlignment.fill,
              dividerHeight: 1,
              dividerColor: theme.colorScheme.outlineVariant,
              labelPadding: const EdgeInsets.symmetric(horizontal: 3),
              labelColor: ink,
              unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
              labelStyle: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              unselectedLabelStyle: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              indicatorSize: TabBarIndicatorSize.tab,
              indicatorPadding: const EdgeInsets.symmetric(
                vertical: 5,
                horizontal: 2,
              ),
              indicator: BoxDecoration(
                color: selection,
                borderRadius: BorderRadius.circular(10),
              ),
              tabs: [
                for (final label in labels)
                  Tab(
                    height: 48,
                    child: Text(label, textAlign: TextAlign.center),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  double _categoryGridHeight(
    BuildContext context,
    double width,
    List<String> labels,
  ) {
    final labelStyle =
        TextButtonTheme.of(context).style?.textStyle?.resolve({}) ??
        Theme.of(context).textTheme.labelLarge;
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      locale: Localizations.maybeLocaleOf(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    final labelWidth = math.max(
      0.0,
      width / 2 -
          _categoryCellPadding.horizontal -
          _categoryButtonPadding.horizontal,
    );
    double labelHeight(String label) {
      painter.text = TextSpan(text: label, style: labelStyle);
      painter.layout(maxWidth: labelWidth);
      return painter.height;
    }

    var height = _categoryPadding.vertical;
    for (var index = 0; index < labels.length; index += 2) {
      height +=
          math.max(
            kMinInteractiveDimension,
            math.max(
                  labelHeight(labels[index]),
                  labelHeight(labels[index + 1]),
                ) +
                _categoryButtonPadding.vertical,
          ) +
          _categoryCellPadding.vertical;
    }
    painter.dispose();
    return height;
  }

  Widget _categoryMenu(BuildContext context, List<String> labels) {
    final theme = Theme.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(color: theme.colorScheme.outlineVariant),
    );
    return PopupMenuButton<int>(
      tooltip: flightLabel(context, 'Flight category'),
      position: PopupMenuPosition.under,
      borderRadius: shape.borderRadius.resolve(Directionality.of(context)),
      initialValue: _tabs.index,
      onOpened: () => setState(() => _categoryMenuOpen = true),
      onCanceled: () => setState(() => _categoryMenuOpen = false),
      onSelected: (index) {
        setState(() => _categoryMenuOpen = false);
        _tabs.animateTo(index);
      },
      itemBuilder: (context) => [
        for (final (index, label) in labels.indexed)
          CheckedPopupMenuItem(
            value: index,
            checked: index == _tabs.index,
            child: Text(label),
          ),
      ],
      child: Semantics(
        button: true,
        child: Ink(
          decoration: ShapeDecoration(
            color: theme.colorScheme.surfaceContainer,
            shape: shape,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: Text(
                      labels[_tabs.index],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                  const ExcludeSemantics(child: Icon(Icons.expand_more)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _searchField(BuildContext context) {
    final theme = Theme.of(context);
    final hint = flightLabel(context, switch (widget.destination) {
      FlightsDestination.search => 'Flight number',
      FlightsDestination.myWork => 'Search My Work',
      _ => 'Flight, customer or ID',
    });
    void clear() {
      _input.clear();
      _setQuery('', immediate: true);
    }

    if (Theme.of(context).platform == TargetPlatform.iOS) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: CupertinoSearchTextField(
          controller: _input,
          focusNode: _searchFocus,
          placeholder: hint,
          placeholderStyle: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
          itemColor: theme.colorScheme.onSurfaceVariant,
          onChanged: _setQuery,
          onSubmitted: (text) => _setQuery(text, immediate: true),
          onSuffixTap: clear,
          padding: const EdgeInsetsDirectional.fromSTEB(7, 12, 7, 12),
          backgroundColor: theme.colorScheme.surfaceContainer,
        ),
      );
    }
    return TextField(
      controller: _input,
      focusNode: _searchFocus,
      onChanged: _setQuery,
      onSubmitted: (text) => _setQuery(text, immediate: true),
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        filled: true,
        fillColor: theme.colorScheme.surfaceContainer,
        prefixIcon: const Icon(Icons.search),
        hintText: hint,
        suffixIcon: IconButton(
          tooltip: flightLabel(context, 'Clear search'),
          onPressed: clear,
          icon: const Icon(Icons.clear),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: theme.colorScheme.primary),
        ),
      ),
    );
  }

  Widget _feed({
    required FlightFeed feed,
    required bool active,
    String search = '',
    Key? key,
  }) => _FlightFeedList(
    key: key ?? ValueKey(feed),
    repository: widget.repository,
    queue: widget.queue,
    feed: feed,
    active: active,
    online: widget.connection?.value,
    stationGeneration: widget.repository.stationGeneration,
    search: search,
    revision: _refreshRevision,
    localActivity: _localActivity,
    onTap: (flight) {
      if (flight['id'] case final String id) unawaited(_open(id, flight));
    },
  );
}

class _FlightFeedList extends StatefulWidget {
  const _FlightFeedList({
    super.key,
    required this.repository,
    required this.queue,
    required this.feed,
    required this.active,
    required this.online,
    required this.stationGeneration,
    required this.search,
    required this.revision,
    required this.localActivity,
    required this.onTap,
  });

  final FlightsRepository repository;
  final OperationsQueue queue;
  final FlightFeed feed;
  final bool active;
  final bool? online;
  final String? stationGeneration;
  final String search;
  final int revision;
  final Map<String, FlightLocalActivity> localActivity;
  final ValueChanged<FlightData> onTap;

  @override
  State<_FlightFeedList> createState() => _FlightFeedListState();
}

class _FlightFeedListState extends State<_FlightFeedList>
    with AutomaticKeepAliveClientMixin {
  final _scroll = ScrollController();
  var _items = <FlightData>[];
  int _generation = 0;
  int _page = 1;
  bool _next = false;
  bool _loading = false;
  bool _paging = false;
  bool _initialized = false;
  bool _cache = false;
  Object? _error;
  Object? _pagingError;
  Timer? _clock;
  DateTime _now = DateTime.now();

  bool get _offline => widget.online == false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_checkEnd);
    if (widget.active) {
      _activate();
      unawaited(_load());
    }
  }

  @override
  void didUpdateWidget(_FlightFeedList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reset =
        widget.search != oldWidget.search ||
        widget.repository != oldWidget.repository ||
        widget.stationGeneration != oldWidget.stationGeneration;
    if (reset) {
      _generation++;
      _initialized = false;
      _loading = false;
      _paging = false;
      _items = [];
      _error = _pagingError = null;
      _page = 1;
      _next = false;
      _cache = false;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    if (!widget.active) {
      _clock?.cancel();
      _clock = null;
      return;
    }
    if (!oldWidget.active) _activate();
    if (reset ||
        (!_initialized && !_loading) ||
        (_offline != (oldWidget.online == false)) ||
        (!oldWidget.active && !_offline && _cache) ||
        widget.revision != oldWidget.revision) {
      unawaited(_load());
    }
  }

  void _activate() {
    _now = DateTime.now();
    _clock ??= Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  void _checkEnd() {
    if (widget.active &&
        _scroll.hasClients &&
        _scroll.position.extentAfter < 250 &&
        _pagingError == null) {
      unawaited(_more());
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    var depth = _page;
    final repository = widget.repository;
    final feed = widget.feed;
    final search = widget.search;
    setState(() {
      _loading = true;
      _paging = false;
      if (!_offline) _error = null;
      _pagingError = null;
    });
    try {
      if (_items.isEmpty) {
        final cached = await repository.cachedPage(feed, 1, search);
        if (!mounted || generation != _generation) return;
        if (cached != null) {
          setState(() {
            _items = cached.items;
            _next = cached.hasNext;
            _page = 1;
            _cache = true;
          });
        }
      }
      if (_offline) {
        setState(() => _cache = _cache || _items.isNotEmpty);
        return;
      }
      final rows = <FlightData>[];
      var stationGeneration = repository.stationGeneration;
      var index = 1;
      var hasNext = false;
      while (true) {
        final result = await repository.page(feed, index, search);
        if (!mounted || generation != _generation) return;
        if (repository.stationGeneration != stationGeneration) {
          if (index != 1) return;
          stationGeneration = repository.stationGeneration;
          depth = 1;
        }
        _merge(rows, result.items);
        hasNext = result.hasNext;
        if (index >= depth || !hasNext) break;
        index++;
      }
      setState(() {
        _items = rows;
        _page = index;
        _next = hasNext;
        _cache = false;
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _error = error;
          if (isFlightTransient(error)) {
            _cache = _items.isNotEmpty || _cache;
          } else {
            _items = [];
            _next = false;
            _cache = false;
          }
        });
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          _initialized = true;
          _loading = false;
        });
      }
    }
  }

  Future<void> _more() async {
    if (!_next || _loading || _paging) return;
    final generation = _generation;
    final stationGeneration = widget.repository.stationGeneration;
    final page = _page + 1;
    setState(() {
      _paging = true;
      _pagingError = null;
    });
    try {
      FlightPage? result;
      if (_offline) {
        result = await widget.repository.cachedPage(
          widget.feed,
          page,
          widget.search,
        );
      } else {
        try {
          result = await widget.repository.page(
            widget.feed,
            page,
            widget.search,
          );
        } catch (error) {
          if (!isFlightTransient(error)) rethrow;
          result = await widget.repository.cachedPage(
            widget.feed,
            page,
            widget.search,
          );
          if (result == null) rethrow;
        }
      }
      if (!mounted ||
          generation != _generation ||
          widget.repository.stationGeneration != stationGeneration) {
        return;
      }
      final loaded = result;
      if (loaded == null) {
        setState(() => _next = false);
        return;
      }
      setState(() {
        _merge(_items, loaded.items);
        _next = loaded.hasNext;
        _page = page;
        _cache = _cache || loaded.fromCache;
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _pagingError = error;
          if (error is OperationsException &&
              (error.statusCode == 401 || error.statusCode == 403)) {
            _items = [];
            _error = error;
            _next = false;
          }
        });
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _paging = false);
    }
  }

  void _merge(List<FlightData> current, List<FlightData> incoming) {
    final keys = current.map((item) => item['id']).toSet();
    current.addAll(incoming.where((item) => keys.add(item['id'])));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final rows = <Widget>[
      if (widget.feed != FlightFeed.shared) _FeedScope(feed: widget.feed),
    ];
    final error = _error;
    final remote = widget.repository.visibleRows(widget.feed, _items);
    final visible = switch (widget.feed) {
      FlightFeed.myWork => _withLocalWork(remote),
      FlightFeed.adHoc || FlightFeed.nonFlights => _withLocalPlanning(remote),
      _ => remote,
    };
    if (visible.isNotEmpty && (_cache || _offline)) {
      final refreshFailed = !_offline && error != null;
      rows.add(
        _FeedNotice(
          icon: Icons.cloud_off_outlined,
          message: refreshFailed
              ? 'Showing saved data. Refresh failed.'
              : 'Showing saved data',
          onRetry: refreshFailed ? _load : null,
        ),
      );
    }
    if (visible.isEmpty) {
      if (_loading && !_cache) {
        rows.addAll(List.generate(3, (_) => const _FlightSkeleton()));
      } else if (error != null && (!_offline || !isFlightTransient(error))) {
        rows.add(
          _FeedState(
            icon: Icons.error_outline,
            title: isFlightTransient(error)
                ? 'Could not connect'
                : 'Could not load flights.',
            message: error is OperationsException ? error.message : null,
            onRetry: _offline ? null : _load,
          ),
        );
      } else if (_offline && _initialized) {
        rows.add(
          _FeedState(
            icon: Icons.cloud_off_outlined,
            title: widget.search.isNotEmpty
                ? 'No saved results for this search'
                : 'No saved results for this view',
            message: 'Results will refresh when you reconnect.',
          ),
        );
      } else if (_initialized) {
        rows.add(
          _FeedState(
            icon: widget.search.isNotEmpty
                ? Icons.search_off_outlined
                : widget.feed == FlightFeed.shared
                ? Icons.share_outlined
                : widget.feed == FlightFeed.myWork
                ? Icons.history
                : Icons.flight_outlined,
            title: widget.search.isNotEmpty
                ? 'No matching flights'
                : switch (widget.feed) {
                    FlightFeed.shared => 'No shared flights',
                    FlightFeed.myWork =>
                      'No saved work in the current flight window',
                    _ => 'No flights in the current window',
                  },
            message: widget.search.isNotEmpty
                ? widget.feed == FlightFeed.search
                      ? 'Try another flight number.'
                      : 'Try another search.'
                : _cache
                ? null
                : 'Pull down to refresh.',
          ),
        );
      }
    }
    String? previousDate;
    for (final record in visible) {
      if (widget.feed == FlightFeed.shared) {
        final flight = record['flight'] as FlightData;
        final pending =
            widget.localActivity[flight['id'].toString().toLowerCase()];
        rows.add(
          _SharedPost(
            key: ValueKey(record['id']),
            post: record,
            flight: pending?.projectCard(flight) ?? flight,
            pendingNotice: pending?.notice,
            repository: widget.repository,
            now: _now,
            onTap: () => widget.onTap(flight),
          ),
        );
      } else {
        final pending =
            widget.localActivity[record['id'].toString().toLowerCase()];
        if (widget.feed == FlightFeed.search && visible.length > 1) {
          final date = flightDateLabel(
            context,
            record['scheduledArrivalUtc'],
            record['stationTimeZoneId'],
          );
          if (date != null && date != previousDate) {
            previousDate = date;
            rows.add(_DiscoveryDate(label: date));
          }
        }
        rows.add(
          FlightCard(
            key: ValueKey(record['id']),
            flight: pending?.projectCard(record) ?? record,
            pendingNotice: pending?.notice,
            repository: widget.repository,
            now: _now,
            showActivity: widget.feed == FlightFeed.myWork,
            onTap: () => widget.onTap(record),
          ),
        );
      }
    }
    if (_paging) {
      rows.add(const _FlightSkeleton());
    } else if (_next) {
      rows.add(
        Center(
          child: TextButton(
            onPressed: _more,
            child: Text(
              flightLabel(
                context,
                _pagingError == null ? 'Load more' : 'Retry loading more',
              ),
            ),
          ),
        ),
      );
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: RefreshIndicator.adaptive(
          onRefresh: _load,
          notificationPredicate: (notification) =>
              !_offline && defaultScrollNotificationPredicate(notification),
          child: ListView.separated(
            controller: _scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 84),
            itemCount: rows.length,
            itemBuilder: (_, index) => rows[index],
            separatorBuilder: (_, _) => const SizedBox(height: 9),
          ),
        ),
      ),
    );
  }

  List<FlightData> _withLocalWork(List<FlightData> rows) {
    final byId = {
      for (final row in rows) row['id'].toString().toLowerCase(): row,
    };
    for (final saved in widget.repository.savedMyWork(widget.search)) {
      final id = (saved['id'] as String).toLowerCase();
      final remote = byId[id];
      final interaction = flightInstant(remote?['lastInteractionAtUtc']);
      final local = flightInstant(saved['lastInteractionAtUtc']);
      if (interaction == null || local?.isAfter(interaction) == true) {
        byId[id] = {...?remote, ...saved};
      }
    }
    for (final activity in widget.localActivity.entries) {
      final creation = activity.value.localCreation;
      if (creation != null &&
          widget.repository.visiblePendingAdHoc(
            widget.feed,
            creation,
            widget.search,
          )) {
        final existing = byId[activity.key];
        byId[activity.key] = existing == null
            ? creation
            : {
                ...existing,
                'lastInteractionAtUtc': creation['lastInteractionAtUtc'],
              };
        continue;
      }
      final detail = activity.value.visibleDetail;
      if (detail == null || !widget.repository.canReadCachedDetail(detail)) {
        continue;
      }
      final card = activity.value.historyCard()!;
      final search = widget.search.trim().toLowerCase();
      if (search.isNotEmpty &&
          ![card['flightNumber'], card['customerName']].any(
            (value) => value?.toString().toLowerCase().contains(search) == true,
          )) {
        continue;
      }
      final range = byId[activity.key];
      final logged = flightInstant(range?['lastInteractionAtUtc']);
      if (logged == null || activity.value.entry.createdAt.isAfter(logged)) {
        byId[activity.key] = {...?range, ...card};
      }
    }
    return byId.values.toList()..sort((a, b) {
      final order = (flightInstant(b['lastInteractionAtUtc']) ?? DateTime(1970))
          .compareTo(
            flightInstant(a['lastInteractionAtUtc']) ?? DateTime(1970),
          );
      return order == 0
          ? a['id'].toString().compareTo(b['id'].toString())
          : order;
    });
  }

  List<FlightData> _withLocalPlanning(List<FlightData> rows) {
    final ids = rows.map((row) => row['id'].toString().toLowerCase()).toSet();
    final local =
        widget.localActivity.values
            .map((value) => value.localCreation)
            .nonNulls
            .where(
              (row) =>
                  widget.repository.visiblePendingAdHoc(
                    widget.feed,
                    row,
                    widget.search,
                  ) &&
                  ids.add(row['id'].toString().toLowerCase()),
            )
            .toList()
          ..sort(
            (a, b) => b['lastInteractionAtUtc'].toString().compareTo(
              a['lastInteractionAtUtc'].toString(),
            ),
          );
    return [...local, ...rows];
  }
}

class _FeedScope extends StatelessWidget {
  const _FeedScope({required this.feed});

  final FlightFeed feed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scope = switch (feed) {
      FlightFeed.scheduled => 'Flights assigned to you',
      FlightFeed.perLanding => 'Per Landing flights at your station',
      FlightFeed.adHoc => 'AdHoc flights at your station',
      FlightFeed.nonFlights => 'Non-flight work orders at your station',
      FlightFeed.search => 'Regular flights at your station',
      FlightFeed.myWork => 'Your saved operations, most recent first',
      FlightFeed.shared => null,
    };
    return scope == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(2, 0, 2, 0),
            child: Text(
              flightLabel(context, scope),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          );
  }
}

class _DiscoveryDate extends StatelessWidget {
  const _DiscoveryDate({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(2, 6, 2, 0),
    child: Row(
      spacing: 10,
      children: [
        Flexible(
          child: Semantics(
            header: true,
            child: Text(label, style: Theme.of(context).textTheme.labelLarge),
          ),
        ),
        const Expanded(child: Divider(height: 1)),
      ],
    ),
  );
}

class _FeedState extends StatelessWidget {
  const _FeedState({
    required this.icon,
    required this.title,
    this.message,
    this.onRetry,
  });

  final IconData icon;
  final String title;
  final String? message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 32, 18, 28),
      child: Column(
        children: [
          ExcludeSemantics(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Padding(
                padding: const EdgeInsets.all(13),
                child: Icon(icon, size: 24, color: colors.onSurfaceVariant),
              ),
            ),
          ),
          const SizedBox(height: 15),
          Semantics(
            header: true,
            child: Text(
              flightLabel(context, title),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (message case final explanation?) ...[
            const SizedBox(height: 6),
            Text(
              flightLabel(context, explanation),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          if (onRetry != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: onRetry,
              child: Text(flightLabel(context, 'Retry')),
            ),
          ],
        ],
      ),
    );
  }
}

class _FeedNotice extends StatelessWidget {
  const _FeedNotice({required this.icon, required this.message, this.onRetry});

  final IconData icon;
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              ExcludeSemantics(
                child: Icon(icon, size: 18, color: colors.onSurfaceVariant),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(flightLabel(context, message))),
              if (onRetry != null)
                TextButton(
                  onPressed: onRetry,
                  child: Text(flightLabel(context, 'Retry')),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FlightSkeleton extends StatelessWidget {
  const _FlightSkeleton();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: flightLabel(context, 'Loading flights'),
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: .62),
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final width in [140.0, 210.0, 120.0])
                Container(
                  height: 12,
                  width: width,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SharedPost extends StatefulWidget {
  const _SharedPost({
    super.key,
    required this.post,
    required this.flight,
    required this.repository,
    required this.now,
    required this.onTap,
    this.pendingNotice,
  });

  final FlightData post;
  final FlightData flight;
  final FlightsRepository repository;
  final DateTime now;
  final VoidCallback onTap;
  final String? pendingNotice;

  @override
  State<_SharedPost> createState() => _SharedPostState();
}

class _SharedPostState extends State<_SharedPost> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final post = widget.post;
    final author =
        flightText(post['authorFullName']) ?? flightLabel(context, 'Employee');
    final names = author.split(RegExp(r'\s+'));
    final initials = names
        .take(2)
        .map((name) => name.characters.first)
        .join()
        .toUpperCase();
    final message = flightText(post['message']);
    final recipients = flightRecords(post['recipients']);
    final first = recipients.firstOrNull?['fullName']?.toString();
    final numbers = MaterialLocalizations.of(context);
    final station =
        flightText(post['stationName']) ??
        flightText(widget.flight['stationIataCode']);
    final sharedWith = post['isStationWide'] == true
        ? station == null
              ? flightLabel(context, 'Shared with station staff')
              : flightLabel(
                  context,
                  'Shared with {name} staff',
                ).replaceFirst('{name}', station)
        : first == null
        ? null
        : recipients.length == 1
        ? flightLabel(
            context,
            'Shared with {name}',
          ).replaceFirst('{name}', first)
        : flightLabel(context, 'Shared with {name} and {count} others')
              .replaceFirst('{name}', first)
              .replaceFirst(
                '{count}',
                numbers.formatDecimal(recipients.length - 1),
              );
    final created = flightInstant(post['createdAtUtc']);
    final gap = created == null ? null : widget.now.difference(created);
    final when = gap == null
        ? null
        : switch (gap) {
            Duration(inMinutes: < 1) => flightLabel(context, 'Just now'),
            Duration(:final inMinutes) when inMinutes < 60 => flightLabel(
              context,
              '{count} min ago',
            ).replaceFirst('{count}', numbers.formatDecimal(inMinutes)),
            Duration(:final inHours) when inHours < 24 => flightLabel(
              context,
              '{count} hr ago',
            ).replaceFirst('{count}', numbers.formatDecimal(inHours)),
            Duration(:final inDays) when inDays < 7 => flightLabel(
              context,
              '{count} d ago',
            ).replaceFirst('{count}', numbers.formatDecimal(inDays)),
            _ => flightDateLabel(
              context,
              post['createdAtUtc'],
              widget.flight['stationTimeZoneId'],
            ),
          };

    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ExcludeSemantics(
                  child: CircleAvatar(
                    radius: 19,
                    backgroundColor: colors.surfaceContainer,
                    foregroundColor: colors.onSurfaceVariant,
                    child: Text(
                      initials,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        author,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (sharedWith != null)
                        Text(
                          sharedWith,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                if (when != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      when,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (message != null) ...[
              const SizedBox(height: 9),
              LayoutBuilder(
                builder: (context, constraints) {
                  final textStyle = theme.textTheme.bodyMedium!;
                  final measure = TextPainter(
                    text: TextSpan(text: message, style: textStyle),
                    textDirection: Directionality.of(context),
                    textScaler: MediaQuery.textScalerOf(context),
                    maxLines: 4,
                  )..layout(maxWidth: constraints.maxWidth);
                  final overflows = measure.didExceedMaxLines;
                  measure.dispose();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        message,
                        style: textStyle,
                        maxLines: _expanded ? null : 4,
                        overflow: _expanded
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                      ),
                      if (overflows)
                        TextButton(
                          onPressed: () =>
                              setState(() => _expanded = !_expanded),
                          child: Text(
                            flightLabel(
                              context,
                              _expanded ? 'See less' : 'See more',
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
            const SizedBox(height: 10),
            FlightCard(
              flight: widget.flight,
              repository: widget.repository,
              now: widget.now,
              compact: true,
              embedded: true,
              pendingNotice: widget.pendingNotice,
              onTap: widget.onTap,
            ),
          ],
        ),
      ),
    );
  }
}
