import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOException, WebSocket;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'api_client.dart';

enum BackgroundSessionRestore { restored, done, retry }

/// The same origin and account namespace used for the private outbox.
String operationsOwnerScope(Uri origin, String subject) => sha256
    .convert(
      utf8.encode(jsonEncode([_canonicalOrigin(origin).toString(), subject])),
    )
    .toString();

class OperationsException implements Exception {
  const OperationsException(
    this.message, {
    this.statusCode,
    this.code,
    this.fieldErrors = const {},
  });

  final String message;
  final int? statusCode;
  final String? code;
  final Map<String, List<String>> fieldErrors;

  @override
  String toString() => message;
}

/// Handles login and the stored mobile Identity session for one API origin.
class OperationsSession extends ChangeNotifier {
  OperationsSession({
    required Uri baseUrl,
    http.Client? client,
    FlutterSecureStorage? storage,
  }) : _baseUrl = _canonicalOrigin(baseUrl),
       _client = client ?? createOperationsHttpClient(baseUrl),
       _storage =
           storage ??
           const FlutterSecureStorage(
             iOptions: IOSOptions(
               accessibility: KeychainAccessibility.unlocked_this_device,
             ),
           );

  static const _auth = '/api/v1/identity/auth/mobile';
  static const _requestTimeout = Duration(seconds: 20);
  static const _logoutTimeout = Duration(seconds: 3);

  final Uri _baseUrl;
  final http.Client _client;
  final FlutterSecureStorage _storage;

  _TokenPair? _tokens;
  Future<void>? _refreshing;
  Future<void>? _restoring;
  Future<BackgroundSessionRestore>? _backgroundRestoring;
  String? _backgroundScope;
  String? _challenge;
  bool _passwordChanged = false;
  int _generation = 0;
  bool _disposed = false;
  bool _hasCredentialStorageLease = false;
  Future<void> _storageTail = Future<void>.value();

  bool get isSignedIn => _tokens != null;
  bool get needsCode => _challenge != null;
  bool get passwordChanged => _passwordChanged;
  String? get subject => _tokens?.subject;
  int get credentialGeneration => _generation;
  Uri get origin => _baseUrl;

  /// Waits for started restores and rotations and their secure-storage work.
  Future<void> get storageSettled async {
    await Future.wait([
      for (final operation in [_restoring, _backgroundRestoring, _refreshing])
        if (operation != null)
          operation.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    ]);
    await _storageTail;
  }

  // Different API environments must never resume each other's session.
  String get _storageKey => 'identity.session:${_baseUrl.toString()}';

  /// Called only after native ownership is granted for this engine's lifetime.
  void confirmCredentialStorageLease() => _hasCredentialStorageLease = true;

  Future<void> restore() async {
    if (isSignedIn || _disposed || _backgroundScope != null) return;
    final pending = _restoring;
    if (pending != null) return pending;

    final restore = _restore(_generation);
    _restoring = restore;
    try {
      await restore;
    } finally {
      _restoring = null;
    }
  }

