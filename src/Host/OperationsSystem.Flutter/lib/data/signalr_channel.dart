import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

enum SignalRChannelState { disconnected, connecting, connected, reconnecting }

/// A read-only, single-method SignalR connection scoped by its authenticated owner.
class SignalRChannel extends ChangeNotifier {
  SignalRChannel({
    required this._connect,
    required this._isActive,
    required this._target,
    required this._onInvocation,
    required this._onConnect,
  });

  final Future<WebSocket> Function() _connect;
  final bool Function() _isActive;
  final String _target;
  final bool Function(Object? argument) _onInvocation;
  final VoidCallback _onConnect;
  SignalRChannelState state = SignalRChannelState.disconnected;
  DateTime? lastEvent;
  bool _enabled = false;
  int _connection = 0;
  bool _disposed = false;
  WebSocket? _socket;
  Timer? _reconnect;

  void setEnabled(bool enabled) {
    if (_enabled == enabled || _disposed) return;
    _enabled = enabled;
    final generation = ++_connection;
    if (enabled) {
      unawaited(_run(generation, 0));
    } else {
      _reconnect?.cancel();
      unawaited(_socket?.close());
      _socket = null;
      _publish(SignalRChannelState.disconnected);
    }
  }

  bool _current(int generation) =>
      _enabled && !_disposed && generation == _connection && _isActive();

  Future<void> _run(int generation, int failures) async {
    if (!_current(generation)) return;
    _publish(
      failures == 0
          ? SignalRChannelState.connecting
          : SignalRChannelState.reconnecting,
    );
    WebSocket? socket;
    Timer? heartbeat;
    const delimiter = '\u001e';
    var buffer = '';
    var ready = false;
    try {
      socket = await _connect();
      if (!_current(generation)) return;
      _socket = socket;
      socket.add('{"protocol":"json","version":1}$delimiter');
      await for (final frame in socket.timeout(const Duration(seconds: 45))) {
        if (!_current(generation)) break;
        if (frame is! String) continue;
        buffer += frame;
        if (buffer.length > 65536) break;
        final records = buffer.split(delimiter);
        buffer = records.removeLast();
        for (final record in records) {
          if (!_current(generation)) break;
          final event = jsonDecode(record);
          if (event is! Map<String, dynamic>) continue;
          if (!ready) {
            if (event.containsKey('error')) throw const FormatException();
            ready = true;
            _publish(SignalRChannelState.connected);
            _onConnect();
            heartbeat = Timer.periodic(const Duration(seconds: 15), (_) {
              if (_current(generation) &&
                  socket?.readyState == WebSocket.open) {
                socket?.add('{"type":6}$delimiter');
              }
            });
            continue;
          }
          if (event['type'] == 7) throw const FormatException();
          final arguments = event['arguments'];
          if (event['type'] == 1 &&
              event['target'] == _target &&
              arguments is List &&
              arguments.length == 1 &&
              _onInvocation(arguments.single) &&
              _current(generation)) {
            lastEvent = DateTime.now();
            _publish(SignalRChannelState.connected);
          }
        }
      }
    } catch (_) {
      // Full HTTP refreshes cover missed hints and hub unavailability.
    } finally {
      heartbeat?.cancel();
      await socket?.close();
      if (identical(_socket, socket)) _socket = null;
      if (_current(generation)) {
        _publish(SignalRChannelState.reconnecting);
        final attempt = ready ? 0 : failures;
        final delay = Duration(seconds: 1 << attempt.clamp(0, 5));
        _reconnect = Timer(
          delay,
          () => unawaited(_run(generation, attempt + 1)),
        );
      }
    }
  }

  void _publish(SignalRChannelState value) {
    if (_disposed) return;
    state = value;
    notifyListeners();
  }

  @override
  void dispose() {
    setEnabled(false);
    _disposed = true;
    super.dispose();
  }
}
