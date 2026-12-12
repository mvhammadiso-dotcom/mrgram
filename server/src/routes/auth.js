'use strict';
const express = require('express');
const { q } = require('../db');
const { now, fail, hashPassword, checkPassword, createSession, auth, userFull, userById, str } = require('../core');

const r = express.Router();
const USERNAME_RE = /^[a-z0-9._]{3,30}$/;

function normUsername(u) {
  return String(u || '').trim().toLowerCase();
}

r.post('/register', (req, res) => {
  const username = normUsername(req.body.username);
  const email = String(req.body.email || '').trim().toLowerCase() || null;
  const password = String(req.body.password || '');
  const name = str(req.body.name, 60).trim();
  if (!USERNAME_RE.test(username) || /^[.]|[.]$|\.\./.test(username)) fail(400, 'bad_username');
  if (email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) fail(400, 'bad_email');
  if (password.length < 6) fail(400, 'weak_password');
  if (q.get('SELECT 1 FROM users WHERE username=?', username)) fail(409, 'username_taken');
  if (email && q.get('SELECT 1 FROM users WHERE email=?', email)) fail(409, 'email_taken');
  const lang = ['uz', 'ru', 'en'].includes(req.body.lang) ? req.body.lang : 'uz';
  const info = q.run(
    'INSERT INTO users(username,email,pass_hash,name,lang,created_at) VALUES(?,?,?,?,?,?)',
    username, email, hashPassword(password), name, lang, now(),
  );
  const uid = Number(info.lastInsertRowid);
  res.json({ token: createSession(uid), user: userFull(uid, userById(uid)) });
});

r.post('/login', (req, res) => {
  const login = String(req.body.login || '').trim().toLowerCase();
  // Admin login/paroli env'dan tekshiriladi (ADMIN_LOGIN, ADMIN_PASSWORD)
  const adminToken = require('./admin').tryAdminLogin(login, String(req.body.password || ''), req.ip);
  if (adminToken) return res.json({ token: adminToken, admin: true });
  const u = q.get('SELECT * FROM users WHERE username=? OR email=?', login, login);
  if (!u || !checkPassword(String(req.body.password || ''), u.pass_hash)) fail(401, 'bad_credentials');
  if (u.banned) fail(403, 'banned');
  res.json({ token: createSession(u.id), user: userFull(u.id, u) });
});

r.post('/logout', auth, (req, res) => {
  q.run('DELETE FROM sessions WHERE token=?', req.token);
  res.json({ ok: true });
});

r.get('/me', auth, (req, res) => {
  const u = userById(req.uid);
  res.json({ user: { ...userFull(req.uid, u), email: u.email, lang: u.lang } });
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
    lang: ['uz', 'ru', 'en'].includes(b.lang) ? b.lang : u.lang,
    username: u.username,
  };
  if (b.username !== undefined && normUsername(b.username) !== u.username.toLowerCase()) {
    const un = normUsername(b.username);
    if (!USERNAME_RE.test(un)) fail(400, 'bad_username');
    if (q.get('SELECT 1 FROM users WHERE username=? AND id<>?', un, u.id)) fail(409, 'username_taken');
    upd.username = un;
  }
  q.run(
    'UPDATE users SET name=?,bio=?,website=?,avatar=?,is_private=?,lang=?,username=? WHERE id=?',
    upd.name, upd.bio, upd.website, upd.avatar, upd.is_private, upd.lang, upd.username, u.id,
  );
  // yopiq akkaunt ochilsa — kutilayotgan so'rovlar avtomatik qabul qilinadi
  if (u.is_private && !upd.is_private) {
    q.run("UPDATE follows SET status='accepted' WHERE followee_id=? AND status='pending'", u.id);
    q.run("DELETE FROM notifications WHERE user_id=? AND type='follow_request'", u.id);
  }
  const nu = userById(u.id);
  res.json({ user: { ...userFull(u.id, nu), email: nu.email, lang: nu.lang } });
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
