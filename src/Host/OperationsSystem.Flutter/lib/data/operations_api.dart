import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'session.dart';

class CachedResponse {
  const CachedResponse(this.value, this.savedAt);

  final Object? value;
  final DateTime savedAt;
}

/// All cached reads and queued work are scoped to the origin and the subject
/// that opened this workspace. An instance cannot be reused after sign-out.
class OperationsApi {
  OperationsApi(this.session, {this.dataDirectory})
    : subject = session.subject ?? (throw StateError('Sign-in required')),
      _generation = session.credentialGeneration;

  final OperationsSession session;
  final String subject;
  final int _generation;
  final Directory? dataDirectory;
  Future<Directory>? _accountDirectory;
  Future<void> _cacheWrites = Future<void>.value();
  bool _closing = false;
  bool _retired = false;

  String get ownerScope => operationsOwnerScope(session.origin, subject);
  Future<void> get storageSettled => _cacheWrites;

  bool get isActive =>
      !_closing &&
      !_retired &&
      session.credentialGeneration == _generation &&
      session.subject == subject;

  void setClosing(bool value) => _closing = value;

  void retire() => _retired = true;

  Future<WebSocket> connectCatalogHub() =>
      session.connectCatalogHub(_generation);

  Future<WebSocket> connectNotificationsHub() =>
      session.connectNotificationsHub(_generation);

  void requireActive() {
    if (!isActive) {
      throw const OperationsException('Sign in to continue.', statusCode: 401);
    }
  }

  Future<Object?> read(String path, {Map<String, String>? query}) =>
      request('GET', path, query: query);

  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
  }) async {
    final response = await send(
      method,
      path,
      query: query,
      body: body,
      ifMatch: ifMatch,
    );
    if (response.bodyBytes.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const OperationsException(
        'The server returned an unreadable response.',
      );
    }
  }

  Future<http.Response> send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
    Map<String, String> headers = const {},
  }) => sendEncoded(
    method,
    path,
    query: query,
    headers: headers,
    body: body == null ? null : jsonEncode(body),
    ifMatch: ifMatch,
  );

  Future<http.Response> sendEncoded(
    String method,
    String path, {
    Map<String, String>? query,
    String? body,
    String? ifMatch,
    Map<String, String> headers = const {},
  }) async {
    requireActive();
    final response = await session.sendAuthorized(
      _generation,
      method,
      path,
      query: query,
      body: body,
      headers: {...headers, 'If-Match': ?ifMatch},
    );
    requireActive();
    final status = response.statusCode;
    if ((status >= 200 && status < 300) || status == 304) return response;
    throw _problem(response);
  }

  Future<CachedResponse?> cached(String key) async {
    requireActive();
    try {
      final file = await _cacheFile(key);
      if (!await file.exists()) return null;
      final data =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      requireActive();
      return CachedResponse(
        data['value'],
        DateTime.parse(data['savedAt'] as String),
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> cache(String key, Object? value) => _mutateCache(() async {
    requireActive();
    final file = await _cacheFile(key);
    requireActive();
    await writeAtomic(
      file,
      jsonEncode({
        'savedAt': DateTime.now().toUtc().toIso8601String(),
        'value': value,
      }),
    );
  });

  Future<void> removeCached(String key) => _mutateCache(() async {
    requireActive();
    final file = await _cacheFile(key);
    if (await file.exists()) await file.delete();
  });

  Future<Object?> savedDraft(String key) async {
    requireActive();
    final file = await _draftFile(key);
    if (!await file.exists()) return null;
    final value = jsonDecode(await file.readAsString());
    requireActive();
    return value;
  }

  Future<void> saveDraft(String key, Object? value) => _mutateCache(() async {
    requireActive();
    final file = await _draftFile(key);
    requireActive();
    await writeAtomic(file, jsonEncode(value));
  });

  Future<void> removeDraft(String key) => _mutateCache(() async {
    requireActive();
    final file = await _draftFile(key);
    if (await file.exists()) await file.delete();
  });

  Future<File> _draftFile(String key) async {
    final owner = await _ownerDirectory();
    return File('${owner.path}/drafts/${privateKey(key)}.json');
  }

  /// The account holder explicitly confirmed discarding device data.
  Future<void> clearDeviceData() => _mutateCache(() async {
    if (_retired) {
      throw const OperationsException('Sign in to continue.', statusCode: 401);
    }
    final owner = await _ownerDirectory();
    if (await owner.exists()) await owner.delete(recursive: true);
  });

  Future<void> _mutateCache(Future<void> Function() operation) {
    final result = _cacheWrites.then((_) async {
      try {
        await operation();
      } on FileSystemException {
        throw const OperationsException(
          'Private device storage is unavailable.',
        );
      }
    });
    _cacheWrites = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<File> _cacheFile(String key) async {
    final owner = await _ownerDirectory();
    return File('${owner.path}/cache/${privateKey(key)}.json');
  }

  Future<Directory> queueDirectory() async {
    requireActive();
    final owner = await _ownerDirectory();
    requireActive();
    return Directory('${owner.path}/outbox');
  }

  Future<Directory> _ownerDirectory() =>
      _accountDirectory ??= _resolveDirectory();

  Future<Directory> _resolveDirectory() async {
    try {
      final path =
          dataDirectory?.path ??
          await const MethodChannel('nags.operations/storage')
              .invokeMethod<String>('privateDirectory');
      if (path == null || path.isEmpty) {
        throw const OperationsException(
          'Private device storage is unavailable.',
        );
      }
      return Directory('$path/$ownerScope');
    } on PlatformException {
      throw const OperationsException('Private device storage is unavailable.');
    } on MissingPluginException {
      throw const OperationsException('Private device storage is unavailable.');
    }
  }
}

String privateKey(String value) =>
    sha256.convert(utf8.encode(value)).toString();

Future<void> writeAtomic(File file, String content) async {
  await file.parent.create(recursive: true);
  final temporary = File('${file.path}.tmp');
  await temporary.writeAsString(content, flush: true);
  await temporary.rename(file.path);
}

OperationsException _problem(http.Response response) {
  final status = response.statusCode;
  var message = switch (status) {
    401 => 'Sign in to continue.',
    403 => 'You do not have access to this action.',
    404 => 'This item is no longer available.',
    409 || 412 => 'This item changed. Review the latest version before saving.',
    429 => 'Too many requests. Wait a moment and try again.',
    >= 500 => 'The Operations server is temporarily unavailable.',
    _ => 'The Operations server could not complete the request.',
  };
  String? code;
  final fields = <String, List<String>>{};
  try {
    final value = jsonDecode(utf8.decode(response.bodyBytes));
    if (value is Map<String, dynamic>) {
      final problemCode = value['code'];
      if (problemCode is String) code = problemCode;
      final detail = value['detail'] ?? value['title'];
      if (status >= 400 &&
          status < 500 &&
          detail is String &&
          detail.isNotEmpty) {
        message = detail;
      }
      final errors = value['errors'];
      if (errors is Map<String, dynamic>) {
        for (final entry in errors.entries) {
          if (entry.value case final List<dynamic> values) {
            fields[entry.key] = values.whereType<String>().toList();
          }
        }
      }
    }
  } on FormatException {
    // The status-specific fallback also covers gateway and non-JSON errors.
  }
  return OperationsException(
    message,
    statusCode: status,
    code: code,
    fieldErrors: fields,
  );
}
