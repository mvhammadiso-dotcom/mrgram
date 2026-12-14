'use strict';
const express = require('express');
const { q, tx } = require('../db');
const {
  now, fail, auth, userMini, followStatus, canSeeUser, serializePost, serializeComment,
  extractTags, extractMentions, notify, unnotify, int, str, parseWords, matchesHidden, push, isBlockedEither, allows, storyMini,
} = require('../core');
const { sendMessageInternal, directConversation } = require('./dm');
const gifs = require('./gifs');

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
  const v = req.uid;
  // tartib: post vaqti yoki obuna bo'lganim uni repost qilgan vaqt (qaysi biri keyin bo'lsa)
  let cursor = int(req.query.cursor, 0) || Number.MAX_SAFE_INTEGER;
  const cid = int(req.query.cid, 0) || Number.MAX_SAFE_INTEGER;
  // eski ilova: before=<post id>
  if (!req.query.cursor && req.query.before) {
    const b = q.get('SELECT created_at FROM posts WHERE id=?', int(req.query.before, 0));
    if (b) cursor = b.created_at;
  }
  const FOLLOWEES = "SELECT followee_id FROM follows WHERE follower_id=? AND status='accepted'";
  const rows = q.all(
    `SELECT * FROM (
       SELECT p.*, MAX(p.created_at, IFNULL((SELECT MAX(r.created_at) FROM reposts r WHERE r.post_id=p.id AND r.user_id IN (${FOLLOWEES})), 0)) AS feed_ts
       FROM posts p JOIN users u ON u.id=p.user_id
       WHERE p.archived=0 AND u.banned=0 AND (
         p.user_id=? OR p.user_id IN (${FOLLOWEES})
         OR p.id IN (SELECT c.post_id FROM post_collabs c WHERE c.status='accepted' AND (c.user_id=? OR c.user_id IN (${FOLLOWEES})))
         -- obuna bolganlarim repost qilganlar (muallif ochiq akkaunt bolsa)
         OR (p.id IN (SELECT r.post_id FROM reposts r WHERE r.user_id IN (${FOLLOWEES})) AND u.is_private=0))
         AND p.user_id NOT IN (SELECT muted_id FROM mutes WHERE user_id=? AND posts=1)
         AND p.user_id NOT IN (SELECT blocked_id FROM blocks WHERE blocker_id=?)
         AND p.user_id NOT IN (SELECT blocker_id FROM blocks WHERE blocked_id=?)
     ) WHERE feed_ts < ? OR (feed_ts = ? AND id < ?)
     ORDER BY feed_ts DESC, id DESC LIMIT 15`,
    v, v, v, v, v, v, v, v, v, cursor, cursor, cid,
  );
  const own = rows.map((p) => ({ ...serializePost(v, p), feedTs: p.feed_ts }));
  // seed'siz (eski ilova) — faqat obunalar lentasi
  const seed = req.query.seed ? String(req.query.seed).slice(0, 20) : '';
  if (!seed) return res.json({ posts: own });

  // Tavsiya videolar: obuna bo'linmagan, hali ko'rilmagan, qiziqishga mos (reels tavsiyalari bilan bir xil).
  // Har 3 postdan keyin bittadan; obunalardan yangi post bo'lmasa — eng tepada ham. Obunalar
  // tugagach lenta tavsiyalar bilan davom etadi. Yangilaganda yangi seed — boshqa videolar.
  const firstPage = !req.query.cursor && !req.query.before;
  const since = int(req.query.since, 0);
  const sugOffset = Math.max(0, int(req.query.sug, 0));
  const followees = new Set(q.all("SELECT followee_id AS id FROM follows WHERE follower_id=? AND status='accepted'", v).map((x) => x.id));
  const pool = rankedReels(v, seed, 'for_you').filter((p) => p.user_id !== v && !followees.has(p.user_id) && !p.my_views);
  const topSug = firstPage && !(rows.length && rows[0].feed_ts > since);
  const k = Math.ceil(rows.length / 3) + (topSug ? 1 : 0) + (rows.length < 15 ? 10 : 0);
  const have = new Set(rows.map((p) => p.id));
  const sug = [];
  for (const p0 of pool.slice(sugOffset, sugOffset + k)) {
    if (have.has(p0.id)) continue;
    const p = q.get('SELECT * FROM posts WHERE id=? AND archived=0', p0.id);
    if (p && canSeeUser(v, p.user_id)) sug.push({ ...serializePost(v, p), suggested: true });
  }
  const out = [];
  let si = 0;
  if (topSug && sug.length) out.push(sug[si++]);
  own.forEach((p, i) => {
    out.push(p);
    if ((i + 1) % 3 === 0 && si < sug.length) out.push(sug[si++]);
  });
  while (si < sug.length) out.push(sug[si++]);
  const last = rows[rows.length - 1];
  res.json({
    posts: out,
    cursor: last ? last.feed_ts : int(req.query.cursor, 0),
    cid: last ? last.id : int(req.query.cid, 0),
    sug: sugOffset + k,
    more: rows.length >= 15 || sugOffset + k < pool.length,
  });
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
       AND p.user_id NOT IN (SELECT muted_id FROM mutes WHERE user_id=? AND posts=1)
     ORDER BY p.id DESC LIMIT 600`,
    v, v, v, v,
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
 * `mode=fresh` — qiziqishlarga qaramay, hali ko'rilmagan videolar (Reels tugmasi bosib turilganda).
 */
function rankReels(v, seed, mode) {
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
       AND (u.is_private=0 OR p.user_id=? OR p.user_id IN (SELECT followee_id FROM follows WHERE follower_id=? AND status='accepted')
            OR p.user_id IN (SELECT follower_id FROM follows WHERE followee_id=? AND status='accepted'))
       AND p.user_id NOT IN (SELECT blocked_id FROM blocks WHERE blocker_id=?)
       AND p.user_id NOT IN (SELECT blocker_id FROM blocks WHERE blocked_id=?)
       AND p.user_id NOT IN (SELECT muted_id FROM mutes WHERE user_id=? AND posts=1)
     ORDER BY p.id DESC LIMIT 600`,
    v, v, v, v, v, v, v,
  );
  // obuna bo'lganlarim repost qilgan reels: eski bo'lsa ham nomzodga qo'shiladi va yuqoriroq chiqadi
  const reposted = new Map();
  for (const r0 of q.all(
    `SELECT r.post_id AS id, COUNT(*) AS n, MAX(r.created_at) AS last FROM reposts r
     WHERE r.user_id IN (SELECT followee_id FROM follows WHERE follower_id=? AND status='accepted')
     GROUP BY r.post_id ORDER BY last DESC LIMIT 200`, v)) reposted.set(r0.id, r0);
  const have = new Set(cands.map((c) => c.id));
  const extra = [...reposted.keys()].filter((id) => !have.has(id));
  if (extra.length) {
    for (const p of q.all(
      `SELECT p.*,
         (SELECT COUNT(*) FROM likes l WHERE l.post_id=p.id) AS lc,
         (SELECT COUNT(*) FROM comments c WHERE c.post_id=p.id) AS cc,
         (SELECT COUNT(*) FROM post_views pv WHERE pv.post_id=p.id) AS vc,
         pv.watched_ms AS my_ms, pv.count AS my_views, IFNULL(pv.interest,0) AS my_interest
       FROM posts p JOIN users u ON u.id=p.user_id
       LEFT JOIN post_views pv ON pv.post_id=p.id AND pv.user_id=?
       WHERE p.id IN (${extra.map(Number).join(',')}) AND p.archived=0 AND u.banned=0
         AND (p.type='reel' OR EXISTS (SELECT 1 FROM post_media m WHERE m.post_id=p.id AND m.idx=0 AND m.kind='video'))
         AND (u.is_private=0 OR p.user_id=? OR p.user_id IN (SELECT followee_id FROM follows WHERE follower_id=? AND status='accepted'))
         AND p.user_id NOT IN (SELECT blocked_id FROM blocks WHERE blocker_id=?)
         AND p.user_id NOT IN (SELECT blocker_id FROM blocks WHERE blocked_id=?)
         AND p.user_id NOT IN (SELECT muted_id FROM mutes WHERE user_id=? AND posts=1)`,
      v, v, v, v, v, v,
    )) cands.push(p);
  }
  if (!cands.length) return [];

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
    if (mode === 'fresh') {
      // "yangi": qiziqishlardan qat'i nazar, hali ko'rilmagan videolar; tanish mualliflar biroz pastroq
      let score = jitter(p.id) * 4 + fresh * 1.5 + pop * 0.4 - Math.log1p(Math.max(0, aff)) * 0.6;
      if (p.user_id === v) score -= 3;
      if (p.my_views) score -= 20 + Math.min(4, p.my_views); // ko'rilganlar faqat eng oxirida
      scored.push({ p, score });
      continue;
    }
    let score = Math.log1p(Math.max(0, aff)) * 1.6 + Math.log1p(Math.max(0, tagScore)) * 1.3 + pop * 0.8 + fresh * 2.2 + jitter(p.id) * 1.4;
    if (aff < 0) score += aff * 0.4;
    if (tagScore < 0) score += Math.max(-4, tagScore) * 0.4;
    const rp = reposted.get(p.id);
    if (rp) score += Math.log1p(rp.n) * 1.8 + Math.exp(-(t - rp.last) / 3600000 / 48) * 2.5;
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
  return out.map((x) => x.p);
}

