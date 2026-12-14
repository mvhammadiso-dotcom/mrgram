'use strict';
// Admin rejimi: login/parol faqat env'dan (ADMIN_LOGIN, ADMIN_PASSWORD) olinadi.
// Admin oddiy kirish oynasidan kiradi; ilova javobdagi admin=true belgisiga qarab admin rejimini ochadi.
const crypto = require('node:crypto');
const express = require('express');
const { q } = require('../db');
const {
  now, fail, HttpError, hashPassword, userMini, userById, serializePost, push, int, str, normPhone,
} = require('../core');

const r = express.Router();

const ADMIN_LOGIN = () => String(process.env.ADMIN_LOGIN || '').trim().toLowerCase();
const ADMIN_PASSWORD = () => String(process.env.ADMIN_PASSWORD || '');
const adminEnabled = () => !!(ADMIN_LOGIN() && ADMIN_PASSWORD());

function safeEqual(a, b) {
  const ha = crypto.createHash('sha256').update(String(a)).digest();
  const hb = crypto.createHash('sha256').update(String(b)).digest();
  return crypto.timingSafeEqual(ha, hb);
}

// Parolni taxmin qilishdan himoya: IP bo'yicha 15 daqiqada 10 ta xato urinish
const attempts = new Map();
function tooMany(ip) {
  const a = attempts.get(ip);
  return a && a.count >= 10 && Date.now() - a.first < 15 * 60 * 1000;
}
function recordFail(ip) {
  const a = attempts.get(ip);
  if (!a || Date.now() - a.first > 15 * 60 * 1000) attempts.set(ip, { count: 1, first: Date.now() });
  else a.count++;
}

/** /auth/login ichidan chaqiriladi: admin bo'lsa token qaytaradi, aks holda null */
function tryAdminLogin(login, password, ip) {
  if (!adminEnabled() || login !== ADMIN_LOGIN()) return null;
  if (tooMany(ip)) fail(429, 'too_many_attempts');
  if (!safeEqual(password, ADMIN_PASSWORD())) {
    recordFail(ip);
    fail(401, 'bad_credentials');
  }
  attempts.delete(ip);
  const token = `adm_${crypto.randomBytes(32).toString('hex')}`;
  q.run('INSERT INTO admin_sessions(token,created_at) VALUES(?,?)', token, now());
  audit('login', '', null, '', ip);
  return token;
}

function audit(action, type, id, details, ip) {
  q.run('INSERT INTO admin_audit(action,target_type,target_id,details,ip,created_at) VALUES(?,?,?,?,?,?)',
    action, type, id ?? null, String(details || '').slice(0, 500), ip || '', now());
}

function adminAuth(req, _res, next) {
  const h = req.headers.authorization || '';
  const token = h.startsWith('Bearer ') ? h.slice(7) : '';
  // admin sessiyasi 7 kun amal qiladi
  const s = token.startsWith('adm_') && adminEnabled()
    ? q.get('SELECT * FROM admin_sessions WHERE token=? AND created_at>?', token, now() - 7 * 24 * 3600 * 1000)
    : null;
  if (!s) return next(new HttpError(401, 'unauthorized'));
  req.adminToken = token;
  next();
}

r.use(adminAuth);
const log = (req, action, type, id, details) => audit(action, type, id, details, req.ip);

r.get('/me', (_req, res) => res.json({ admin: true, login: ADMIN_LOGIN() }));
r.post('/logout', (req, res) => {
  q.run('DELETE FROM admin_sessions WHERE token=?', req.adminToken);
  res.json({ ok: true });
});

