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

  /// Serverdan oxirgi marta nimadir kelgan vaqt. Ulanish jimgina uzilib qolsa (mobil tarmoq almashganda
  /// shunday bo'ladi) — ping'ga javob kelmaydi va ulanish darhol yangilanadi, xabarlar kechikmaydi.
  DateTime _lastRx = DateTime.now();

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
      _lastRx = DateTime.now();
      _sub = ch.stream.listen(
        (raw) {
          _attempt = 0;
          _lastRx = DateTime.now();
          try {
            final m = jsonDecode(raw as String) as Map<String, dynamic>;
            _ctrl.add(RtEvent('${m['event']}', (m['data'] as Map?)?.cast<String, dynamic>() ?? {}));
          } catch (_) {}
        },
        onDone: _scheduleRetry,
        onError: (_) => _scheduleRetry(),
        cancelOnError: true,
      );
      _ping = Timer.periodic(const Duration(seconds: 20), (_) {
        // server har ping'ga javob beradi; 45 soniya jim bo'lsa — ulanish o'lik
        if (DateTime.now().difference(_lastRx) > const Duration(seconds: 45)) {
          _open();
          return;
        }
        send('ping', {});
      });
    } catch (_) {
      _scheduleRetry();
    }
  }

  void _scheduleRetry() {
    _close();
    if (!_wanted) return;
    // 2, 4, 8, 15 soniya — ko'pi bilan 15 soniya kutiladi
    _attempt = (_attempt + 1).clamp(1, 4);
    _retry = Timer(Duration(seconds: _attempt == 4 ? 15 : 1 << _attempt), _open);
  }

  /// Ilova qayta ochilganda: ulanish uzilgan yoki shubhali bo'lsa — kutmasdan qayta ulanadi
  void resume() {
    if (!_wanted) return;
    if (_ch == null || DateTime.now().difference(_lastRx) > const Duration(seconds: 25)) {
      _attempt = 0;
      _open();
    } else {
      send('ping', {});
    }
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
