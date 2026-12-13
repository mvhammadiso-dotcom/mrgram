'use strict';
const express = require('express');
const { q } = require('../db');
const { now, fail, auth, userMini, canSeeUser, allows, miniById, notify, int, str } = require('../core');
const { sendMessageInternal, directConversation } = require('./dm');

const r = express.Router();
r.use(auth);

const DAY = 24 * 3600 * 1000;

function visibleStoriesOf(viewer, ownerId, includeExpired = false) {
  return q.all(
    `SELECT s.*, EXISTS(SELECT 1 FROM story_views v WHERE v.story_id=s.id AND v.user_id=?) AS seen,
            (SELECT liked FROM story_views v WHERE v.story_id=s.id AND v.user_id=?) AS liked_me
     FROM stories s WHERE s.user_id=? ${includeExpired ? '' : 'AND s.expires_at>?'}
       AND (s.close_friends=0 OR s.user_id=? OR EXISTS(SELECT 1 FROM close_friends WHERE user_id=s.user_id AND friend_id=?))
     ORDER BY s.id ASC`,
    ...(includeExpired ? [viewer, viewer, ownerId, viewer, viewer] : [viewer, viewer, ownerId, now(), viewer, viewer]),
  );
}
// ---------- story qatlamlari (muharrir) ----------
const num = (v, lo, hi, d = 0) => {
  const n = Number(v);
  return Number.isFinite(n) ? Math.min(hi, Math.max(lo, Math.round(n * 1000) / 1000)) : d;
};
const COLOR_RE = /^#[0-9a-fA-F]{6,8}$/;
const color = (v, d = '#FFFFFF') => (typeof v === 'string' && COLOR_RE.test(v) ? v : d);
/** Mijozdan kelgan qatlamlarni tekshirib, xavfsiz ko'rinishga keltirish */
function cleanLayers(raw, author) {
  if (!Array.isArray(raw)) return [];
  const out = [];
  let pts = 0;
  const one = new Set();
  for (const l of raw.slice(0, 40)) {
    if (!l || typeof l !== 'object') continue;
    const pos = { x: num(l.x, 0, 1, 0.5), y: num(l.y, 0, 1, 0.5), s: num(l.s, 0.2, 6, 1), r: num(l.r, -7, 7, 0) };
    switch (l.t) {
      case 'text': {
        const text = str(l.text, 300);
        if (!text.trim()) break;
        out.push({ t: 'text', text, color: color(l.color), bg: Math.abs(int(l.bg)) % 3, font: Math.abs(int(l.font)) % 4, align: Math.abs(int(l.align)) % 3, ...pos });
        break;
      }
      case 'draw': {
        const p = (Array.isArray(l.pts) ? l.pts : []).slice(0, 3000).map((v) => num(v, 0, 1));
        if (p.length < 2 || pts + p.length > 20000) break;
        pts += p.length;
        out.push({ t: 'draw', color: color(l.color), w: num(l.w, 0.002, 0.08, 0.01), neon: !!l.neon, pts: p.length % 2 ? p.slice(0, -1) : p });
        break;
      }
      case 'mention': {
        const u = q.get('SELECT id, username FROM users WHERE username=?', String(l.username || '').toLowerCase().slice(0, 40));
        // kim belgilay olishini foydalanuvchi o'zi tanlaydi (sozlamalar -> Chatlar)
        if (u && (author === undefined || allows(u.id, 'mention', author))) out.push({ t: 'mention', username: u.username, ...pos });
        break;
      }
      case 'link': {
        const url = str(l.url, 500).trim();
        if (!/^https?:\/\/[^\s]+$/i.test(url)) break;
        out.push({ t: 'link', url, label: str(l.label, 40), ...pos });
        break;
      }
      case 'poll': {
        if (one.has('poll')) break;
        const opts = (Array.isArray(l.opts) ? l.opts : []).slice(0, 4).map((o) => str(o, 30).trim()).filter(Boolean);
        if (opts.length < 2) break;
        one.add('poll');
        out.push({ t: 'poll', q: str(l.q, 80), opts, ...pos });
        break;
      }
      case 'question': {
        if (one.has('question')) break;
        one.add('question');
        out.push({ t: 'question', q: str(l.q, 80) || '?', ...pos });
        break;
      }
      default:
    }
  }
  return out;
}

