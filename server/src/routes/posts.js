'use strict';
const express = require('express');
const { q, tx } = require('../db');
const {
  now, fail, auth, userMini, followStatus, canSeeUser, serializePost, serializeComment,
  extractTags, extractMentions, notify, unnotify, int, str,
} = require('../core');

const r = express.Router();
r.use(auth);

function loadPost(viewer, id) {
  const p = q.get('SELECT * FROM posts WHERE id=?', int(id));
  if (!p || !canSeeUser(viewer, p.user_id) || (p.archived && p.user_id !== viewer)) fail(404, 'post_not_found');
  return p;
}
function ownPost(viewer, id) {
  const p = q.get('SELECT * FROM posts WHERE id=?', int(id));
  if (!p || p.user_id !== viewer) fail(404, 'post_not_found');
  return p;
}
function setTagsAndMentions(postId, caption, authorId, notifyMentions) {
  q.run('DELETE FROM post_tags WHERE post_id=?', postId);
  for (const t of extractTags(caption)) q.run('INSERT OR IGNORE INTO post_tags(post_id,tag) VALUES(?,?)', postId, t);
  if (notifyMentions) {
    for (const m of extractMentions(caption)) {
      const u = q.get('SELECT id FROM users WHERE username=?', m);
      if (u) notify(u.id, authorId, 'mention', { postId, text: caption.slice(0, 120) });
    }
  }
}

// ---------- lenta ----------
r.get('/feed', (req, res) => {
  const before = int(req.query.before, 0) || Number.MAX_SAFE_INTEGER;
  const rows = q.all(
    `SELECT p.* FROM posts p WHERE p.archived=0 AND p.id<? AND (
       p.user_id=? OR p.user_id IN (SELECT followee_id FROM follows WHERE follower_id=? AND status='accepted'))
     ORDER BY p.id DESC LIMIT 15`,
    before, req.uid, req.uid,
  );
  res.json({ posts: rows.map((p) => serializePost(req.uid, p)) });
});

// Explore: obuna bo'linmagan ochiq akkauntlardagi ommabop postlar
r.get('/explore', (req, res) => {
  const v = req.uid;
  const offset = int(req.query.offset, 0);
  const rows = q.all(
    `SELECT p.*,
       (SELECT COUNT(*) FROM likes WHERE post_id=p.id) AS lc,
       (SELECT COUNT(*) FROM comments WHERE post_id=p.id) AS cc
     FROM posts p JOIN users u ON u.id=p.user_id
     WHERE p.archived=0 AND u.is_private=0 AND p.user_id<>?
       AND p.user_id NOT IN (SELECT blocked_id FROM blocks WHERE blocker_id=?)
       AND p.user_id NOT IN (SELECT blocker_id FROM blocks WHERE blocked_id=?)
     ORDER BY p.id DESC LIMIT 600`,
    v, v, v,
  );
  const t = now();
  rows.forEach((p) => {
    const hours = (t - p.created_at) / 3600000;
    p.score = (p.lc * 2 + p.cc * 3 + 1) / Math.pow(hours + 2, 1.3);
  });
  rows.sort((a, b) => b.score - a.score);
  res.json({ posts: rows.slice(offset, offset + 30).map((p) => serializePost(v, p)), next: offset + 30 });
});

// Reels: vertikal videolar lentasi
/**
 * Reels tavsiyalari. Har bir video uchun ball:
 *  - muallifga qiziqish: shu muallif videolarini qancha ko'rgani, like/izohlari, obuna
 *  - heshteglarga qiziqish: yoqtirgan / uzoq ko'rgan videolaridagi teglar
 *  - ommaboplik (like, izoh, ko'rishlar) va yangilik
 *  - ko'rilgan videolar oxiriga suriladi, "qiziq emas" deganlari chiqmaydi
 * `seed` — sahifalar orasida tartib o'zgarmasligi uchun; yangilaganda yangi seed beriladi.
 */
