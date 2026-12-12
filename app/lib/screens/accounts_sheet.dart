import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/i18n.dart';
import '../ui/glass.dart';
import 'auth_screen.dart';

/// Akkauntlar orasida almashish (profil tugmasini bosib turish yoki profil sarlavhasidagi nom orqali)
Future<void> showAccountSwitcher(BuildContext context) {
  return showGlassSheet(context, title: AppScope.read(context).me?.username, (ctx) {
    final s = AppScope.of(ctx);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final a in s.accounts)
            InkWell(
              onTap: () async {
                Navigator.pop(ctx);
                if (a.id == s.me?.id) return;
                final ok = await s.switchAccount(a);
                if (!ok && context.mounted) {
                  toast(context, context.t('switch_failed'));
                  Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => const AuthScreen(addAccount: true)));
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                child: Row(children: [
                  Avatar(user: a.user, size: 44, ring: 'none'),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(a.username,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: ctx.fg)),
                  ),
                  if (a.id == s.me?.id)
                    Icon(Icons.check_circle_rounded, color: ctx.fg, size: 24)
                  else
                    Icon(Icons.radio_button_unchecked_rounded, color: ctx.fgMuted, size: 24),
                ]),
              ),
            ),
          InkWell(
            onTap: () {
              Navigator.pop(ctx);
              Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => const AuthScreen(addAccount: true)));
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              child: Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ctx.hairline, width: 1.2)),
                  child: Icon(Icons.add_rounded, color: ctx.fg),
                ),
                const SizedBox(width: 12),
                Text(ctx.t('add_account'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: ctx.fg)),
              ]),
            ),
          ),
        ]),
      ),
    );
  });
}
