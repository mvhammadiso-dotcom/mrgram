'use strict';
const crypto = require('node:crypto');
const express = require('express');
const { q, tx } = require('../db');
const { now, fail, hashPassword, checkPassword, createSession, auth, userFull, userById, str, normPhone, phoneFromLogin, parseWords, matchesHidden } = require('../core');
const mail = require('../mail');

const r = express.Router();
// foydalanuvchi o'zi tanlaydigan nom: kamida 6 ta belgi (admin cheklovsiz o'zgartira oladi)
const USERNAME_RE = /^[a-z0-9._]{6,30}$/;
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const CODE_TTL = 10 * 60 * 1000;
const RESEND_AFTER = 60 * 1000;
const MAX_ATTEMPTS = 5;

const wrap = (fn) => (req, res, next) => Promise.resolve(fn(req, res)).catch(next);

function validUsername(u) {
  return USERNAME_RE.test(u) && !/^[.]|[.]$|\.\./.test(u);
}

// bitta IP'dan soatiga ko'pi bilan 12 ta kod yuboriladi
const sendLog = new Map();
function limitSends(ip) {
  const t = now();
  const arr = (sendLog.get(ip) || []).filter((x) => t - x < 3600 * 1000);
  if (arr.length >= 12) fail(429, 'too_many_attempts');
  arr.push(t);
  sendLog.set(ip, arr);
}

const codeHash = (email, purpose, code) =>
  crypto.createHash('sha256').update(`${purpose}:${email}:${code}`).digest('hex');

/** Yangi 6 xonali kod yaratib emailga yuboradi */
async function issueCode(req, email, purpose, data, lang) {
  const prev = q.get('SELECT sent_at FROM email_codes WHERE email=? AND purpose=?', email, purpose);
  if (prev && now() - prev.sent_at < RESEND_AFTER) fail(429, 'code_wait');
  limitSends(req.ip);
  const code = String(crypto.randomInt(0, 1000000)).padStart(6, '0');
  q.run(
    `INSERT INTO email_codes(email,purpose,code_hash,data,attempts,sent_at,expires_at) VALUES(?,?,?,?,0,?,?)
     ON CONFLICT(email,purpose) DO UPDATE SET code_hash=excluded.code_hash,data=excluded.data,attempts=0,
     sent_at=excluded.sent_at,expires_at=excluded.expires_at`,
    email, purpose, codeHash(email, purpose, code), JSON.stringify(data || {}), now(), now() + CODE_TTL,
  );
  try {
    await mail.sendMail({ to: email, ...mail.codeMail(purpose, lang, code) });
  } catch (e) {
    console.error('Email yuborilmadi:', e.message);
    q.run('DELETE FROM email_codes WHERE email=? AND purpose=?', email, purpose);
    fail(502, 'mail_failed');
  }
}

/** Kodni tekshiradi; to'g'ri bo'lsa saqlangan ma'lumotni qaytaradi va kodni o'chiradi */
function consumeCode(email, purpose, code) {
  const row = q.get('SELECT * FROM email_codes WHERE email=? AND purpose=?', email, purpose);
  if (!row || row.expires_at < now()) fail(400, 'code_expired');
  if (row.attempts >= MAX_ATTEMPTS) fail(429, 'too_many_attempts');
  const given = codeHash(email, purpose, String(code || '').replace(/\D/g, ''));
  if (!crypto.timingSafeEqual(Buffer.from(given), Buffer.from(row.code_hash))) {
    q.run('UPDATE email_codes SET attempts=attempts+1 WHERE email=? AND purpose=?', email, purpose);
    fail(400, 'bad_code');
  }
  q.run('DELETE FROM email_codes WHERE email=? AND purpose=?', email, purpose);
  return JSON.parse(row.data || '{}');
}

function normUsername(u) {
  return String(u || '').trim().toLowerCase();
}

const phoneTaken = (phone, exceptId = 0) => !!phone && !!q.get("SELECT 1 FROM users WHERE phone=? AND phone<>'' AND id<>?", phone, exceptId);

function createUser({ username, email, phone = '', passHash, name, lang }, req) {
  if (q.get('SELECT 1 FROM users WHERE username=?', username)) fail(409, 'username_taken');
  if (q.get('SELECT 1 FROM users WHERE email=?', email)) fail(409, 'email_taken');
  if (phoneTaken(phone)) fail(409, 'phone_taken');
  const info = q.run(
    'INSERT INTO users(username,email,phone,pass_hash,name,lang,created_at) VALUES(?,?,?,?,?,?,?)',
    username, email, phone, passHash, name, lang, now(),
  );
  const uid = Number(info.lastInsertRowid);
  return { token: createSession(uid, req), user: userFull(uid, userById(uid)) };
}

/**
 * Ro'yxatdan o'tish: email va telefon raqami kiritiladi (raqamga SMS yuborilmaydi —
 * u kirish va kontaktlardan topish uchun). Email sozlangan bo'lsa — emailga kod yuboriladi va
 * {verify:true, email} qaytadi; akkaunt /register/verify'da yaratiladi.
 */