// ---------- umumiy statistika ----------
r.get('/stats', (_req, res) => {
  const day = now() - 24 * 3600 * 1000;
  res.json(q.get(`SELECT
    (SELECT COUNT(*) FROM users) AS users,
    (SELECT COUNT(*) FROM users WHERE created_at>?) AS usersToday,
    (SELECT COUNT(*) FROM users WHERE banned=1) AS banned,
    (SELECT COUNT(*) FROM posts) AS posts,
    (SELECT COUNT(*) FROM posts WHERE created_at>?) AS postsToday,
    (SELECT COUNT(*) FROM stories WHERE expires_at>?) AS activeStories,
    (SELECT COUNT(*) FROM messages) AS messages,
    (SELECT COUNT(*) FROM comments) AS comments,
    (SELECT COUNT(*) FROM reports r WHERE r.target_type<>'support' AND NOT EXISTS(SELECT 1 FROM report_status s WHERE s.report_id=r.id AND s.resolved=1)) AS openReports,
    (SELECT COUNT(*) FROM reports r WHERE r.target_type='support' AND NOT EXISTS(SELECT 1 FROM report_status s WHERE s.report_id=r.id AND s.resolved=1)) AS openSupport`,
  day, day, now()));
});

// ---------- foydalanuvchilar ----------
function adminUser(u) {
  const c = q.get(`SELECT
    (SELECT COUNT(*) FROM posts WHERE user_id=?) AS posts,
    (SELECT COUNT(*) FROM follows WHERE followee_id=? AND status='accepted') AS followers,
    (SELECT COUNT(*) FROM follows WHERE follower_id=? AND status='accepted') AS following,
    (SELECT COUNT(*) FROM stories WHERE user_id=?) AS stories,
    (SELECT COUNT(*) FROM conv_members WHERE user_id=?) AS chats,
    (SELECT COUNT(*) FROM sessions WHERE user_id=?) AS sessions`,
  u.id, u.id, u.id, u.id, u.id, u.id);
  return {
    ...userMini(u),
    email: u.email || '',
    phone: u.phone || '',
    bio: u.bio,
    website: u.website,
    lang: u.lang,
    banned: !!u.banned,
    createdAt: u.created_at,
    postCount: c.posts,
    followerCount: c.followers,
    followingCount: c.following,
    storyCount: c.stories,
    chatCount: c.chats,
    sessionCount: c.sessions,
  };
}
function loadUser(id) {
  const u = userById(int(id));
  if (!u) fail(404, 'user_not_found');
  return u;
}

r.get('/users', (req, res) => {
  const term = `%${String(req.query.q || '').trim().toLowerCase()}%`;
  const offset = int(req.query.offset, 0);
  const filter = req.query.filter === 'banned' ? 'AND banned=1' : req.query.filter === 'verified' ? 'AND verified=1' : '';
  // raqam yozilsa telefon bo'yicha ham qidiriladi
  const digits = String(req.query.q || '').replace(/\D/g, '');
  const byPhone = digits.length >= 3 ? 'OR phone LIKE ?' : '';
  const rows = q.all(
    `SELECT * FROM users WHERE (LOWER(username) LIKE ? OR LOWER(name) LIKE ? OR LOWER(IFNULL(email,'')) LIKE ? ${byPhone}) ${filter}
     ORDER BY id DESC LIMIT 50 OFFSET ?`,
    ...[term, term, term, ...(byPhone ? [`%${digits}%`] : []), offset],
  );
  const total = q.get('SELECT COUNT(*) AS c FROM users').c;
  res.json({ users: rows.map(adminUser), total, next: offset + rows.length });
});

r.get('/users/:id', (req, res) => res.json({ user: adminUser(loadUser(req.params.id)) }));

