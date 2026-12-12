import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import 'data/background_sync.dart';
import 'data/operations_api.dart';
import 'data/remote_notifications.dart';
import 'data/session.dart';
import 'ui/android_notification_permission_prompt.dart';
import 'ui/operations_workspace.dart';
import 'ui/sign_in_screen.dart';
import 'ui/workspace_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  tz.initializeTimeZones();
  final session = _configuredSession();
  runApp(
    OperationsApp(
      session: session,
      backgroundSync: session != null && (Platform.isAndroid || Platform.isIOS)
          ? BackgroundSync(session)
          : null,
    ),
  );
}

@pragma('vm:entry-point')
Future<void> operationsBackgroundSync() async {
  WidgetsFlutterBinding.ensureInitialized();
  await runBackgroundSync(_configuredSession());
}

@pragma('vm:entry-point')
Future<void> operationsRemoteNotification() async {
  WidgetsFlutterBinding.ensureInitialized();
  await runRemoteNotification(_configuredSession());
}

OperationsSession? _configuredSession() {
  final baseUrl = Uri.tryParse(const String.fromEnvironment('API_BASE_URL'));
  return baseUrl != null &&
          baseUrl.scheme == 'https' &&
          baseUrl.host.isNotEmpty &&
          baseUrl.userInfo.isEmpty &&
          !baseUrl.hasQuery &&
          !baseUrl.hasFragment &&
          (baseUrl.path.isEmpty || baseUrl.path == '/')
      ? OperationsSession(baseUrl: baseUrl)
      : null;
}

class OperationsApp extends StatefulWidget {
  const OperationsApp({
    super.key,
    required this.session,
    this.dataDirectory,
    this.backgroundSync,
  });

  final OperationsSession? session;
  final Directory? dataDirectory;
  final BackgroundSync? backgroundSync;

  @override
  State<OperationsApp> createState() => _OperationsAppState();
}

class _OperationsAppState extends State<OperationsApp> {
  static const _appearanceKey = 'appearance';
  static const _storage = FlutterSecureStorage();
  final _themeMode = ValueNotifier(ThemeMode.system);
  bool _appearanceSelected = false;

  @override
  void initState() {
    super.initState();
    unawaited(_restoreAppearance());
  }

  Future<void> _restoreAppearance() async {
    try {
      await widget.backgroundSync?.claim();
      final value = await _storage.read(key: _appearanceKey);
      if (mounted && !_appearanceSelected && value != null) {
        _themeMode.value = ThemeMode.values.byName(value);
      }
    } catch (_) {
      // Use the system appearance if device preferences cannot be read.
    }
  }

  void _onThemeChanged(ThemeMode mode) {
    _appearanceSelected = true;
    _themeMode.value = mode;
    unawaited(_saveAppearance(mode));
  }

  Future<void> _saveAppearance(ThemeMode mode) async {
    try {
      await _storage.write(key: _appearanceKey, value: mode.name);
    } catch (_) {
      // The selected appearance still applies for this process.
    }
  }

  @override
  void dispose() {
    _themeMode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: _themeMode,
      builder: (context, mode, _) => MaterialApp(
        title: 'NAGS Operations',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        themeMode: mode,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en'), Locale('ar')],
        home: session == null
            ? const Scaffold(
                body: SignInLayout(
                  title: 'Server configuration required',
                  children: [
                    Text('This build needs the HTTPS Operations API address.'),
                  ],
                ),
              )
            : _SessionGate(
                session: session,
                dataDirectory: widget.dataDirectory,
                backgroundSync: widget.backgroundSync,
                onRestoreRetry: () => unawaited(_restoreAppearance()),
                themeMode: _themeMode,
                onThemeChanged: _onThemeChanged,
              ),
      ),
    );
  }

  ThemeData _theme(Brightness brightness) {
    const brand = Color(0xFF7E1414);
    final base = ColorScheme.fromSeed(seedColor: brand, brightness: brightness);
    final dark = brightness == Brightness.dark;
    final colors = dark
        ? base.copyWith(
            surface: const Color(0xFF151617),
            surfaceContainerLowest: const Color(0xFF121314),
            surfaceContainerLow: const Color(0xFF191B1C),
            surfaceContainer: const Color(0xFF202223),
            surfaceContainerHigh: const Color(0xFF282A2B),
            surfaceContainerHighest: const Color(0xFF313335),
            onSurface: const Color(0xFFF3F1F1),
            onSurfaceVariant: const Color(0xFFC8C5C5),
            outlineVariant: const Color(0xFF3A3C3E),
          )
        : base.copyWith(
            primary: brand,
            surface: const Color(0xFFF7F8FA),
            surfaceContainerLowest: Colors.white,
            surfaceContainerLow: const Color(0xFFF3F4F6),
            surfaceContainer: const Color(0xFFEDF0F3),
            surfaceContainerHigh: const Color(0xFFE8EBEF),
            surfaceContainerHighest: const Color(0xFFE2E6EB),
            onSurface: const Color(0xFF191D24),
            onSurfaceVariant: const Color(0xFF4A5260),
            outline: const Color(0xFF68717E),
            outlineVariant: const Color(0xFFD6DCE2),
          );
    final theme = ThemeData(
      colorScheme: colors,
      scaffoldBackgroundColor: colors.surface,
      navigationBarTheme: NavigationBarThemeData(
        height: 66,
        elevation: 0,
        backgroundColor: colors.surfaceContainerLowest,
      ),
      dividerTheme: DividerThemeData(color: colors.outlineVariant),
      appBarTheme: AppBarTheme(
        backgroundColor: colors.surface,
        foregroundColor: colors.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: colors.surfaceContainerLowest,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
          disabledBackgroundColor: colors.surfaceContainerHigh,
          disabledForegroundColor: colors.onSurfaceVariant,
          minimumSize: const Size(64, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
    final typography = theme.textTheme;
    return theme.copyWith(
      textTheme: typography.copyWith(
        headlineSmall: typography.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -.45,
        ),
        titleLarge: typography.titleLarge?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: -.25,
        ),
        titleMedium: typography.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
        bodyMedium: typography.bodyMedium?.copyWith(letterSpacing: 0),
        labelMedium: typography.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: .1,
        ),
      ),
    );
  }
}

