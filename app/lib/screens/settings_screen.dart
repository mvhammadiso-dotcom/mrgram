import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/shake.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import '../ui/kalit.dart';
import '../ui/liquid_glass.dart';
import '../core/updater.dart';
import 'accounts_sheet.dart';
import 'auth_screen.dart';
import 'bulk_reels_screen.dart';
import 'contacts_screen.dart';
import 'drafts_screen.dart';
import 'follow_list_screen.dart';
import 'permissions_screen.dart';
import 'post_screen.dart';
import 'report_sheet.dart';
import 'search_people_screen.dart';
import 'staff_screens.dart';
import 'update_screen.dart';
import 'verify_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  Widget _section(BuildContext context, String title, List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
        child: Text(
          title,
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: context.fgMuted),
        ),
      ),
      Glass(
        margin: const EdgeInsets.symmetric(horizontal: 12),
        radius: 18,
        shadow: false,
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Column(children: children),
      ),
    ],
  );

  Widget _tile(BuildContext context, IconData icon, String label, VoidCallback onTap, {Widget? trailing, Color? color, String? subtitle}) => ListTile(
    leading: Icon(icon, size: 23, color: color ?? context.fg),
    title: Text(
      label,
      style: TextStyle(color: color ?? context.fg, fontWeight: FontWeight.w500, fontSize: 15),
    ),
    subtitle: subtitle == null ? null : Text(subtitle, style: TextStyle(color: context.fgMuted, fontSize: 12.5)),
    trailing: trailing ?? Icon(Icons.chevron_right_rounded, color: context.fgMuted),
    onTap: onTap,
  );

  Widget _dot(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 9,
        height: 9,
        decoration: const BoxDecoration(color: Brand.like, shape: BoxShape.circle),
      ),
      const SizedBox(width: 6),
      Icon(Icons.chevron_right_rounded, color: context.fgMuted),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final me = s.me!;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('settings')),
      body: ListView(
        padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
        children: [
          // xodim (@mrgram, admin): arizalar va shikoyatlar
          if (me.staff) _section(context, context.t('staff_section'), const [StaffTiles()]),
          _section(context, context.t('verify_section'), [
            _tile(
              context,
              Icons.verified_outlined,
              context.t('get_verified'),
              () => push(context, const VerifyScreen()),
              subtitle: me.verified ? context.t('verify_done') : null,
            ),
            // hamma uçun: supportga yozish (Android'da telefonni qattiq silkitsa ham chiqadi)
            _tile(
              context,
              Icons.support_agent_rounded,
              context.t('write_support'),
              () => showSupportCompose(context),
              subtitle: context.t(ShakeDetector.supported ? 'write_support_shake' : 'write_support_sub'),
            ),
          ]),
          _section(context, context.t('your_activity'), [
            // @video akkaunti uçun: köp videoni birdaniga reels qilib joylaş
            if (me.username == 'video')
              _tile(
                context,
                Icons.video_library_outlined,
                context.t('bulk_reels'),
                () => push(context, const BulkReelsScreen()),
                subtitle: context.t('bulk_reels_sub'),
              ),
            _tile(context, Icons.bookmark_border_rounded, context.t('saved'), () => push(context, const SavedScreen())),
            _tile(context, Icons.archive_outlined, context.t('archive'), () => push(context, const ArchiveScreen())),
            _tile(context, Icons.edit_note_rounded, context.t('drafts'), () => push(context, const DraftsScreen())),
            _tile(
              context,
              Icons.favorite_border_rounded,
              context.t('liked_posts'),
              () => push(context, const _PostsPathScreen(path: '/posts/liked', titleKey: 'liked_posts')),
            ),
          ]),
          _section(context, context.t('privacy'), [
            SwitchListTile(
              secondary: Icon(Icons.lock_outline_rounded, color: context.fg),
              title: Text(
                context.t('private_account'),
                style: TextStyle(color: context.fg, fontWeight: FontWeight.w600),
              ),
              value: me.isPrivate,
              onChanged: (v) async {
                final r = await Api.instance.patch('/auth/me', {'isPrivate': v});
                s.setMe(User.fromJson(r['user'] as Json));
              },
            ),
            SwitchListTile(
              secondary: Icon(Icons.circle_outlined, color: context.fg),
              title: Text(
                context.t('activity_status'),
                style: TextStyle(color: context.fg, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(context.t('activity_status_hint'), style: TextStyle(color: context.fgMuted, fontSize: 12)),
              value: me.showActivity,
              onChanged: (v) async {
                final r = await Api.instance.patch('/auth/me', {'showActivity': v});
                s.setMe(User.fromJson(r['user'] as Json));
              },
            ),
            _tile(context, Icons.chat_bubble_outline_rounded, context.t('chats'), () => push(context, const ChatPrivacyScreen())),
            _tile(context, Icons.person_add_alt_outlined, context.t('follow_requests'), () => push(context, const RequestsScreen())),
            _tile(context, Icons.stars_rounded, context.t('close_friends'), () => push(context, const CloseFriendsScreen())),
            _tile(
              context,
              Icons.volume_off_outlined,
              context.t('muted_accounts'),
              () => push(
                context,
                SimpleUserListScreen(
                  title: context.t('muted_accounts'),
                  path: '/users/muted',
                  trailing: (ctx, u, reload) => SizedBox(
                    width: 130,
                    child: GlassButton(
                      label: ctx.t('unmute'),
                      primary: false,
                      height: 34,
                      onTap: () async {
                        await Api.instance.post('/users/${u.username}/mute', {'posts': false, 'stories': false});
                        if (ctx.mounted) AppScope.read(ctx).bumpFeed();
                        reload();
                      },
                    ),
                  ),
                ),
              ),
            ),
            _tile(context, Icons.speaker_notes_off_outlined, context.t('hidden_words'), () => push(context, const HiddenWordsScreen())),
            _tile(
              context,
              Icons.block_rounded,
              context.t('blocked_accounts'),
              () => push(
                context,
                SimpleUserListScreen(
                  title: context.t('blocked_accounts'),
                  path: '/users/blocked',
                  trailing: (ctx, u, reload) => SizedBox(
                    width: 130,
                    child: GlassButton(
                      label: ctx.t('unblock'),
                      primary: false,
                      height: 34,
                      onTap: () async {
                        await Api.instance.delete('/users/${u.username}/block');
                        reload();
                      },
                    ),
                  ),
                ),
              ),
            ),
          ]),
          _section(context, context.t('settings'), [
            _tile(context, Icons.bug_report_outlined, context.t('report_problem'), () => showReportSheet(context)),
            if (Updater.supported)
              _tile(
                context,
                Icons.system_update_rounded,
                context.t('update_app'),
                () => push(context, const UpdateScreen()),
                trailing: s.updateAvailable ? _dot(context) : null,
              ),
            _tile(context, Icons.verified_user_outlined, context.t('permissions'), () => push(context, const PermissionsScreen())),
            _tile(context, Icons.contacts_outlined, context.t('find_friends'), () => push(context, const ContactsScreen())),
            _tile(
              context,
              Icons.language_rounded,
              context.t('language'),
              () => showActions(context, [for (final e in kLanguages.entries) SheetAction(e.value, Icons.translate_rounded, () => s.setLang(e.key))]),
              trailing: Text(kLanguages[s.lang]!, style: TextStyle(color: context.fgMuted)),
            ),
            _tile(
              context,
              Icons.dark_mode_outlined,
              context.t('dark_mode'),
              () => s.setTheme(context.isDark ? ThemeMode.light : ThemeMode.dark),
              trailing: ShishaKalit(value: context.isDark, night: true, onChanged: (v) => s.setTheme(v ? ThemeMode.dark : ThemeMode.light)),
            ),
            _tile(
              context,
              Icons.contrast_rounded,
              context.t('theme_match'),
              () => s.setTheme(s.themeMode != ThemeMode.system ? ThemeMode.system : (context.isDark ? ThemeMode.dark : ThemeMode.light)),
              trailing: ShishaKalit(
                value: s.themeMode == ThemeMode.system,
                onChanged: (v) => s.setTheme(v ? ThemeMode.system : (context.isDark ? ThemeMode.dark : ThemeMode.light)),
              ),
            ),
            // haqiqiy suyuq shisha: chiroyli, lekin har kadrda orqa fonni qayta chizadi (sekinroq)
            if (LiquidGlassShader.available || kIsWeb)
              _tile(
                context,
                Icons.water_drop_outlined,
                context.t('liquid_glass'),
                () => s.setLiquidGlass(!s.liquidGlass),
                subtitle: context.t('liquid_glass_hint'),
                trailing: ShishaKalit(value: s.liquidGlass, onChanged: s.setLiquidGlass),
              ),
          ]),
          _section(context, context.t('account'), [
            _tile(context, Icons.password_rounded, context.t('change_password'), () => _changePassword(context)),
            _tile(context, Icons.devices_rounded, context.t('devices'), () => push(context, const DevicesScreen())),
            _tile(
              context,
              Icons.info_outline_rounded,
              context.t('about'),
              () => showGlassSheet(
                context,
                (ctx) => Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const MrgramMark(size: 64),
                      const SizedBox(height: 10),
                      const MrgramLogo(size: 30),
                      const SizedBox(height: 10),
                      Text(
                        ctx.t('mrgram_about'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: ctx.fgMuted),
                      ),
                      const SizedBox(height: 6),
                      Text(ctx.t('current_version', {'v': appVersionLabel}), style: TextStyle(fontSize: 13, color: ctx.fgMuted)),
                    ],
                  ),
                ),
              ),
            ),
            _tile(
              context,
              Icons.switch_account_outlined,
              context.t('accounts'),
              () => showAccountSwitcher(context),
              trailing: Text('${s.accounts.length}', style: TextStyle(color: context.fgMuted)),
            ),
            _tile(
              context,
              Icons.person_add_alt_outlined,
              context.t('add_account'),
              () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => const AuthScreen(addAccount: true))),
            ),
            _tile(
              context,
              Icons.logout_rounded,
              context.t('log_out_of', {'u': me.username}),
              () async {
                final ok = await confirmDialog(context, context.t('logout_q'), context.t('logout'), context.t('cancel'));
                if (ok) {
                  if (context.mounted) Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
                  await s.logout();
                }
              },
              color: Brand.like,
              trailing: const SizedBox.shrink(),
            ),
            if (s.accounts.length > 1)
              _tile(
                context,
                Icons.logout_rounded,
                context.t('log_out_all'),
                () async {
                  final ok = await confirmDialog(context, context.t('log_out_all'), context.t('logout'), context.t('cancel'));
                  if (ok) {
                    if (context.mounted) Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
                    await s.logout(all: true);
                  }
                },
                color: Brand.like,
                trailing: const SizedBox.shrink(),
              ),
            _tile(
              context,
              Icons.delete_forever_outlined,
              context.t('delete_account'),
              () => _deleteAccount(context),
              color: Brand.like,
              trailing: const SizedBox.shrink(),
            ),
          ]),
        ],
      ),
    );
  }

  Future<void> _changePassword(BuildContext context) async {
    final cur = TextEditingController();
    final np = TextEditingController();
    await showGlassSheet(context, (ctx) {
      var busy = false;
      return StatefulBuilder(
        builder: (ctx, set) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  ctx.t('change_password'),
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: ctx.fg),
                ),
                const SizedBox(height: 12),
                GlassField(controller: cur, hint: ctx.t('current_password'), obscure: true),
                const SizedBox(height: 10),
                GlassField(controller: np, hint: ctx.t('new_password'), obscure: true),
                const SizedBox(height: 14),
                GlassButton(
                  label: ctx.t('save'),
                  loading: busy,
                  onTap: () async {
                    set(() => busy = true);
                    try {
                      await Api.instance.post('/auth/me/password', {'current': cur.text, 'password': np.text});
                      if (ctx.mounted) {
                        Navigator.pop(ctx);
                        toast(context, context.t('password_changed'));
                      }
                    } catch (e) {
                      if (ctx.mounted) toast(ctx, ctx.err(e));
                    } finally {
                      if (ctx.mounted) set(() => busy = false);
                    }
                  },
                ),
              ],
            ),
          );
        },
      );
    });
  }

  Future<void> _deleteAccount(BuildContext context) async {
    final pass = TextEditingController();
    final s = AppScope.read(context);
    final ok = await showGlassSheet<bool>(
      context,
      (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              ctx.t('delete_account'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Brand.like),
            ),
            const SizedBox(height: 8),
            Text(ctx.t('delete_account_q'), style: TextStyle(color: ctx.fgMuted)),
            const SizedBox(height: 12),
            GlassField(controller: pass, hint: ctx.t('password'), obscure: true),
            const SizedBox(height: 14),
            GlassButton(label: ctx.t('delete'), primary: false, danger: true, onTap: () => Navigator.pop(ctx, true)),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await Api.instance.delete('/auth/me', {'password': pass.text});
      if (context.mounted) Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
      await s.logout();
    } catch (e) {
      if (context.mounted) toast(context, context.err(e));
    }
  }
}