// Foydalanuvchining barcha ma'lumotlarini o'zgartirish
r.patch('/users/:id', (req, res) => {
  const u = loadUser(req.params.id);
  const b = req.body;
  const changes = [];
  const set = (col, val) => {
    q.run(`UPDATE users SET ${col}=? WHERE id=?`, val, u.id);
    changes.push(col);
  };
  if (b.username !== undefined) {
    const un = String(b.username).trim().toLowerCase();
    if (!/^[a-z0-9._]{1,30}$/.test(un)) fail(400, 'bad_username');
    if (q.get('SELECT 1 FROM users WHERE username=? AND id<>?', un, u.id)) fail(409, 'username_taken');
    set('username', un);
  }
  if (b.email !== undefined) {
    const em = String(b.email).trim().toLowerCase() || null;
    if (em && q.get('SELECT 1 FROM users WHERE email=? AND id<>?', em, u.id)) fail(409, 'email_taken');
    set('email', em);
  }
  if (b.phone !== undefined) {
    const ph = normPhone(b.phone);
    if (ph && q.get("SELECT 1 FROM users WHERE phone=? AND id<>?", ph, u.id)) fail(409, 'phone_taken');
    set('phone', ph);
  }
  if (b.name !== undefined) set('name', str(b.name, 60));
  if (b.bio !== undefined) set('bio', str(b.bio, 500));
  if (b.website !== undefined) set('website', str(b.website, 200));
  if (b.avatar !== undefined) set('avatar', str(b.avatar, 300));
  if (b.lang !== undefined && ['uz', 'ru', 'en'].includes(b.lang)) set('lang', b.lang);
  if (b.isPrivate !== undefined) set('is_private', b.isPrivate ? 1 : 0);
  if (b.verified !== undefined) set('verified', b.verified ? 1 : 0);
  if (b.banned !== undefined) {
    set('banned', b.banned ? 1 : 0);
    if (b.banned) {
      q.run('DELETE FROM sessions WHERE user_id=?', u.id);
      push(u.id, 'logout', {});
    }
  }
  if (b.password !== undefined && String(b.password).length) {
    if (String(b.password).length < 6) fail(400, 'weak_password');
    set('pass_hash', hashPassword(String(b.password)));
    q.run('DELETE FROM sessions WHERE user_id=?', u.id);
  }
  log(req, 'user_update', 'user', u.id, changes.filter((c) => c !== 'pass_hash').join(',') + (changes.includes('pass_hash') ? ',password' : ''));
  res.json({ user: adminUser(userById(u.id)) });
});

r.post('/users/:id/logout-all', (req, res) => {
  const u = loadUser(req.params.id);
  q.run('DELETE FROM sessions WHERE user_id=?', u.id);
  push(u.id, 'logout', {});
  log(req, 'user_logout_all', 'user', u.id, u.username);
  res.json({ ok: true });
});

r.delete('/users/:id', (req, res) => {
  const u = loadUser(req.params.id);
  q.run('DELETE FROM users WHERE id=?', u.id);
  log(req, 'user_delete', 'user', u.id, u.username);
  res.json({ ok: true });
});

// Obunachilar / obunalar
r.get('/users/:id/followers', (req, res) => {
  const u = loadUser(req.params.id);
  res.json({ users: q.all(`SELECT u.* FROM follows f JOIN users u ON u.id=f.follower_id WHERE f.followee_id=? ORDER BY f.created_at DESC`, u.id).map(userMini) });
});
r.get('/users/:id/following', (req, res) => {
  const u = loadUser(req.params.id);
  res.json({ users: q.all(`SELECT u.* FROM follows f JOIN users u ON u.id=f.followee_id WHERE f.follower_id=? ORDER BY f.created_at DESC`, u.id).map(userMini) });
});