class _SessionGate extends StatefulWidget {
  const _SessionGate({
    required this.session,
    required this.dataDirectory,
    required this.backgroundSync,
    required this.onRestoreRetry,
    required this.themeMode,
    required this.onThemeChanged,
  });

  final OperationsSession session;
  final Directory? dataDirectory;
  final BackgroundSync? backgroundSync;
  final VoidCallback onRestoreRetry;
  final ValueNotifier<ThemeMode> themeMode;
  final ValueChanged<ThemeMode> onThemeChanged;

  @override
  State<_SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<_SessionGate> {
  bool _restoring = true;
  String? _restoreError;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    String? error;
    try {
      final backgroundSync = widget.backgroundSync;
      if (backgroundSync == null) {
        await widget.session.restore();
      } else {
        await backgroundSync.restoreSession();
      }
    } on OperationsException catch (failure) {
      error = failure.message;
    }
    if (!mounted) return;
    setState(() {
      _restoring = false;
      _restoreError = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final error = _restoreError;
    if (_restoring || error != null) {
      return Scaffold(
        body: SignInLayout(
          title: _restoring ? 'Restoring your session' : 'Session unavailable',
          children: _restoring
              ? const [LinearProgressIndicator()]
              : [
                  Text(error!),
                  FilledButton(
                    onPressed: () {
                      setState(() => _restoring = true);
                      widget.onRestoreRetry();
                      unawaited(_restore());
                    },
                    child: const Text('Try again'),
                  ),
                ],
        ),
      );
    }

    return ListenableBuilder(
      listenable: widget.session,
      builder: (context, _) {
        final session = widget.session;
        if (!session.isSignedIn) return SignInScreen(session: session);
        return _AuthenticatedNavigator(
          key: ValueKey(session.credentialGeneration),
          api: () =>
              OperationsApi(session, dataDirectory: widget.dataDirectory),
          backgroundSync: widget.backgroundSync,
          themeMode: widget.themeMode,
          onThemeChanged: widget.onThemeChanged,
        );
      },
    );
  }
}

class _AuthenticatedNavigator extends StatefulWidget {
  const _AuthenticatedNavigator({
    super.key,
    required this.api,
    required this.backgroundSync,
    required this.themeMode,
    required this.onThemeChanged,
  });

  final OperationsApi Function() api;
  final BackgroundSync? backgroundSync;
  final ValueNotifier<ThemeMode> themeMode;
  final ValueChanged<ThemeMode> onThemeChanged;

  @override
  State<_AuthenticatedNavigator> createState() =>
      _AuthenticatedNavigatorState();
}

class _AuthenticatedNavigatorState extends State<_AuthenticatedNavigator> {
  final _navigator = GlobalKey<NavigatorState>();
  late final _api = widget.api();

  @override
  Widget build(BuildContext context) => Theme(
    data: operationsWorkspaceTheme(Theme.of(context)),
    child: NavigatorPopHandler<Object?>(
      onPopWithResult: (result) => _navigator.currentState?.pop(result),
      child: Navigator(
        key: _navigator,
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (context) => ValueListenableBuilder<ThemeMode>(
            valueListenable: widget.themeMode,
            builder: (context, value, _) {
              final workspace = OperationsWorkspace(
                api: _api,
                backgroundSync: widget.backgroundSync,
                themeMode: value,
                onThemeChanged: widget.onThemeChanged,
              );
              return Platform.isAndroid
                  ? AndroidNotificationPermissionPrompt(
                      api: _api,
                      child: workspace,
                    )
                  : workspace;
            },
          ),
        ),
      ),
    ),
  );
}