/// Saqlangan postlar va to'plamlar
class SavedScreen extends StatefulWidget {
  const SavedScreen({super.key});
  @override
  State<SavedScreen> createState() => _SavedScreenState();
}

class _SavedScreenState extends State<SavedScreen> {
  String? _collection;
  List<Post>? _posts;
  List<Json> _collections = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await Api.instance.get('/posts/saved', {if (_collection != null) 'collection': _collection});
    if (!mounted) return;
    setState(() {
      _posts = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList();
      if (_collection == null) _collections = (r['collections'] as List).cast<Json>();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('saved')),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: SizedBox(height: topInset(context))),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 50,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: [
                  for (final c in [null, ..._collections.map((c) => c['name'] as String)])
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                      child: GlassButton(
                        label: c ?? context.t('all_posts'),
                        primary: _collection == c,
                        expand: false,
                        height: 38,
                        onTap: () {
                          setState(() {
                            _collection = c;
                            _posts = null;
                          });
                          _load();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_posts == null)
            const SliverToBoxAdapter(child: Loader())
          else if (_posts!.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(icon: Icons.bookmark_border_rounded, title: context.t('no_posts')),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              sliver: PostGrid(posts: _posts!),
            ),
          SliverToBoxAdapter(child: SizedBox(height: bottomInset(context))),
        ],
      ),
    );
  }
}

