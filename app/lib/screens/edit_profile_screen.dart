import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});
  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  late final User _me = AppScope.read(context).me!;
  late final _name = TextEditingController(text: _me.name);
  late final _username = TextEditingController(text: _me.username);
  late final _bio = TextEditingController(text: _me.bio);
  late final _website = TextEditingController(text: _me.website);
  late final _phone = TextEditingController(text: _me.phone.isEmpty ? '' : '+${_me.phone}');
  late String _avatar = _me.avatar;
  bool _saving = false;
  bool _uploading = false;

  Future<void> _pickAvatar() async {
    final choice = await showGlassSheet<String>(
      context,
      (ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: const Icon(Icons.photo_library_outlined), title: Text(ctx.t('gallery')), onTap: () => Navigator.pop(ctx, 'g')),
            ListTile(leading: const Icon(Icons.photo_camera_outlined), title: Text(ctx.t('camera')), onTap: () => Navigator.pop(ctx, 'c')),
            if (_avatar.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded, color: Brand.like),
                title: Text(ctx.t('remove_photo'), style: const TextStyle(color: Brand.like)),
                onTap: () => Navigator.pop(ctx, 'r'),
              ),
          ],
        ),
      ),
    );
    if (choice == null) return;
    if (choice == 'r') {
      setState(() => _avatar = '');
      return;
    }
    final x = await ImagePicker().pickImage(source: choice == 'c' ? ImageSource.camera : ImageSource.gallery, maxWidth: 800, maxHeight: 800, imageQuality: 88);
    if (x == null) return;
    setState(() => _uploading = true);
    try {
      final r = await Api.instance.upload(await x.readAsBytes(), x.mimeType ?? mimeFromName(x.name));
      setState(() => _avatar = r['url'] as String);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final r = await Api.instance.patch('/auth/me', {
        'name': _name.text.trim(),
        'username': _username.text.trim(),
        'bio': _bio.text.trim(),
        'website': _website.text.trim(),
        'phone': _phone.text.trim(),
        'avatar': _avatar,
      });
      if (!mounted) return;
      AppScope.read(context).setMe(User.fromJson(r['user'] as Json));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(String label, TextEditingController c, {int maxLines = 1, int? maxLength, TextInputType? keyboard, String? note}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 6),
          child: Text(
            label,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.fgMuted),
          ),
        ),
        GlassField(controller: c, maxLines: maxLines, maxLength: maxLength, keyboard: keyboard),
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
            child: Text(note, style: TextStyle(fontSize: 12, color: context.fgMuted)),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final preview = User(id: _me.id, username: _username.text, avatar: _avatar);
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(
        title: context.t('edit_profile'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: GlassButton(label: context.t('done'), expand: false, height: 36, loading: _saving, onTap: _save),
          ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(14, topInset(context), 14, bottomInset(context)),
        children: [
          Center(
            child: GestureDetector(
              onTap: _pickAvatar,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Avatar(user: preview, size: 104, ring: 'none'),
                  if (_uploading) const CircularProgressIndicator(),
                ],
              ),
            ),
          ),
          Center(
            child: TextButton(onPressed: _pickAvatar, child: Text(context.t('change_photo'))),
          ),
          const SizedBox(height: 8),
          _field(context.t('full_name'), _name, maxLength: 60),
          _field(context.t('username'), _username, maxLength: 30),
          _field(context.t('bio'), _bio, maxLines: 4, maxLength: 150),
          _field(context.t('website'), _website),
          _field(context.t('phone'), _phone, keyboard: TextInputType.phone, note: context.t('phone_private')),
        ],
      ),
    );
  }
}
