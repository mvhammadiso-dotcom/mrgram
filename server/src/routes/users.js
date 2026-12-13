'use strict';
const express = require('express');
const { q } = require('../db');
const {
  now, fail, auth, userFull, userMini, userById, followStatus, canSeeUser, isBlockedEither,
  serializePost, notify, unnotify, push, int, storyMini,
} = require('../core');

const r = express.Router();
r.use(auth);

function byUsername(username) {
  const u = q.get('SELECT * FROM users WHERE username=?', String(username).toLowerCase());
  if (!u) fail(404, 'user_not_found');
  return u;
}
function listWithStatus(viewer, rows) {
  return rows.map((u) => ({ ...storyMini(viewer, u), followStatus: viewer === u.id ? 'self' : followStatus(viewer, u.id) }));
}

// Kontaktlardan do'stlarni topish: telefon raqamlari (oxirgi 9 raqam) va emaillar bo'yicha.
// Kontaktlar serverda saqlanmaydi — faqat moslik qidiriladi.
r.post('/contacts', (req, res) => {
  const v = req.uid;
  const phones = [...new Set((Array.isArray(req.body.phones) ? req.body.phones : []).slice(0, 3000)
    .map((p) => String(p).replace(/\D/g, '')).filter((p) => p.length >= 7).map((p) => p.slice(-9)))];
  const emails = [...new Set((Array.isArray(req.body.emails) ? req.body.emails : []).slice(0, 3000)
    .map((e) => String(e).trim().toLowerCase()).filter((e) => e.includes('@') && e.length <= 200))];
  const found = new Map();
  const chunk = (arr, n) => Array.from({ length: Math.ceil(arr.length / n) }, (_, i) => arr.slice(i * n, i * n + n));
  for (const part of chunk(phones, 400)) {
    for (const u of q.all(`SELECT * FROM users WHERE phone<>'' AND banned=0 AND substr(phone,-9) IN (${part.map(() => '?').join(',')})`, ...part)) found.set(u.id, u);
  }
  for (const part of chunk(emails, 400)) {
    for (const u of q.all(`SELECT * FROM users WHERE banned=0 AND lower(email) IN (${part.map(() => '?').join(',')})`, ...part)) found.set(u.id, u);
  }
  const users = [...found.values()].filter((u) => u.id !== v && !isBlockedEither(v, u.id));
  res.json({ users: listWithStatus(v, users) });
});

// Tavsiya etilgan foydalanuvchilar: do'stlarning do'stlari, keyin mashhurlar
r.get('/suggestions', (req, res) => {
  const v = req.uid;
  const fof = q.all(
    `SELECT u.*, COUNT(*) AS c FROM follows f1
     JOIN follows f2 ON f2.follower_id=f1.followee_id AND f2.status='accepted'
     JOIN users u ON u.id=f2.followee_id
     WHERE f1.follower_id=? AND f1.status='accepted' AND f2.followee_id<>?
       AND f2.followee_id NOT IN (SELECT followee_id FROM follows WHERE follower_id=?)
       AND f2.followee_id NOT IN (SELECT blocked_id FROM blocks WHERE blocker_id=?)
       AND f2.followee_id NOT IN (SELECT blocker_id FROM blocks WHERE blocked_id=?)
     GROUP BY u.id ORDER BY c DESC LIMIT 20`,
    v, v, v, v, v,
  );
  const seen = new Set(fof.map((u) => u.id));
  const popular = q.all(
    `SELECT u.*, (SELECT COUNT(*) FROM follows WHERE followee_id=u.id AND status='accepted') AS c FROM users u
     WHERE u.id<>? AND u.id NOT IN (SELECT followee_id FROM follows WHERE follower_id=?)
       AND u.id NOT IN (SELECT blocked_id FROM blocks WHERE blocker_id=?)
       AND u.id NOT IN (SELECT blocker_id FROM blocks WHERE blocked_id=?)
     ORDER BY c DESC, u.id DESC LIMIT 30`,
    v, v, v, v,
  ).filter((u) => !seen.has(u.id));
  const users = [...fof, ...popular].slice(0, 30).map((u) => ({
    ...userMini(u),
    followStatus: followStatus(v, u.id),
    reason: seen.has(u.id) ? 'mutual' : 'popular',
  }));
  res.json({ users });
});

// Obuna so'rovlari (yopiq akkaunt uchun)
r.get('/requests', (req, res) => {
  const rows = q.all(
    `SELECT u.* FROM follows f JOIN users u ON u.id=f.follower_id
     WHERE f.followee_id=? AND f.status='pending' ORDER BY f.created_at DESC`,
    req.uid,
  );
  res.json({ users: listWithStatus(req.uid, rows) });
});
r.post('/requests/:id/:action', (req, res) => {
  const fid = int(req.params.id);
  const f = q.get("SELECT * FROM follows WHERE follower_id=? AND followee_id=? AND status='pending'", fid, req.uid);
  if (!f) fail(404, 'request_not_found');
  unnotify(req.uid, fid, 'follow_request');
  if (req.params.action === 'accept') {
    q.run("UPDATE follows SET status='accepted' WHERE follower_id=? AND followee_id=?", fid, req.uid);
    notify(req.uid, fid, 'follow');
    notify(fid, req.uid, 'follow_accepted');
  } else {
    q.run('DELETE FROM follows WHERE follower_id=? AND followee_id=?', fid, req.uid);
  }
  res.json({ ok: true });
});