/// Arxiv: postlar va story'lar
class ArchiveScreen extends StatelessWidget {
  const ArchiveScreen({super.key});
  @override
  Widget build(BuildContext context) => const _PostsPathScreen(path: '/posts/archive', titleKey: 'archive');
}

class _PostsPathScreen extends StatefulWidget {
  const _PostsPathScreen({required this.path, required this.titleKey});
  final String path;
  final String titleKey;
  @override
  State<_PostsPathScreen> createState() => _PostsPathScreenState();
}

class _PostsPathScreenState extends State<_PostsPathScreen> {
  List<Post>? _posts;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await Api.instance.get(widget.path);
    if (mounted) setState(() => _posts = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t(widget.titleKey)),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: SizedBox(height: topInset(context))),
          if (_posts == null)
            const SliverToBoxAdapter(child: Loader())
          else if (_posts!.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(icon: Icons.inventory_2_outlined, title: context.t('no_posts')),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              sliver: PostGrid(
                posts: _posts!,
                onTap: (p) => push(context, PostListScreen(posts: _posts!, initial: p, title: context.t(widget.titleKey))).then((_) => _load()),
              ),
            ),
          SliverToBoxAdapter(child: SizedBox(height: bottomInset(context))),
        ],
      ),
    );
  }
}

class RequestsScreen extends StatelessWidget {
  const RequestsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return SimpleUserListScreen(
      title: context.t('follow_requests'),
      path: '/users/requests',
      trailing: (ctx, u, reload) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlassButton(
            label: ctx.t('confirm'),
            expand: false,
            height: 34,
            onTap: () async {
              await Api.instance.post('/users/requests/${u.id}/accept');
              reload();
            },
          ),
          const SizedBox(width: 6),
          GlassButton(
            label: ctx.t('delete'),
            primary: false,
            expand: false,
            height: 34,
            onTap: () async {
              await Api.instance.post('/users/requests/${u.id}/decline');
              reload();
            },
          ),
        ],
      ),
    );
  }
}