r.post('/register', wrap(async (req, res) => {
  const username = normUsername(req.body.username);
  const email = String(req.body.email || '').trim().toLowerCase();
  const password = String(req.body.password || '');
  const name = str(req.body.name, 60).trim();
  const phone = normPhone(req.body.phone);
  if (!validUsername(username)) fail(400, 'bad_username');
  if (!EMAIL_RE.test(email)) fail(400, 'bad_email');
  if (!phone) fail(400, 'phone_required');
  if (password.length < 6) fail(400, 'weak_password');
  if (q.get('SELECT 1 FROM users WHERE username=?', username)) fail(409, 'username_taken');
  if (q.get('SELECT 1 FROM users WHERE email=?', email)) fail(409, 'email_taken');
  if (phoneTaken(phone)) fail(409, 'phone_taken');
  const lang = ['uz', 'ru', 'en'].includes(req.body.lang) ? req.body.lang : 'uz';
  const data = { username, email, phone, passHash: hashPassword(password), name, lang };
  if (!mail.mailEnabled()) return res.json(createUser(data, req));
  await issueCode(req, email, 'signup', data, lang);
  res.json({ verify: true, email });
}));

r.post('/register/verify', (req, res) => {
  const email = String(req.body.email || '').trim().toLowerCase();
  const data = consumeCode(email, 'signup', req.body.code);
  res.json(createUser(data, req));
});

/** Kodni qayta yuborish (signup yoki reset) */
r.post('/code/resend', wrap(async (req, res) => {
  const email = String(req.body.email || '').trim().toLowerCase();
  const purpose = req.body.purpose === 'reset' ? 'reset' : 'signup';
  const row = q.get('SELECT data FROM email_codes WHERE email=? AND purpose=?', email, purpose);
  if (!row) fail(400, 'code_expired');
  const data = JSON.parse(row.data || '{}');
  await issueCode(req, email, purpose, data, data.lang);
  res.json({ ok: true });
}));

/** Parolni unutdim: emailga kod yuboriladi (email bazada bo'lmasa ham "ok" qaytadi) */
r.post('/password/forgot', wrap(async (req, res) => {
  if (!mail.mailEnabled()) fail(503, 'mail_unavailable');
  const email = String(req.body.email || '').trim().toLowerCase();
  if (!EMAIL_RE.test(email)) fail(400, 'bad_email');
  const u = q.get('SELECT id,lang,banned FROM users WHERE email=?', email);
  if (u && !u.banned) await issueCode(req, email, 'reset', { uid: u.id, lang: u.lang }, u.lang);
  res.json({ ok: true, email });
}));

r.post('/password/reset', (req, res) => {
  const email = String(req.body.email || '').trim().toLowerCase();
  const password = String(req.body.password || '');
  if (password.length < 6) fail(400, 'weak_password');
  const data = consumeCode(email, 'reset', req.body.code);
  const u = q.get('SELECT * FROM users WHERE id=? AND email=?', data.uid, email);
  if (!u) fail(400, 'code_expired');
  q.run('UPDATE users SET pass_hash=? WHERE id=?', hashPassword(password), u.id);
  q.run('DELETE FROM sessions WHERE user_id=?', u.id);
  res.json({ token: createSession(u.id, req), user: userFull(u.id, userById(u.id)) });
});

r.post('/login', (req, res) => {
  const login = String(req.body.login || '').trim().toLowerCase();
  // Admin login/paroli env'dan tekshiriladi (ADMIN_LOGIN, ADMIN_PASSWORD)
  const adminToken = require('./admin').tryAdminLogin(login, String(req.body.password || ''), req.ip);
  if (adminToken) return res.json({ token: adminToken, admin: true });
  // foydalanuvchi nomi, email yoki telefon raqami bilan
  let u = q.get('SELECT * FROM users WHERE username=? OR email=?', login, login);
  const phone = u ? '' : phoneFromLogin(login);
  if (phone) u = q.get("SELECT * FROM users WHERE phone=? AND phone<>''", phone);
  if (!u || !checkPassword(String(req.body.password || ''), u.pass_hash)) fail(401, 'bad_credentials');
  if (u.banned) fail(403, 'banned');
  res.json({ token: createSession(u.id, req), user: userFull(u.id, u) });
});

r.post('/logout', auth, (req, res) => {
  q.run('DELETE FROM sessions WHERE token=?', req.token);
  q.run('DELETE FROM push_tokens WHERE session=?', req.token);
  res.json({ ok: true });
});

/** O'z profili: shaxsiy maydonlar bilan */
const meJson = (u) => ({ ...userFull(u.id, u), email: u.email, phone: u.phone, lang: u.lang, showActivity: !!u.show_activity, hiddenWords: parseWords(u.hidden_words) });

r.get('/me', auth, (req, res) => {
  res.json({ user: meJson(userById(req.uid)) });
});

/** Kirilgan qurilmalar (sessiyalar): token ko'rsatilmaydi, faqat raqamli id */
r.get('/sessions', auth, (req, res) => {
  const rows = q.all(
    'SELECT rowid AS id, token, device, created_at, last_active FROM sessions WHERE user_id=? ORDER BY last_active DESC, created_at DESC',
    req.uid,
  );
  res.json({
    sessions: rows.map((s) => ({
      id: s.id,
      device: s.device,
      createdAt: s.created_at,
      lastActive: s.last_active || s.created_at,
      current: s.token === req.token,
    })),
  });
});

