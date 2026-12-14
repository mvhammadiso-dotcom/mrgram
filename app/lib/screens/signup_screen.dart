import 'dart:async';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/countries.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/glass.dart';
import 'home_shell.dart';

enum _S { birthday, name, username, phone, email, password, code, photo, follow, bio }

/// Yangi akkaunt: bosqichma-bosqich (tug'ilgan kun → ism → @nom → davlat va telefon → email → parol → kod →
/// rasm → 5 ta tavsiya → bio → profil). Google orqali kelsa — email, parol va kod so'ralmaydi.
class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key, this.googleToken, this.googleEmail = '', this.googleName = ''});
  final String? googleToken;
  final String googleEmail;
  final String googleName;
  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

const _kDomains = [
  '@gmail.com',
  '@mail.ru',
  '@icloud.com',
  '@yandex.ru',
  '@outlook.com',
  '@yahoo.com',
  '@inbox.ru',
  '@list.ru',
  '@bk.ru',
  '@hotmail.com',
  '@proton.me',
  '@yandex.com',
  '@rambler.ru',
  '@ya.ru',
];

class _SignupScreenState extends State<SignupScreen> {
  late final List<_S> _steps = widget.googleToken != null
      ? const [_S.birthday, _S.name, _S.username, _S.phone, _S.photo, _S.follow, _S.bio]
      : const [_S.birthday, _S.name, _S.username, _S.phone, _S.email, _S.password, _S.code, _S.photo, _S.follow, _S.bio];
  int _i = 0;
  _S get _step => _steps[_i];

  bool _busy = false;
  String? _error;

  // tug'ilgan kun
  final _now = DateTime.now();
  late int _day = 1, _month = 1, _year = _now.year - 18;
  late final _dayC = FixedExtentScrollController(initialItem: 0);
  late final _monthC = FixedExtentScrollController(initialItem: 0);
  late final _yearC = FixedExtentScrollController(initialItem: 18);

  // ism, nom
  late final _name = TextEditingController(text: widget.googleName);
  final _username = TextEditingController();
  Timer? _unDebounce;
  String _unState = 'idle'; // idle | checking | free | taken | invalid
  List<String> _suggestions = const [];

  // davlat va telefon
  Country _country = kCountries.first;
  final _countrySearch = TextEditingController();
  final _countryC = FixedExtentScrollController();
  final _phone = TextEditingController();
  final _phoneFocus = FocusNode();
  final _searchFocus = FocusNode();

  // email va parol
  final _emailLocal = TextEditingController();
  int _domain = 0;
  final _domainC = FixedExtentScrollController();
  final _pass = TextEditingController();
  bool _showPass = false;
  final _code = TextEditingController();
  String _pendingEmail = '';
  int _cooldown = 0;
  Timer? _timer;

  // akkaunt yaratilgandan keyin
  String? _token;
  User? _user;
  String? _prevToken;
  bool _done = false;
  List<User>? _suggest;
  final Set<int> _picked = {};
  final _bio = TextEditingController();