class CloseFriendsScreen extends StatelessWidget {
  const CloseFriendsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final key = GlobalKey();
    return Stack(
      children: [
        SimpleUserListScreen(
          key: key,
          title: context.t('close_friends'),
          path: '/users/close-friends',
          trailing: (ctx, u, reload) => SizedBox(
            width: 120,
            child: GlassButton(
              label: ctx.t('remove'),
              primary: false,
              height: 34,
              onTap: () async {
                await Api.instance.delete('/users/${u.username}/close-friend');
                reload();
              },
            ),
          ),
        ),
        Positioned(
          right: 20,
          bottom: MediaQuery.of(context).padding.bottom + 24,
          child: GlassButton(
            label: context.t('add'),
            icon: Icons.person_add_alt_1_rounded,
            expand: false,
            onTap: () async {
              final u = await push<User>(context, const SearchPeopleScreen());
              if (u != null) {
                await Api.instance.post('/users/${u.username}/close-friend');
                if (context.mounted) {
                  Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const CloseFriendsScreen()));
                }
              }
            },
          ),
        ),
      ],
    );
  }
}

/// Yashirin so'zlar: shu so'zlar bor izohlar postlarimda boshqalarga ko'rinmaydi
/// Sozlamalar → Chatlar: kim yoza oladi, guruhga qo'sha oladi, story'da belgilay oladi
class ChatPrivacyScreen extends StatefulWidget {
  const ChatPrivacyScreen({super.key});
  @override
  State<ChatPrivacyScreen> createState() => _ChatPrivacyScreenState();
}