  /// Binds a dedicated headless session to the scheduled account. A missing or
  /// different owner ends the task without changing that account's credentials.
  Future<BackgroundSessionRestore> restoreForBackground(
    String expectedScope,
  ) async {
    if (_disposed ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedScope) ||
        (_backgroundScope != null && _backgroundScope != expectedScope) ||
        (_tokens != null &&
            operationsOwnerScope(_baseUrl, _tokens!.subject) !=
                expectedScope)) {
      return BackgroundSessionRestore.done;
    }
    if (_backgroundScope == null &&
        (isSignedIn || needsCode || _restoring != null)) {
      return BackgroundSessionRestore.retry;
    }
    final pending = _backgroundRestoring;
    if (pending != null) return pending;
    _backgroundScope = expectedScope;
    final restore = _restoreForBackground(_generation);
    _backgroundRestoring = restore;
    try {
      return await restore;
    } finally {
      _backgroundRestoring = null;
    }
  }

  Future<BackgroundSessionRestore> _restoreForBackground(int generation) async {
    try {
      final tokens = await _readSavedTokens();
      if (!_isCurrent(generation) ||
          tokens == null ||
          !_matchesBackgroundOwner(tokens) ||
          !tokens.refreshExpiresAt.isAfter(DateTime.now())) {
        if (isSignedIn) _clearLocalSession(generation);
        return BackgroundSessionRestore.done;
      }
      if (tokens.accessExpiresAt.isAfter(DateTime.now())) {
        _publishTokens(tokens);
      } else {
        await _refresh(tokens, generation);
      }
      return _isCurrent(generation) && isSignedIn
          ? BackgroundSessionRestore.restored
          : BackgroundSessionRestore.done;
    } on OperationsException catch (failure) {
      return _isCurrent(generation) && _temporary(failure)
          ? BackgroundSessionRestore.retry
          : BackgroundSessionRestore.done;
    }
  }

  Future<void> _restore(int generation) async {
    final stored = await _useStorage(() => _storage.read(key: _storageKey));
    if (stored == null || !_isCurrent(generation)) return;

    late final _TokenPair tokens;
    try {
      tokens = _decodeSavedTokens(stored);
    } on FormatException {
      await _discardSavedSession(stored, generation);
      return;
    }

    final now = DateTime.now();
    if (!tokens.refreshExpiresAt.isAfter(now)) {
      await _discardSavedSession(stored, generation);
      return;
    }

    if (tokens.accessExpiresAt.isAfter(now)) {
      _publishTokens(tokens);
      return;
    }

    try {
      await _refresh(tokens, generation);
    } on OperationsException catch (error) {
      if (!_isCurrent(generation)) return;
      if (!_temporary(error)) rethrow;
      // A temporarily unreachable server cannot issue a bearer token, but
      // the previously authenticated owner can still open private saved work.
      final saved = await _readSavedTokens();
      if (_isCurrent(generation) &&
          saved != null &&
          saved.subject == tokens.subject &&
          saved.refreshExpiresAt.isAfter(DateTime.now())) {
        _publishTokens(saved);
      }
    }
  }

  Future<void> signIn(String email, String password) async {
    final trimmedEmail = email.trim();
    if (isSignedIn || _disposed || _backgroundScope != null) return;
    if (trimmedEmail.isEmpty || password.isEmpty) {
      throw const OperationsException('Enter your email and password.');
    }

    final generation = ++_generation;
    final response = await _post('login', {
      'email': trimmedEmail,
      'password': password,
    });
    if (!_isCurrent(generation)) return;
    if (response.statusCode == 401 &&
        _hasProblemCode(response, 'Identity.Auth.LockedOut')) {
      throw const OperationsException(
        'Your account is temporarily locked. Try again later.',
        statusCode: 401,
      );
    }
    final data = _readResponse(
      response,
      unauthorizedMessage: 'The email or password is incorrect.',
    );

    if (data['mfaRequired'] == true) {
      try {
        _challenge = _requiredString(data, 'mfaToken');
      } on FormatException {
        throw const OperationsException(
          'The server sent an incomplete sign-in response.',
        );
      }
      notifyListeners();
      return;
    }

    await _saveSignIn(_parseTokens(data), generation);
  }

  Future<void> verifyCode(String code) async {
    final challenge = _challenge;
    if (challenge == null || _disposed || _backgroundScope != null) return;
    final trimmedCode = code.trim();
    if (trimmedCode.isEmpty) {
      throw const OperationsException(
        'Enter an authenticator or recovery code.',
      );
    }

    final generation = ++_generation;
    final response = await _post('login/mfa', {
      'mfaToken': challenge,
      'code': trimmedCode,
    });
    if (!_isCurrent(generation)) return;
    final data = _readResponse(
      response,
      unauthorizedMessage: 'Check the code or start sign-in again.',
    );
    await _saveSignIn(_parseTokens(data), generation);
  }

  void cancelChallenge() {
    if (_challenge == null || _disposed) return;
    ++_generation;
    _challenge = null;
    notifyListeners();
  }

  Future<void> signOut() async {
    if (_backgroundScope != null) return;
    final refreshToken = await _endSession(_generation);
    if (refreshToken != null) await _revokeBestEffort(refreshToken);
  }

  /// Remembers the successful change while account teardown is still running.
  void notePasswordChanged(int generation) {
    if (_backgroundScope == null && _isCurrent(generation)) {
      _passwordChanged = true;
    }
  }

  Future<void> requireSignInAfterPasswordChange({
    int? expectedGeneration,
  }) async {
    if (_backgroundScope != null) return;
    final generation = expectedGeneration ?? _generation;
    notePasswordChanged(generation);
    await _endSession(generation);
  }

  Future<String?> _endSession(int generation) {
    return _useStorage(() async {
      if (!_isCurrent(generation)) return null;
      final token = _tokens?.refreshToken;
      await _storage.delete(key: _storageKey);
      // Invalidate queued writes before the next storage operation can start.
      _clearLocalSession(generation);
      return token;
    });
  }

  /// Sends only to this environment and rejects late responses from an ended session.
  Future<http.Response> sendAuthorized(
    int generation,
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, String> headers = const {},
    String? body,
  }) async {
    if (!path.startsWith('/') ||
        path.startsWith('//') ||
        path.contains('?') ||
        path.contains('#') ||
        path.contains('\\')) {
      throw ArgumentError.value(path, 'path', 'Expected an absolute API path');
    }
    final uri = _baseUrl.replace(
      path: '${_baseUrl.path}$path',
      queryParameters: query,
    );
    final tokens = await _access(generation);
    final response = await _send(
      method,
      uri,
      headers: {...headers, 'Authorization': 'Bearer ${tokens.accessToken}'},
      body: body,
    );
    _assertSession(generation);
    if (response.statusCode != 401) return response;

    // If another request already rotated this token, use its result.
    if (identical(tokens, _tokens)) await _refresh(tokens, generation);
    final newTokens = await _access(generation);
    final retried = await _send(
      method,
      uri,
      headers: {...headers, 'Authorization': 'Bearer ${newTokens.accessToken}'},
      body: body,
    );
    _assertSession(generation);
    if (retried.statusCode == 401) await _commitRenewal(newTokens, generation);
    return retried;
  }

  Future<WebSocket> connectCatalogHub(int generation) =>
      _connectHub(generation, '/hubs/mobile-sync');

  Future<WebSocket> connectNotificationsHub(int generation) =>
      _connectHub(generation, '/hubs/notifications');

  Future<WebSocket> _connectHub(int generation, String path) async {
    final tokens = await _access(generation);
    final client = createOperationsIoClient(_baseUrl)
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final socket = await WebSocket.connect(
        _baseUrl
            .replace(scheme: 'wss', path: '${_baseUrl.path}$path')
            .toString(),
        headers: {'Authorization': 'Bearer ${tokens.accessToken}'},
        customClient: client,
      ).timeout(const Duration(seconds: 15));
      if (!_isCurrent(generation)) {
        await socket.close();
        _assertSession(generation);
      }
      return socket;
    } finally {
      // The upgraded socket has detached from this HTTP client.
      client.close(force: true);
    }
  }

  Future<_TokenPair> _access(int generation) async {
    _assertSession(generation);
    var tokens = _tokens!;
    if (_backgroundScope != null) {
      final stored = await _readSavedTokens();
      if (stored == null || !_matchesBackgroundOwner(stored)) {
        _clearLocalSession(generation);
      }
      _assertSession(generation);
      if (!_samePair(tokens, stored!)) _publishTokens(stored);
      tokens = _tokens!;
    }
    final now = DateTime.now();
    if (!tokens.accessExpiresAt.isAfter(now) ||
        !tokens.refreshExpiresAt.isAfter(now)) {
      await _refresh(tokens, generation);
      _assertSession(generation);
    }
    final current = _tokens!;
    if (!current.accessExpiresAt.isAfter(DateTime.now())) {
      throw const OperationsException(
        'The session is being renewed. Try again.',
      );
    }
    return current;
  }

  void _assertSession(int generation) {
    if (!_isCurrent(generation) || _tokens == null) {
      throw const OperationsException('Sign in to continue.', statusCode: 401);
    }
  }

  Future<void> _refresh(_TokenPair tokens, int generation) async {
    final pending = _refreshing;
    if (pending != null) return pending;
    final refresh = _renew(tokens, generation);
    _refreshing = refresh;
    try {
      await refresh;
    } finally {
      if (identical(_refreshing, refresh)) _refreshing = null;
    }
  }

  Future<void> _renew(_TokenPair tokens, int generation) async {
    final stored = await _readSavedTokens();
    if (!_isCurrent(generation)) return;
    if (stored == null ||
        stored.subject != tokens.subject ||
        !_matchesBackgroundOwner(stored)) {
      _clearLocalSession(generation);
      return;
    }
    final now = DateTime.now();
    if (!stored.refreshExpiresAt.isAfter(now)) {
      await _commitRenewal(stored, generation);
      return;
    }
    if (!_samePair(stored, tokens) && stored.accessExpiresAt.isAfter(now)) {
      _publishTokens(stored);
      return;
    }

    final response = await _post('refresh', {
      'refreshToken': stored.refreshToken,
    });
    if (!_isCurrent(generation)) return;
    if (!_hasCredentialStorageLease &&
        response.statusCode == 401 &&
        _hasProblemCode(response, 'Identity.Auth.RefreshTokenConsumed')) {
      // Another runtime may still be saving the replacement. With the native
      // lease held, only this session can renew and the unchanged pair is dead.
      final rotated = await _readSavedTokens();
      _adoptRenewalWinner(stored, rotated, generation);
      return;
    }
    if (response.statusCode == 400 || response.statusCode == 401) {
      await _commitRenewal(stored, generation);
      return;
    }
    final updated = _parseTokens(_readResponse(response));
    if (updated.subject != stored.subject ||
        !_matchesBackgroundOwner(updated)) {
      await _commitRenewal(stored, generation);
      return;
    }
    final receivedAt = DateTime.now();
    if (!updated.accessExpiresAt.isAfter(receivedAt) ||
        !updated.refreshExpiresAt.isAfter(receivedAt)) {
      throw const OperationsException(
        'The server sent an expired session. Check your device clock and retry.',
      );
    }
    await _commitRenewal(stored, generation, replacement: updated);
  }

  Future<void> _commitRenewal(
    _TokenPair previous,
    int generation, {
    _TokenPair? replacement,
  }) => _useStorage(() async {
    if (!_isCurrent(generation)) return;
    final saved = _trySavedTokens(await _storage.read(key: _storageKey));
    if (!_isCurrent(generation)) return;
    if (saved == null || !_samePair(saved, previous)) {
      _adoptRenewalWinner(previous, saved, generation);
      return;
    }
    if (replacement == null) {
      await _storage.delete(key: _storageKey);
      _clearLocalSession(generation);
    } else {
      await _writeTokens(replacement);
      if (_isCurrent(generation)) _publishTokens(replacement);
    }
  });

  void _adoptRenewalWinner(
    _TokenPair previous,
    _TokenPair? saved,
    int generation,
  ) {
    if (!_isCurrent(generation)) return;
    final now = DateTime.now();
    if (saved == null ||
        saved.subject != previous.subject ||
        !_matchesBackgroundOwner(saved) ||
        !saved.refreshExpiresAt.isAfter(now)) {
      _clearLocalSession(generation);
      return;
    }
    if (_samePair(saved, previous) || !saved.accessExpiresAt.isAfter(now)) {
      throw const OperationsException(
        'The session is being renewed. Try again.',
      );
    }
    _publishTokens(saved);
  }

  Future<void> _revokeBestEffort(String refreshToken) async {
    try {
      await _post('logout', {
        'refreshToken': refreshToken,
      }, timeout: _logoutTimeout);
    } on OperationsException {
      // Explicit sign-out clears credentials even if the server is unreachable.
    }
  }

  Future<void> _saveSignIn(_TokenPair tokens, int generation) {
    return _useStorage(() async {
      if (!_isCurrent(generation) || !_matchesBackgroundOwner(tokens)) return;
      await _writeTokens(tokens);
      if (_isCurrent(generation)) {
        _passwordChanged = false;
        _publishTokens(tokens);
      }
    });
  }

  Future<void> _writeTokens(_TokenPair tokens) => _storage.write(
    key: _storageKey,
    value: jsonEncode({
      ...tokens.toJson(),
      'credentialOrigin': _baseUrl.toString(),
      'credentialSubject': tokens.subject,
    }),
  );

  void _publishTokens(_TokenPair tokens) {
    _tokens = tokens;
    _challenge = null;
    notifyListeners();
  }

  void _clearLocalSession(int generation) {
    if (!_isCurrent(generation)) return;
    ++_generation;
    _tokens = null;
    _challenge = null;
    notifyListeners();
  }

  bool _matchesBackgroundOwner(_TokenPair tokens) =>
      _backgroundScope == null ||
      operationsOwnerScope(_baseUrl, tokens.subject) == _backgroundScope;

  Future<_TokenPair?> _readSavedTokens() async =>
      _trySavedTokens(await _useStorage(() => _storage.read(key: _storageKey)));

  _TokenPair? _trySavedTokens(String? stored) {
    if (stored == null) return null;
    try {
      return _decodeSavedTokens(stored);
    } on FormatException {
      return null;
    }
  }

  _TokenPair _decodeSavedTokens(String stored) {
    final data = _decodeObject(stored);
    final tokens = _TokenPair.fromJson(data);
    // Older records were written only into this exact origin-scoped key.
    if ((data.containsKey('credentialOrigin') &&
            data['credentialOrigin'] != _baseUrl.toString()) ||
        (data.containsKey('credentialSubject') &&
            data['credentialSubject'] != tokens.subject)) {
      throw const FormatException();
    }
    return tokens;
  }

  Future<void> _discardSavedSession(String expected, int generation) {
    return _useStorage(() async {
      if (!_isCurrent(generation)) return;
      final stored = await _storage.read(key: _storageKey);
      if (_isCurrent(generation) && stored == expected) {
        await _storage.delete(key: _storageKey);
      }
    });
  }

  Future<T> _useStorage<T>(Future<T> Function() operation) async {
    // A stale write must never finish after sign-out's deletion.
    final result = _storageTail.then((_) => operation());
    _storageTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );

    try {
      return await result;
    } on PlatformException {
      throw const OperationsException(
        'Secure storage is unavailable. Try again.',
      );
    } on MissingPluginException {
      throw const OperationsException(
        'Secure storage is unavailable on this device.',
      );
    }
  }

  Future<http.Response> _post(
    String endpoint,
    Map<String, String> body, {
    Duration timeout = _requestTimeout,
  }) async {
    final uri = _baseUrl.replace(path: '${_baseUrl.path}$_auth/$endpoint');
    return _send('POST', uri, body: jsonEncode(body), timeout: timeout);
  }

  Future<http.Response> _send(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    String? body,
    Duration timeout = _requestTimeout,
  }) async {
    final abort = Completer<void>();
    final request =
        http.AbortableRequest(method, uri, abortTrigger: abort.future)
          ..followRedirects = false
          ..headers['Accept'] = 'application/json'
          ..headers.addAll(headers);
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.body = body;
    }

    try {
      return await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(
            timeout,
            onTimeout: () {
              abort.complete();
              throw const OperationsException(
                'The server took too long to respond.',
              );
            },
          );
    } on http.ClientException {
      throw const OperationsException('Could not reach the Operations server.');
    } on IOException {
      throw const OperationsException('Could not reach the Operations server.');
    }
  }

  bool _isCurrent(int generation) => !_disposed && generation == _generation;

  @override
  void dispose() {
    _disposed = true;
    _client.close();
    super.dispose();
  }
}

