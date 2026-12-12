import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'api.dart';

class RtEvent {
  RtEvent(this.event, this.data);
  final String event;
  final Map<String, dynamic> data;
}

/// Server bilan doimiy WebSocket ulanishi: xabarlar, bildirishnomalar, "yozmoqda..."
class Realtime {
  Realtime._();
  static final Realtime instance = Realtime._();

  final _ctrl = StreamController<RtEvent>.broadcast();
  Stream<RtEvent> get stream => _ctrl.stream;
  Stream<RtEvent> on(String event) => stream.where((e) => e.event == event);

  WebSocketChannel? _ch;
  StreamSubscription<dynamic>? _sub;
  Timer? _retry;
  Timer? _ping;
  bool _wanted = false;
  int _attempt = 0;

  void connect() {
    _wanted = true;
    _open();
  }

  void _open() {
    if (!_wanted || Api.instance.token == null) return;
    _close();
    try {
      final ch = WebSocketChannel.connect(Api.instance.wsUri());
      _ch = ch;
      _sub = ch.stream.listen(
        (raw) {
          _attempt = 0;
          try {
            final m = jsonDecode(raw as String) as Map<String, dynamic>;
            _ctrl.add(RtEvent('${m['event']}', (m['data'] as Map?)?.cast<String, dynamic>() ?? {}));
          } catch (_) {}
        },
        onDone: _scheduleRetry,
        onError: (_) => _scheduleRetry(),
        cancelOnError: true,
      );
      _ping = Timer.periodic(const Duration(seconds: 25), (_) => send('ping', {}));
    } catch (_) {
      _scheduleRetry();
    }
  }

  void _scheduleRetry() {
    _close();
    if (!_wanted) return;
    _attempt = (_attempt + 1).clamp(1, 6);
    _retry = Timer(Duration(seconds: 1 << _attempt), _open);
  }

  void _close() {
    _retry?.cancel();
    _ping?.cancel();
    _sub?.cancel();
    _ch?.sink.close();
    _ch = null;
    _sub = null;
  }

  void send(String event, Map<String, dynamic> data) {
    try {
      _ch?.sink.add(jsonEncode({'event': event, ...data}));
    } catch (_) {}
  }

  void disconnect() {
    _wanted = false;
    _close();
  }
}
