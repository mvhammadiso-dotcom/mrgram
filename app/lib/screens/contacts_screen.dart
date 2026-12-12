import 'package:flutter/foundation.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/permissions.dart';
import '../ui/common.dart';
import '../ui/glass.dart';

/// Telefon kontaktlaridagi mrgram foydalanuvchilarini topish
class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});
  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  List<User>? _users;
  bool _denied = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _users = null;
      _error = null;
      _denied = false;
    });
    if (kIsWeb) {
      setState(() => _users = []);
      return;
    }
    if (!await Permissions.request(AppPermission.contacts)) {
      if (mounted) setState(() => _denied = true);
      return;
    }
    try {
      final contacts = await FlutterContacts.getAll(properties: {ContactProperty.phone, ContactProperty.email});
      final phones = <String>{};
      final emails = <String>{};
      for (final c in contacts) {
        for (final p in c.phones) {
          final d = p.number.replaceAll(RegExp(r'\D'), '');
          if (d.length >= 7) phones.add(d);
        }
        for (final e in c.emails) {
          if (e.address.contains('@')) emails.add(e.address.trim().toLowerCase());
        }
      }
      final r = await Api.instance.post('/users/contacts', {'phones': phones.take(3000).toList(), 'emails': emails.take(3000).toList()});
      if (mounted) setState(() => _users = (r['users'] as List).cast<Json>().map(User.fromJson).toList());
    } catch (e) {
      if (mounted) setState(() => _error = context.err(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_denied) {
      body = EmptyState(
        icon: Icons.contacts_outlined,
        title: context.t('perm_contacts'),
        subtitle: context.t('perm_contacts_hint'),
        action: GlassButton(label: context.t('allow'), expand: false, onTap: () async {
          await Permissions.request(AppPermission.contacts, openSettingsIfDenied: true);
          _load();
        }),
      );
    } else if (_error != null) {
      body = EmptyState(icon: Icons.wifi_off_rounded, title: _error!, action: GlassButton(label: context.t('retry'), expand: false, onTap: _load));
    } else if (_users == null) {
      body = const Loader();
    } else if (_users!.isEmpty) {
      body = EmptyState(icon: Icons.person_search_outlined, title: context.t('no_contacts_found'), subtitle: context.t('contacts_hint'));
    } else {
      body = ListView(
        padding: EdgeInsets.only(top: topInset(context) + 4, bottom: bottomInset(context)),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(context.t('contacts_hint'), style: TextStyle(color: context.fgMuted, fontSize: 13)),
          ),
          for (final u in _users!) UserTile(user: u, subtitle: u.name.isNotEmpty ? u.name : null),
        ],
      );
    }
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('find_friends')),
      body: body,
    );
  }
}