class _ChatPrivacyScreenState extends State<ChatPrivacyScreen> {
  String? _busy;

  Future<void> _set(String key, String value) async {
    if (_busy != null) return;
    final s = AppScope.read(context);
    setState(() => _busy = key);
    try {
      final r = await Api.instance.patch('/auth/me', {key: value});
      s.setMe(User.fromJson(r['user'] as Json));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Widget _group(BuildContext context, String key, String title, String hint, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
          child: Text(
            title,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: context.fg),
          ),
        ),
        Glass(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          radius: 18,
          shadow: false,
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            children: [
              for (final p in const ['following', 'followers', 'everyone'])
                ListTile(
                  dense: true,
                  title: Text(
                    context.t('pol_$p'),
                    style: TextStyle(color: context.fg, fontSize: 15, fontWeight: FontWeight.w500),
                  ),
                  trailing: _busy == key && value != p
                      ? null
                      : Icon(
                          value == p ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                          color: value == p ? context.fg : context.fgMuted,
                        ),
                  onTap: value == p ? null : () => _set(key, p),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 6, 22, 0),
          child: Text(hint, style: TextStyle(color: context.fgMuted, fontSize: 12.5, height: 1.3)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = AppScope.of(context).me!;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('chats')),
      body: ListView(
        padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context) + 20),
        children: [
          _group(context, 'dmPolicy', context.t('who_can_message'), context.t('chats_dm_hint'), me.dmPolicy),
          _group(context, 'groupPolicy', context.t('who_can_group'), context.t('chats_group_hint'), me.groupPolicy),
          _group(context, 'mentionPolicy', context.t('who_can_mention'), context.t('chats_mention_hint'), me.mentionPolicy),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.lock_outline_rounded, size: 16, color: context.fgMuted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(context.t('chats_private_note'), style: TextStyle(color: context.fgMuted, fontSize: 12.5, height: 1.3)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class HiddenWordsScreen extends StatefulWidget {
  const HiddenWordsScreen({super.key});
  @override
  State<HiddenWordsScreen> createState() => _HiddenWordsScreenState();
}

class _HiddenWordsScreenState extends State<HiddenWordsScreen> {
  late final _c = TextEditingController(text: AppScope.read(context).me!.hiddenWords.join(', '));
  bool _busy = false;

  List<String> get _words {
    final out = <String>[];
    for (final w in _c.text.split(RegExp(r'[,\n]'))) {
      final t = w.trim().toLowerCase();
      if (t.isNotEmpty && !out.contains(t)) out.add(t);
    }
    return out;
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final s = AppScope.read(context);
      final r = await Api.instance.patch('/auth/me', {'hiddenWords': _words.join(',')});
      s.setMe(User.fromJson(r['user'] as Json));
      if (!mounted) return;
      toast(context, context.t('saved_ok'));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = _words;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('hidden_words')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(14, topInset(context) + 6, 14, 120),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
            child: Text(context.t('hidden_words_hint'), style: TextStyle(color: context.fgMuted, fontSize: 13, height: 1.35)),
          ),
          GlassField(controller: _c, hint: context.t('hidden_words_field'), maxLines: 6, onChanged: (_) => setState(() {})),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final w in words)
                GlassPill(
                  shadow: false,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Text(
                    w,
                    style: TextStyle(color: context.onPill, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: GlassButton(label: context.t('save'), loading: _busy, onTap: _save, height: 50),
        ),
      ),
    );
  }
}

/// Kirilgan qurilmalar: har biridan alohida chiqarish
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key});
  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  List<Json>? _sessions;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get('/auth/sessions');
      if (mounted) setState(() => _sessions = (r['sessions'] as List).cast<Json>());
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _logout(Json s) async {
    final ok = await confirmDialog(context, context.t('log_out_device_q'), context.t('log_out_device'), context.t('cancel'));
    if (!ok) return;
    await Api.instance.delete('/auth/sessions/${s['id']}');
    _load();
  }

