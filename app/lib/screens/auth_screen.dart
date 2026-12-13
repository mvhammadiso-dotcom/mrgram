import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import 'signup_screen.dart';

enum _Mode { login, forgot, reset }

/// Kirish / ro'yxatdan o'tish. [addAccount] — qurilmaga yana bitta akkaunt qo'shish (orqaga tugmasi bilan).
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, this.addAccount = false});
  final bool addAccount;
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  _Mode _mode = _Mode.login;
  bool _loading = false;
  bool _showPass = false;
  String? _error;
  String? _netRaw;
  String? _info;
  String _pendingEmail = '';
  int _cooldown = 0;
  Timer? _timer;

  final _login = TextEditingController();
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _code = TextEditingController();

  /// Google orqali kirish (server GOOGLE_CLIENT_ID berilgan bo'lsa; hozircha faqat telefon ilovasida)
  String _googleId = '';
  static bool _googleReady = false;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) {
      Api.instance
          .get('/auth/options')
          .then((r) {
            if (mounted) setState(() => _googleId = '${r['google'] ?? ''}');
          })
          .catchError((_) {});
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in [_login, _email, _pass, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _google() => _run(() async {
    final g = GoogleSignIn.instance;
    if (!_googleReady) {
      await g.initialize(serverClientId: _googleId.split(',').first.trim());
      _googleReady = true;
    }
    final GoogleSignInAccount acc;
    try {
      acc = await g.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return;
      rethrow;
    }
    final idToken = acc.authentication.idToken;
    if (idToken == null) throw ApiException(401, 'bad_google_token');
    final r = await Api.instance.post('/auth/google', {'idToken': idToken});
    if (r['needProfile'] == true) {
      if (!mounted) return;
      await push(context, SignupScreen(googleToken: idToken, googleEmail: '${r['email']}', googleName: '${r['name'] ?? ''}'));
      // ro'yxatdan o'tishni oxirigacha qilmasa — keyingi safar boshqa Google akkaunt tanlash mumkin bo'lsin
      await g.signOut().catchError((_) {});
    } else {
      await _finish(r);
    }
  });

  void _go(_Mode m) => setState(() {
    _mode = m;
    _error = null;
    _info = null;
  });

  void _startCooldown() {
    _timer?.cancel();
    setState(() => _cooldown = 60);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || _cooldown <= 1) {
        t.cancel();
        if (mounted) setState(() => _cooldown = 0);
        return;
      }
      setState(() => _cooldown--);
    });
  }

  Future<void> _finish(Json r) async {
    final s = AppScope.read(context);
    if (r['admin'] == true) {
      await s.adminLoggedIn(r['token'] as String);
    } else {
      await s.loggedIn(r['token'] as String, User.fromJson(r['user'] as Json));
    }
    if (widget.addAccount && mounted) Navigator.of(context).pop();
  }

  Future<void> _run(Future<void> Function() fn) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
      _info = null;
    });
    try {
      await fn();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = context.err(e);
          _netRaw = e is ApiException && e.status == 0 ? Api.instance.lastNetError : null;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _submit() => _run(() async {
    switch (_mode) {
      case _Mode.login:
        final r = await Api.instance.post('/auth/login', {'login': _login.text.trim(), 'password': _pass.text});
        await _finish(r);
      case _Mode.forgot:
        final r = await Api.instance.post('/auth/password/forgot', {'email': _email.text.trim()});
        _pendingEmail = '${r['email']}';
        _code.clear();
        _pass.clear();
        _go(_Mode.reset);
        _startCooldown();
      case _Mode.reset:
        final r = await Api.instance.post('/auth/password/reset', {'email': _pendingEmail, 'code': _code.text.trim(), 'password': _pass.text});
        await _finish(r);
    }
  });

  Future<void> _resend() => _run(() async {
    await Api.instance.post('/auth/code/resend', {'email': _pendingEmail, 'purpose': 'reset'});
    _startCooldown();
    if (mounted) setState(() => _info = context.t('code_resent'));
  });

  Widget _passField() => GlassField(
    controller: _pass,
    hint: context.t(_mode == _Mode.reset ? 'new_password' : 'password'),
    obscure: !_showPass,
    autofill: [_mode == _Mode.login ? AutofillHints.password : AutofillHints.newPassword],
    onSubmitted: (_) => _submit(),
    prefix: Icon(Icons.lock_outline_rounded, size: 19, color: context.fgMuted),
    suffix: IconButton(
      visualDensity: VisualDensity.compact,
      icon: Icon(_showPass ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 19, color: context.fgMuted),
      onPressed: () => setState(() => _showPass = !_showPass),
    ),
  );

  Widget _codeField() => GlassField(
    controller: _code,
    hint: '6 ••••••',
    keyboard: TextInputType.number,
    maxLength: 6,
    autofocus: true,
    autofill: const [AutofillHints.oneTimeCode],
    onSubmitted: (_) => _submit(),
    prefix: Icon(Icons.pin_outlined, size: 19, color: context.fgMuted),
  );

  List<Widget> _fields() {
    const gap = SizedBox(height: 8);
    switch (_mode) {
      case _Mode.login:
        return [
          GlassField(
            controller: _login,
            hint: context.t('login_hint'),
            autofill: const [AutofillHints.username, AutofillHints.email, AutofillHints.telephoneNumber],
            textInputAction: TextInputAction.next,
            prefix: Icon(Icons.person_outline_rounded, size: 19, color: context.fgMuted),
          ),
          gap,
          _passField(),
        ];
      case _Mode.forgot:
        return [
          GlassField(
            controller: _email,
            hint: context.t('email'),
            keyboard: TextInputType.emailAddress,
            autofill: const [AutofillHints.email],
            onSubmitted: (_) => _submit(),
            prefix: Icon(Icons.mail_outline_rounded, size: 19, color: context.fgMuted),
          ),
        ];
      case _Mode.reset:
        return [_codeField(), gap, _passField()];
    }
  }

  void _back() {
    if (_mode == _Mode.forgot || _mode == _Mode.reset) return _go(_Mode.login);
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final codeStep = _mode == _Mode.reset;
    final title = _mode == _Mode.login ? '' : context.t('reset_password');
    final sub = switch (_mode) {
      _Mode.reset => context.t('code_sent_to', {'email': _pendingEmail}),
      _Mode.forgot => context.t('reset_hint'),
      _ => context.t('tagline'),
    };
    final button = switch (_mode) {
      _Mode.login => context.t('login'),
      _Mode.reset => context.t('confirm'),
      _Mode.forgot => context.t('send_code'),
    };
    final canBack = widget.addAccount || _mode != _Mode.login;
    final google = _googleId.isNotEmpty && !kIsWeb && GoogleSignIn.instance.supportsAuthenticate();
    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Stack(
          children: [
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 56, 22, 20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!codeStep && _mode != _Mode.forgot) ...[
                          const Center(child: MrgramMark(size: 64)),
                          const SizedBox(height: 10),
                          const Center(child: MrgramLogo(size: 32)),
                        ] else ...[
                          Center(
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(color: context.fg, width: 1.6),
                              ),
                              child: Icon(codeStep ? Icons.mark_email_read_outlined : Icons.lock_reset_rounded, size: 30, color: context.fg),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            title,
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: context.fg),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          sub,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: context.fgMuted, fontSize: 13.5),
                        ),
                        const SizedBox(height: 20),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _fields()),
                        ),
                        if (_mode == _Mode.login)
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: () {
                                if (_login.text.contains('@')) _email.text = _login.text.trim();
                                _go(_Mode.forgot);
                              },
                              child: Text(
                                context.t('forgot_password'),
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.fg),
                              ),
                            ),
                          )
                        else
                          const SizedBox(height: 12),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Column(
                              children: [
                                Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: Brand.like, fontWeight: FontWeight.w600, fontSize: 13),
                                ),
                                // tarmoq xatosining asl matni: skrinshotda muammo qayerdaligi ko'rinadi
                                if (_netRaw != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: SelectableText(
                                      _netRaw!,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(fontSize: 10.5, color: context.fgMuted),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        if (_info != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(
                              _info!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: context.fgMuted, fontSize: 13),
                            ),
                          ),
                        GlassButton(label: button, loading: _loading, onTap: _submit),
                        if (codeStep)
                          TextButton(
                            onPressed: _cooldown > 0 || _loading ? null : _resend,
                            child: Text(
                              _cooldown > 0 ? context.t('resend_in', {'n': '$_cooldown'}) : context.t('resend_code'),
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _cooldown > 0 ? context.fgMuted : context.fg),
                            ),
                          ),
                        if (_mode == _Mode.login) ...[
                          if (google) ...[
                            const SizedBox(height: 10),
                            GlassButton(
                              label: context.t('continue_google'),
                              icon: Icons.g_mobiledata_rounded,
                              primary: false,
                              onTap: _loading ? null : _google,
                            ),
                          ],
                          const SizedBox(height: 18),
                          Row(
                            children: [
                              Expanded(child: Divider(color: context.fg.withValues(alpha: 0.15))),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                child: Text(context.t('or'), style: TextStyle(color: context.fgMuted, fontSize: 12.5)),
                              ),
                              Expanded(child: Divider(color: context.fg.withValues(alpha: 0.15))),
                            ],
                          ),
                          const SizedBox(height: 12),
                          GlassButton(label: context.t('create_account'), primary: false, onTap: _loading ? null : () => push(context, const SignupScreen())),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (canBack)
              Positioned(
                top: 4,
                left: 4,
                child: GlassIconButton(icon: Icons.arrow_back_rounded, onTap: _back),
              ),
            Positioned(
              top: 8,
              right: 10,
              child: PopupMenuButton<String>(
                initialValue: s.lang,
                onSelected: s.setLang,
                itemBuilder: (_) => [for (final e in kLanguages.entries) PopupMenuItem(value: e.key, child: Text(e.value))],
                child: Glass(
                  radius: 16,
                  blur: 12,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.language_rounded, size: 16, color: context.fg),
                      const SizedBox(width: 5),
                      Text(
                        kLanguages[s.lang]!,
                        style: TextStyle(color: context.fg, fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