Uri _canonicalOrigin(Uri url) {
  if (url.scheme != 'https' ||
      url.host.isEmpty ||
      url.userInfo.isNotEmpty ||
      url.hasQuery ||
      url.hasFragment) {
    throw ArgumentError('Set API_BASE_URL to the HTTPS Operations API URL.');
  }
  return url.replace(path: url.path.replaceFirst(RegExp(r'/+$'), ''));
}

bool _temporary(OperationsException failure) {
  final status = failure.statusCode;
  return status == null || status >= 500 || status == 408 || status == 429;
}

bool _samePair(_TokenPair first, _TokenPair second) =>
    first.subject == second.subject &&
    first.accessToken == second.accessToken &&
    first.refreshToken == second.refreshToken;

Map<String, dynamic> _readResponse(
  http.Response response, {
  String unauthorizedMessage = 'This request could not be authorized.',
}) {
  final status = response.statusCode;
  if (status < 200 || status >= 300) {
    final message = switch (status) {
      401 => unauthorizedMessage,
      429 => 'Too many requests. Wait a moment and try again.',
      >= 500 => 'The Operations server is temporarily unavailable.',
      _ => 'The Operations server could not complete the request.',
    };
    throw OperationsException(message, statusCode: status);
  }
  try {
    return _decodeObject(utf8.decode(response.bodyBytes));
  } on FormatException {
    throw const OperationsException(
      'The server returned an unreadable response.',
    );
  }
}