  Future<void> _logoutOthers() async {
    final ok = await confirmDialog(context, context.t('log_out_others'), context.t('log_out_device'), context.t('cancel'));
    if (!ok) return;
    await Api.instance.post('/auth/sessions/others/logout');
    _load();
  }

  IconData _icon(String d) {
    final l = d.toLowerCase();
    if (l.startsWith('android') || l.startsWith('ios')) return Icons.smartphone_rounded;
    if (l.startsWith('web') || l.contains('chrome') || l.contains('safari') || l.contains('firefox')) return Icons.language_rounded;
    return Icons.computer_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final list = _sessions;
    final others = (list ?? []).where((s) => s['current'] != true).length;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('devices')),
      body: list == null
          ? const Loader()
          : ListView(
              padding: EdgeInsets.fromLTRB(12, topInset(context) + 6, 12, bottomInset(context)),
              children: [
                Glass(
                  radius: 18,
                  shadow: false,
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(
                    children: [
                      for (final s in list)
                        ListTile(
                          leading: Icon(_icon('${s['device']}'), color: context.fg),
                          title: Text(
                            '${s['device']}'.isEmpty ? context.t('unknown_device') : '${s['device']}',
                            style: TextStyle(color: context.fg, fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            s['current'] == true
                                ? context.t('this_device')
                                : context.t('active_ago', {'t': timeAgo(context, (s['lastActive'] as num).toInt())}),
                            style: TextStyle(color: s['current'] == true ? Brand.online : context.fgMuted, fontSize: 12.5),
                          ),
                          trailing: s['current'] == true
                              ? null
                              : TextButton(
                                  onPressed: () => _logout(s),
                                  child: Text(
                                    context.t('log_out_device'),
                                    style: const TextStyle(color: Brand.like, fontWeight: FontWeight.w700),
                                  ),
                                ),
                        ),
                    ],
                  ),
                ),
                if (others > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: GlassButton(label: context.t('log_out_others'), primary: false, danger: true, onTap: _logoutOthers),
                  ),
              ],
            ),
    );
  }
}
