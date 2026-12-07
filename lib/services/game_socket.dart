import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../config/backend_config.dart';

/// One live connection to a game's GameRoom (backend/src/game-room.ts).
/// Keeps the latest snapshot the server sent and reconnects on its own -
/// party Wi-Fi drops, phones lock - calling [onOpen] after every
/// (re)connect so the screen can re-identify itself.
class GameSocket with ChangeNotifier {
  GameSocket({required this.code, this.hostKey, this.onOpen, this.onMessage});

  final String code;

  /// Set on the TV only: connects as the host.
  final String? hostKey;

  /// Called after each (re)connect, e.g. a player re-sending "join".
  final void Function(GameSocket socket)? onOpen;

  /// Every non-state message ("joined", "error").
  final void Function(Map<String, dynamic> message)? onMessage;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _retry;
  bool _disposed = false;

  bool connected = false;
  Map<String, dynamic>? view;
  DateTime? viewReceivedAt;
  String? lastErrorCode;

  Future<void> connect() async {
    final uri = BackendConfig.webSocket(
      '/games/$code/ws',
      hostKey == null ? null : {'role': 'host', 'hostKey': hostKey!},
    );
    try {
      final channel = WebSocketChannel.connect(uri);
      await channel.ready;
      if (_disposed) {
        channel.sink.close();
        return;
      }
      _channel = channel;
      connected = true;
      notifyListeners();
      _subscription = channel.stream.listen(_handle, onDone: _reconnectLater, onError: (_) => _reconnectLater());
      onOpen?.call(this);
    } catch (_) {
      _reconnectLater();
    }
  }

  void send(Map<String, Object?> message) => _channel?.sink.add(jsonEncode(message));

  void _handle(dynamic raw) {
    final message = jsonDecode(raw as String) as Map<String, dynamic>;
    if (message['type'] == 'state') {
      view = message['view'] as Map<String, dynamic>;
      viewReceivedAt = DateTime.now();
      lastErrorCode = null;
      notifyListeners();
    } else {
      if (message['type'] == 'error') {
        lastErrorCode = message['code'] as String?;
        notifyListeners();
      }
      onMessage?.call(message);
    }
  }

  void _reconnectLater() {
    _subscription?.cancel();
    _channel = null;
    if (_disposed) return;
    connected = false;
    notifyListeners();
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 2), connect);
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _subscription?.cancel();
    _channel?.sink.close();
    super.dispose();
  }
}