r.get('/reels', (req, res) => {
  const v = req.uid;
  const offset = Math.max(0, int(req.query.offset, 0));
  const seed = String(req.query.seed || '0').slice(0, 20);
  const t = now();
  const cands = q.all(
    `SELECT p.*,
       (SELECT COUNT(*) FROM likes l WHERE l.post_id=p.id) AS lc,
       (SELECT COUNT(*) FROM comments c WHERE c.post_id=p.id) AS cc,
       (SELECT COUNT(*) FROM post_views pv WHERE pv.post_id=p.id) AS vc,
       pv.watched_ms AS my_ms, pv.count AS my_views, IFNULL(pv.interest,0) AS my_interest
     FROM posts p JOIN users u ON u.id=p.user_id
     LEFT JOIN post_views pv ON pv.post_id=p.id AND pv.user_id=?
     WHERE p.archived=0 AND u.banned=0
       AND (p.type='reel' OR EXISTS (SELECT 1 FROM post_media m WHERE m.post_id=p.id AND m.idx=0 AND m.kind='video'))
       AND (u.is_private=0 OR p.user_id=? OR p.user_id IN (SELECT followee_id FROM follows WHERE follower_id=? AND status='accepted'))
       AND p.user_id NOT IN (SELECT blocked_id FROM blocks WHERE blocker_id=?)
       AND p.user_id NOT IN (SELECT blocker_id FROM blocks WHERE blocked_id=?)
     ORDER BY p.id DESC LIMIT 600`,
    v, v, v, v, v,
  );
  if (!cands.length) return res.json({ posts: [], more: false });

  // foydalanuvchining qiziqishlari
  const authorAff = new Map();
  const addA = (id, w) => authorAff.set(id, (authorAff.get(id) || 0) + w);
  for (const r0 of q.all(
    `SELECT p.user_id AS a, SUM(MIN(pv.watched_ms, 60000))/15000.0 + SUM(pv.count)*0.3 + SUM(pv.interest)*4 AS w
     FROM post_views pv JOIN posts p ON p.id=pv.post_id WHERE pv.user_id=? GROUP BY p.user_id`, v)) addA(r0.a, r0.w);
  for (const r0 of q.all('SELECT p.user_id AS a, COUNT(*)*3 AS w FROM likes l JOIN posts p ON p.id=l.post_id WHERE l.user_id=? GROUP BY p.user_id', v)) addA(r0.a, r0.w);
  for (const r0 of q.all('SELECT p.user_id AS a, COUNT(*)*2 AS w FROM comments c JOIN posts p ON p.id=c.post_id WHERE c.user_id=? GROUP BY p.user_id', v)) addA(r0.a, r0.w);
  for (const r0 of q.all("SELECT followee_id AS a FROM follows WHERE follower_id=? AND status='accepted'", v)) addA(r0.a, 4);

  const tagAff = new Map();
  for (const r0 of q.all(
    `SELECT pt.tag AS tag, SUM(w) AS w FROM (
       SELECT post_id, 3 AS w FROM likes WHERE user_id=?
       UNION ALL SELECT post_id, MIN(watched_ms, 60000)/20000.0 + interest*4 AS w FROM post_views WHERE user_id=?
       UNION ALL SELECT post_id, 2 AS w FROM saves WHERE user_id=?
     ) x JOIN post_tags pt ON pt.post_id=x.post_id GROUP BY pt.tag ORDER BY w DESC LIMIT 60`, v, v, v)) tagAff.set(r0.tag.toLowerCase(), r0.w);
  const tagsOf = new Map();
  if (tagAff.size) {
    for (const r0 of q.all(`SELECT post_id, tag FROM post_tags WHERE post_id IN (${cands.map((c) => c.id).join(',')})`)) {
      if (!tagsOf.has(r0.post_id)) tagsOf.set(r0.post_id, []);
      tagsOf.get(r0.post_id).push(r0.tag.toLowerCase());
    }
  }

  const jitter = (id) => {
    let h = 2166136261;
    for (const ch of `${seed}:${id}`) h = Math.imul(h ^ ch.charCodeAt(0), 16777619);
    return ((h >>> 0) % 1000) / 1000;
  };
  const scored = [];
  for (const p of cands) {
    if (p.my_interest < 0) continue; // "qiziq emas"
    const aff = Math.max(-6, authorAff.get(p.user_id) || 0);
    let tagScore = 0;
    for (const tg of tagsOf.get(p.id) || []) tagScore += tagAff.get(tg) || 0;
    const pop = Math.log1p(p.lc * 2 + p.cc * 3 + p.vc);
    const ageH = (t - p.created_at) / 3600000;
    const fresh = Math.exp(-ageH / 96);
    let score = Math.log1p(Math.max(0, aff)) * 1.6 + Math.log1p(Math.max(0, tagScore)) * 1.3 + pop * 0.8 + fresh * 2.2 + jitter(p.id) * 1.4;
    if (aff < 0) score += aff * 0.4;
    if (tagScore < 0) score += Math.max(-4, tagScore) * 0.4;
    if (p.user_id === v) score -= 1.5;
    if (p.my_views) score -= 6 + Math.min(4, p.my_views); // ko'rilganlar oxirida
    scored.push({ p, score });
  }
  scored.sort((a, b) => b.score - a.score);
  // bir muallifning videolari ketma-ket kelmasin
  const out = [];
  const pool = scored.slice();
  while (pool.length) {
    const last = out.length ? out[out.length - 1].p.user_id : -1;
    let i = pool.findIndex((x) => x.p.user_id !== last);
    if (i < 0 || i > 6) i = 0;
    out.push(pool.splice(i, 1)[0]);
  }
  const page = out.slice(offset, offset + 10).map((x) => serializePost(v, x.p));
  res.json({ posts: page, more: offset + 10 < out.length });
});