// Yaqin do'stlar
r.get('/close-friends', (req, res) => {
  const rows = q.all(
    'SELECT u.* FROM close_friends c JOIN users u ON u.id=c.friend_id WHERE c.user_id=? ORDER BY u.username', req.uid,
  );
  res.json({ users: rows.map(userMini) });
});

// Bloklanganlar
r.get('/blocked', (req, res) => {
  const rows = q.all('SELECT u.* FROM blocks b JOIN users u ON u.id=b.blocked_id WHERE b.blocker_id=?', req.uid);
  res.json({ users: rows.map(userMini) });
});

// Ovozsiz qilinganlar
r.get('/muted', (req, res) => {
  const rows = q.all(
    'SELECT u.*, m.posts AS m_posts, m.stories AS m_stories FROM mutes m JOIN users u ON u.id=m.muted_id WHERE m.user_id=? ORDER BY m.created_at DESC',
    req.uid,
  );
  res.json({ users: rows.map((u) => ({ ...userMini(u), mutedPosts: !!u.m_posts, mutedStories: !!u.m_stories })) });
});

r.get('/:username', (req, res) => {
  const u = byUsername(req.params.username);
  if (u.id !== req.uid && q.get('SELECT 1 FROM blocks WHERE blocker_id=? AND blocked_id=?', u.id, req.uid)) {
    fail(404, 'user_not_found');
  }
  // faol zametka (o'zaro obunachilarga ko'rinadi) — profil rasmi ustida pufakcha
  res.json({ user: { ...userFull(req.uid, u), note: require('./notes').noteOf(req.uid, u.id) } });
});

function userPostsQuery(req, res, where) {
  const u = byUsername(req.params.username);
  if (!canSeeUser(req.uid, u.id)) return res.json({ posts: [], private: true });
  const before = int(req.query.before, 0) || Number.MAX_SAFE_INTEGER;
  // hamkorlikdagi (tasdiqlangan) postlar ham profilda chiqadi
  const rows = q.all(
    `SELECT * FROM posts WHERE (user_id=? OR id IN (SELECT post_id FROM post_collabs WHERE user_id=? AND status='accepted'))
       AND archived=0 AND id<? ${where}
     ORDER BY (user_id=? AND pinned=1) DESC, id DESC LIMIT 30`,
    u.id, u.id, before, u.id,
  ).filter((p) => p.user_id === u.id || canSeeUser(req.uid, p.user_id));
  res.json({ posts: rows.map((p) => serializePost(req.uid, p)) });
}
// Repostlar bo'limi
r.get('/:username/reposts', (req, res) => {
  const u = byUsername(req.params.username);
  if (!canSeeUser(req.uid, u.id)) return res.json({ posts: [], private: true });
  const rows = q.all(
    `SELECT p.* FROM reposts r JOIN posts p ON p.id=r.post_id
     WHERE r.user_id=? AND p.archived=0 ORDER BY r.created_at DESC LIMIT 60`,
    u.id,
  ).filter((p) => canSeeUser(req.uid, p.user_id));
  res.json({ posts: rows.map((p) => serializePost(req.uid, p)) });
});
r.get('/:username/posts', (req, res) => userPostsQuery(req, res, ''));
r.get('/:username/reels', (req, res) => userPostsQuery(req, res, "AND type='reel'"));
r.get('/:username/tagged', (req, res) => {
  const u = byUsername(req.params.username);
  if (!canSeeUser(req.uid, u.id)) return res.json({ posts: [], private: true });
  const rows = q.all(
    `SELECT p.* FROM post_user_tags t JOIN posts p ON p.id=t.post_id
     WHERE t.user_id=? AND p.archived=0 ORDER BY p.id DESC LIMIT 60`,
    u.id,
  ).filter((p) => canSeeUser(req.uid, p.user_id));
  res.json({ posts: rows.map((p) => serializePost(req.uid, p)) });
});

function followList(req, res, sql) {
  const u = byUsername(req.params.username);
  if (!canSeeUser(req.uid, u.id)) fail(403, 'private');
  const search = `%${String(req.query.q || '').toLowerCase()}%`;
  const rows = q.all(sql, u.id, search, search);
  res.json({ users: listWithStatus(req.uid, rows) });
}
r.get('/:username/followers', (req, res) => followList(req, res,
  `SELECT u.* FROM follows f JOIN users u ON u.id=f.follower_id
   WHERE f.followee_id=? AND f.status='accepted' AND (LOWER(u.username) LIKE ? OR LOWER(u.name) LIKE ?)
   ORDER BY f.created_at DESC LIMIT 500`));