Map<String, dynamic> _decodeObject(String text) {
  final value = jsonDecode(text);
  if (value is! Map<String, dynamic>) throw const FormatException();
  return value;
}

bool _hasProblemCode(http.Response response, String code) {
  try {
    return _decodeObject(utf8.decode(response.bodyBytes))['code'] == code;
  } on FormatException {
    return false;
  }
}

String? _optionalString(Object? value) {
  return value is String && value.trim().isNotEmpty ? value : null;
}

String _requiredString(Map<String, dynamic> data, String key) {
  return _optionalString(data[key]) ?? (throw const FormatException());
}

_TokenPair _parseTokens(Map<String, dynamic> data) {
  try {
    return _TokenPair.fromJson(data);
  } on FormatException {
    throw const OperationsException(
      'The server sent an incomplete sign-in response.',
    );
  }
}

class _TokenPair {
  _TokenPair.fromJson(Map<String, dynamic> data)
    : accessToken = _requiredString(data, 'accessToken'),
      refreshToken = _requiredString(data, 'refreshToken'),
      accessExpiresAt = DateTime.parse(
        _requiredString(data, 'accessTokenExpiresAtUtc'),
      ),
      refreshExpiresAt = DateTime.parse(
        _requiredString(data, 'refreshTokenExpiresAtUtc'),
      ) {
    final segments = accessToken.split('.');
    if (segments.length != 3) throw const FormatException();
    final claims = _decodeObject(
      utf8.decode(base64Url.decode(base64Url.normalize(segments[1]))),
    );
    subject = _requiredString(claims, 'sub');
  }

  final String accessToken;
  final String refreshToken;
  final DateTime accessExpiresAt;
  final DateTime refreshExpiresAt;
  late final String subject;

  Map<String, String> toJson() => {
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'accessTokenExpiresAtUtc': accessExpiresAt.toIso8601String(),
    'refreshTokenExpiresAtUtc': refreshExpiresAt.toIso8601String(),
  };
}