// bir xil seed bilan keyingi sahifalar qayta hisoblanmaydi (tartib ham o'zgarmaydi)
const rankCache = new Map();
function rankedReels(v, seed, mode) {
  if (seed === '0') return rankReels(v, seed, mode); // seed'siz (eski ilova) — keşsiz
  const key = `${v}:${mode}:${seed}`;
  const hit = rankCache.get(key);
  if (hit && now() - hit.at < 5 * 60 * 1000) return hit.list;
  const list = rankReels(v, seed, mode);
  rankCache.set(key, { at: now(), list });
  if (rankCache.size > 300) rankCache.delete(rankCache.keys().next().value);
  return list;
}

r.get('/reels', (req, res) => {
  const v = req.uid;
  const offset = Math.max(0, int(req.query.offset, 0));
  const seed = String(req.query.seed || '0').slice(0, 20);
  const mode = req.query.mode === 'fresh' ? 'fresh' : 'for_you';
  const list = rankedReels(v, seed, mode);
  // kesh paytida arxivlangan/o'chirilganlar chiqmasin
  const page = [];
  for (const p0 of list.slice(offset, offset + 10)) {
    const p = q.get('SELECT * FROM posts WHERE id=? AND archived=0', p0.id);
    if (p) page.push(serializePost(v, p));
  }
  res.json({ posts: page, more: offset + 10 < list.length });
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
/** Post ma'lumotlarini tekshirib, toza ko'rinishga keltirish (qoralama ham shu shaklda saqlanadi) */
function cleanPostBody(b) {
  const media = (Array.isArray(b.media) ? b.media.slice(0, 10) : []).map((m) => {
    if (!m || typeof m.url !== 'string' || !m.url.startsWith('/media/')) fail(400, 'bad_media');
    return {
      url: m.url.slice(0, 300),
      kind: m.kind === 'video' ? 'video' : 'image',
      w: int(m.w),
      h: int(m.h),
      thumb: typeof m.thumb === 'string' && m.thumb.startsWith('/media/') ? m.thumb.slice(0, 300) : '',
    };
  });
  if (!media.length) fail(400, 'no_media');
  const type = b.type === 'reel' ? 'reel' : 'post';
  if (type === 'reel' && media[0].kind !== 'video') fail(400, 'reel_needs_video');
  return {
    type,
    caption: str(b.caption, 2200),
    location: str(b.location, 100),
    commentsOff: !!b.commentsOff,
    likesHidden: !!b.likesHidden,
    media,
    tagged: (Array.isArray(b.tagged) ? b.tagged.slice(0, 20) : []).map((x) => String(x).toLowerCase().slice(0, 40)),
    collabs: (Array.isArray(b.collabs) ? b.collabs.slice(0, 5) : []).map((x) => String(x).toLowerCase().slice(0, 40)),
  };
}

/** Postni joylash (darhol yoki rejalashtirilgan vaqtda) */
function createPost(uid, d) {
  const id = tx(() => {
    const info = q.run(
      'INSERT INTO posts(user_id,type,caption,location,comments_off,likes_hidden,created_at) VALUES(?,?,?,?,?,?,?)',
      uid, d.type, d.caption, d.location, d.commentsOff ? 1 : 0, d.likesHidden ? 1 : 0, now(),
    );
    const pid = Number(info.lastInsertRowid);
    d.media.forEach((m, i) => q.run(
      'INSERT INTO post_media(post_id,idx,url,kind,w,h,thumb) VALUES(?,?,?,?,?,?,?)',
      pid, i, m.url, m.kind, m.w, m.h, m.thumb,
    ));
    return pid;
  });
  setTagsAndMentions(id, d.caption, uid, true);
  for (const un of d.tagged) {
    const u = q.get('SELECT id FROM users WHERE username=?', un);
    if (u && u.id !== uid) {
      q.run('INSERT OR IGNORE INTO post_user_tags(post_id,user_id) VALUES(?,?)', id, u.id);
      notify(u.id, uid, 'tagged', { postId: id });
    }
  }
  inviteCollabs(uid, id, d.collabs || []);
  return id;
}

/** Hamkorlarni taklif qilish: har biriga chatga "post ulash" taklif kartasi boradi */
function inviteCollabs(uid, postId, usernames) {
  for (const un of [...new Set(usernames)].slice(0, 5)) {
    const u = q.get('SELECT id FROM users WHERE username=?', un);
    if (!u || u.id === uid || isBlockedEither(uid, u.id) || !allows(u.id, 'mention', uid)) continue;
    if (q.get('SELECT 1 FROM post_collabs WHERE post_id=? AND user_id=?', postId, u.id)) continue;
    q.run("INSERT INTO post_collabs(post_id,user_id,status,created_at) VALUES(?,?,'pending',?)", postId, u.id, now());
    try {
      const conv = directConversation(uid, u.id);
      sendMessageInternal(uid, conv.id, { kind: 'collab_invite', text: '', post_id: postId, meta: JSON.stringify({ uid: u.id }) });
    } catch (e) {
      if (!(e && e.status)) throw e;
    }
    notify(u.id, uid, 'collab_invite', { postId });
  }
}
/** Taklif kartasi holati o'zgardi — chatdagi karta ikkala tomonda yangilanadi */
function refreshInviteCards(kind, field, id, uid) {
  const rows = q.all(`SELECT * FROM messages WHERE kind=? AND ${field}=? AND deleted=0`, kind, id);
  const { serializeMessage } = require('./dm');
  for (const m of rows) {
    let meta = {};
    try { meta = JSON.parse(m.meta || '{}'); } catch { meta = {}; }
    if (meta.uid !== uid) continue;
    for (const mem of q.all('SELECT user_id FROM conv_members WHERE conv_id=?', m.conv_id)) {
      push(mem.user_id, 'message_update', { message: serializeMessage(mem.user_id, m) });
    }
  }
}

const MIN_SCHEDULE = 60 * 1000;
const MAX_SCHEDULE = 90 * 24 * 3600 * 1000;
/** publishAt: null — oddiy qoralama; aks holda kelajakdagi vaqt (1 daqiqa .. 90 kun) */
function schedTime(v) {
  if (v === null || v === undefined || v === '' || v === false) return null;
  const t = Number(v);
  if (!Number.isFinite(t) || t < now() + MIN_SCHEDULE - 5000 || t > now() + MAX_SCHEDULE) fail(400, 'bad_schedule');
  return Math.floor(t);
}
function serializeDraft(row) {
  const d = JSON.parse(row.body);
  return { id: row.id, ...d, publishAt: row.publish_at, createdAt: row.created_at, updatedAt: row.updated_at };
}
const MAX_DRAFTS = 100;

r.post('/', (req, res) => {
  const b = req.body;
  const d = cleanPostBody(b);
  if (b.draft || b.publishAt) {
    const at = schedTime(b.publishAt);
    if (q.get('SELECT COUNT(*) AS c FROM drafts WHERE user_id=?', req.uid).c >= MAX_DRAFTS) fail(400, 'too_many_drafts');
    const t = now();
    const info = q.run('INSERT INTO drafts(user_id,body,publish_at,created_at,updated_at) VALUES(?,?,?,?,?)',
      req.uid, JSON.stringify(d), at, t, t);
    return res.json({ draft: serializeDraft(q.get('SELECT * FROM drafts WHERE id=?', Number(info.lastInsertRowid))) });
  }
  const id = createPost(req.uid, d);
  res.json({ post: serializePost(req.uid, q.get('SELECT * FROM posts WHERE id=?', id)) });
});

// ---------- qoralamalar va rejalashtirilgan postlar ----------
function ownDraft(uid, id) {
  const row = q.get('SELECT * FROM drafts WHERE id=? AND user_id=?', int(id), uid);
  if (!row) fail(404, 'draft_not_found');
  return row;
}
r.get('/drafts', (req, res) => {
  const rows = q.all('SELECT * FROM drafts WHERE user_id=? ORDER BY (publish_at IS NULL), publish_at, id DESC', req.uid);
  res.json({ drafts: rows.map(serializeDraft) });
});
r.patch('/drafts/:id', (req, res) => {
  const row = ownDraft(req.uid, req.params.id);
  const b = req.body;
  const d = cleanPostBody({ ...JSON.parse(row.body), ...b });
  const at = b.publishAt !== undefined ? schedTime(b.publishAt) : row.publish_at;
  q.run('UPDATE drafts SET body=?,publish_at=?,updated_at=? WHERE id=?', JSON.stringify(d), at, now(), row.id);
  res.json({ draft: serializeDraft(q.get('SELECT * FROM drafts WHERE id=?', row.id)) });
});
r.delete('/drafts/:id', (req, res) => {
  const row = ownDraft(req.uid, req.params.id);
  q.run('DELETE FROM drafts WHERE id=?', row.id);
  res.json({ ok: true });
});
r.post('/drafts/:id/publish', (req, res) => {
  const row = ownDraft(req.uid, req.params.id);
  const id = createPost(req.uid, JSON.parse(row.body));
  q.run('DELETE FROM drafts WHERE id=?', row.id);
  res.json({ post: serializePost(req.uid, q.get('SELECT * FROM posts WHERE id=?', id)) });
});

/** Vaqti kelgan rejalashtirilgan postlarni joylash (server har 20 soniyada chaqiradi) */
function publishDue(at = now()) {
  let n = 0;
  for (const row of q.all('SELECT d.* FROM drafts d JOIN users u ON u.id=d.user_id WHERE d.publish_at IS NOT NULL AND d.publish_at<=? AND u.banned=0 ORDER BY d.publish_at LIMIT 50', at)) {
    // bir vaqtda ikki marta joylanmasligi uchun avval o'chiramiz
    if (!q.run('DELETE FROM drafts WHERE id=?', row.id).changes) continue;
    try {
      const id = createPost(row.user_id, JSON.parse(row.body));
      push(row.user_id, 'scheduled_published', { draftId: row.id, postId: id });
      n++;
    } catch (e) {
      console.error('scheduled post failed', row.id, e.message);
    }
  }
  return n;
}
r.publishDue = publishDue;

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

// ---------- repost ----------
r.post('/:id/repost', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  if (p.user_id === req.uid) fail(400, 'self');
  q.run('INSERT OR IGNORE INTO reposts(user_id,post_id,created_at) VALUES(?,?,?)', req.uid, p.id, now());
  notify(p.user_id, req.uid, 'repost', { postId: p.id });
  res.json({ post: serializePost(req.uid, p) });
});
r.delete('/:id/repost', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  q.run('DELETE FROM reposts WHERE user_id=? AND post_id=?', req.uid, p.id);
  unnotify(p.user_id, req.uid, 'repost', { postId: p.id });
  res.json({ post: serializePost(req.uid, p) });
});
r.get('/:id/reposts', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  const rows = q.all('SELECT u.* FROM reposts r JOIN users u ON u.id=r.user_id WHERE r.post_id=? ORDER BY r.created_at DESC LIMIT 500', p.id);
  res.json({ users: rows.map((u) => ({ ...storyMini(req.uid, u), followStatus: u.id === req.uid ? 'self' : followStatus(req.uid, u.id) })) });
});

