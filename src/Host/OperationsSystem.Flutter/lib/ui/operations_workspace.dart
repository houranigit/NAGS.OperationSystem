import 'dart:async';
import 'dart:math' as math;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:cupertino_ui/cupertino_ui.dart' as cupertino;
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../data/account.dart';
import '../data/background_sync.dart';
import '../data/catalog_channel.dart';
import '../data/catalogs.dart';
import '../data/notifications.dart';
import '../data/operations_api.dart';
import '../data/operations_queue.dart';
import '../data/remote_notifications.dart';
import '../data/session.dart';
import '../data/sync_issue_alerts.dart';
import '../features/flights/flights_repository.dart';
import '../features/flights/flights_workspace.dart';
import '../features/work/flight_work.dart';
import 'account_screen.dart';
import 'notification_inbox.dart';
import 'sync_hub.dart';

typedef _StationEmployee = ({String? name, String? number, String? manpower});

String? _headerValue(Object? value) {
  if (value is! String || value.trim().isEmpty) return null;
  return value.trim();
}

(String, String)? _stationScope(Map<String, dynamic>? context) {
  final station = _headerValue(context?['stationId'])?.toLowerCase();
  final employee = _headerValue(context?['currentStaffMemberId'])
      ?.toLowerCase();
  return station == null || employee == null ? null : (station, employee);
}

class OperationsWorkspace extends StatefulWidget {
  const OperationsWorkspace({
    super.key,
    required this.api,
    required this.themeMode,
    required this.onThemeChanged,
    this.backgroundSync,
  });

  final OperationsApi api;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeChanged;
  final BackgroundSync? backgroundSync;

  @override
  State<OperationsWorkspace> createState() => _OperationsWorkspaceState();
}

class _OperationsWorkspaceState extends State<OperationsWorkspace> {
  static const _contextPath = '$flightsPath/adhoc/context';
  static const _wideBreakpoint = 840.0;
  static const _navigationScrollThreshold = 6.0;
  final _flightTarget = ValueNotifier<String?>(null);
  final _scheduledTarget = ValueNotifier(0);
  final _refresh = ValueNotifier(0);
  final _connection = ValueNotifier<bool?>(null);
  final _refreshDetails = ValueNotifier(0);
  final _register = ValueNotifier('Waiting for first refresh');
  final _tab = ValueNotifier(0);
  late final _api = widget.api;
  late final _flights = FlightsRepository(_api);
  late final _queue = OperationsQueue(
    _api,
    onSaved: () async => _backgroundOutbox?.reconcileSaved(),
  );
  late final _catalogs = Catalogs(_api);
  late final _notifications = NotificationsController(_api);
  late final _remoteNotifications = switch (remoteNotificationPlatform) {
    final platform? => RemoteNotifications(
      _api,
      open: _openRemoteNotification,
      platform: platform,
    ),
    null => null,
  };
  late final _alerts = SyncIssueAlerts(
    api: _api,
    queue: _queue,
    onOpenSyncHub: _showSync,
  );
  late final _account = AccountRepository(
    _api,
    onProfileChanged: _acceptProfile,
  );
  late final _channel = CatalogChannel(
    _api,
    onChange: _onChange,
    onConnect: _syncNow,
  );
  late final AppLifecycleListener _lifecycle;
  BackgroundOutbox? _backgroundOutbox;
  StreamSubscription<List<ConnectivityResult>>? _networkSubscription;
  Timer? _periodic;
  Timer? _flightHint;
  bool _foreground = true;
  bool? get _connected => _connection.value;
  Future<void>? _activeSync;
  Map<String, dynamic>? _stationContext;
  int _stationContextRevision = 0;
  bool _stationCacheRevoked = false;
  CatalogStatus? _staffStatus;
  _StationEmployee? _stationEmployee;
  int _stationEmployeeRevision = 0;
  IdentityProfile? _profile;
  List<QueuedOperation>? _queued;
  bool _registerUnavailable = false;
  bool _endingSession = false;
  bool _compactNavigation = false;
  bool _categorySearchOpen = false;
  double _navigationTravel = 0;
  BuildContext? _navigationScrollSource;

