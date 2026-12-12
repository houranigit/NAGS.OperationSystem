import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/account.dart';
import '../data/operations_api.dart';
import '../data/session.dart';

class AccountScreen extends StatefulWidget {
  const AccountScreen({
    super.key,
    required this.api,
    required this.onSync,
    required this.onSignOut,
    required this.onPasswordChanged,
    required this.themeMode,
    required this.onThemeChanged,
    this.repository,
    this.online,
  });

  final OperationsApi api;
  final VoidCallback onSync;
  final Future<void> Function() onSignOut;
  final Future<void> Function() onPasswordChanged;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeChanged;
  final AccountRepository? repository;
  final bool? online;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  late final _repository = widget.repository ?? AccountRepository(widget.api);
  late ThemeMode _themeMode = widget.themeMode;
  late final _online = ValueNotifier(widget.online);
  StreamSubscription<List<ConnectivityResult>>? _connection;
  IdentityProfile? _profile;
  AppLifecycleListener? _lifecycle;
  String? _error;
  bool _loading = false;
  bool _refreshAfterReconnect = false;
  bool _signingOut = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    _connection = Connectivity().onConnectivityChanged.listen((results) {
      _setOnline(!results.contains(ConnectivityResult.none));
    }, onError: (Object _) {});
    unawaited(_refresh());
  }

  @override
  void didUpdateWidget(covariant AccountScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.online != oldWidget.online) _setOnline(widget.online);
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    unawaited(_connection?.cancel());
    _online.dispose();
    super.dispose();
  }

  void _setOnline(bool? online) {
    if (!mounted) return;
    final reconnected = _online.value == false && online == true;
    _online.value = online;
    if (!reconnected) return;
    if (_loading) {
      _refreshAfterReconnect = true;
    } else {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    if (_loading || !mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final cached = await _repository.cachedProfile();
      if (!mounted) return;
      if (cached != null) setState(() => _profile = cached);
      if (_online.value == false) return;
      _refreshAfterReconnect = false;
      final profile = await _repository.refreshProfile();
      _refreshAfterReconnect = false;
      if (mounted) setState(() => _profile = profile);
    } on OperationsException catch (failure) {
      if (!mounted) return;
      setState(() {
        if (failure.statusCode == 401 || failure.statusCode == 403) {
          _refreshAfterReconnect = false;
          _profile = null;
        }
        _error = failure.message;
      });
    } finally {
      if (mounted) {
        final retry = _refreshAfterReconnect && _online.value == true;
        _refreshAfterReconnect = false;
        setState(() => _loading = false);
        if (retry) unawaited(_refresh());
      }
    }
  }

  Future<void> _signOut() async {
    final approved = await confirmAccountAction(
      context,
      title: _accountText(context, 'Sign out?'),
      message: _accountText(
        context,
        'Sync your work before signing out. Signing out removes unsynced work and drafts from this device.',
      ),
      action: _accountText(context, 'Sign out'),
    );
    if (!approved || !mounted || _signingOut) return;
    setState(() => _signingOut = true);
    try {
      await widget.onSignOut();
    } on OperationsException catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    final name = profile?.displayName.trim() ?? '';
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return _AccountScaffold(
      title: _accountText(context, 'My profile'),
      child: RefreshIndicator.adaptive(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(4, 12, 4, 24),
              child: Row(
                children: [
                  ExcludeSemantics(
                    child: CircleAvatar(
                      radius: 28,
                      backgroundColor: colors.surfaceContainerHighest,
                      foregroundColor: colors.onSurface,
                      child: name.isEmpty
                          ? const Icon(Icons.person_outline)
                          : Text(
                              _initials(name),
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: colors.onSurface,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name.isEmpty
                              ? _accountText(
                                  context,
                                  _loading
                                      ? 'Loading profile…'
                                      : 'Profile unavailable',
                                )
                              : name,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (profile != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            profile.email,
                            textDirection: TextDirection.ltr,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (_loading) ...[
                    const SizedBox(width: 12),
                    const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                    ),
                  ],
                ],
              ),
            ),
            ValueListenableBuilder(
              valueListenable: _online,
              builder: (context, online, _) => Column(
                children: [
                  if (_error case final error?)
                    _AccountNotice(
                      message: profile == null
                          ? error
                          : '${_accountText(context, 'Showing the saved profile.')} $error',
                      retry: online == false || _loading ? null : _refresh,
                    ),
                  if (online == false)
                    _AccountNotice(
                      icon: Icons.cloud_off_outlined,
                      message: _accountText(
                        context,
                        'Connect to refresh your profile.',
                      ),
                    ),
                ],
              ),
            ),
            _SettingsGroup(
              heading: _accountText(context, 'Operations'),
              children: [
                _AccountLink(
                  icon: Icons.sync,
                  title: Text(_accountText(context, 'Sync Hub')),
                  subtitle: Text(
                    _accountText(context, 'Saved work and data updates'),
                  ),
                  onTap: widget.onSync,
                ),
                _AccountLink(
                  icon: Icons.notifications_outlined,
                  title: Text(_accountText(context, 'Notification settings')),
                  onTap: () => _accountRoute(
                    context,
                    _NotificationSettingsScreen(
                      repository: _repository,
                      online: _online,
                    ),
                  ),
                ),
              ],
            ),
            _SettingsGroup(
              heading: _accountText(context, 'Appearance'),
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: _AppearancePicker(
                    mode: _themeMode,
                    onChange: (mode) {
                      setState(() => _themeMode = mode);
                      widget.onThemeChanged(mode);
                    },
                  ),
                ),
              ],
            ),
            _SettingsGroup(
              heading: _accountText(context, 'Security'),
              children: [
                _AccountLink(
                  icon: Icons.lock_outline,
                  title: Text(_accountText(context, 'Manage password')),
                  onTap: () => _accountRoute(
                    context,
                    _PasswordScreen(
                      repository: _repository,
                      onPasswordChanged: widget.onPasswordChanged,
                      online: _online,
                    ),
                  ),
                ),
                _AccountLink(
                  icon: Icons.logout,
                  destructive: true,
                  onTap: _signingOut ? null : _signOut,
                  title: Text(
                    _accountText(
                      context,
                      _signingOut ? 'Signing out…' : 'Sign out',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AppearancePicker extends StatelessWidget {
  const _AppearancePicker({required this.mode, required this.onChange});

  final ThemeMode mode;
  final ValueChanged<ThemeMode> onChange;

  static const labels = {
    ThemeMode.system: 'System',
    ThemeMode.light: 'Light',
    ThemeMode.dark: 'Dark',
  };

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.textScalerOf(context).scale(14) > 19) {
      return RadioGroup<ThemeMode>(
        groupValue: mode,
        onChanged: (selection) {
          if (selection != null) onChange(selection);
        },
        child: Column(
          children: [
            for (final option in labels.entries)
              RadioListTile.adaptive(
                title: Text(_accountText(context, option.value)),
                value: option.key,
              ),
          ],
        ),
      );
    }
    if (Theme.of(context).platform == TargetPlatform.iOS) {
      return CupertinoSlidingSegmentedControl<ThemeMode>(
        groupValue: mode,
        onValueChanged: (selection) {
          if (selection != null) onChange(selection);
        },
        children: {
          for (final option in labels.entries)
            option.key: SizedBox(
              height: 44,
              child: Center(child: Text(_accountText(context, option.value))),
            ),
        },
      );
    }
    return SegmentedButton<ThemeMode>(
      showSelectedIcon: false,
      segments: [
        for (final option in labels.entries)
          ButtonSegment(
            value: option.key,
            label: Text(_accountText(context, option.value)),
          ),
      ],
      selected: {mode},
      onSelectionChanged: (selection) => onChange(selection.single),
    );
  }
}

class _PasswordScreen extends StatefulWidget {
  const _PasswordScreen({
    required this.repository,
    required this.onPasswordChanged,
    required this.online,
  });

  final AccountRepository repository;
  final Future<void> Function() onPasswordChanged;
  final ValueListenable<bool?> online;

  @override
  State<_PasswordScreen> createState() => _PasswordScreenState();
}

class _PasswordScreenState extends State<_PasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _replacement = TextEditingController();
  final _confirm = TextEditingController();
  bool _saving = false;
  bool _changed = false;
  String? _error;
  String? _currentError;

  @override
  void dispose() {
    _current.dispose();
    _replacement.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || (!_changed && widget.online.value == false)) return;
    FocusScope.of(context).unfocus();
    if (!_changed && !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _currentError = null;
      _error = null;
    });
    try {
      if (!_changed) {
        await widget.repository.changePassword(
          _current.text,
          _replacement.text,
        );
        _changed = true;
        if (mounted) {
          _current.clear();
          _replacement.clear();
          _confirm.clear();
        }
      }
      await widget.onPasswordChanged();
    } on OperationsException catch (failure) {
      if (!mounted) return;
      setState(() {
        if (failure.code == 'Identity.Auth.WrongPassword') {
          _currentError = 'Current password is incorrect.';
        } else {
          _error = failure.message;
        }
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => _AccountScaffold(
    title: _accountText(context, 'Manage password'),
    child: AutofillGroup(
      onDisposeAction: AutofillContextAction.cancel,
      child: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            if (!_changed) ...[
              _AccountNotice(
                icon: Icons.info_outline,
                message: _accountText(
                  context,
                  'Changing your password signs out all sessions. Work saved on this device stays available after you sign in again.',
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (_changed)
              Text(
                _accountText(
                  context,
                  'Password changed. Sign in again to continue.',
                ),
              )
            else ...[
              _PasswordField(
                controller: _current,
                label: 'Current password',
                autofillHint: AutofillHints.password,
                enabled: !_saving,
                serverError: _currentError,
                validator: (value) => value == null || value.isEmpty
                    ? 'Enter your current password.'
                    : null,
                onChanged: (_) {
                  if (_currentError != null) {
                    setState(() => _currentError = null);
                  }
                },
              ),
              const SizedBox(height: 16),
              _PasswordField(
                controller: _replacement,
                label: 'New password',
                autofillHint: AutofillHints.newPassword,
                enabled: !_saving,
                validator: replacementPasswordError,
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 12, end: 12),
                child: Text(
                  _accountText(
                    context,
                    'Use 8–128 characters with uppercase, lowercase, a number and a symbol.',
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _PasswordField(
                controller: _confirm,
                label: 'Confirm new password',
                enabled: !_saving,
                validator: (value) =>
                    value == null || value.isEmpty || value != _replacement.text
                    ? 'The new passwords must match.'
                    : null,
                onSubmit: (_) => _submit(),
              ),
            ],
            if (_error case final error?) _AccountNotice(message: error),
            const SizedBox(height: 20),
            ValueListenableBuilder(
              valueListenable: widget.online,
              builder: (context, online, _) {
                final offline = online == false && !_changed;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (offline)
                      _AccountNotice(
                        icon: Icons.cloud_off_outlined,
                        message: _accountText(
                          context,
                          'Connect to update your password.',
                        ),
                      ),
                    FilledButton(
                      onPressed: _saving || offline ? null : _submit,
                      child: Text(
                        _accountText(
                          context,
                          _saving
                              ? 'Saving…'
                              : _changed
                              ? 'Continue to sign-in'
                              : 'Change password',
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    ),
  );
}

String? replacementPasswordError(String? password) {
  if (password == null || password.isEmpty) return 'Enter a new password.';
  if (password.length < 8 ||
      password.length > 128 ||
      !RegExp(r'\p{Lu}', unicode: true).hasMatch(password) ||
      !RegExp(r'\p{Ll}', unicode: true).hasMatch(password) ||
      !RegExp(r'\p{Nd}', unicode: true).hasMatch(password) ||
      !RegExp(r'[^\p{L}\p{Nd}]', unicode: true).hasMatch(password)) {
    return 'Your new password does not meet the requirements.';
  }
  return null;
}

class _PasswordField extends StatefulWidget {
  const _PasswordField({
    required this.controller,
    required this.label,
    required this.enabled,
    required this.validator,
    this.autofillHint,
    this.onChanged,
    this.onSubmit,
    this.serverError,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled;
  final FormFieldValidator<String> validator;
  final String? autofillHint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmit;
  final String? serverError;

  @override
  State<_PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<_PasswordField> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) {
    final label = _accountText(context, widget.label);
    final wrapLabel = MediaQuery.textScalerOf(context).scale(16) >= 24;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wrapLabel) ...[
          ExcludeSemantics(
            child: Text(label, style: Theme.of(context).textTheme.titleSmall),
          ),
          const SizedBox(height: 6),
        ],
        Semantics(
          label: wrapLabel ? label : null,
          child: TextFormField(
            controller: widget.controller,
            enabled: widget.enabled,
            obscureText: !_visible,
            autocorrect: false,
            smartDashesType: SmartDashesType.disabled,
            smartQuotesType: SmartQuotesType.disabled,
            enableSuggestions: false,
            autofillHints: [?widget.autofillHint],
            textInputAction: widget.onSubmit == null
                ? TextInputAction.next
                : TextInputAction.done,
            validator: (value) {
              final message = widget.validator(value);
              return message == null ? null : _accountText(context, message);
            },
            onChanged: widget.onChanged,
            onFieldSubmitted: widget.onSubmit,
            forceErrorText: widget.serverError == null
                ? null
                : _accountText(context, widget.serverError!),
            decoration: InputDecoration(
              labelText: wrapLabel ? null : label,
              errorMaxLines: 3,
              suffixIcon: IconButton(
                icon: Icon(
                  _visible
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
                onPressed: () => setState(() => _visible = !_visible),
                tooltip: _accountText(
                  context,
                  _visible ? 'Hide password' : 'Show password',
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _NotificationSettingsScreen extends StatefulWidget {
  const _NotificationSettingsScreen({required this.repository, this.online});

  final AccountRepository repository;
  final ValueListenable<bool?>? online;

  @override
  State<_NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState
    extends State<_NotificationSettingsScreen> {
  static const _deviceSettings = MethodChannel('nags.operations/settings');
  late final _deviceOnline = widget.online == null
      ? ValueNotifier<bool?>(null)
      : null;
  late final _online = widget.online ?? _deviceOnline!;
  StreamSubscription<List<ConnectivityResult>>? _connection;

  NotificationPreferences? _preferences;
  bool? _email;
  bool _preferencesAvailable = false;
  bool _emailAvailable = false;
  bool _loadingPreferences = false;
  bool _loadingEmail = false;
  NotificationPreference? _saving;
  bool _savingEmail = false;
  String? _error;
  String? _emailError;
  String? _permission;
  int _permissionCheck = 0;
  bool _changingDevicePermission = false;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    _online.addListener(_connectionChanged);
    if (_deviceOnline case final online?) {
      final connectivity = Connectivity();
      void update(List<ConnectivityResult> results) {
        if (mounted) online.value = !results.contains(ConnectivityResult.none);
      }

      _connection = connectivity.onConnectivityChanged.listen(
        update,
        onError: (Object _) {},
      );
      unawaited(
        connectivity.checkConnectivity().then(update, onError: (Object _) {}),
      );
    }
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _online.removeListener(_connectionChanged);
    unawaited(_connection?.cancel());
    _deviceOnline?.dispose();
    _lifecycle?.dispose();
    super.dispose();
  }

  void _connectionChanged() {
    if (!mounted) return;
    setState(() {});
    if (_online.value != false) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    await Future.wait([
      _refreshPreferences(),
      _refreshEmail(),
      _refreshPermission(),
    ]);
  }

  Future<void> _refreshPreferences() async {
    if (!mounted || _loadingPreferences || _saving != null) return;
    setState(() {
      _loadingPreferences = true;
      _error = null;
    });
    try {
      final cached = await widget.repository.cachedPreferences();
      if (!mounted) return;
      if (cached != null) setState(() => _preferences ??= cached);
      if (_online.value == false) return;
      final preferences = await widget.repository.refreshPreferences();
      if (mounted) {
        setState(() {
          _preferences = preferences;
          _preferencesAvailable = true;
        });
      }
    } on OperationsException catch (failure) {
      if (mounted) {
        setState(() {
          if (failure.statusCode == 401 || failure.statusCode == 403) {
            _preferences = null;
          }
          _preferencesAvailable = false;
          _error = failure.message;
        });
      }
    } finally {
      if (mounted) setState(() => _loadingPreferences = false);
    }
  }

  Future<void> _refreshEmail() async {
    if (!mounted || _loadingEmail || _savingEmail) return;
    setState(() {
      _loadingEmail = true;
      _emailError = null;
    });
    try {
      final cached = await widget.repository.cachedWorkOrderEmail();
      if (!mounted) return;
      if (cached != null) setState(() => _email ??= cached);
      if (_online.value == false) return;
      final profile = await widget.repository.refreshProfile();
      if (mounted) {
        setState(() {
          _email = profile.receiveWorkOrderSubmissionEmails;
          _emailAvailable = true;
        });
      }
    } on OperationsException catch (failure) {
      if (mounted) {
        setState(() {
          if (failure.statusCode == 401 || failure.statusCode == 403) {
            _email = null;
          }
          _emailAvailable = false;
          _emailError = failure.message;
        });
      }
    } finally {
      if (mounted) setState(() => _loadingEmail = false);
    }
  }

  Future<void> _update(NotificationPreference preference, bool enabled) async {
    if (_loadingPreferences ||
        _saving != null ||
        !_preferencesAvailable ||
        _online.value == false) {
      return;
    }
    setState(() {
      _saving = preference;
      _error = null;
    });
    try {
      final values = await widget.repository.updatePreference(
        preference,
        enabled,
      );
      if (mounted) setState(() => _preferences = values);
    } on OperationsException catch (failure) {
      if (mounted) {
        setState(() {
          if (failure.statusCode == null) _preferencesAvailable = false;
          _error = failure.message;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  Future<void> _updateEmail(bool enabled) async {
    if (_loadingEmail ||
        _savingEmail ||
        !_emailAvailable ||
        _online.value == false) {
      return;
    }
    setState(() {
      _savingEmail = true;
      _emailError = null;
    });
    try {
      await widget.repository.updateWorkOrderEmail(enabled);
      if (mounted) setState(() => _email = enabled);
    } on OperationsException catch (failure) {
      if (mounted) {
        setState(() {
          if (failure.statusCode == null) _emailAvailable = false;
          _emailError = failure.message;
        });
      }
    } finally {
      if (mounted) setState(() => _savingEmail = false);
    }
  }

  Future<void> _openSystemSettings() async {
    if (_changingDevicePermission) return;
    setState(() => _changingDevicePermission = true);
    var opened = false;
    try {
      if (_permission == 'prompt') {
        await _deviceSettings.invokeMethod<bool>(
          'requestNotificationPermission',
        );
        await _refreshPermission();
        return;
      }
      opened =
          await _deviceSettings.invokeMethod<bool>(
            'openNotificationSettings',
          ) ??
          false;
    } on PlatformException {
      // System settings may be unavailable on managed devices.
    } on MissingPluginException {
      // Preview and widget-test hosts have no notification settings activity.
    } finally {
      if (mounted) setState(() => _changingDevicePermission = false);
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _accountText(context, 'Could not open device settings.'),
          ),
        ),
      );
    }
  }

  Future<void> _refreshPermission() async {
    if (!mounted) return;
    final check = ++_permissionCheck;
    String? permission;
    try {
      permission = await _deviceSettings.invokeMethod<String>(
        'notificationPermission',
      );
    } on PlatformException {
      // Managed devices can restrict the system endpoint.
    } on MissingPluginException {
      // Preview and widget-test hosts have no notification settings activity.
    }
    if (mounted && check == _permissionCheck) {
      setState(() => _permission = permission);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preferences = _preferences;
    final online = _online.value != false;
    return _AccountScaffold(
      title: _accountText(context, 'Notification settings'),
      child: RefreshIndicator.adaptive(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            if (_loadingPreferences || _loadingEmail)
              LinearProgressIndicator(
                semanticsLabel: _accountText(context, 'Loading preferences…'),
              ),
            if (!online)
              _AccountNotice(
                icon: Icons.cloud_off_outlined,
                message: _accountText(
                  context,
                  'Connect to change your account preferences.',
                ),
              ),
            if (_error case final error?)
              _AccountNotice(
                message: error,
                retry: online && !_loadingPreferences && _saving == null
                    ? _refreshPreferences
                    : null,
              ),
            if (preferences != null) ...[
              _SettingsGroup(
                heading: _accountText(context, 'In-app alerts'),
                children: [
                  _preferenceTile(
                    context,
                    preferences,
                    NotificationPreference.enabled,
                    online,
                    icon: Icons.notifications_active_outlined,
                    summary:
                        'Changes apply to new alerts across your account. '
                        'Existing messages stay in your inbox.',
                  ),
                ],
              ),
              _SettingsGroup(
                heading: _accountText(context, 'Flight activity'),
                children: [
                  for (final key in const [
                    NotificationPreference.flightAssignments,
                    NotificationPreference.flightInvitations,
                    NotificationPreference.scheduleChanges,
                    NotificationPreference.colleagueEdits,
                    NotificationPreference.flightReminders,
                  ])
                    _preferenceTile(context, preferences, key, online),
                ],
              ),
              _SettingsGroup(
                heading: _accountText(context, 'Shared flights'),
                children: [
                  for (final key in const [
                    NotificationPreference.directShares,
                    NotificationPreference.stationShares,
                  ])
                    _preferenceTile(context, preferences, key, online),
                ],
              ),
              _SettingsGroup(
                heading: _accountText(context, 'Saved work'),
                children: [
                  _preferenceTile(
                    context,
                    preferences,
                    NotificationPreference.syncIssues,
                    online,
                  ),
                ],
              ),
            ],
            if (_email case final email?)
              _SettingsGroup(
                heading: _accountText(context, 'Email'),
                children: [
                  SwitchListTile.adaptive(
                    title: Text(_accountText(context, 'Work order emails')),
                    subtitle: Text(
                      _accountText(
                        context,
                        'Email me the PDF after my submissions and updates sync.',
                      ),
                    ),
                    value: email,
                    secondary: _savingEmail ? const _Saving() : null,
                    onChanged:
                        online &&
                            !_loadingEmail &&
                            !_savingEmail &&
                            _emailAvailable
                        ? _updateEmail
                        : null,
                  ),
                ],
              ),
            if (_emailError case final error?)
              _AccountNotice(
                message: error,
                retry: online && !_loadingEmail && !_savingEmail
                    ? _refreshEmail
                    : null,
              ),
            _SettingsGroup(
              heading: _accountText(context, 'This device'),
              children: [
                _AccountLink(
                  icon: Icons.settings_outlined,
                  title: Text(
                    _accountText(context, 'Device notification settings'),
                  ),
                  subtitle: switch (_permission) {
                    'allowed' => Text(
                      _accountText(context, 'Device alerts allowed'),
                    ),
                    'blocked' => Text(
                      _accountText(context, 'Device alerts blocked'),
                    ),
                    'prompt' => Text(
                      _accountText(context, 'Allow device alerts'),
                    ),
                    _ => null,
                  },
                  onTap: _changingDevicePermission ? null : _openSystemSettings,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _preferenceTile(
    BuildContext context,
    NotificationPreferences values,
    NotificationPreference key,
    bool online, {
    IconData? icon,
    String? summary,
  }) {
    final master = key == NotificationPreference.enabled;
    final canChange =
        online &&
        !_loadingPreferences &&
        _saving == null &&
        _preferencesAvailable &&
        (master || values[NotificationPreference.enabled]);
    return SwitchListTile.adaptive(
      title: Text(_accountText(context, _preferenceLabel(key))),
      subtitle: summary == null ? null : Text(_accountText(context, summary)),
      value: values[key],
      secondary: _saving == key
          ? const _Saving()
          : icon == null
          ? null
          : Icon(icon),
      onChanged: canChange ? (enabled) => _update(key, enabled) : null,
    );
  }

  String _preferenceLabel(NotificationPreference key) => switch (key) {
    NotificationPreference.enabled => 'Allow notifications',
    NotificationPreference.flightAssignments => 'Flight assignments',
    NotificationPreference.flightInvitations => 'Flight invitations',
    NotificationPreference.scheduleChanges => 'Schedule changes',
    NotificationPreference.colleagueEdits => 'Colleague updates',
    NotificationPreference.flightReminders => 'Flight reminders',
    NotificationPreference.directShares => 'Flights shared with me',
    NotificationPreference.stationShares => 'Flights shared with my station',
    NotificationPreference.syncIssues => 'Sync issues',
  };
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.children, this.heading});

  final List<Widget> children;
  final String? heading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (heading case final label?)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(4, 22, 4, 7),
            child: Semantics(
              header: true,
              child: Text(
                label,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        Material(
          color: theme.colorScheme.surfaceContainerLowest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var index = 0; index < children.length; index++) ...[
                if (index != 0)
                  const Divider(height: 1, indent: 16, endIndent: 16),
                children[index],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _AccountLink extends StatelessWidget {
  const _AccountLink({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.destructive = false,
  });

  final IconData icon;
  final Widget title;
  final Widget? subtitle;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListTile(
      minTileHeight: 58,
      leading: Icon(
        icon,
        color: destructive ? colors.error : colors.onSurfaceVariant,
      ),
      title: title,
      titleTextStyle: theme.textTheme.bodyLarge?.copyWith(
        color: destructive ? colors.error : colors.onSurface,
        fontWeight: FontWeight.w600,
      ),
      subtitle: subtitle,
      trailing: destructive
          ? null
          : Icon(
              Directionality.of(context) == TextDirection.rtl
                  ? Icons.chevron_left
                  : Icons.chevron_right,
              color: colors.onSurfaceVariant,
              size: 20,
            ),
      onTap: onTap,
    );
  }
}

class _Saving extends StatelessWidget {
  const _Saving();

  @override
  Widget build(BuildContext context) => const SizedBox.square(
    dimension: 18,
    child: CircularProgressIndicator.adaptive(strokeWidth: 2),
  );
}

class _AccountScaffold extends StatelessWidget {
  const _AccountScaffold({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    return Scaffold(
      appBar: ios
          ? CupertinoNavigationBar(
              middle: Text(title),
              transitionBetweenRoutes: false,
            )
          : AppBar(title: Text(title)),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _AccountNotice extends StatelessWidget {
  const _AccountNotice({required this.message, this.retry, this.icon});

  final String message;
  final VoidCallback? retry;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isError = icon == null;
    final foreground = isError
        ? colors.onErrorContainer
        : colors.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Semantics(
        liveRegion: isError,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isError ? colors.errorContainer : colors.surfaceContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                Icon(icon ?? Icons.error_outline, color: foreground, size: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        message,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: foreground,
                        ),
                      ),
                      if (retry != null)
                        TextButton(
                          onPressed: retry,
                          child: Text(_accountText(context, 'Try again')),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<bool> confirmAccountAction(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async {
  final ios = Theme.of(context).platform == TargetPlatform.iOS;
  final approved = await showAdaptiveDialog<bool>(
    context: context,
    builder: (context) {
      if (ios) {
        return CupertinoAlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(context, false),
              child: Text(_accountText(context, 'Cancel')),
            ),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        );
      }
      return AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_accountText(context, 'Cancel')),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      );
    },
  );
  return approved ?? false;
}

void _accountRoute(BuildContext context, Widget screen) {
  final ios = Theme.of(context).platform == TargetPlatform.iOS;
  Navigator.of(context).push(
    ios
        ? CupertinoPageRoute<void>(builder: (_) => screen)
        : MaterialPageRoute<void>(builder: (_) => screen),
  );
}

void openNotificationSettings(
  BuildContext context,
  OperationsApi api, {
  AccountRepository? repository,
}) {
  _accountRoute(
    context,
    _NotificationSettingsScreen(
      repository: repository ?? AccountRepository(api),
    ),
  );
}

String _initials(String value) => value
    .split(RegExp(r'\s+'))
    .take(2)
    .map((word) => word.characters.first.toUpperCase())
    .join();

String _accountText(BuildContext context, String text) {
  if (Localizations.localeOf(context).languageCode != 'ar') return text;
  return _arabicAccountStrings[text] ?? text;
}

const _arabicAccountStrings = <String, String>{
  'My profile': 'ملفي الشخصي',
  'Loading profile…': 'جارٍ تحميل الملف الشخصي…',
  'Profile unavailable': 'الملف الشخصي غير متاح',
  'Showing the saved profile.': 'يتم عرض الملف الشخصي المحفوظ.',
  'Connect to refresh your profile.': 'اتصل بالإنترنت لتحديث ملفك الشخصي.',
  'Operations': 'العمليات',
  'Security': 'الأمان',
  'Sync Hub': 'مركز المزامنة',
  'Saved work and data updates': 'العمل المحفوظ وتحديثات البيانات',
  'Manage password': 'إدارة كلمة المرور',
  'Notification settings': 'إعدادات الإشعارات',
  'Appearance': 'المظهر',
  'System': 'حسب النظام',
  'Light': 'فاتح',
  'Dark': 'داكن',
  'Sign out?': 'هل تريد تسجيل الخروج؟',
  'Sync your work before signing out. Signing out removes unsynced work and drafts from this device.': 'زامن عملك قبل تسجيل الخروج. يؤدي تسجيل الخروج إلى حذف العمل غير المتزامن والمسودات من هذا الجهاز.',
  'Sign out': 'تسجيل الخروج',
  'Signing out…': 'جارٍ تسجيل الخروج…',
  'Changing your password signs out all sessions. Work saved on this device stays available after you sign in again.': 'يؤدي تحديث كلمة المرور إلى تسجيل الخروج من جميع الجلسات. يمكنك الوصول إلى العمل المحفوظ على هذا الجهاز بعد تسجيل الدخول مجددًا.',
  'Password changed. Sign in again to continue.':
      'تم تحديث كلمة المرور. سجّل الدخول مجددًا للمتابعة.',
  'Current password': 'كلمة المرور الحالية',
  'New password': 'كلمة المرور الجديدة',
  'Confirm new password': 'تأكيد كلمة المرور الجديدة',
  'Enter your current password.': 'أدخل كلمة المرور الحالية.',
  'Current password is incorrect.': 'كلمة المرور الحالية غير صحيحة.',
  'Enter a new password.': 'أدخل كلمة مرور جديدة.',
  'Use 8–128 characters with uppercase, lowercase, a number and a symbol.':
      'استخدم من 8 إلى 128 حرفًا، مع حرف كبير وحرف صغير ورقم ورمز.',
  'The new passwords must match.': 'يجب أن تتطابق كلمتا المرور الجديدتان.',
  'Your new password does not meet the requirements.':
      'كلمة المرور الجديدة لا تستوفي المتطلبات.',
  'Change password': 'تحديث كلمة المرور',
  'Continue to sign-in': 'المتابعة إلى تسجيل الدخول',
  'Show password': 'إظهار كلمة المرور',
  'Hide password': 'إخفاء كلمة المرور',
  'Saving…': 'جارٍ الحفظ…',
  'Connect to update your password.': 'اتصل بالإنترنت لتحديث كلمة المرور.',
  'Connect to change your account preferences.':
      'اتصل بالإنترنت لتغيير تفضيلات حسابك.',
  'Loading preferences…': 'جارٍ تحميل التفضيلات…',
  'In-app alerts': 'تنبيهات التطبيق',
  'Allow notifications': 'السماح بالإشعارات',
  'Changes apply to new alerts across your account. Existing messages stay in your inbox.': 'تنطبق التغييرات على التنبيهات الجديدة في حسابك. تبقى الرسائل السابقة في صندوق الوارد.',
  'Flight activity': 'نشاط الرحلات',
  'Shared flights': 'الرحلات المُشاركة',
  'Saved work': 'العمل المحفوظ',
  'This device': 'هذا الجهاز',
  'Flight assignments': 'التكليف بالرحلات',
  'Flight invitations': 'دعوات الرحلات',
  'Schedule changes': 'تعديلات الجدول',
  'Colleague updates': 'تعديلات الآخرين على إدخالاتي',
  'Flight reminders': 'تذكيرات الرحلات',
  'Flights shared with me': 'الرحلات المُشاركة معي مباشرة',
  'Flights shared with my station': 'الرحلات المُشاركة مع محطتي',
  'Sync issues': 'مشكلات المزامنة',
  'Device notification settings': 'إعدادات إشعارات الجهاز',
  'Device alerts allowed': 'تنبيهات الجهاز مسموحة',
  'Device alerts blocked': 'تنبيهات الجهاز محظورة',
  'Allow device alerts': 'السماح بتنبيهات الجهاز',
  'Email': 'البريد الإلكتروني',
  'Work order emails': 'إرسال أوامر العمل إلى بريدي الإلكتروني',
  'Email me the PDF after my submissions and updates sync.': 'استلم أحدث نسخة PDF من أمر العمل بعد مزامنة أعمال الرحلات التي ترسلها أو تحدّثها.',
  'Could not open device settings.': 'تعذّر فتح إعدادات الجهاز.',
  'Try again': 'حاول مجددًا',
  'Cancel': 'إلغاء',
};