function serializeStory(viewer, s) {
  const out = {
    id: s.id,
    url: s.url,
    kind: s.kind,
    thumb: s.thumb || '',
    caption: s.caption,
    closeFriends: !!s.close_friends,
    seen: !!s.seen,
    liked: !!s.liked_me,
    createdAt: s.created_at,
    expiresAt: s.expires_at,
  };
  if (s.layers) {
    let layers = [];
    try { layers = JSON.parse(s.layers); } catch { layers = []; }
    // so'rovnoma: ovoz berganlar (va egasi) natijani ko'radi
    for (const l of layers) {
      if (l.t !== 'poll') continue;
      const my = q.get('SELECT opt FROM story_votes WHERE story_id=? AND user_id=?', s.id, viewer);
      l.my = my ? my.opt : null;
      if (my || s.user_id === viewer) {
        const counts = l.opts.map(() => 0);
        for (const c of q.all('SELECT opt, COUNT(*) AS n FROM story_votes WHERE story_id=? GROUP BY opt', s.id)) {
          if (c.opt >= 0 && c.opt < counts.length) counts[c.opt] = c.n;
        }
        l.counts = counts;
      }
    }
    out.layers = layers;
  }
  // boshqa odamning reel/postini ulashgan story: "To'liq reelni ko'rish" uchun
  if (s.post_id) {
    const p = q.get('SELECT id, type, user_id FROM posts WHERE id=?', s.post_id);
    if (p && canSeeUser(viewer, p.user_id)) out.post = { id: p.id, type: p.type, user: miniById(p.user_id) };
  }
  if (s.user_id === viewer) {
    out.viewCount = q.get('SELECT COUNT(*) AS c FROM story_views WHERE story_id=? AND user_id<>?', s.id, viewer).c;
    out.answerCount = q.get('SELECT COUNT(*) AS c FROM story_answers WHERE story_id=?', s.id).c;
  }
  return out;
}

// Yuqoridagi "stories" qatori: o'zim + obunalarim, ko'rilmaganlar oldinda
r.get('/tray', (req, res) => {
  const v = req.uid;
  const owners = q.all(
    `SELECT DISTINCT s.user_id FROM stories s WHERE s.expires_at>? AND (
       s.user_id=? OR s.user_id IN (SELECT followee_id FROM follows WHERE follower_id=? AND status='accepted'))
       AND s.user_id NOT IN (SELECT blocked_id FROM blocks WHERE blocker_id=?)`,
    now(), v, v, v,
  ).map((x) => x.user_id);
  // ovozsiz qilinganlar — qator oxirida, xira ko'rinishda
  const muted = new Set(q.all('SELECT muted_id FROM mutes WHERE user_id=? AND stories=1', v).map((x) => x.muted_id));
  const tray = [];
  for (const oid of owners) {
    const stories = visibleStoriesOf(v, oid);
    if (!stories.length) continue;
    tray.push({
      user: miniById(oid),
      stories: stories.map((s) => serializeStory(v, s)),
      allSeen: stories.every((s) => s.seen),
      hasCloseFriends: stories.some((s) => s.close_friends),
      latest: stories[stories.length - 1].created_at,
      muted: muted.has(oid),
    });
  }
  tray.sort((a, b) => {
    if (a.user.id === v) return -1;
    if (b.user.id === v) return 1;
    if (a.muted !== b.muted) return a.muted ? 1 : -1;
    if (a.allSeen !== b.allSeen) return a.allSeen ? 1 : -1;
    return b.latest - a.latest;
  });
  res.json({ tray });
});

r.get('/archive', (req, res) => {
  const rows = q.all('SELECT * FROM stories WHERE user_id=? ORDER BY id DESC LIMIT 500', req.uid);
  res.json({ stories: rows.map((s) => serializeStory(req.uid, s)) });
});