/** Boshqa qurilmadan chiqarish */
r.delete('/sessions/:id', auth, (req, res) => {
  const s = q.get('SELECT token FROM sessions WHERE rowid=? AND user_id=?', Number(req.params.id) || 0, req.uid);
  if (!s) fail(404, 'not_found');
  q.run('DELETE FROM push_tokens WHERE session=?', s.token);
  q.run('DELETE FROM sessions WHERE token=?', s.token);
  require('../core').push(req.uid, 'session_revoked', { id: Number(req.params.id) });
  res.json({ ok: true });
});

/** Shu qurilmadan boshqa hammasidan chiqish */
r.post('/sessions/others/logout', auth, (req, res) => {
  const others = q.all('SELECT token FROM sessions WHERE user_id=? AND token<>?', req.uid, req.token);
  for (const s of others) q.run('DELETE FROM push_tokens WHERE session=?', s.token);
  q.run('DELETE FROM sessions WHERE user_id=? AND token<>?', req.uid, req.token);
  res.json({ ok: true, count: others.length });
});

r.patch('/me', auth, (req, res) => {
  const u = userById(req.uid);
  const b = req.body;
  const upd = {
    name: b.name !== undefined ? str(b.name, 60) : u.name,
    bio: b.bio !== undefined ? str(b.bio, 150) : u.bio,
    website: b.website !== undefined ? str(b.website, 200) : u.website,
    avatar: b.avatar !== undefined ? str(b.avatar, 300) : u.avatar,
    is_private: b.isPrivate !== undefined ? (b.isPrivate ? 1 : 0) : u.is_private,
    show_activity: b.showActivity !== undefined ? (b.showActivity ? 1 : 0) : u.show_activity,
    lang: ['uz', 'ru', 'en'].includes(b.lang) ? b.lang : u.lang,
    username: u.username,
    phone: b.phone !== undefined ? normPhone(b.phone) : u.phone,
  };
  if (upd.phone !== u.phone && phoneTaken(upd.phone, u.id)) fail(409, 'phone_taken');
  if (b.username !== undefined && normUsername(b.username) !== u.username.toLowerCase()) {
    const un = normUsername(b.username);
    if (!validUsername(un)) fail(400, 'bad_username');
    if (q.get('SELECT 1 FROM users WHERE username=? AND id<>?', un, u.id)) fail(409, 'username_taken');
    upd.username = un;
  }
  q.run(
    'UPDATE users SET name=?,bio=?,website=?,avatar=?,is_private=?,lang=?,username=?,phone=?,show_activity=? WHERE id=?',
    upd.name, upd.bio, upd.website, upd.avatar, upd.is_private, upd.lang, upd.username, upd.phone, upd.show_activity, u.id,
  );
  if (b.hiddenWords !== undefined) {
    const words = parseWords(Array.isArray(b.hiddenWords) ? b.hiddenWords.join(',') : b.hiddenWords);
    q.run('UPDATE users SET hidden_words=? WHERE id=?', words.join('\n'), u.id);
    // mavjud izohlarga ham qo'llanadi (o'zining izohlari hech qachon yashirilmaydi)
    tx(() => {
      for (const c of q.all('SELECT c.id, c.text, c.hidden FROM comments c JOIN posts p ON p.id=c.post_id WHERE p.user_id=? AND c.user_id<>?', u.id, u.id)) {
        const h = matchesHidden(words, c.text) ? 1 : 0;
        if (h !== c.hidden) q.run('UPDATE comments SET hidden=? WHERE id=?', h, c.id);
      }
    });
  }
  // yopiq akkaunt ochilsa — kutilayotgan so'rovlar avtomatik qabul qilinadi
  if (u.is_private && !upd.is_private) {
    q.run("UPDATE follows SET status='accepted' WHERE followee_id=? AND status='pending'", u.id);
    q.run("DELETE FROM notifications WHERE user_id=? AND type='follow_request'", u.id);
  }
  res.json({ user: meJson(userById(u.id)) });
});

r.post('/me/password', auth, (req, res) => {
  const u = userById(req.uid);
  if (!checkPassword(String(req.body.current || ''), u.pass_hash)) fail(401, 'bad_credentials');
  const np = String(req.body.password || '');
  if (np.length < 6) fail(400, 'weak_password');
  q.run('UPDATE users SET pass_hash=? WHERE id=?', hashPassword(np), u.id);
  // boshqa qurilmalardagi sessiyalar yopiladi
  q.run('DELETE FROM sessions WHERE user_id=? AND token<>?', u.id, req.token);
  res.json({ ok: true });
});

r.delete('/me', auth, (req, res) => {
  const u = userById(req.uid);
  if (!checkPassword(String(req.body.password || ''), u.pass_hash)) fail(401, 'bad_credentials');
  q.run('DELETE FROM users WHERE id=?', u.id);
  res.json({ ok: true });
});

module.exports = r;