// ---------- postlar ----------
r.get('/users/:id/posts', (req, res) => {
  const u = loadUser(req.params.id);
  const rows = q.all('SELECT * FROM posts WHERE user_id=? ORDER BY id DESC LIMIT 500', u.id);
  res.json({ posts: rows.map((p) => serializePost(u.id, p)) });
});
function loadPost(id) {
  const p = q.get('SELECT * FROM posts WHERE id=?', int(id));
  if (!p) fail(404, 'post_not_found');
  return p;
}
r.patch('/posts/:id', (req, res) => {
  const p = loadPost(req.params.id);
  const b = req.body;
  q.run('UPDATE posts SET caption=?,location=?,comments_off=?,likes_hidden=?,archived=?,pinned=? WHERE id=?',
    b.caption !== undefined ? str(b.caption, 2200) : p.caption,
    b.location !== undefined ? str(b.location, 100) : p.location,
    b.commentsOff !== undefined ? (b.commentsOff ? 1 : 0) : p.comments_off,
    b.likesHidden !== undefined ? (b.likesHidden ? 1 : 0) : p.likes_hidden,
    b.archived !== undefined ? (b.archived ? 1 : 0) : p.archived,
    b.pinned !== undefined ? (b.pinned ? 1 : 0) : p.pinned,
    p.id);
  log(req, 'post_update', 'post', p.id, Object.keys(b).join(','));
  res.json({ post: serializePost(p.user_id, q.get('SELECT * FROM posts WHERE id=?', p.id)) });
});
r.delete('/posts/:id', (req, res) => {
  const p = loadPost(req.params.id);
  q.run('DELETE FROM posts WHERE id=?', p.id);
  q.run('DELETE FROM notifications WHERE post_id=?', p.id);
  log(req, 'post_delete', 'post', p.id, `user ${p.user_id}`);
  res.json({ ok: true });
});
r.get('/posts/:id/comments', (req, res) => {
  const p = loadPost(req.params.id);
  const rows = q.all('SELECT * FROM comments WHERE post_id=? ORDER BY id ASC', p.id);
  res.json({
    comments: rows.map((c) => ({ id: c.id, parentId: c.parent_id, text: c.text, createdAt: c.created_at, user: userMini(userById(c.user_id)) })),
  });
});
r.delete('/comments/:id', (req, res) => {
  const c = q.get('SELECT * FROM comments WHERE id=?', int(req.params.id));
  if (!c) fail(404, 'comment_not_found');
  q.run('DELETE FROM comments WHERE id=?', c.id);
  log(req, 'comment_delete', 'comment', c.id, c.text.slice(0, 80));
  res.json({ ok: true });
});

// ---------- story'lar (muddati o'tganlari ham) ----------
r.get('/users/:id/stories', (req, res) => {
  const u = loadUser(req.params.id);
  const rows = q.all('SELECT * FROM stories WHERE user_id=? ORDER BY id DESC LIMIT 500', u.id);
  res.json({
    stories: rows.map((s) => ({
      id: s.id, url: s.url, kind: s.kind, caption: s.caption, closeFriends: !!s.close_friends,
      createdAt: s.created_at, expiresAt: s.expires_at, active: s.expires_at > now(),
      viewCount: q.get('SELECT COUNT(*) AS c FROM story_views WHERE story_id=?', s.id).c,
    })),
  });
});
r.delete('/stories/:id', (req, res) => {
  const s = q.get('SELECT * FROM stories WHERE id=?', int(req.params.id));
  if (!s) fail(404, 'story_not_found');
  q.run('DELETE FROM stories WHERE id=?', s.id);
  log(req, 'story_delete', 'story', s.id, `user ${s.user_id}`);
  res.json({ ok: true });
});

// ---------- chatlar ----------
r.get('/users/:id/conversations', (req, res) => {
  const u = loadUser(req.params.id);
  const rows = q.all(
    `SELECT c.* FROM conversations c JOIN conv_members m ON m.conv_id=c.id WHERE m.user_id=? ORDER BY c.updated_at DESC`, u.id,
  );
  res.json({
    conversations: rows.map((c) => {
      const last = q.get('SELECT * FROM messages WHERE conv_id=? ORDER BY id DESC LIMIT 1', c.id);
      return {
        id: c.id,
        isGroup: !!c.is_group,
        title: c.title,
        members: q.all('SELECT u.* FROM conv_members m JOIN users u ON u.id=m.user_id WHERE m.conv_id=?', c.id).map(userMini),
        messageCount: q.get('SELECT COUNT(*) AS c FROM messages WHERE conv_id=?', c.id).c,
        lastText: last ? (last.deleted ? '' : last.text || last.kind) : '',
        updatedAt: c.updated_at,
      };
    }),
  });
  log(req, 'chats_view', 'user', u.id, u.username);
});
r.get('/conversations/:id/messages', (req, res) => {
  const c = q.get('SELECT * FROM conversations WHERE id=?', int(req.params.id));
  if (!c) fail(404, 'conversation_not_found');
  const before = int(req.query.before, 0) || Number.MAX_SAFE_INTEGER;
  const rows = q.all('SELECT * FROM messages WHERE conv_id=? AND id<? ORDER BY id DESC LIMIT 100', c.id, before);
  res.json({
    messages: rows.reverse().map((m) => ({
      id: m.id, userId: m.user_id, kind: m.kind, text: m.text, mediaUrl: m.media_url, postId: m.post_id,
      deleted: !!m.deleted, createdAt: m.created_at,
    })),
    members: q.all('SELECT u.* FROM conv_members m JOIN users u ON u.id=m.user_id WHERE m.conv_id=?', c.id).map(userMini),
  });
  log(req, 'messages_view', 'conversation', c.id, '');
});
r.delete('/messages/:id', (req, res) => {
  const m = q.get('SELECT * FROM messages WHERE id=?', int(req.params.id));
  if (!m) fail(404, 'message_not_found');
  q.run('UPDATE messages SET deleted=1 WHERE id=?', m.id);
  log(req, 'message_delete', 'message', m.id, '');
  res.json({ ok: true });
});
r.delete('/conversations/:id', (req, res) => {
  const c = q.get('SELECT * FROM conversations WHERE id=?', int(req.params.id));
  if (!c) fail(404, 'conversation_not_found');
  q.run('DELETE FROM conversations WHERE id=?', c.id);
  log(req, 'conversation_delete', 'conversation', c.id, '');
  res.json({ ok: true });
});