/** Ko'rish vaqtini yozish (reels tavsiyalari uchun) */
r.post('/:id/view', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  const ms = Math.min(10 * 60 * 1000, Math.max(0, int(req.body.ms, 0)));
  q.run(
    `INSERT INTO post_views(user_id,post_id,watched_ms,count,updated_at) VALUES(?,?,?,1,?)
     ON CONFLICT(user_id,post_id) DO UPDATE SET watched_ms=watched_ms+excluded.watched_ms,count=count+1,updated_at=excluded.updated_at`,
    req.uid, p.id, ms, now(),
  );
  res.json({ ok: true });
});

/** "Qiziq" (1) / "Qiziq emas" (-1) */
r.post('/:id/interest', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  const val = Number(req.body.value) > 0 ? 1 : Number(req.body.value) < 0 ? -1 : 0;
  q.run(
    `INSERT INTO post_views(user_id,post_id,watched_ms,count,interest,updated_at) VALUES(?,?,0,0,?,?)
     ON CONFLICT(user_id,post_id) DO UPDATE SET interest=excluded.interest,updated_at=excluded.updated_at`,
    req.uid, p.id, val, now(),
  );
  res.json({ ok: true });
});

r.get('/saved', (req, res) => {
  const coll = req.query.collection;
  const rows = q.all(
    `SELECT p.*, s.collection FROM saves s JOIN posts p ON p.id=s.post_id
     WHERE s.user_id=? ${coll !== undefined ? 'AND s.collection=?' : ''} ORDER BY s.created_at DESC LIMIT 200`,
    ...(coll !== undefined ? [req.uid, String(coll)] : [req.uid]),
  ).filter((p) => canSeeUser(req.uid, p.user_id));
  const collections = q.all(
    "SELECT collection AS name, COUNT(*) AS count FROM saves WHERE user_id=? AND collection<>'' GROUP BY collection",
    req.uid,
  );
  res.json({ posts: rows.map((p) => serializePost(req.uid, p)), collections });
});

r.get('/archive', (req, res) => {
  const rows = q.all('SELECT * FROM posts WHERE user_id=? AND archived=1 ORDER BY id DESC', req.uid);
  res.json({ posts: rows.map((p) => serializePost(req.uid, p)) });
});

r.get('/liked', (req, res) => {
  const rows = q.all(
    'SELECT p.* FROM likes l JOIN posts p ON p.id=l.post_id WHERE l.user_id=? ORDER BY l.created_at DESC LIMIT 200',
    req.uid,
  ).filter((p) => canSeeUser(req.uid, p.user_id));
  res.json({ posts: rows.map((p) => serializePost(req.uid, p)) });
});