// ---------- hamkorlik (collab) ----------
// muallif keyinroq ham taklif qila oladi
r.post('/:id/collabs', (req, res) => {
  const p = ownPost(req.uid, req.params.id);
  inviteCollabs(req.uid, p.id, (Array.isArray(req.body.usernames) ? req.body.usernames : []).map((x) => String(x).toLowerCase().slice(0, 40)));
  res.json({ post: serializePost(req.uid, p) });
});
r.post('/:id/collab/:action(accept|decline)', (req, res) => {
  const p = q.get('SELECT * FROM posts WHERE id=?', int(req.params.id));
  const row = p && q.get('SELECT * FROM post_collabs WHERE post_id=? AND user_id=?', p.id, req.uid);
  if (!p || !row) fail(404, 'invite_not_found');
  if (req.params.action === 'accept') {
    q.run("UPDATE post_collabs SET status='accepted' WHERE post_id=? AND user_id=?", p.id, req.uid);
    if (row.status !== 'accepted') notify(p.user_id, req.uid, 'collab_accept', { postId: p.id });
  } else {
    q.run('DELETE FROM post_collabs WHERE post_id=? AND user_id=?', p.id, req.uid);
  }
  refreshInviteCards('collab_invite', 'post_id', p.id, req.uid);
  res.json({ post: canSeeUser(req.uid, p.user_id) ? serializePost(req.uid, p) : null });
});
// muallif hamkorni olib tashlaydi yoki hamkor o'zi chiqadi
r.delete('/:id/collabs/:userId', (req, res) => {
  const p = q.get('SELECT * FROM posts WHERE id=?', int(req.params.id));
  const uid = int(req.params.userId);
  if (!p || (p.user_id !== req.uid && uid !== req.uid)) fail(404, 'post_not_found');
  q.run('DELETE FROM post_collabs WHERE post_id=? AND user_id=?', p.id, uid);
  refreshInviteCards('collab_invite', 'post_id', p.id, uid);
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
const hiddenWordsOf = (uid) => parseWords((q.get('SELECT hidden_words FROM users WHERE id=?', uid) || {}).hidden_words);
r.get('/:id/comments', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  const parent = req.query.parent ? int(req.query.parent) : null;
  const owner = p.user_id === req.uid;
  // yashirin so'zlarga mos izohlar: faqat yozganning o'ziga; egasi "?hidden=1" bilan alohida ko'radi
  const onlyHidden = owner && req.query.hidden === '1';
  const vis = onlyHidden ? 'AND hidden=1' : 'AND (hidden=0 OR user_id=?)';
  const visArgs = onlyHidden ? [] : [req.uid];
  const rows = parent
    ? q.all(`SELECT * FROM comments WHERE post_id=? AND parent_id=? ${vis} ORDER BY id ASC`, p.id, parent, ...visArgs)
    : q.all(
      `SELECT * FROM comments WHERE post_id=? AND ${onlyHidden ? '1' : 'parent_id IS NULL'} ${vis}
         AND user_id NOT IN (SELECT blocked_id FROM blocks WHERE blocker_id=?)
       ORDER BY id DESC LIMIT 300`,
      p.id, ...visArgs, req.uid,
    );
  const out = { comments: rows.map((c) => serializeComment(req.uid, c)), commentsOff: !!p.comments_off };
  if (owner && !parent && !onlyHidden) out.hiddenCount = q.get('SELECT COUNT(*) AS c FROM comments WHERE post_id=? AND hidden=1', p.id).c;
  res.json(out);
});
r.post('/:id/comments', (req, res) => {
  const p = loadPost(req.uid, req.params.id);
  if (p.comments_off && p.user_id !== req.uid) fail(403, 'comments_off');
  const text = str(req.body.text, 2200).trim();
  // izohga rasm yoki GIF qo'shsa bo'ladi (matnsiz ham)
  let media = '';
  const bm = req.body.media;
  if (bm && typeof bm === 'object') {
    const url = str(bm.url, 300);
    if (bm.kind === 'gif') {
      const g = gifs.useGif(req.uid, url, bm.w, bm.h);
      media = JSON.stringify({ url: g.url, kind: 'gif', w: g.w, h: g.h });
    } else if (bm.kind === 'image') {
      if (!/^\/media\/[a-z0-9]{16,64}\.(jpg|png|webp|gif|heic)$/.test(url)) fail(400, 'bad_media');
      const dim = (x) => Math.min(10000, Math.max(0, int(x, 0)));
      media = JSON.stringify({ url, kind: 'image', w: dim(bm.w), h: dim(bm.h) });
    } else {
      fail(400, 'bad_media');
    }
  }
  if (!text && !media) fail(400, 'empty');
  let parent = req.body.parentId ? q.get('SELECT * FROM comments WHERE id=? AND post_id=?', int(req.body.parentId), p.id) : null;
  if (parent && parent.parent_id) parent = q.get('SELECT * FROM comments WHERE id=?', parent.parent_id); // bitta daraja
  const hidden = p.user_id !== req.uid && matchesHidden(hiddenWordsOf(p.user_id), text);
  const info = q.run(
    'INSERT INTO comments(post_id,user_id,parent_id,text,created_at,hidden,media) VALUES(?,?,?,?,?,?,?)',
    p.id, req.uid, parent ? parent.id : null, text, now(), hidden ? 1 : 0, media,
  );
  const cid = Number(info.lastInsertRowid);
  if (hidden) return res.json({ comment: serializeComment(req.uid, q.get('SELECT * FROM comments WHERE id=?', cid)) });
  const short = text ? text.slice(0, 120) : media ? (JSON.parse(media).kind === 'gif' ? '🎞️ GIF' : '📷') : '';
  notify(p.user_id, req.uid, 'comment', { postId: p.id, commentId: cid, text: short });
  if (parent && parent.user_id !== p.user_id) notify(parent.user_id, req.uid, 'reply', { postId: p.id, commentId: cid, text: short });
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