// GIF'ni kutubxonadan butunlay olib tashlash (qidiruv va "Mashhur"da chiqmaydi)
r.delete('/gifs/:id', (req, res) => {
  const g = q.get('SELECT * FROM gifs WHERE id=?', int(req.params.id));
  if (!g) fail(404, 'not_found');
  q.run('UPDATE gifs SET removed=1, public=0 WHERE id=?', g.id);
  q.run('DELETE FROM gif_recent WHERE gif_id=?', g.id);
  log(req, 'gif_delete', 'gif', g.id, g.url);
  res.json({ ok: true });
});

// ---------- shikoyatlar ----------
r.get('/reports', (_req, res) => {
  const rows = q.all(
    `SELECT r.*, IFNULL(s.resolved,0) AS resolved FROM reports r LEFT JOIN report_status s ON s.report_id=r.id
     WHERE r.target_type<>'support' -- Supportga yozilganlar alohida bo'limda
     ORDER BY resolved ASC, r.id DESC LIMIT 300`,
  );
  res.json({
    reports: rows.map((x) => {
      let targetUserId = null;
      if (x.target_type === 'user') targetUserId = x.target_id;
      else if (x.target_type === 'post') targetUserId = q.get('SELECT user_id FROM posts WHERE id=?', x.target_id)?.user_id ?? null;
      else if (x.target_type === 'comment') targetUserId = q.get('SELECT user_id FROM comments WHERE id=?', x.target_id)?.user_id ?? null;
      let preview = '';
      if (x.target_type === 'gif') {
        const g = q.get('SELECT user_id, url, removed FROM gifs WHERE id=?', x.target_id);
        targetUserId = g?.user_id ?? null;
        preview = g && !g.removed ? g.url : '';
      }
      return {
        id: x.id, type: x.target_type, targetId: x.target_id, reason: x.reason, resolved: !!x.resolved, createdAt: x.created_at, preview,
        reporter: userMini(userById(x.user_id)), targetUser: targetUserId ? userMini(userById(targetUserId)) : null,
      };
    }),
  });
});
r.post('/reports/:id/resolve', (req, res) => {
  const id = int(req.params.id);
  q.run('INSERT INTO report_status(report_id,resolved) VALUES(?,1) ON CONFLICT(report_id) DO UPDATE SET resolved=1', id);
  log(req, 'report_resolve', 'report', id, '');
  res.json({ ok: true });
});

// ---------- admin harakatlari jurnali ----------
r.get('/audit', (_req, res) => {
  res.json({ entries: q.all('SELECT * FROM admin_audit ORDER BY id DESC LIMIT 300') });
});

module.exports = r;
module.exports.tryAdminLogin = tryAdminLogin;
module.exports.adminEnabled = adminEnabled;