r.get('/tag/:tag', (req, res) => {
  const tag = String(req.params.tag).replace(/^#/, '').toLowerCase();
  const rows = q.all(
    `SELECT p.* FROM post_tags t JOIN posts p ON p.id=t.post_id WHERE t.tag=? AND p.archived=0
     ORDER BY p.id DESC LIMIT 200`,
    tag,
  ).filter((p) => canSeeUser(req.uid, p.user_id));
  res.json({ tag, count: rows.length, posts: rows.map((p) => serializePost(req.uid, p)) });
});

// ---------- yaratish / tahrirlash ----------
r.post('/', (req, res) => {
  const b = req.body;
  const media = Array.isArray(b.media) ? b.media.slice(0, 10) : [];
  if (!media.length) fail(400, 'no_media');
  for (const m of media) if (!m || typeof m.url !== 'string' || !m.url.startsWith('/media/')) fail(400, 'bad_media');
  const type = b.type === 'reel' ? 'reel' : 'post';
  if (type === 'reel' && media[0].kind !== 'video') fail(400, 'reel_needs_video');
  const caption = str(b.caption, 2200);
  const id = tx(() => {
    const info = q.run(
      'INSERT INTO posts(user_id,type,caption,location,comments_off,likes_hidden,created_at) VALUES(?,?,?,?,?,?,?)',
      req.uid, type, caption, str(b.location, 100), b.commentsOff ? 1 : 0, b.likesHidden ? 1 : 0, now(),
    );
    const pid = Number(info.lastInsertRowid);
    media.forEach((m, i) => q.run(
      'INSERT INTO post_media(post_id,idx,url,kind,w,h,thumb) VALUES(?,?,?,?,?,?,?)',
      pid, i, m.url, m.kind === 'video' ? 'video' : 'image', int(m.w), int(m.h),
      typeof m.thumb === 'string' && m.thumb.startsWith('/media/') ? m.thumb.slice(0, 300) : '',
    ));
    return pid;
  });
  setTagsAndMentions(id, caption, req.uid, true);
  const tagged = Array.isArray(b.tagged) ? b.tagged.slice(0, 20) : [];
  for (const un of tagged) {
    const u = q.get('SELECT id FROM users WHERE username=?', String(un).toLowerCase());
    if (u && u.id !== req.uid) {
      q.run('INSERT OR IGNORE INTO post_user_tags(post_id,user_id) VALUES(?,?)', id, u.id);
      notify(u.id, req.uid, 'tagged', { postId: id });
    }
  }
  res.json({ post: serializePost(req.uid, q.get('SELECT * FROM posts WHERE id=?', id)) });
});

r.get('/:id', (req, res) => {
  res.json({ post: serializePost(req.uid, loadPost(req.uid, req.params.id)) });
});

r.patch('/:id', (req, res) => {
  const p = ownPost(req.uid, req.params.id);
  const b = req.body;
  const caption = b.caption !== undefined ? str(b.caption, 2200) : p.caption;
  q.run(
    'UPDATE posts SET caption=?,location=?,comments_off=?,likes_hidden=?,archived=?,pinned=? WHERE id=?',
    caption,
    b.location !== undefined ? str(b.location, 100) : p.location,
    b.commentsOff !== undefined ? (b.commentsOff ? 1 : 0) : p.comments_off,
    b.likesHidden !== undefined ? (b.likesHidden ? 1 : 0) : p.likes_hidden,
    b.archived !== undefined ? (b.archived ? 1 : 0) : p.archived,
    b.pinned !== undefined ? (b.pinned ? 1 : 0) : p.pinned,
    p.id,
  );
  if (b.caption !== undefined) setTagsAndMentions(p.id, caption, req.uid, false);
  res.json({ post: serializePost(req.uid, q.get('SELECT * FROM posts WHERE id=?', p.id)) });
});

r.delete('/:id', (req, res) => {
  const p = ownPost(req.uid, req.params.id);
  q.run('DELETE FROM posts WHERE id=?', p.id);
  q.run('DELETE FROM notifications WHERE post_id=?', p.id);
  res.json({ ok: true });
});

// ---------- like ----------
r.post('/:id/like', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  q.run('INSERT OR IGNORE INTO likes(post_id,user_id,created_at) VALUES(?,?,?)', p.id, req.uid, now());
  notify(p.user_id, req.uid, 'like', { postId: p.id });
  res.json({ post: serializePost(req.uid, p) });
});
r.delete('/:id/like', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  q.run('DELETE FROM likes WHERE post_id=? AND user_id=?', p.id, req.uid);
  unnotify(p.user_id, req.uid, 'like', { postId: p.id });
  res.json({ post: serializePost(req.uid, p) });
});
r.get('/:id/likes', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  if (p.likes_hidden && p.user_id !== req.uid) return res.json({ users: [] });
  const rows = q.all(
    'SELECT u.* FROM likes l JOIN users u ON u.id=l.user_id WHERE l.post_id=? ORDER BY l.created_at DESC LIMIT 500', p.id,
  );
  res.json({ users: rows.map((u) => ({ ...userMini(u), followStatus: u.id === req.uid ? 'self' : followStatus(req.uid, u.id) })) });
});

