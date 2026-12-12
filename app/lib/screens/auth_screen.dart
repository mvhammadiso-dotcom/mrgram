import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/glass.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool _register = false;
  bool _loading = false;
  bool _showPass = false;
  String? _error;
  final _login = TextEditingController();
  final _username = TextEditingController();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _pass = TextEditingController();

  Future<void> _submit() async {
    final s = AppScope.read(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = _register
          ? await Api.instance.post('/auth/register', {
              'username': _username.text.trim(),
              'name': _name.text.trim(),
              'email': _email.text.trim(),
              'password': _pass.text,
              'lang': s.lang,
            })
          : await Api.instance.post('/auth/login', {'login': _login.text.trim(), 'password': _pass.text});
      if (r['admin'] == true) {
        await s.adminLoggedIn(r['token'] as String);
      } else {
        await s.loggedIn(r['token'] as String, User.fromJson(r['user'] as Json));
      }
    } catch (e) {
      if (mounted) setState(() => _error = context.err(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _editServer() async {
    final c = TextEditingController(text: Api.instance.baseUrl);
    await showGlassSheet(context, (ctx) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(ctx.t('server'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: ctx.fg)),
          const SizedBox(height: 12),
          GlassField(controller: c, hint: 'https://mrgram.onrender.com', keyboard: TextInputType.url),
          const SizedBox(height: 14),
          GlassButton(
            label: ctx.t('save'),
            onTap: () async {
              await Api.instance.setBaseUrl(c.text);
              if (ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ]),
      );
    });
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Stack(children: [
          Positioned(
            top: 4,
            right: 8,
            child: Row(children: [
              PopupMenuButton<String>(
                initialValue: s.lang,
                onSelected: s.setLang,
                itemBuilder: (_) => [
                  for (final e in kLanguages.entries) PopupMenuItem(value: e.key, child: Text(e.value)),
                ],
                child: Glass(
                  radius: 18,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(children: [
                    Icon(Icons.language_rounded, size: 18, color: context.fg),
                    const SizedBox(width: 6),
                    Text(kLanguages[s.lang]!, style: TextStyle(color: context.fg, fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
              GlassIconButton(icon: Icons.dns_rounded, onTap: _editServer),
            ]),
          ),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 60, 20, 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(children: [
                  const MrgramMark(size: 84),
                  const SizedBox(height: 14),
                  const MrgramLogo(size: 40),
                  const SizedBox(height: 6),
                  Text(context.t('tagline'), textAlign: TextAlign.center, style: TextStyle(color: context.fgMuted)),
                  const SizedBox(height: 26),
                  Glass(
                    radius: 30,
                    padding: const EdgeInsets.all(18),
                    child: AnimatedSize(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOutCubic,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        if (_register) ...[
                          GlassField(
                            controller: _username,
                            hint: context.t('username'),
                            prefix: Icon(Icons.alternate_email_rounded, size: 20, color: context.fgMuted),
                          ),
                          const SizedBox(height: 10),
                          GlassField(
                            controller: _name,
                            hint: context.t('full_name'),
                            prefix: Icon(Icons.badge_outlined, size: 20, color: context.fgMuted),
                          ),
                          const SizedBox(height: 10),
                          GlassField(
                            controller: _email,
                            hint: context.t('email'),
                            keyboard: TextInputType.emailAddress,
                            prefix: Icon(Icons.mail_outline_rounded, size: 20, color: context.fgMuted),
                          ),
                        ] else
                          GlassField(
                            controller: _login,
                            hint: context.t('login_hint'),
                            prefix: Icon(Icons.person_outline_rounded, size: 20, color: context.fgMuted),
                          ),
                        const SizedBox(height: 10),
                        GlassField(
                          controller: _pass,
                          hint: context.t('password'),
                          obscure: !_showPass,
                          onSubmitted: (_) => _submit(),
                          prefix: Icon(Icons.lock_outline_rounded, size: 20, color: context.fgMuted),
                          suffix: IconButton(
                            icon: Icon(_showPass ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                                size: 20, color: context.fgMuted),
                            onPressed: () => setState(() => _showPass = !_showPass),
                          ),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Text(_error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Brand.like, fontWeight: FontWeight.w600)),
                        ],
                        const SizedBox(height: 16),
                        GlassButton(
                          label: context.t(_register ? 'register' : 'login'),
                          loading: _loading,
                          onTap: _submit,
                        ),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(context.t(_register ? 'have_account' : 'no_account'), style: TextStyle(color: context.fgMuted)),
                    TextButton(
                      onPressed: () => setState(() {
                        _register = !_register;
                        _error = null;
                      }),
                      child: Text(context.t(_register ? 'login' : 'register'),
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ]),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