r.get('/:username/following', (req, res) => followList(req, res,
  `SELECT u.* FROM follows f JOIN users u ON u.id=f.followee_id
   WHERE f.follower_id=? AND f.status='accepted' AND (LOWER(u.username) LIKE ? OR LOWER(u.name) LIKE ?)
   ORDER BY f.created_at DESC LIMIT 500`));

r.post('/:username/follow', (req, res) => {
  const u = byUsername(req.params.username);
  if (u.id === req.uid) fail(400, 'self');
  if (isBlockedEither(req.uid, u.id)) fail(403, 'blocked');
  const cur = followStatus(req.uid, u.id);
  if (cur === 'none') {
    const status = u.is_private ? 'pending' : 'accepted';
    q.run('INSERT INTO follows(follower_id,followee_id,status,created_at) VALUES(?,?,?,?)', req.uid, u.id, status, now());
    notify(u.id, req.uid, status === 'pending' ? 'follow_request' : 'follow');
  }
  res.json({ user: userFull(req.uid, u) });
});
r.delete('/:username/follow', (req, res) => {
  const u = byUsername(req.params.username);
  q.run('DELETE FROM follows WHERE follower_id=? AND followee_id=?', req.uid, u.id);
  unnotify(u.id, req.uid, 'follow');
  unnotify(u.id, req.uid, 'follow_request');
  res.json({ user: userFull(req.uid, u) });
});
// Obunachini olib tashlash
r.delete('/:username/follower', (req, res) => {
  const u = byUsername(req.params.username);
  q.run('DELETE FROM follows WHERE follower_id=? AND followee_id=?', u.id, req.uid);
  res.json({ ok: true });
});

r.post('/:username/block', (req, res) => {
  const u = byUsername(req.params.username);
  if (u.id === req.uid) fail(400, 'self');
  q.run('INSERT OR IGNORE INTO blocks(blocker_id,blocked_id) VALUES(?,?)', req.uid, u.id);
  q.run('DELETE FROM follows WHERE (follower_id=? AND followee_id=?) OR (follower_id=? AND followee_id=?)', req.uid, u.id, u.id, req.uid);
  q.run('DELETE FROM close_friends WHERE (user_id=? AND friend_id=?) OR (user_id=? AND friend_id=?)', req.uid, u.id, u.id, req.uid);
  push(u.id, 'refresh', { scope: 'profile' });
  res.json({ user: userFull(req.uid, u) });
});
r.delete('/:username/block', (req, res) => {
  const u = byUsername(req.params.username);
  q.run('DELETE FROM blocks WHERE blocker_id=? AND blocked_id=?', req.uid, u.id);
  res.json({ user: userFull(req.uid, u) });
});

// Ovozsiz qilish: { posts: bool, stories: bool } — ikkalasi ham false bo'lsa, olib tashlanadi
r.post('/:username/mute', (req, res) => {
  const u = byUsername(req.params.username);
  if (u.id === req.uid) fail(400, 'self');
  const cur = q.get('SELECT posts, stories FROM mutes WHERE user_id=? AND muted_id=?', req.uid, u.id) || { posts: 0, stories: 0 };
  const posts = req.body.posts !== undefined ? (req.body.posts ? 1 : 0) : cur.posts;
  const stories = req.body.stories !== undefined ? (req.body.stories ? 1 : 0) : cur.stories;
  if (!posts && !stories) q.run('DELETE FROM mutes WHERE user_id=? AND muted_id=?', req.uid, u.id);
  else {
    q.run(
      `INSERT INTO mutes(user_id,muted_id,posts,stories,created_at) VALUES(?,?,?,?,?)
       ON CONFLICT(user_id,muted_id) DO UPDATE SET posts=excluded.posts, stories=excluded.stories`,
      req.uid, u.id, posts, stories, now(),
    );
  }
  res.json({ mutedPosts: !!posts, mutedStories: !!stories });
});

r.post('/:username/close-friend', (req, res) => {
  const u = byUsername(req.params.username);
  if (u.id === req.uid) fail(400, 'self');
  q.run('INSERT OR IGNORE INTO close_friends(user_id,friend_id) VALUES(?,?)', req.uid, u.id);
  res.json({ ok: true, closeFriend: true });
});
r.delete('/:username/close-friend', (req, res) => {
  const u = byUsername(req.params.username);
  q.run('DELETE FROM close_friends WHERE user_id=? AND friend_id=?', req.uid, u.id);
  res.json({ ok: true, closeFriend: false });
});

module.exports = r;
module.exports.byUsername = byUsername;
module.exports.userById = userById;