r.get('/user/:id', (req, res) => {
  const oid = int(req.params.id);
  if (!canSeeUser(req.uid, oid)) fail(403, 'private');
  res.json({ user: miniById(oid), stories: visibleStoriesOf(req.uid, oid).map((s) => serializeStory(req.uid, s)) });
});

// Bitta story (chatdagi story javobi bosilganda): muddati o'tgan bo'lsa — faqat egasiga
r.get('/:id(\\d+)', (req, res) => {
  const s = q.get('SELECT * FROM stories WHERE id=?', int(req.params.id));
  if (!s || !canSeeUser(req.uid, s.user_id)) fail(404, 'story_not_found');
  const own = s.user_id === req.uid;
  const row = visibleStoriesOf(req.uid, s.user_id, own).find((x) => x.id === s.id);
  if (!row) fail(404, 'story_not_found');
  res.json({ user: miniById(s.user_id), story: serializeStory(req.uid, row) });
});

r.post('/', (req, res) => {
  let url = str(req.body.url, 300);
  let kind = req.body.kind === 'video' ? 'video' : 'image';
  let thumb = typeof req.body.thumb === 'string' && req.body.thumb.startsWith('/media/') ? req.body.thumb.slice(0, 300) : '';
  let postId = null;
  // post/reel'ni story'ga ulashish: media postning o'zidan olinadi
  if (req.body.postId) {
    const p = q.get('SELECT id, user_id FROM posts WHERE id=?', int(req.body.postId));
    if (!p || !canSeeUser(req.uid, p.user_id)) fail(404, 'post_not_found');
    const m = q.get('SELECT url, kind, thumb FROM post_media WHERE post_id=? ORDER BY idx LIMIT 1', p.id);
    if (!m) fail(400, 'bad_media');
    url = m.url;
    kind = m.kind === 'video' ? 'video' : 'image';
    thumb = m.thumb || '';
    postId = p.id;
  }
  if (!url.startsWith('/media/')) fail(400, 'bad_media');
  const layers = cleanLayers(req.body.layers, req.uid);
  const t = now();
  const info = q.run(
    'INSERT INTO stories(user_id,url,kind,caption,close_friends,created_at,expires_at,thumb,post_id,layers) VALUES(?,?,?,?,?,?,?,?,?,?)',
    req.uid, url, kind, str(req.body.caption, 300), req.body.closeFriends ? 1 : 0, t, t + DAY, thumb, postId,
    layers.length ? JSON.stringify(layers) : '',
  );
  const s = q.get('SELECT * FROM stories WHERE id=?', info.lastInsertRowid);
  // story'da eslatilganlarga bildirishnoma
  for (const l of layers) {
    if (l.t !== 'mention') continue;
    const u = q.get('SELECT id FROM users WHERE username=?', l.username);
    if (u && canSeeUser(u.id, req.uid)) notify(u.id, req.uid, 'story_mention', { text: String(s.id) });
  }
  res.json({ story: serializeStory(req.uid, s) });
});

function loadStory(viewer, id) {
  const s = q.get('SELECT * FROM stories WHERE id=?', int(id));
  if (!s) fail(404, 'story_not_found');
  if (s.user_id !== viewer) {
    if (!canSeeUser(viewer, s.user_id) || s.expires_at < now()) fail(404, 'story_not_found');
    if (s.close_friends && !q.get('SELECT 1 FROM close_friends WHERE user_id=? AND friend_id=?', s.user_id, viewer)) {
      fail(404, 'story_not_found');
    }
  }
  return s;
}

r.post('/:id/view', (req, res) => {
  const s = loadStory(req.uid, req.params.id);
  q.run('INSERT OR IGNORE INTO story_views(story_id,user_id,at) VALUES(?,?,?)', s.id, req.uid, now());
  res.json({ ok: true });
});

