import 'operations_api.dart';
import 'session.dart';

class IdentityProfile {
  const IdentityProfile({
    required this.id,
    required this.displayName,
    required this.email,
    required this.userType,
    required this.permissions,
    this.canViewFlights,
    this.externalReferenceId,
    required this.receiveWorkOrderSubmissionEmails,
  });

  factory IdentityProfile.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final displayName = json['displayName'];
    final email = json['email'];
    final userType = json['userType'];
    final permissions = json['permissions'];
    final employeeId = json['externalReferenceId'];
    if (id is! String ||
        displayName is! String ||
        email is! String ||
        userType is! String ||
        (permissions != null && permissions is! List) ||
        (employeeId != null && employeeId is! String)) {
      throw const OperationsException('The account profile could not be read.');
    }
    return IdentityProfile(
      id: id,
      displayName: displayName,
      email: email,
      userType: userType,
      permissions: List.unmodifiable(
        (permissions as List? ?? const []).whereType<String>(),
      ),
      canViewFlights:
          permissions is List &&
              permissions.every((value) => value is String && value.isNotEmpty)
          ? permissions.contains('operations.flights.view')
          : null,
      externalReferenceId: employeeId as String?,
      receiveWorkOrderSubmissionEmails:
          json['receiveWorkOrderSubmissionEmails'] == true,
    );
  }

  final String id;
  final String displayName;
  final String email;
  final String userType;
  final List<String> permissions;
  final bool? canViewFlights;
  final String? externalReferenceId;
  final bool receiveWorkOrderSubmissionEmails;
}

class AccountRepository {
  AccountRepository(this.api, {this.onProfileChanged});

  final OperationsApi api;
  final Future<void> Function(IdentityProfile?)? onProfileChanged;
  Future<IdentityProfile>? _activeProfileRefresh;

  static const _profile = '/api/v1/identity/me';
  static const _preferences = '/api/v1/notifications/me/preferences';
  static const _email = 'identity.work-order-email';

  Future<IdentityProfile?> cachedProfile() async {
    final cached = (await api.cached(_profile))?.value;
    if (cached == null) return null;
    try {
      return _profileFrom(cached);
    } on OperationsException {
      return null;
    }
  }

  Future<IdentityProfile> refreshProfile() => _activeProfileRefresh ??=
      _refreshProfile().whenComplete(() => _activeProfileRefresh = null);

  Future<IdentityProfile> _refreshProfile() async {
    try {
      if (onProfileChanged != null) {
        final cached = await cachedProfile();
        if (cached?.canViewFlights == false) await onProfileChanged!(cached);
      }
      final response = await api.request('GET', _profile);
      final profile = _profileFrom(response);
      await onProfileChanged?.call(profile);
      await api.cache(_profile, response);
      await api.cache(_email, profile.receiveWorkOrderSubmissionEmails);
      return profile;
    } on OperationsException catch (failure) {
      if (api.isActive &&
          (failure.statusCode == 401 || failure.statusCode == 403)) {
        await onProfileChanged?.call(null);
        await api.removeCached(_profile);
        await api.removeCached(_email);
      }
      rethrow;
    }
  }

  IdentityProfile _profileFrom(Object? response) {
    if (response is! Map<String, dynamic>) {
      throw const OperationsException('The account profile could not be read.');
    }
    final profile = IdentityProfile.fromJson(response);
    if (profile.id.toLowerCase() != api.subject.toLowerCase()) {
      throw const OperationsException(
        'The account profile could not be verified.',
      );
    }
    return profile;
  }

  Future<bool?> cachedWorkOrderEmail() async {
    final cached = (await api.cached(_email))?.value;
    return cached is bool ? cached : null;
  }

  Future<void> updateWorkOrderEmail(bool enabled) async {
    await api.request(
      'PUT',
      '$_profile/work-order-email-preference',
      body: {'enabled': enabled},
    );
    await api.cache(_email, enabled);
  }

  Future<void> changePassword(String current, String replacement) async {
    await api.request(
      'POST',
      '/api/v1/identity/auth/change-password',
      body: {'currentPassword': current, 'newPassword': replacement},
    );
  }

  Future<NotificationPreferences?> cachedPreferences() async {
    final cached = (await api.cached(_preferences))?.value;
    if (cached is! Map<String, dynamic>) return null;
    try {
      return NotificationPreferences.fromJson(cached);
    } on OperationsException {
      return null;
    }
  }

  Future<NotificationPreferences> refreshPreferences() =>
      _fetchPreferences('GET');

  Future<NotificationPreferences> updatePreference(
    NotificationPreference key,
    bool enabled,
  ) => _fetchPreferences('PATCH', body: {'key': key.name, 'enabled': enabled});

  Future<NotificationPreferences> _fetchPreferences(
    String method, {
    Object? body,
  }) async {
    try {
      final response = await api.request(method, _preferences, body: body);
      if (response is! Map<String, dynamic>) {
        throw const OperationsException(
          'Notification settings could not be read.',
        );
      }
      final values = NotificationPreferences.fromJson(response);
      await api.cache(_preferences, response);
      return values;
    } on OperationsException catch (failure) {
      if (method == 'GET' &&
          api.isActive &&
          (failure.statusCode == 401 || failure.statusCode == 403)) {
        await api.removeCached(_preferences);
      }
      rethrow;
    }
  }
}

enum NotificationPreference {
  enabled,
  flightAssignments,
  flightInvitations,
  scheduleChanges,
  colleagueEdits,
  flightReminders,
  directShares,
  stationShares,
  syncIssues,
}

class NotificationPreferences {
  NotificationPreferences.fromJson(Map<String, dynamic> json)
    : _values = Map.unmodifiable({
        for (final preference in NotificationPreference.values)
          preference: _read(json[preference.name]),
      });

  final Map<NotificationPreference, bool> _values;

  bool operator [](NotificationPreference key) => _values[key]!;

  static bool _read(Object? value) {
    if (value == null) return true;
    if (value is bool) return value;
    throw const OperationsException('Notification settings could not be read.');
  }
}
