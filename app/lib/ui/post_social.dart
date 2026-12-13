import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import 'common.dart';
import 'glass.dart';

/// Repost va hamkor mualliflar: reels, lenta va post sahifasi uchun umumiy qismlar.

/// Repost qilish / bekor qilish (darhol ko'rinadi, server javobini kutmaydi)
Future<void> toggleRepost(BuildContext context, Post p, {VoidCallback? onChanged}) async {
  final me = AppScope.read(context).me;
  if (me == null || p.user.id == me.id) return;
  HapticFeedback.selectionClick();
  final was = p.reposted;
  void apply(bool on) {
    p.reposted = on;
    p.repostCount = (p.repostCount + (on ? 1 : -1)).clamp(0, 1 << 30);
    p.repostedBy = on ? [me, ...p.repostedBy.where((u) => u.id != me.id)].take(3).toList() : p.repostedBy.where((u) => u.id != me.id).toList();
    onChanged?.call();
  }

  apply(!was);
  toast(context, context.t(was ? 'repost_undo' : 'reposted'));
  try {
    was ? await Api.instance.delete('/posts/${p.id}/repost') : await Api.instance.post('/posts/${p.id}/repost');
  } catch (e) {
    apply(was);
    if (context.mounted) toast(context, context.err(e));
  }
}

/// "a va b" — muallif va tasdiqlagan hamkorlar
String postAuthors(BuildContext context, Post p) {
  final c = p.acceptedCollabs;
  if (c.isEmpty) return p.user.username;
  if (c.length == 1) return '${p.user.username} ${context.t('and_word')} ${c.first.username}';
  return '${p.user.username} ${context.t('and_word')} ${c.length}';
}

/// Muallif nomi bosilganda: hamkorlar bo'lsa — ro'yxat (kimning profiliga o'tish), aks holda — muallif profili
void openAuthors(BuildContext context, Post p) {
  final c = p.acceptedCollabs;
  if (c.isEmpty) return openProfile(context, p.user.username);
  showActions(context, title: context.t('collaborators'), [
    for (final u in [p.user, ...c])
      SheetAction(
        u.username,
        Icons.person_outline_rounded,
        () => openProfile(context, u.username),
        leading: Avatar(user: u, size: 34, ring: 'none'),
        subtitle: u.name.isEmpty ? null : u.name,
      ),
  ]);
}

/// Repost qilgan (obuna bo'lganlarim) avatarlari + "X repost qildi"
class RepostedBy extends StatelessWidget {
  const RepostedBy({super.key, required this.post, this.onMedia = true});
  final Post post;

  /// video ustida (oq yozuv, soya)
  final bool onMedia;

  @override
  Widget build(BuildContext context) {
    final list = post.repostedBy;
    if (list.isEmpty) return const SizedBox.shrink();
    final me = AppScope.read(context).me;
    final first = list.first.id == me?.id ? context.t('you') : list.first.username;
    final others = post.repostCount - 1;
    final name = others > 0 ? '$first +$others' : first;
    final color = onMedia ? Colors.white : context.fg;
    const size = 20.0;
    return GestureDetector(
      onTap: () => showReposters(context, post),
      behavior: HitTestBehavior.opaque,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: size + (list.length - 1) * size * 0.6,
            height: size,
            child: Stack(
              children: [
                for (var i = list.length - 1; i >= 0; i--)
                  Positioned(
                    left: i * size * 0.6,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: onMedia ? Colors.black26 : context.bg, width: 1.2),
                      ),
                      child: Avatar(user: list[i], size: size - 2.4, ring: 'none'),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Icon(Icons.repeat_rounded, size: 14, color: color, shadows: onMedia ? const [Shadow(blurRadius: 6)] : null),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              context.t('reposted_by', {'u': name}),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.w600, shadows: onMedia ? const [Shadow(blurRadius: 6)] : null),
            ),
          ),
        ],
      ),
    );
  }
}

/// Kimlar repost qilgan (to'liq ro'yxat)
Future<void> showReposters(BuildContext context, Post p) async {
  List<User> users;
  try {
    final r = await Api.instance.get('/posts/${p.id}/reposts');
    users = ((r['users'] as List?) ?? const []).cast<Json>().map(User.fromJson).toList();
  } catch (e) {
    if (context.mounted) toast(context, context.err(e));
    return;
  }
  if (!context.mounted) return;
  await showActions(context, title: context.t('reposts'), [
    for (final u in users)
      SheetAction(
        u.username,
        Icons.person_outline_rounded,
        () => openProfile(context, u.username),
        leading: Avatar(user: u, size: 34),
        subtitle: u.name.isEmpty ? null : u.name,
      ),
  ]);
}