  @override
  void dispose() {
    _unDebounce?.cancel();
    _timer?.cancel();
    // oxirigacha bormay chiqib ketsa — avvalgi akkaunt tokeni qaytariladi
    if (_token != null && !_done) Api.instance.token = _prevToken;
    for (final c in [_name, _username, _countrySearch, _phone, _emailLocal, _pass, _code, _bio]) {
      c.dispose();
    }
    for (final c in [_dayC, _monthC, _yearC, _countryC, _domainC]) {
      c.dispose();
    }
    _phoneFocus.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  // ---------- yordamchilar ----------
  int get _daysInMonth => DateTime(_year, _month + 1, 0).day;
  int get _age {
    final d = _day.clamp(1, _daysInMonth);
    var a = _now.year - _year;
    if (_now.month < _month || (_now.month == _month && _now.day < d)) a--;
    return a;
  }

  String get _birthday => '$_year-${'$_month'.padLeft(2, '0')}-${'${_day.clamp(1, _daysInMonth)}'.padLeft(2, '0')}';
  String get _un => _username.text.replaceAll('@', '').trim().toLowerCase();
  String get _phoneDigits => _phone.text.replaceAll(RegExp(r'\D'), '');
  String get _email {
    final l = _emailLocal.text.trim().toLowerCase();
    return l.contains('@') ? l : '$l${_kDomains[_domain]}';
  }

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

  void _goNext() {
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      if (_i < _steps.length - 1) _i++;
    });
    if (_step == _S.follow && _suggest == null) _loadSuggestions();
  }

  void _back() {
    // akkaunt yaratilgach orqaga qaytilmaydi (faqat "Tashlab ketish")
    if (_token != null || _i == 0) {
      if (_token == null) Navigator.of(context).maybePop();
      return;
    }
    setState(() {
      _error = null;
      _i--;
      if (_step == _S.code) _i--; // kod bosqichiga orqaga emas — parolga
    });
  }

  Future<void> _run(Future<void> Function() fn) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await fn();
    } catch (e) {
      if (mounted) setState(() => _error = context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, dynamic> get _fields => {
    'birthday': _birthday,
    'name': _name.text.trim(),
    'username': _un,
    'country': _country.code,
    'phone': _phoneDigits.isEmpty ? '' : '+${_country.dial}$_phoneDigits',
    'lang': AppScope.read(context).lang,
  };

  void _created(Json r) {
    _prevToken = Api.instance.token;
    _token = r['token'] as String;
    _user = User.fromJson(r['user'] as Json);
    // keyingi bosqichlar (rasm, obuna, bio) shu yangi akkaunt nomidan bajariladi
    Api.instance.token = _token;
    // kod bosqichini o'tkazib, rasmga
    setState(() => _i = _steps.indexOf(_S.photo) - 1);
    _goNext();
  }

  Future<void> _finish() async {
    final s = AppScope.read(context);
    _done = true;
    HomeShell.startTab = HomeShellState.profileTab;
    final nav = Navigator.of(context);
    await s.loggedIn(_token!, _user!);
    nav.popUntil((r) => r.isFirst);
  }

  // ---------- bosqichlar amallari ----------
  Future<void> _next() async {
    switch (_step) {
      case _S.birthday:
        if (_age < 13) return setState(() => _error = context.t('e_too_young'));
        _goNext();
      case _S.name:
        if (_name.text.trim().isEmpty) return;
        _goNext();
      case _S.username:
        if (_unState != 'free') return;
        _goNext();
      case _S.phone:
        if (widget.googleToken != null) {
          return _run(() async {
            final r = await Api.instance.post('/auth/google', {'idToken': widget.googleToken, ..._fields});
            _created(r);
          });
        }
        _goNext();
      case _S.email:
        if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(_email)) return setState(() => _error = context.t('e_bad_email'));
        _goNext();
      case _S.password:
        if (_pass.text.length < 6) return setState(() => _error = context.t('e_weak_password'));
        await _run(() async {
          final r = await Api.instance.post('/auth/register', {..._fields, 'email': _email, 'password': _pass.text});
          if (r['verify'] == true) {
            _pendingEmail = '${r['email']}';
            _code.clear();
            _goNext();
            _startCooldown();
          } else {
            _created(r);
          }
        });
      case _S.code:
        await _run(() async {
          final r = await Api.instance.post('/auth/register/verify', {'email': _pendingEmail, 'code': _code.text.trim()});
          _created(r);
        });
      case _S.photo:
        _goNext();
      case _S.follow:
        await _run(() async {
          for (final u in (_suggest ?? const <User>[]).where((u) => _picked.contains(u.id))) {
            await Api.instance.post('/users/${u.username}/follow').catchError((_) => <String, dynamic>{});
          }
          _goNext();
        });
      case _S.bio:
        await _run(() async {
          if (_bio.text.trim().isNotEmpty) {
            final r = await Api.instance.patch('/auth/me', {'bio': _bio.text.trim()});
            _user = User.fromJson(r['user'] as Json);
          }
          await _finish();
        });
    }
  }

  bool get _canNext => switch (_step) {
    _S.name => _name.text.trim().isNotEmpty,
    _S.username => _unState == 'free',
    _S.phone => _phoneDigits.isEmpty || _phoneDigits.length >= (_country.digits > 0 ? _country.digits : 6),
    _S.email => _emailLocal.text.trim().isNotEmpty,
    _S.password => _pass.text.length >= 6,
    _S.code => _code.text.trim().length == 6,
    _S.photo => (_user?.avatar ?? '').isNotEmpty,
    _ => true,
  };

  bool get _canSkip => switch (_step) {
    _S.phone => true,
    _S.photo || _S.follow || _S.bio => true,
    _ => false,
  };

  void _skip() {
    if (_step == _S.phone) {
      _phone.clear();
      _next();
    } else if (_step == _S.bio) {
      _bio.clear();
      _next();
    } else {
      _goNext();
    }
  }

  void _checkUsername() {
    _unDebounce?.cancel();
    final u = _un;
    if (u.isEmpty) return setState(() => _unState = 'idle');
    if (u.length < 5) {
      return setState(() {
        _unState = 'invalid';
        _suggestions = const [];
      });
    }
    setState(() => _unState = 'checking');
    _unDebounce = Timer(const Duration(milliseconds: 350), () async {
      try {
        final r = await Api.instance.get('/auth/username', {'u': u});
        if (!mounted || _un != u) return;
        setState(() {
          _unState = r['valid'] != true ? 'invalid' : (r['available'] == true ? 'free' : 'taken');
          _suggestions = ((r['suggestions'] as List?) ?? const []).map((e) => '$e').toList();
        });
      } catch (_) {
        if (mounted && _un == u) setState(() => _unState = 'idle');
      }
    });
  }

  Future<void> _pickPhoto() async {
    final src = await showGlassSheet<ImageSource>(
      context,
      (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Icon(Icons.photo_library_outlined, color: ctx.fg),
            title: Text(ctx.t('gallery'), style: TextStyle(color: ctx.fg)),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
          ListTile(
            leading: Icon(Icons.photo_camera_outlined, color: ctx.fg),
            title: Text(ctx.t('camera'), style: TextStyle(color: ctx.fg)),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
    if (src == null) return;
    final x = await ImagePicker().pickImage(source: src, maxWidth: 800, maxHeight: 800, imageQuality: 88);
    if (x == null) return;
    await _run(() async {
      final up = await Api.instance.upload(await x.readAsBytes(), x.mimeType ?? mimeFromName(x.name));
      final r = await Api.instance.patch('/auth/me', {'avatar': up['url']});
      _user = User.fromJson(r['user'] as Json);
    });
  }

  Future<void> _loadSuggestions() async {
    try {
      final r = await Api.instance.get('/users/suggestions');
      final list = ((r['users'] as List?) ?? const []).cast<Json>().map(User.fromJson).take(5).toList();
      if (!mounted) return;
      setState(() => _suggest = list);
      // tavsiya yo'q (yangi tarmoq) — bosqich o'tkazib yuboriladi
      if (list.isEmpty && _step == _S.follow) _goNext();
    } catch (_) {
      if (mounted) setState(() => _suggest = const []);
    }
  }

  Future<void> _typeInto(String title, TextInputType kb, void Function(String) apply) async {
    final c = TextEditingController();
    final v = await showGlassSheet<String>(
      context,
      (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ctx.fg),
            ),
            const SizedBox(height: 12),
            GlassField(controller: c, keyboard: kb, autofocus: true, onSubmitted: (s) => Navigator.pop(ctx, s)),
            const SizedBox(height: 12),
            GlassButton(label: ctx.t('done'), onTap: () => Navigator.pop(ctx, c.text)),
          ],
        ),
      ),
    );
    c.dispose();
    if (v != null && v.trim().isNotEmpty) apply(v.trim());
  }

  List<String> _months(BuildContext context) => switch (AppScope.read(context).lang) {
    'ru' => const ['Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь', 'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь'],
    'en' => const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'],
    _ => const ['Yanvar', 'Fevral', 'Mart', 'Aprel', 'May', 'Iyun', 'Iyul', 'Avgust', 'Sentabr', 'Oktabr', 'Noyabr', 'Dekabr'],
  };

  // ---------- ko'rinish ----------
  (String, String) _texts(BuildContext context) => switch (_step) {
    _S.birthday => (context.t('su_birthday'), context.t('su_birthday_hint')),
    _S.name => (context.t('su_name'), context.t('su_name_hint')),
    _S.username => (context.t('su_username'), context.t('su_username_hint')),
    _S.phone => (context.t('su_phone'), context.t('su_phone_hint')),
    _S.email => (context.t('su_email'), context.t('su_email_hint')),
    _S.password => (context.t('su_password'), context.t('su_password_hint')),
    _S.code => (context.t('verify_email'), context.t('code_sent_to', {'email': _pendingEmail})),
    _S.photo => (context.t('su_photo'), context.t('su_photo_hint')),
    _S.follow => (context.t('su_follow'), context.t('su_follow_hint')),
    _S.bio => (context.t('su_bio'), context.t('su_bio_hint')),
  };

  Widget _body(BuildContext context) => switch (_step) {
    _S.birthday => _birthdayStep(context),
    _S.name => GlassField(
      controller: _name,
      hint: context.t('full_name'),
      autofocus: true,
      maxLength: 60,
      autofill: const [AutofillHints.name],
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _next(),
    ),
    _S.username => _usernameStep(context),
    _S.phone => _phoneStep(context),
    _S.email => _emailStep(context),
    _S.password => GlassField(
      controller: _pass,
      hint: context.t('password'),
      obscure: !_showPass,
      autofocus: true,
      autofill: const [AutofillHints.newPassword],
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _next(),
      prefix: Icon(Icons.lock_outline_rounded, size: 19, color: context.fgMuted),
      suffix: IconButton(
        visualDensity: VisualDensity.compact,
        icon: Icon(_showPass ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 19, color: context.fgMuted),
        onPressed: () => setState(() => _showPass = !_showPass),
      ),
    ),
    _S.code => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassField(
          controller: _code,
          hint: '6 ••••••',
          keyboard: TextInputType.number,
          maxLength: 6,
          autofocus: true,
          autofill: const [AutofillHints.oneTimeCode],
          onChanged: (v) {
            setState(() {});
            if (v.trim().length == 6) _next();
          },
          prefix: Icon(Icons.pin_outlined, size: 19, color: context.fgMuted),
        ),
        TextButton(
          onPressed: _cooldown > 0 || _busy
              ? null
              : () => _run(() async {
                  await Api.instance.post('/auth/code/resend', {'email': _pendingEmail, 'purpose': 'signup'});
                  _startCooldown();
                }),
          child: Text(
            _cooldown > 0 ? context.t('resend_in', {'n': '$_cooldown'}) : context.t('resend_code'),
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _cooldown > 0 ? context.fgMuted : context.fg),
          ),
        ),
      ],
    ),
    _S.photo => Center(
      child: GestureDetector(
        onTap: _pickPhoto,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            (_user?.avatar ?? '').isNotEmpty
                ? Avatar(user: _user, size: 140, ring: 'none')
                : Glass(
                    radius: 70,
                    shadow: false,
                    strength: 1.3,
                    child: SizedBox(width: 140, height: 140, child: Icon(Icons.person_rounded, size: 72, color: context.fgMuted)),
                  ),
            Positioned(
              right: 4,
              bottom: 4,
              child: GlassPill(circle: true, width: 38, height: 38, child: Icon(Icons.add_rounded, color: context.onPill)),
            ),
          ],
        ),
      ),
    ),
    _S.follow => _followStep(context),
    _S.bio => GlassField(controller: _bio, hint: context.t('bio'), maxLines: 4, maxLength: 150, autofocus: true),
  };

  Widget _wheel({
    required FixedExtentScrollController controller,
    required int count,
    required String Function(int) label,
    required ValueChanged<int> onChanged,
    VoidCallback? onTap,
    double height = 200,
    double fontSize = 19,
  }) {
    return SizedBox(
      height: height,
      child: GestureDetector(
        onTap: onTap,
        child: ListWheelScrollView.useDelegate(
          controller: controller,
          itemExtent: 42,
          diameterRatio: 1.5,
          perspective: 0.004,
          overAndUnderCenterOpacity: 0.38,
          physics: const FixedExtentScrollPhysics(),
          onSelectedItemChanged: (i) {
            HapticFeedback.selectionClick();
            onChanged(i);
          },
          childDelegate: ListWheelChildBuilderDelegate(
            childCount: count,
            builder: (context, i) => Center(
              child: Text(
                label(i),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600, color: context.fg),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Tanlangan qator ortidagi shisha chiziq
  Widget _wheelFrame({required Widget child, double height = 200}) => SizedBox(
    height: height,
    child: Stack(
      alignment: Alignment.center,
      children: [
        IgnorePointer(
          child: Glass(radius: 14, shadow: false, strength: 1.4, child: const SizedBox(height: 44, width: double.infinity)),
        ),
        child,
      ],
    ),
  );

  Widget _birthdayStep(BuildContext context) {
    final months = _months(context);
    final years = _now.year - 1900 + 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Center(
                child: Text(context.t('day'), style: TextStyle(color: context.fgMuted, fontSize: 12.5)),
              ),
            ),
            Expanded(
              flex: 2,
              child: Center(
                child: Text(context.t('month'), style: TextStyle(color: context.fgMuted, fontSize: 12.5)),
              ),
            ),
            Expanded(
              flex: 2,
              child: Center(
                child: Text(context.t('year'), style: TextStyle(color: context.fgMuted, fontSize: 12.5)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        _wheelFrame(
          child: Row(
            children: [
              Expanded(
                child: _wheel(
                  controller: _dayC,
                  count: 31,
                  label: (i) => '${i + 1}',
                  onChanged: (i) => setState(() => _day = i + 1),
                  onTap: () => _typeInto(context.t('day'), TextInputType.number, (v) {
                    final d = int.tryParse(v);
                    if (d != null && d >= 1 && d <= 31) _dayC.jumpToItem(d - 1);
                  }),
                ),
              ),
              Expanded(
                flex: 2,
                child: _wheel(
                  controller: _monthC,
                  count: 12,
                  label: (i) => months[i],
                  onChanged: (i) => setState(() => _month = i + 1),
                  onTap: () => _typeInto(context.t('month'), TextInputType.text, (v) {
                    final n = int.tryParse(v);
                    var m = n != null && n >= 1 && n <= 12 ? n - 1 : -1;
                    if (m < 0) m = months.indexWhere((x) => x.toLowerCase().startsWith(v.toLowerCase()));
                    if (m >= 0) _monthC.jumpToItem(m);
                  }),
                ),
              ),
              Expanded(
                flex: 2,
                child: _wheel(
                  controller: _yearC,
                  count: years,
                  label: (i) => '${_now.year - i}',
                  onChanged: (i) => setState(() => _year = _now.year - i),
                  onTap: () => _typeInto(context.t('year'), TextInputType.number, (v) {
                    final y = int.tryParse(v);
                    if (y != null && y >= 1900 && y <= _now.year) _yearC.jumpToItem(_now.year - y);
                  }),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          context.t('years_old', {'n': '${_age < 0 ? 0 : _age}'}),
          textAlign: TextAlign.center,
          style: TextStyle(color: context.fg, fontWeight: FontWeight.w700, fontSize: 15),
        ),
      ],
    );
  }

  Widget _usernameStep(BuildContext context) {
    final (msg, color) = switch (_unState) {
      'free' => ('✓ @$_un — ${context.t('un_free')}', Brand.online),
      'taken' => (context.t('un_taken'), Brand.like),
      'invalid' => (context.t('username_rule'), Brand.like),
      'checking' => ('…', context.fgMuted),
      _ => (context.t('username_rule'), context.fgMuted),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassField(
          controller: _username,
          hint: '@username',
          autofocus: true,
          maxLength: 31,
          autofill: const [AutofillHints.newUsername],
          inputFormatters: [_AtFormatter()],
          onChanged: (_) => _checkUsername(),
          onSubmitted: (_) => _next(),
          suffix: _unState == 'free' ? const Icon(Icons.check_circle_rounded, color: Brand.online, size: 20) : null,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
          child: Text(
            msg,
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color),
          ),
        ),
        if (_unState == 'taken' && _suggestions.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
            child: Text(context.t('un_suggest'), style: TextStyle(fontSize: 12.5, color: context.fgMuted)),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in _suggestions)
                GestureDetector(
                  onTap: () {
                    _username.value = TextEditingValue(
                      text: '@$s',
                      selection: TextSelection.collapsed(offset: s.length + 1),
                    );
                    _checkUsername();
                  },
                  child: LiquidPress(
                    grow: 0.08,
                    child: Glass(
                      radius: 16,
                      shadow: false,
                      strength: 1.3,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Text(
                        '@$s',
                        style: TextStyle(color: context.fg, fontWeight: FontWeight.w600, fontSize: 13.5),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _phoneStep(BuildContext context) {
    final lang = AppScope.read(context).lang;
    final q = _countrySearch.text.trim();
    final found = q.isEmpty ? const <Country>[] : kCountries.where((c) => c.matches(q)).take(6).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassField(
          controller: _countrySearch,
          focusNode: _searchFocus,
          hint: context.t('country_search'),
          prefix: Icon(Icons.search_rounded, size: 19, color: context.fgMuted),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        if (q.isNotEmpty)
          Glass(
            radius: 16,
            shadow: false,
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                if (found.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(context.t('nothing_found'), style: TextStyle(color: context.fgMuted)),
                  ),
                for (final c in found)
                  ListTile(
                    dense: true,
                    leading: Text(c.flag, style: const TextStyle(fontSize: 22)),
                    title: Text(
                      c.name(lang),
                      style: TextStyle(color: context.fg, fontWeight: FontWeight.w600),
                    ),
                    trailing: Text('+${c.dial}', style: TextStyle(color: context.fgMuted)),
                    onTap: () {
                      final i = kCountries.indexOf(c);
                      setState(() {
                        _country = c;
                        _countrySearch.clear();
                      });
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (_countryC.hasClients) _countryC.jumpToItem(i);
                        _phoneFocus.requestFocus();
                      });
                    },
                  ),
              ],
            ),
          )
        else
          _wheelFrame(
            height: 168,
            child: _wheel(
              controller: _countryC,
              count: kCountries.length,
              height: 168,
              fontSize: 16.5,
              label: (i) => '${kCountries[i].flag}  ${kCountries[i].name(lang)}  +${kCountries[i].dial}',
              onChanged: (i) => setState(() => _country = kCountries[i]),
              onTap: () => _searchFocus.requestFocus(),
            ),
          ),
        const SizedBox(height: 12),
        GlassField(
          controller: _phone,
          focusNode: _phoneFocus,
          keyboard: TextInputType.phone,
          hint: _country.mask.isEmpty ? context.t('phone') : _country.mask,
          autofill: const [AutofillHints.telephoneNumberNational],
          inputFormatters: [_PhoneFormatter(_country)],
          onChanged: (_) => setState(() {}),
          prefix: Text(
            '${_country.flag} +${_country.dial}',
            style: TextStyle(color: context.fg, fontWeight: FontWeight.w700, fontSize: 15),
          ),
        ),
      ],
    );
  }

  Widget _emailStep(BuildContext context) {
    final custom = _emailLocal.text.contains('@');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: GlassField(
                controller: _emailLocal,
                hint: context.t('email_name'),
                keyboard: TextInputType.emailAddress,
                autofocus: true,
                autofill: const [AutofillHints.email],
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _next(),
              ),
            ),
            const SizedBox(width: 8),
            AnimatedOpacity(
              opacity: custom ? 0.25 : 1,
              duration: const Duration(milliseconds: 180),
              child: SizedBox(
                width: 142,
                child: _wheelFrame(
                  height: 132,
                  child: _wheel(
                    controller: _domainC,
                    count: _kDomains.length,
                    height: 132,
                    fontSize: 14.5,
                    label: (i) => _kDomains[i],
                    onChanged: (i) => setState(() => _domain = i),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (_emailLocal.text.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 0),
            child: Text(
              _email,
              style: TextStyle(color: context.fg, fontWeight: FontWeight.w600),
            ),
          ),
      ],
    );
  }

  Widget _followStep(BuildContext context) {
    final list = _suggest;
    if (list == null) return const Padding(padding: EdgeInsets.all(30), child: Loader());
    return Glass(
      radius: 18,
      shadow: false,
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          for (final u in list)
            ListTile(
              onTap: () => setState(() => _picked.contains(u.id) ? _picked.remove(u.id) : _picked.add(u.id)),
              leading: Avatar(user: u, size: 44, ring: 'none'),
              title: NameBadge(
                u.username,
                verified: u.verified,
                style: TextStyle(color: context.fg, fontWeight: FontWeight.w700),
              ),
              subtitle: u.name.isEmpty ? null : Text(u.name, style: TextStyle(color: context.fgMuted, fontSize: 12.5)),
              trailing: Icon(
                _picked.contains(u.id) ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
                color: _picked.contains(u.id) ? context.fg : context.fgMuted,
                size: 26,
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final (title, sub) = _texts(context);
    final last = _i == _steps.length - 1;
    return PopScope(
      canPop: _token == null && _i == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 14, 0),
                child: Row(
                  children: [
                    if (_token == null) GlassIconButton(icon: Icons.arrow_back_rounded, onTap: _back) else const SizedBox(width: 44, height: 44),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Row(
                        children: [
                          for (var k = 0; k < _steps.length; k++)
                            Expanded(
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 260),
                                margin: const EdgeInsets.symmetric(horizontal: 2),
                                height: 4,
                                decoration: BoxDecoration(
                                  color: k <= _i ? context.fg : context.fg.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 26, 22, 16),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        switchInCurve: Curves.easeOutCubic,
                        transitionBuilder: (child, a) => FadeTransition(
                          opacity: a,
                          child: SlideTransition(
                            position: Tween(begin: const Offset(0.06, 0), end: Offset.zero).animate(a),
                            child: child,
                          ),
                        ),
                        child: Column(
                          key: ValueKey(_step),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              title,
                              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.4, color: context.fg),
                            ),
                            const SizedBox(height: 6),
                            Text(sub, style: TextStyle(fontSize: 14, color: context.fgMuted, height: 1.3)),
                            const SizedBox(height: 22),
                            _body(context),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Brand.like, fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
                child: Column(
                  children: [
                    GlassButton(label: context.t(last ? 'done' : 'next'), height: 50, loading: _busy, onTap: _canNext ? _next : null),
                    if (_canSkip)
                      TextButton(
                        onPressed: _busy ? null : _skip,
                        child: Text(
                          context.t('skip'),
                          style: TextStyle(color: context.fg, fontWeight: FontWeight.w600),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "@" o'zi qo'yiladi (foydalanuvchi "@" bilan yozsa — ikkinchisi qo'shilmaydi), kichik harf, ruxsat etilgan belgilar
class _AtFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final body = newValue.text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9._]'), '');
    final text = body.isEmpty ? '' : '@$body';
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// Telefon raqami davlat niqobi bo'yicha guruhlanadi: 90 123 45 67
class _PhoneFormatter extends TextInputFormatter {
  _PhoneFormatter(this.country);
  final Country country;
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    var d = newValue.text.replaceAll(RegExp(r'\D'), '');
    if (country.digits > 0 && d.length > country.digits) d = d.substring(0, country.digits);
    if (d.length > 14) d = d.substring(0, 14);
    final text = country.format(d);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
