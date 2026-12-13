import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../ui/glass.dart';
import 'auth_screen.dart';

/// Token saqlangan, lekin server javob bermayapti (internet yo'q yoki bepul server uyg'onmoqda).
/// Akkauntdan chiqarib yubormaymiz: o'zi qayta urinadi, ulanishi bilan bosh sahifa ochiladi.
class ConnectingScreen extends StatefulWidget {
  const ConnectingScreen({super.key});
  @override
  State<ConnectingScreen> createState() => _ConnectingScreenState();
}

class _ConnectingScreenState extends State<ConnectingScreen> {
  Timer? _timer;
  bool _busy = false;
  int _tries = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _try());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _try() async {
    if (_busy || !mounted) return;
    _timer?.cancel();
    setState(() => _busy = true);
    final ok = await AppScope.read(context).reconnect();
    if (!mounted || ok) return;
    _tries++;
    setState(() => _busy = false);
    // 3, 6, 9 ... 30 soniyadan keyin yana urinadi
    _timer = Timer(Duration(seconds: math.min(30, 3 * _tries)), _try);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final token = Api.instance.token;
    final saved = s.accounts.where((a) => a.token == token).firstOrNull;
    final fg = Theme.of(context).colorScheme.onSurface;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            children: [
              const Spacer(flex: 3),
              const MrgramMark(size: 84),
              const SizedBox(height: 14),
              const MrgramLogo(size: 32),
              const SizedBox(height: 36),
              if (saved != null) ...[
                Avatar(user: saved.user, size: 64),
                const SizedBox(height: 10),
                Text(
                  saved.username,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: fg),
                ),
                const SizedBox(height: 22),
              ],
              SizedBox(
                height: 28,
                child: _busy
                    ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: fg))
                    : Icon(Icons.cloud_off_rounded, color: fg.withValues(alpha: 0.6), size: 26),
              ),
              const SizedBox(height: 12),
              Text(
                context.t('connecting'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: fg),
              ),
              const SizedBox(height: 6),
              Text(
                context.t(_tries >= 2 ? 'connecting_slow' : 'connecting_hint'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, height: 1.35, color: fg.withValues(alpha: 0.6)),
              ),
              if (_tries >= 1 && Api.instance.lastNetError != null) ...[
                const SizedBox(height: 14),
                Text(
                  context.t('net_${Api.netReason(Api.instance.lastNetError!)}'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, height: 1.35, fontWeight: FontWeight.w600, color: fg.withValues(alpha: 0.75)),
                ),
                const SizedBox(height: 6),
                // asl xato matni — skrinshot yuborilsa, muammo qayerdaligi darhol ko'rinadi
                SelectableText(
                  Api.instance.lastNetError!,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 10.5, height: 1.3, color: fg.withValues(alpha: 0.4)),
                ),
              ],
              const Spacer(flex: 2),
              GlassButton(label: context.t('retry'), loading: _busy, onTap: _busy ? null : _try),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => const AuthScreen(addAccount: true))),
                child: Text(
                  context.t('other_account'),
                  style: TextStyle(color: fg.withValues(alpha: 0.75), fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}