  @override
  void initState() {
    super.initState();
    _queue.addListener(_queueChanged);
    _queue.acknowledged.addListener(_refreshFlightsSoon);
    _backgroundOutbox = widget.backgroundSync?.attach(_queue);
    _catalogs.addListener(_catalogChanged);
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _foreground = true;
        _backgroundOutbox?.reconcile();
        if (_connected == true) _channel.setEnabled(true);
        _notifications.setRealtimeEnabled(
          _connected == true && !_endingSession,
        );
        unawaited(_remoteNotifications?.openPending());
        _refreshRemoteRegistration();
        unawaited(_syncNow());
      },
      onPause: () {
        _foreground = false;
        _channel.setEnabled(false);
        _notifications.setRealtimeEnabled(false);
      },
    );
    _periodic = Timer.periodic(const Duration(minutes: 5), (_) {
      if (_foreground && _connected != false) unawaited(_syncNow());
      _refreshRemoteRegistration();
    });
    if (_remoteNotifications case final remoteNotifications?) {
      remoteNotifications.start();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(remoteNotifications.openPending());
      });
    }
    unawaited(_watchConnection());
    unawaited(_alerts.start());
    unawaited(_queueChanged());
    unawaited(_syncNow());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_supportsCompactNavigation(context)) _clearNavigationScroll();
    if (ModalRoute.isCurrentOf(context) == false) {
      _navigationScrollSource = null;
      _navigationTravel = 0;
    }
  }

  bool _supportsCompactNavigation(BuildContext context) =>
      MediaQuery.sizeOf(context).width < _wideBreakpoint &&
      MediaQuery.viewInsetsOf(context).bottom == 0 &&
      !MediaQuery.accessibleNavigationOf(context);

  void _clearNavigationScroll() {
    _compactNavigation = false;
    _navigationTravel = 0;
    _navigationScrollSource = null;
  }

  void _expandNavigation() {
    if (_compactNavigation) {
      setState(_clearNavigationScroll);
    } else {
      _clearNavigationScroll();
    }
  }

  void _categorySearchChanged(bool open) {
    setState(() {
      _categorySearchOpen = open;
      _clearNavigationScroll();
    });
  }

  bool _trackNavigationScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if ((notification is ScrollStartNotification &&
            notification.dragDetails != null) ||
        (notification is UserScrollNotification &&
            notification.direction != ScrollDirection.idle)) {
      _navigationScrollSource = notification.context;
    }
    final source = _navigationScrollSource;
    if (source == null || source != notification.context) return false;
    if (notification is ScrollEndNotification) _navigationScrollSource = null;
    if (notification case ScrollUpdateNotification(scrollDelta: final delta?)
        when delta.isFinite) {
      final metrics = notification.metrics;
      // Bounce and overscroll do not move the dock. Only count actual movement
      // through the scrollable range, including a user's fling.
      final current = metrics.pixels.clamp(
        metrics.minScrollExtent,
        metrics.maxScrollExtent,
      );
      final previous = (metrics.pixels - delta).clamp(
        metrics.minScrollExtent,
        metrics.maxScrollExtent,
      );
      final movement = current - previous;
      if (movement == 0) return false;
      final sameDirection = movement.isNegative == _navigationTravel.isNegative;
      _navigationTravel = ((sameDirection ? _navigationTravel : 0) + movement)
          .clamp(-_navigationScrollThreshold, _navigationScrollThreshold);
      if (_navigationTravel.abs() == _navigationScrollThreshold) {
        final compact = _navigationTravel > 0;
        if (compact != _compactNavigation) {
          setState(() => _compactNavigation = compact);
        }
      }
    }
    return false;
  }

  Future<void> _watchConnection() async {
    try {
      final connectivity = Connectivity();
      final initial = await connectivity.checkConnectivity();
      if (!mounted) return;
      _connectionChanged(initial);
      _networkSubscription = connectivity.onConnectivityChanged.listen(
        _connectionChanged,
        onError: (Object _) {
          if (mounted) {
            _notifications.setRealtimeEnabled(false);
            setState(() => _connection.value = null);
          }
        },
      );
    } catch (_) {
      // Authorized HTTP requests still determine server availability.
    }
  }

  void _connectionChanged(List<ConnectivityResult> interfaces) {
    if (!mounted) return;
    final online = interfaces.any((value) => value != ConnectivityResult.none);
    if (_connected == online) return;
    setState(() => _connection.value = online);
    _channel.setEnabled(_foreground && online);
    _notifications.setRealtimeEnabled(_foreground && online && !_endingSession);
    _refreshRemoteRegistration();
    if (online && _foreground) unawaited(_syncNow());
  }

  void _refreshRemoteRegistration() {
    if (_foreground && _connected != false && !_endingSession) {
      unawaited(_remoteNotifications?.refresh());
    }
  }

  Future<void> _queueChanged() async {
    try {
      final entries = await _queue.entries();
      if (mounted) setState(() => _queued = entries);
    } catch (_) {
      if (mounted) setState(() => _queued = null);
    }
  }

  void _catalogChanged() {
    if (!mounted) return;
    final status = _catalogs.statuses[SharedCatalog.staff];
    if (identical(status, _staffStatus)) return;
    _staffStatus = status;
    if (status?.count == null && _stationEmployee != null) {
      setState(() => _stationEmployee = null);
    }
    _refreshStationEmployee();
  }

  Future<void> _syncNow() {
    if (!mounted || !_api.isActive) return Future<void>.value();
    return _activeSync ??= _doSync().whenComplete(() => _activeSync = null);
  }

  Future<void> _doSync() async {
    await Future.wait(
      [
        _refreshFlightRegister(),
        _catalogs.refreshAll(),
        _queue.synchronize(),
        _notifications.refreshUnreadCount(),
        _alerts.refresh(),
        _loadStation(),
      ].map(
        (task) => task.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      ),
    );
  }

  void _onChange(String key) {
    if (key == 'flights' || key == 'staff-members' || key == 'stations') {
      unawaited(_loadProfile().whenComplete(_refreshFlightsSoon));
      unawaited(_loadStation());
    }
    for (final catalog in SharedCatalog.values) {
      if (catalog.key == key) {
        unawaited(_catalogs.refresh(catalog));
        break;
      }
    }
  }

  void _refreshFlightsSoon() {
    _flightHint?.cancel();
    if (!_foreground) return;
    _flightHint = Timer(const Duration(milliseconds: 400), () {
      if (mounted && _foreground && _api.isActive) unawaited(_refreshFlights());
    });
  }

  Future<void> _refreshFlights() async {
    try {
      await _flights.synchronize();
      if (!mounted || !_api.isActive) return;
      _registerUnavailable = false;
      _register.value = 'Register refreshed';
    } on OperationsException catch (error) {
      if (!mounted || !_api.isActive) return;
      _registerUnavailable = error.statusCode != 403;
      _register.value = error.message;
    } catch (_) {
      if (!mounted || !_api.isActive) return;
      _registerUnavailable = true;
      _register.value = 'The flight register could not be refreshed.';
    }
    if (mounted && _api.isActive) {
      if (_registerUnavailable && _connected != false) {
        _refreshDetails.value++;
      }
      _refresh.value++;
    }
  }

  Future<void> _refreshFlightRegister() async {
    await _loadProfile();
    if (mounted && _api.isActive) await _refreshFlights();
  }

  Future<void> _loadProfile() async {
    try {
      if (_profile == null) {
        final cached = await _account.cachedProfile();
        if (!mounted || !_api.isActive) return;
        if (_profile == null && cached != null) {
          setState(() => _profile = cached);
        }
      }
      await _account.refreshProfile();
    } on OperationsException {
      // Keep the last verified permissions during transient refresh failures.
    }
  }

  Future<void> _acceptProfile(IdentityProfile? profile) async {
    if (!mounted || !_api.isActive) return;
    final allowed = profile == null ? false : profile.canViewFlights;
    if (allowed != null) {
      await _flights.applyProfileFlightViewPermission(allowed: allowed);
    }
    if (mounted && _api.isActive) setState(() => _profile = profile);
  }

  Future<void> _loadStation() async {
    final revision = ++_stationContextRevision;
    bool isCurrent() =>
        mounted && _api.isActive && revision == _stationContextRevision;
    try {
      if (_stationContext == null && !_stationCacheRevoked) {
        final cached = (await _api.cached(_contextPath))?.value;
        if (!isCurrent()) return;
        if (cached is Map<String, dynamic> &&
            _headerValue(cached['stationId']) != null) {
          _setStationContext(cached);
        }
      }
      final response = await _api.read(_contextPath);
      if (isCurrent() &&
          response is Map<String, dynamic> &&
          _headerValue(response['stationId']) != null) {
        _setStationContext(response);
        await _api.cache(_contextPath, response);
      }
    } on OperationsException catch (error) {
      if (isCurrent() &&
          (error.statusCode == 401 ||
              error.statusCode == 403 ||
              error.statusCode == 404)) {
        _stationCacheRevoked = true;
        _setStationContext(null);
        await _api.removeCached(_contextPath);
      }
    }
  }

  void _setStationContext(Map<String, dynamic>? context) {
    final changed = _stationScope(context) != _stationScope(_stationContext);
    setState(() {
      _stationContext = context;
      if (changed) _stationEmployee = null;
    });
    if (changed) _refreshStationEmployee();
  }

  void _refreshStationEmployee() {
    final revision = ++_stationEmployeeRevision;
    if (_stationScope(_stationContext) case (final stationId, final staffId)) {
      unawaited(_loadStationEmployee(stationId, staffId, revision));
    }
  }

  Future<void> _loadStationEmployee(
    String stationId,
    String staffId,
    int revision,
  ) async {
    try {
      final rows = await _catalogs.stationStaff(stationId);
      if (!mounted || !_api.isActive || revision != _stationEmployeeRevision) {
        return;
      }
      final employee = rows.where((row) {
        return _headerValue(row['id'])?.toLowerCase() == staffId &&
            _headerValue(row['stationId'])?.toLowerCase() == stationId;
      }).firstOrNull;
      final details = employee == null
          ? null
          : (
              name: _headerValue(employee['fullName']),
              number: _headerValue(employee['employeeId']),
              manpower: _headerValue(employee['manpowerTypeName']),
            );
      if (details != _stationEmployee) {
        setState(() => _stationEmployee = details);
      }
    } on OperationsException {
      // The workspace may retire while its scoped catalog is being read.
    }
  }

  void _selectTab(int index) {
    _expandNavigation();
    if (index == _tab.value) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _tab.value = index;
  }

  void _openFlight(String id) {
    Navigator.of(context).popUntil((route) => route.isFirst);
    _selectTab(0);
    _flightTarget.value = null;
    _flightTarget.value = id;
  }

  Future<bool> _openRemoteNotification(RemoteNotificationTap tap) async {
    if (!mounted || !_foreground || _endingSession || !_api.isActive) {
      return false;
    }
    unawaited(
      _notifications
          .markOpened(tap.notificationId)
          .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
    if (tap.flightId case final String flightId) {
      _openFlight(flightId);
    } else {
      Navigator.of(context).popUntil((route) => route.isFirst);
      _selectTab(0);
      _flightTarget.value = null;
      _scheduledTarget.value++;
      _refreshFlightsSoon();
    }
    return true;
  }

  void _push(Widget page) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  void _showAccount() => _push(
    AccountScreen(
      api: _api,
      repository: _account,
      onSync: _showSync,
      onSignOut: _signOut,
      onPasswordChanged: () => _signOut(passwordChanged: true),
      themeMode: widget.themeMode,
      onThemeChanged: widget.onThemeChanged,
      online: _connected,
    ),
  );

  void _showSync() => _push(
    SyncHub(
      queue: _queue,
      catalogs: _catalogs,
      channel: _channel,
      onSync: _syncNow,
      flights: _flights,
      onReview: (entry) {
        if (flightCanReviewWork(entry)) {
          unawaited(
            reviewFlightWork(
              context,
              api: _api,
              queue: _queue,
              entry: entry,
              flights: _flights,
            ),
          );
        } else if (entry.flightId case final String id) {
          _openFlight(id);
        }
      },
      registerStatus: _register,
    ),
  );

  Future<void> _signOut({bool passwordChanged = false}) async {
    if (_endingSession) return;
    _endingSession = true;
    final session = _api.session;
    final generation = session.credentialGeneration;
    if (passwordChanged) session.notePasswordChanged(generation);
    _notifications.setRealtimeEnabled(false);
    try {
      await _remoteNotifications?.stop(revoke: !passwordChanged);
      _api.setClosing(true);
      await _alerts.clear();
      await _queue.storageSettled;
      if (!passwordChanged) await _api.clearDeviceData();
      await _backgroundOutbox?.cancel();
      if (passwordChanged) {
        await session.requireSignInAfterPasswordChange(
          expectedGeneration: generation,
        );
      } else {
        await session.signOut();
      }
    } finally {
      _api.setClosing(false);
      _notifications.setRealtimeEnabled(
        mounted && _foreground && _connected == true && _api.isActive,
      );
      _backgroundOutbox?.reconcile();
      _endingSession = false;
      if (mounted && _api.isActive) {
        _remoteNotifications?.start();
        _refreshRemoteRegistration();
      }
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_networkSubscription?.cancel());
    _periodic?.cancel();
    _flightHint?.cancel();
    if (_backgroundOutbox case final outbox?) {
      widget.backgroundSync?.detach(outbox);
    }
    _queue.removeListener(_queueChanged);
    _alerts.dispose();
    _remoteNotifications?.dispose();
    _queue.acknowledged.removeListener(_refreshFlightsSoon);
    _catalogs.removeListener(_catalogChanged);
    _channel.dispose();
    _catalogs.dispose();
    _flights.dispose();
    _notifications.dispose();
    _queue.dispose();
    _register.dispose();
    _refresh.dispose();
    _connection.dispose();
    _refreshDetails.dispose();
    _tab.dispose();
    _flightTarget.dispose();
    _scheduledTarget.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _tab,
      _notifications,
      _flights.cacheRevision,
      _register,
    ]),
    builder: (context, _) => _screen(context),
  );

  Widget _screen(BuildContext context) {
    final index = _tab.value;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final arabic = Localizations.localeOf(context).languageCode == 'ar';
    String text(String english, String translated) =>
        arabic ? translated : english;
    final destinations = [
      text('Flights', 'الرحلات'),
      text('Shared', 'المشتركة'),
      text('Search', 'بحث'),
      text('My Work', 'عملي'),
      text('Inbox', 'الوارد'),
    ];
    final isIOS = theme.platform == TargetPlatform.iOS;
    final icons = isIOS
        ? const [
            cupertino.CupertinoIcons.airplane,
            cupertino.CupertinoIcons.arrowshape_turn_up_right,
            cupertino.CupertinoIcons.search,
            cupertino.CupertinoIcons.clock,
            cupertino.CupertinoIcons.bell,
          ]
        : const [
            Icons.flight_outlined,
            Icons.share_outlined,
            Icons.search,
            Icons.history,
            Icons.notifications_none_outlined,
          ];
    final selectedIcons = isIOS
        ? const [
            cupertino.CupertinoIcons.airplane,
            cupertino.CupertinoIcons.arrowshape_turn_up_right_fill,
            cupertino.CupertinoIcons.search,
            cupertino.CupertinoIcons.clock_fill,
            cupertino.CupertinoIcons.bell_fill,
          ]
        : const [
            Icons.flight,
            Icons.share,
            Icons.search,
            Icons.history,
            Icons.notifications,
          ];
    final count = _notifications.unreadCount;
    Widget destinationIcon(int i, {bool selected = false}) {
      final icon = Icon(selected ? selectedIcons[i] : icons[i]);
      if (i != 4 || count == 0) return icon;
      return Semantics(
        label: text('$count unread messages', '$count رسائل غير مقروءة'),
        child: ExcludeSemantics(
          child: Badge(label: Text(count > 99 ? '99+' : '$count'), child: icon),
        ),
      );
    }

    final entries = _queued ?? const <QueuedOperation>[];
    int countState(QueuedOperationState state) =>
        entries.where((entry) => entry.state == state).length;
    final pending = countState(QueuedOperationState.pending);
    final review = countState(QueuedOperationState.review);
    final failed = countState(QueuedOperationState.failed);
    final hasQueueIssue = review > 0 || failed > 0;
    final formatCount = MaterialLocalizations.of(context).formatDecimal;
    final offline = _connected == false;
    final statuses = [
      if (review > 0)
        text(
          review == 1
              ? '1 item needs review'
              : '${formatCount(review)} items need review',
          'تتطلب المراجعة: ${formatCount(review)}',
        ),
      if (failed > 0)
        text(
          failed == 1
              ? '1 change could not sync'
              : '${formatCount(failed)} changes could not sync',
          'تعذرت مزامنتها: ${formatCount(failed)}',
        ),
      if (pending > 0)
        text(
          '${formatCount(pending)} saved on device',
          '${formatCount(pending)} محفوظة على الجهاز',
        ),
      if (offline) text('Offline', 'غير متصل'),
      if (!offline && _queue.syncing) text('Synchronizing', 'جارٍ المزامنة'),
      if (!offline && _registerUnavailable)
        text('Flight register refresh unavailable', 'تعذر تحديث سجل الرحلات'),
    ];
    final syncStatus = statuses.join(' · ');
    final syncHub = text('Sync Hub', 'المزامنة');
    final station = _headerValue(_stationContext?['stationIata']);
    final city = _headerValue(_stationContext?['stationCity']);
    final zone = _headerValue(_stationContext?['stationTimeZoneId']);
    final employee = _api.isActive ? _stationEmployee : null;
    final employeeNumber = employee?.number;
    final employeeName =
        employee?.name ??
        (_api.isActive ? _headerValue(_profile?.displayName) : null);
    final employeeIdentity = employeeName ?? text('Account', 'الحساب');
    final manpower = employee?.manpower;
    final canCreate =
        _stationContext?['canCreate'] == true &&
        MediaQuery.viewInsetsOf(context).bottom == 0;
    final wide = MediaQuery.sizeOf(context).width >= _wideBreakpoint;
    final compactEnabled =
        _supportsCompactNavigation(context) &&
        !(index == 0 && _categorySearchOpen) &&
        ModalRoute.isCurrentOf(context) != false;
    final workspace = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: colors.surfaceContainerLowest,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 4),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xFF7E1414),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: SizedBox.square(
                        dimension: 36,
                        child: Center(
                          child: Image.asset(
                            'assets/nags_logo.png',
                            height: 23,
                            width: 22,
                            fit: BoxFit.contain,
                            color: Colors.white,
                            excludeFromSemantics: true,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          destinations[index],
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.5,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('sync-hub'),
                      onPressed: _showSync,
                      tooltip: syncHub,
                      icon: Badge(
                        isLabelVisible: entries.isNotEmpty,
                        child: Icon(
                          hasQueueIssue ? Icons.sync_problem : Icons.sync,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: _showAccount,
                      tooltip: text('Account', 'الحساب'),
                      icon: _AccountIcon(name: employeeName),
                    ),
                  ],
                ),
              ),
              if (station != null ||
                  employeeName != null ||
                  employee != null ||
                  canCreate)
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 2,
                          children: [
                            if (station != null)
                              _StationClock(
                                station: station,
                                city: city,
                                zone: zone,
                              ),
                            if (employeeName != null || employeeNumber != null)
                              Text(
                                employeeNumber == null
                                    ? employeeIdentity
                                    : '\u2066$employeeNumber\u2069 - $employeeIdentity',
                                semanticsLabel: employeeNumber == null
                                    ? null
                                    : text(
                                        '$employeeIdentity, employee number $employeeNumber',
                                        '$employeeIdentity، رقم الموظف $employeeNumber',
                                      ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            if (manpower != null)
                              Text(
                                manpower,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (canCreate) ...[
                        const SizedBox(width: 12),
                        Flexible(
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: Tooltip(
                              message: text(
                                'Create AdHoc',
                                'إضافة عملية مخصصة',
                              ),
                              child: FilledButton.icon(
                                onPressed: () => showAdHocWork(
                                  context,
                                  api: _api,
                                  queue: _queue,
                                ),
                                icon: const Icon(Icons.add, size: 20),
                                label: Text(text('AdHoc', 'عملية مخصصة')),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              if (statuses.isNotEmpty)
                _SyncNotice(
                  label: syncStatus,
                  icon: hasQueueIssue
                      ? Icons.sync_problem
                      : offline
                      ? Icons.cloud_off_outlined
                      : Icons.cloud_sync_outlined,
                  hasQueueIssue: hasQueueIssue,
                  needsAttention: _registerUnavailable,
                  onPressed: _showSync,
                ),
              const Divider(height: 1),
            ],
          ),
        ),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: compactEnabled ? _trackNavigationScroll : null,
            child: IndexedStack(
              index: index == 4 ? 1 : 0,
              children: [
                ExcludeFocus(
                  excluding: index == 4,
                  child: FlightsWorkspace(
                    repository: _flights,
                    queue: _queue,
                    destination:
                        FlightsDestination.values[index == 4 ? 0 : index],
                    openFlightId: _flightTarget,
                    openScheduled: _scheduledTarget,
                    refresh: _refresh,
                    connection: _connection,
                    refreshDetails: _refreshDetails,
                    onNavigationContextChanged: _expandNavigation,
                    onCategorySearchChanged: _categorySearchChanged,
                    canInvite:
                        _profile?.permissions.contains(
                          'operations.flights.invite',
                        ) ??
                        false,
                  ),
                ),
                NotificationInbox(
                  api: _api,
                  accountRepository: _account,
                  controller: _notifications,
                  active: index == 4,
                  scheduledRevision: _flights.cacheRevision.value,
                  scheduledContains: _flights.scheduledContains,
                  onOpenFlight: _openFlight,
                ),
              ],
            ),
          ),
        ),
      ],
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: theme.brightness == Brightness.light
          ? SystemUiOverlayStyle.dark
          : SystemUiOverlayStyle.light,
      child: Scaffold(
        body: ColoredBox(
          color: colors.surfaceContainerLowest,
          child: SafeArea(
            bottom: wide,
            child: Row(
              children: [
                if (wide) ...[
                  NavigationRail(
                    selectedIndex: index,
                    onDestinationSelected: _selectTab,
                    labelType: NavigationRailLabelType.all,
                    scrollable: true,
                    destinations: [
                      for (var i = 0; i < destinations.length; i++)
                        NavigationRailDestination(
                          icon: destinationIcon(i),
                          selectedIcon: destinationIcon(i, selected: true),
                          label: Text(destinations[i]),
                        ),
                    ],
                  ),
                  const VerticalDivider(width: 1),
                ],
                Expanded(
                  key: const ValueKey('workspace-content'),
                  child: ColoredBox(color: colors.surface, child: workspace),
                ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: wide
            ? null
            : _WorkspaceBottomNavigation(
                compact: _compactNavigation,
                selectedIndex: index,
                destinations: destinations,
                destinationIcon: destinationIcon,
                onSelect: _selectTab,
              ),
      ),
    );
  }
}

class _WorkspaceBottomNavigation extends StatelessWidget {
  const _WorkspaceBottomNavigation({
    required this.compact,
    required this.selectedIndex,
    required this.destinations,
    required this.destinationIcon,
    required this.onSelect,
  });

  static const _cupertinoDefaultHeight = 50.0;
  static const _cupertinoIconSize = 30.0;

  final bool compact;
  final int selectedIndex;
  final List<String> destinations;
  final Widget Function(int index, {bool selected}) destinationIcon;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nativeInset = theme.platform == TargetPlatform.iOS
        ? media.viewPadding.bottom
        : media.padding.bottom;
    final dockInset = math.max(
      4.0,
      math.max(nativeInset, media.systemGestureInsets.bottom),
    );
    final fullWidth = media.size.width;
    final compactWidth = math.min(fullWidth, 248.0);
    final cupertinoHeight = theme.platform == TargetPlatform.iOS
        ? _cupertinoExpandedHeight(context, fullWidth)
        : null;

    return ColoredBox(
      color: colors.surface,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: compact ? 1.0 : 0.0),
        duration: media.disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        builder: (context, progress, _) {
          // Material and Cupertino read different insets. Transfer each to the
          // outer clearance as the dock rounds so the safe area is reserved once.
          final movedInset = nativeInset * progress;
          final radius = BorderRadius.circular(22 * progress);
          return Padding(
            padding: EdgeInsets.only(bottom: dockInset * progress),
            child: Align(
              heightFactor: 1,
              child: SizedBox(
                width: fullWidth - (fullWidth - compactWidth) * progress,
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: progress == 0
                        ? null
                        : Border.all(
                            color: colors.outlineVariant.withValues(
                              alpha: progress,
                            ),
                          ),
                  ),
                  child: ClipRRect(
                    borderRadius: radius,
                    clipBehavior: progress == 0 ? Clip.none : Clip.antiAlias,
                    child: MediaQuery(
                      data: media.copyWith(
                        padding: media.padding.copyWith(
                          bottom: math.max(
                            0,
                            media.padding.bottom - movedInset,
                          ),
                        ),
                        viewPadding: media.viewPadding.copyWith(
                          bottom: math.max(
                            0,
                            media.viewPadding.bottom - movedInset,
                          ),
                        ),
                      ),
                      child: _platformBar(context, progress, cupertinoHeight),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  double _cupertinoExpandedHeight(BuildContext context, double width) {
    final labelStyle = cupertino.CupertinoTheme.of(context)
        .textTheme
        .tabLabelTextStyle;
    final textScaler = MediaQuery.textScalerOf(context);
    final fontSize = labelStyle.fontSize ?? 10;
    if (textScaler.scale(fontSize) <= fontSize) return _cupertinoDefaultHeight;

    // The native bar wraps its labels within equal-width tabs. Reserve the
    // resulting label height, the icon, and the bar's four-point bottom inset.
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      locale: Localizations.maybeLocaleOf(context),
      textScaler: textScaler,
    );
    var labelHeight = 0.0;
    for (final label in destinations) {
      painter.text = TextSpan(text: label, style: labelStyle);
      painter.layout(maxWidth: width / destinations.length);
      labelHeight = math.max(labelHeight, painter.height);
    }
    painter.dispose();
    return math.max(
      _cupertinoDefaultHeight,
      (labelHeight + _cupertinoIconSize + 4).ceilToDouble(),
    );
  }

  Widget _platformBar(
    BuildContext context,
    double progress,
    double? cupertinoHeight,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hideLabels = progress > 0.05;
    if (cupertinoHeight != null) {
      Widget icon(int i, {bool selected = false}) {
        final child = destinationIcon(i, selected: selected);
        if (!hideLabels) return child;
        return Tooltip(
          message: destinations[i],
          excludeFromSemantics: true,
          child: Semantics(label: destinations[i], child: child),
        );
      }

      final bar = cupertino.CupertinoTabBar(
        height: cupertinoHeight - (cupertinoHeight - 48) * progress,
        iconSize: _cupertinoIconSize - 4 * progress,
        currentIndex: selectedIndex,
        activeColor: colors.primary,
        inactiveColor: colors.onSurfaceVariant,
        backgroundColor: colors.surfaceContainerLowest,
        onTap: onSelect,
        items: [
          for (var i = 0; i < destinations.length; i++)
            BottomNavigationBarItem(
              icon: icon(i),
              activeIcon: icon(i, selected: true),
              label: hideLabels ? null : destinations[i],
            ),
        ],
      );
      return hideLabels ? bar.copyWith(border: const Border()) : bar;
    }

    final fullHeight = theme.navigationBarTheme.height ?? 80;
    final showAllLabels = MediaQuery.textScalerOf(context).scale(12) <= 17;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: hideLabels
            ? null
            : Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: NavigationBar(
        height: fullHeight - (fullHeight - 56) * progress,
        selectedIndex: selectedIndex,
        onDestinationSelected: onSelect,
        labelBehavior: hideLabels
            ? NavigationDestinationLabelBehavior.alwaysHide
            : showAllLabels
            ? NavigationDestinationLabelBehavior.alwaysShow
            : NavigationDestinationLabelBehavior.onlyShowSelected,
        destinations: [
          for (var i = 0; i < destinations.length; i++)
            NavigationDestination(
              icon: destinationIcon(i),
              selectedIcon: destinationIcon(i, selected: true),
              label: destinations[i],
            ),
        ],
      ),
    );
  }
}

class _SyncNotice extends StatelessWidget {
  const _SyncNotice({
    required this.label,
    required this.icon,
    required this.hasQueueIssue,
    required this.needsAttention,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool hasQueueIssue;
  final bool needsAttention;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (background, foreground) = switch ((hasQueueIssue, needsAttention)) {
      (true, _) => (colors.errorContainer, colors.onErrorContainer),
      (_, true) => (colors.tertiaryContainer, colors.onTertiaryContainer),
      _ => (colors.surfaceContainer, colors.onSurface),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(icon, size: 18, color: foreground),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: foreground,
                      ),
                    ),
                  ),
                  Icon(
                    Directionality.of(context) == TextDirection.rtl
                        ? Icons.chevron_left
                        : Icons.chevron_right,
                    size: 18,
                    color: foreground,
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

class _StationClock extends StatefulWidget {
  const _StationClock({required this.station, this.city, this.zone});

  final String station;
  final String? city;
  final String? zone;

  @override
  State<_StationClock> createState() => _StationClockState();
}

class _StationClockState extends State<_StationClock> {
  late final _ticks = Stream.periodic(
    const Duration(seconds: 20),
    (_) => DateTime.now(),
  );

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DateTime>(
      stream: _ticks,
      initialData: DateTime.now(),
      builder: (context, snapshot) {
        String? clock;
        if (widget.zone case final String name) {
          try {
            final local = tz.TZDateTime.from(
              snapshot.data!,
              tz.getLocation(name),
            );
            clock = MaterialLocalizations.of(context).formatTimeOfDay(
              TimeOfDay.fromDateTime(local),
              alwaysUse24HourFormat: true,
            );
          } on tz.LocationNotFoundException {
            // Station data is missing a recognizable IANA location.
          }
        }
        return Text(
          [
            widget.station,
            if (widget.city?.isNotEmpty == true) widget.city!,
            ?clock,
          ].join(' · '),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        );
      },
    );
  }
}

class _AccountIcon extends StatelessWidget {
  const _AccountIcon({this.name});

  final String? name;

  @override
  Widget build(BuildContext context) {
    final parts =
        name
            ?.trim()
            .split(RegExp(r'\s+'))
            .where((part) => part.isNotEmpty)
            .toList() ??
        [];
    if (parts.isEmpty) return const Icon(Icons.account_circle_outlined);
    final initials = [
      parts.first,
      if (parts.length > 1) parts.last,
    ].map((name) => name.characters.first.toUpperCase()).join();
    final colors = Theme.of(context).colorScheme;
    return CircleAvatar(
      radius: 16,
      backgroundColor: colors.primaryContainer,
      foregroundColor: colors.onPrimaryContainer,
      child: Text(
        initials,
        style: Theme.of(context).textTheme.labelMedium,
        maxLines: 1,
        overflow: TextOverflow.clip,
      ),
    );
  }
}