// ---------- saqlash ----------
r.post('/:id/save', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  const coll = str(req.body.collection, 50);
  q.run(
    'INSERT INTO saves(post_id,user_id,collection,created_at) VALUES(?,?,?,?) ON CONFLICT(post_id,user_id) DO UPDATE SET collection=excluded.collection',
    p.id, req.uid, coll, now(),
  );
  res.json({ post: serializePost(req.uid, p) });
});
r.delete('/:id/save', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  q.run('DELETE FROM saves WHERE post_id=? AND user_id=?', p.id, req.uid);
  res.json({ post: serializePost(req.uid, p) });
});

// ---------- izohlar ----------
r.get('/:id/comments', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  const parent = req.query.parent ? int(req.query.parent) : null;
  const rows = parent
    ? q.all('SELECT * FROM comments WHERE post_id=? AND parent_id=? ORDER BY id ASC', p.id, parent)
    : q.all(
      `SELECT * FROM comments WHERE post_id=? AND parent_id IS NULL
         AND user_id NOT IN (SELECT blocked_id FROM blocks WHERE blocker_id=?)
       ORDER BY id DESC LIMIT 300`,
      p.id, req.uid,
    );
  res.json({ comments: rows.map((c) => serializeComment(req.uid, c)), commentsOff: !!p.comments_off });
});
r.post('/:id/comments', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  if (p.comments_off && p.user_id !== req.uid) fail(403, 'comments_off');
  const text = str(req.body.text, 2200).trim();
  if (!text) fail(400, 'empty');
  let parent = req.body.parentId ? q.get('SELECT * FROM comments WHERE id=? AND post_id=?', int(req.body.parentId), p.id) : null;
  if (parent && parent.parent_id) parent = q.get('SELECT * FROM comments WHERE id=?', parent.parent_id); // bitta daraja
  const info = q.run(
    'INSERT INTO comments(post_id,user_id,parent_id,text,created_at) VALUES(?,?,?,?,?)',
    p.id, req.uid, parent ? parent.id : null, text, now(),
  );
  const cid = Number(info.lastInsertRowid);
  notify(p.user_id, req.uid, 'comment', { postId: p.id, commentId: cid, text: text.slice(0, 120) });
  if (parent && parent.user_id !== p.user_id) notify(parent.user_id, req.uid, 'reply', { postId: p.id, commentId: cid, text: text.slice(0, 120) });
  for (const m of extractMentions(text)) {
    const u = q.get('SELECT id FROM users WHERE username=?', m);
    if (u && u.id !== p.user_id) notify(u.id, req.uid, 'mention', { postId: p.id, commentId: cid, text: text.slice(0, 120) });
  }
  res.json({ comment: serializeComment(req.uid, q.get('SELECT * FROM comments WHERE id=?', cid)) });
});
r.delete('/:id/comments/:cid', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  const c = q.get('SELECT * FROM comments WHERE id=? AND post_id=?', int(req.params.cid), p.id);
  if (!c) fail(404, 'comment_not_found');
  if (c.user_id !== req.uid && p.user_id !== req.uid) fail(403, 'forbidden');
  q.run('DELETE FROM comments WHERE id=?', c.id);
  q.run('DELETE FROM notifications WHERE comment_id=?', c.id);
  res.json({ ok: true });
});
r.post('/:id/comments/:cid/like', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  const c = q.get('SELECT * FROM comments WHERE id=? AND post_id=?', int(req.params.cid), p.id);
  if (!c) fail(404, 'comment_not_found');
  q.run('INSERT OR IGNORE INTO comment_likes(comment_id,user_id) VALUES(?,?)', c.id, req.uid);
  notify(c.user_id, req.uid, 'comment_like', { postId: p.id, commentId: c.id, text: c.text.slice(0, 120) });
  res.json({ comment: serializeComment(req.uid, c) });
});
r.delete('/:id/comments/:cid/like', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  const c = q.get('SELECT * FROM comments WHERE id=? AND post_id=?', int(req.params.cid), p.id);
  if (!c) fail(404, 'comment_not_found');
  q.run('DELETE FROM comment_likes WHERE comment_id=? AND user_id=?', c.id, req.uid);
  unnotify(c.user_id, req.uid, 'comment_like', { postId: p.id, commentId: c.id });
  res.json({ comment: serializeComment(req.uid, c) });
});

module.exports = r;