r.post('/:id/like', (req, res) => {
  const s = loadStory(req.uid, req.params.id);
  const liked = req.body.liked !== false;
  q.run(
    `INSERT INTO story_views(story_id,user_id,liked,at) VALUES(?,?,?,?)
     ON CONFLICT(story_id,user_id) DO UPDATE SET liked=excluded.liked`,
    s.id, req.uid, liked ? 1 : 0, now(),
  );
  if (liked) notify(s.user_id, req.uid, 'story_like', { text: String(s.id) });
  res.json({ ok: true, liked });
});

// Story'ga javob yoki emoji reaksiya — DM orqali yuboriladi
r.post('/:id/reply', (req, res) => {
  const s = loadStory(req.uid, req.params.id);
  if (s.user_id === req.uid) fail(400, 'self');
  const text = str(req.body.text, 1000).trim();
  if (!text) fail(400, 'empty');
  if (req.body.reaction) {
    q.run(
      `INSERT INTO story_views(story_id,user_id,reaction,at) VALUES(?,?,?,?)
       ON CONFLICT(story_id,user_id) DO UPDATE SET reaction=excluded.reaction`,
      s.id, req.uid, text, now(),
    );
  }
  const conv = directConversation(req.uid, s.user_id);
  const msg = sendMessageInternal(req.uid, conv.id, { kind: 'story_reply', text, story_id: s.id, media_url: s.kind === 'video' ? s.thumb || s.url : s.url });
  res.json({ ok: true, conversationId: conv.id, message: msg });
});

/** So'rovnomaga ovoz berish (o'zgartirib bo'lmaydi) */
r.post('/:id/vote', (req, res) => {
  const s = loadStory(req.uid, req.params.id);
  const poll = (s.layers ? JSON.parse(s.layers) : []).find((l) => l.t === 'poll');
  if (!poll) fail(400, 'no_poll');
  const opt = int(req.body.option, -1);
  if (opt < 0 || opt >= poll.opts.length) fail(400, 'bad_option');
  q.run('INSERT OR IGNORE INTO story_votes(story_id,user_id,opt,at) VALUES(?,?,?,?)', s.id, req.uid, opt, now());
  q.run('INSERT OR IGNORE INTO story_views(story_id,user_id,at) VALUES(?,?,?)', s.id, req.uid, now());
  res.json({ story: serializeStory(req.uid, { ...s, seen: 1 }) });
});

/** Savol stikeriga javob — egasiga boradi */
r.post('/:id/answer', (req, res) => {
  const s = loadStory(req.uid, req.params.id);
  if (!(s.layers ? JSON.parse(s.layers) : []).some((l) => l.t === 'question')) fail(400, 'no_question');
  if (s.user_id === req.uid) fail(400, 'self');
  const text = str(req.body.text, 300).trim();
  if (!text) fail(400, 'empty');
  if (q.get('SELECT COUNT(*) AS c FROM story_answers WHERE story_id=? AND user_id=?', s.id, req.uid).c >= 10) fail(429, 'too_many');
  q.run('INSERT INTO story_answers(story_id,user_id,text,at) VALUES(?,?,?,?)', s.id, req.uid, text, now());
  notify(s.user_id, req.uid, 'story_answer', { text: text.slice(0, 120) });
  res.json({ ok: true });
});
r.get('/:id/answers', (req, res) => {
  const s = q.get('SELECT * FROM stories WHERE id=? AND user_id=?', int(req.params.id), req.uid);
  if (!s) fail(404, 'story_not_found');
  const rows = q.all(
    'SELECT u.*, a.id AS a_id, a.text AS a_text, a.at AS a_at FROM story_answers a JOIN users u ON u.id=a.user_id WHERE a.story_id=? ORDER BY a.id DESC',
    s.id,
  );
  res.json({ answers: rows.map((a) => ({ id: a.a_id, text: a.a_text, at: a.a_at, user: userMini(a) })) });
});

