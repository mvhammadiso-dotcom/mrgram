import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';

/// Foydalanuvchi tanlash (yaqin do'st qo'shish, odamlarni belgilash va h.k.)
/// multi=true bo'lsa — bir nechtasini tanlab, ro'yxat qaytaradi
class SearchPeopleScreen extends StatefulWidget {
  const SearchPeopleScreen({super.key, this.multi = false, this.title, this.initial = const []});
  final bool multi;
  final String? title;
  final List<User> initial;
  @override
  State<SearchPeopleScreen> createState() => _SearchPeopleScreenState();
}

class _SearchPeopleScreenState extends State<SearchPeopleScreen> {
  final _q = TextEditingController();
  List<User> _users = [];
  late final List<User> _selected = List.of(widget.initial);
  int _req = 0;

  @override
  void initState() {
    super.initState();
    _search('');
  }

  Future<void> _search(String q) async {
    final req = ++_req;
    try {
      List<User> list;
      if (q.trim().isEmpty) {
        final me = await Api.instance.get('/auth/me');
        final r = await Api.instance.get('/users/${(me['user'] as Json)['username']}/following');
        list = (r['users'] as List).cast<Json>().map(User.fromJson).toList();
      } else {
        final r = await Api.instance.get('/search', {'q': '@${q.trim()}'});
        list = (r['users'] as List).cast<Json>().map(User.fromJson).where((u) => u.followStatus != 'self').toList();
      }
      if (mounted && req == _req) setState(() => _users = list);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: widget.title ?? context.t('search'), actions: [
        if (widget.multi)
          TextButton(onPressed: () => Navigator.pop(context, _selected), child: Text(context.t('done'))),
      ]),
      body: ListView(
        padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: GlassField(
              controller: _q,
              autofocus: true,
              hint: context.t('search'),
              prefix: Icon(Icons.search_rounded, color: context.fgMuted),
              onChanged: _search,
            ),
          ),
          if (widget.multi && _selected.isNotEmpty)
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: [
                  for (final u in _selected)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: InputChip(
                        avatar: Avatar(user: u, size: 22, ring: 'none'),
                        label: Text(u.username),
                        onDeleted: () => setState(() => _selected.removeWhere((x) => x.id == u.id)),
                      ),
                    ),
                ],
              ),
            ),
          for (final u in _users)
            UserTile(
              user: u,
              showFollow: false,
              trailing: widget.multi
                  ? Checkbox(
                      value: _selected.any((x) => x.id == u.id),
                      shape: const CircleBorder(),
                      onChanged: (v) => setState(() => v == true ? _selected.add(u) : _selected.removeWhere((x) => x.id == u.id)),
                    )
                  : null,
              onTap: () {
                if (widget.multi) {
                  setState(() => _selected.any((x) => x.id == u.id) ? _selected.removeWhere((x) => x.id == u.id) : _selected.add(u));
                } else {
                  Navigator.pop(context, u);
                }
              },
            ),
        ],
      ),
    );
  }
}