r.get('/:id/viewers', (req, res) => {
  const s = q.get('SELECT * FROM stories WHERE id=? AND user_id=?', int(req.params.id), req.uid);
  if (!s) fail(404, 'story_not_found');
  const rows = q.all(
    `SELECT u.*, v.liked, v.reaction, v.at, (SELECT opt FROM story_votes sv WHERE sv.story_id=v.story_id AND sv.user_id=v.user_id) AS vote
     FROM story_views v JOIN users u ON u.id=v.user_id
     WHERE v.story_id=? AND v.user_id<>? ORDER BY v.liked DESC, v.at DESC`,
    s.id, req.uid,
  );
  res.json({ viewers: rows.map((u) => ({ user: userMini(u), liked: !!u.liked, reaction: u.reaction, vote: u.vote, at: u.at })) });
});

r.delete('/:id', (req, res) => {
  const s = q.get('SELECT * FROM stories WHERE id=? AND user_id=?', int(req.params.id), req.uid);
  if (!s) fail(404, 'story_not_found');
  q.run('DELETE FROM stories WHERE id=?', s.id);
  res.json({ ok: true });
});

// ---------- highlights (profildagi doimiy story to'plamlari) ----------
function serializeHighlight(viewer, h) {
  const stories = q.all(
    `SELECT s.* FROM highlight_items i JOIN stories s ON s.id=i.story_id WHERE i.highlight_id=? ORDER BY s.id`, h.id,
  ).filter((s) => !s.close_friends || s.user_id === viewer
    || q.get('SELECT 1 FROM close_friends WHERE user_id=? AND friend_id=?', s.user_id, viewer));
  return {
    id: h.id,
    title: h.title,
    cover: h.cover || (stories[0] ? stories[0].url : ''),
    stories: stories.map((s) => serializeStory(viewer, s)),
  };
}
r.get('/highlights/:userId', (req, res) => {
  const oid = int(req.params.userId);
  if (!canSeeUser(req.uid, oid)) return res.json({ highlights: [] });
  const rows = q.all('SELECT * FROM highlights WHERE user_id=? ORDER BY id DESC', oid);
  res.json({ highlights: rows.map((h) => serializeHighlight(req.uid, h)).filter((h) => h.stories.length) });
});
r.post('/highlights', (req, res) => {
  const title = str(req.body.title, 30).trim() || 'Highlights';
  const ids = (Array.isArray(req.body.storyIds) ? req.body.storyIds : []).map((x) => int(x));
  const own = ids.filter((id) => q.get('SELECT 1 FROM stories WHERE id=? AND user_id=?', id, req.uid));
  if (!own.length) fail(400, 'no_stories');
  const info = q.run('INSERT INTO highlights(user_id,title,cover,created_at) VALUES(?,?,?,?)', req.uid, title, str(req.body.cover, 300), now());
  for (const id of own) q.run('INSERT OR IGNORE INTO highlight_items(highlight_id,story_id) VALUES(?,?)', info.lastInsertRowid, id);
  res.json({ highlight: serializeHighlight(req.uid, q.get('SELECT * FROM highlights WHERE id=?', info.lastInsertRowid)) });
});
r.patch('/highlights/:id', (req, res) => {
  const h = q.get('SELECT * FROM highlights WHERE id=? AND user_id=?', int(req.params.id), req.uid);
  if (!h) fail(404, 'not_found');
  if (req.body.title !== undefined) q.run('UPDATE highlights SET title=? WHERE id=?', str(req.body.title, 30), h.id);
  if (Array.isArray(req.body.storyIds)) {
    q.run('DELETE FROM highlight_items WHERE highlight_id=?', h.id);
    for (const id of req.body.storyIds.map((x) => int(x))) {
      if (q.get('SELECT 1 FROM stories WHERE id=? AND user_id=?', id, req.uid)) {
        q.run('INSERT OR IGNORE INTO highlight_items(highlight_id,story_id) VALUES(?,?)', h.id, id);
      }
    }
  }
  res.json({ highlight: serializeHighlight(req.uid, q.get('SELECT * FROM highlights WHERE id=?', h.id)) });
});
r.delete('/highlights/:id', (req, res) => {
  q.run('DELETE FROM highlights WHERE id=? AND user_id=?', int(req.params.id), req.uid);
  res.json({ ok: true });
});

module.exports = r;
