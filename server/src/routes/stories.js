'use strict';
const express = require('express');
const { q } = require('../db');
const { now, fail, auth, userMini, canSeeUser, allows, miniById, notify, int, str, extractMentions, isBlockedEither, storyMini } = require('../core');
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
       AND (s.user_id=? OR NOT EXISTS(SELECT 1 FROM story_hidden h WHERE h.owner_id=s.user_id AND h.user_id=?))
     ORDER BY s.id ASC`,
    ...(includeExpired ? [viewer, viewer, ownerId, viewer, viewer] : [viewer, viewer, ownerId, now(), viewer, viewer]), viewer, viewer,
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
        // matn ichidagi @nik — shu odam belgilanadi (ruxsat bergan bo'lsa)
        const mentions = [];
        for (const un of extractMentions(text).slice(0, 10)) {
          const u = q.get('SELECT id, username FROM users WHERE username=?', un);
          if (u && (author === undefined || u.id === author || allows(u.id, 'mention', author))) mentions.push(u.username);
        }
        out.push({
          t: 'text', text, color: color(l.color), bg: Math.abs(int(l.bg)) % 3, font: Math.abs(int(l.font)) % 4, align: Math.abs(int(l.align)) % 3,
          ...(mentions.length ? { mentions } : {}), ...pos,
        });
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

/** Story'da belgilangan foydalanuvchi nomlari (@mention stikeri va matndagi @nik) */
function mentionedIn(layers) {
  const out = new Set();
  for (const l of layers) {
    if (l.t === 'mention' && l.username) out.add(l.username);
    if (l.t === 'text' && Array.isArray(l.mentions)) for (const u of l.mentions) out.add(u);
  }
  return [...out];
}
function layersOf(s) {
  try { return s.layers ? JSON.parse(s.layers) : []; } catch { return []; }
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
  // asl story (hamkorlik yoki belgilangan story'ni o'ziga qo'shgan): asosiy story o'sha
  if (s.origin_id) {
    const o = q.get('SELECT id, user_id FROM stories WHERE id=?', s.origin_id);
    if (o) out.origin = { id: o.id, kind: s.origin_kind || 'mention', user: miniById(o.user_id) };
  }
  // hamkorlar: asl muallif va tasdiqlaganlar (story egasidan boshqalari)
  const root = s.origin_kind === 'collab' && s.origin_id ? q.get('SELECT id, user_id FROM stories WHERE id=?', s.origin_id) : s;
  if (root) {
    const ids = q.all("SELECT user_id FROM story_collabs WHERE story_id=? AND status='accepted'", root.id).map((x) => x.user_id);
    if (root.user_id !== s.user_id) ids.unshift(root.user_id);
    const collabs = ids.filter((id) => id !== s.user_id).map((id) => miniById(id)).filter(Boolean);
    if (collabs.length) out.collabs = collabs;
  }
  // meni belgilagan — "O'z story'ingizga qo'shish" tugmasi
  if (viewer && s.user_id !== viewer) {
    const me = q.get('SELECT username FROM users WHERE id=?', viewer);
    if (me && mentionedIn(layersOf(s)).includes(me.username)) out.mentionsMe = true;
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
  res.json({ user: storyMini(req.uid, oid), stories: visibleStoriesOf(req.uid, oid).map((s) => serializeStory(req.uid, s)) });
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
  let origin = null;
  let layersIn = req.body.layers;
  // meni belgilagan story'ni o'z story'mga qo'shish: asl story — asosiy (media va qatlamlar o'zgarmaydi)
  if (req.body.fromStory) {
    const o = q.get('SELECT * FROM stories WHERE id=?', int(req.body.fromStory));
    if (!o || !canSeeUser(req.uid, o.user_id) || o.expires_at < now()) fail(404, 'story_not_found');
    const me = q.get('SELECT username FROM users WHERE id=?', req.uid);
    const mentioned = mentionedIn(layersOf(o)).includes(me.username);
    const collab = q.get("SELECT 1 FROM story_collabs WHERE story_id=? AND user_id=? AND status='accepted'", o.id, req.uid);
    if (!mentioned && !collab) fail(403, 'not_mentioned');
    url = o.url;
    kind = o.kind;
    thumb = o.thumb || '';
    postId = o.post_id;
    origin = o.origin_kind === 'collab' && o.origin_id ? o.origin_id : o.id;
    if (!Array.isArray(layersIn) || !layersIn.length) layersIn = layersOf(o);
  } else if (req.body.postId) {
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
  const layers = cleanLayers(layersIn, req.uid);
  const t = now();
  const info = q.run(
    `INSERT INTO stories(user_id,url,kind,caption,close_friends,created_at,expires_at,thumb,post_id,layers,origin_id,origin_kind)
     VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`,
    req.uid, url, kind, str(req.body.caption, 300), req.body.closeFriends ? 1 : 0, t, t + DAY, thumb, postId,
    layers.length ? JSON.stringify(layers) : '', origin, origin ? 'mention' : '',
  );
  const s = q.get('SELECT * FROM stories WHERE id=?', info.lastInsertRowid);
  const preview = kind === 'video' ? thumb || url : url;
  // story'da belgilanganlarga: bildirishnoma va chatga story kartasi ("O'z story'ingizga qo'shish")
  if (!origin) {
    for (const un of mentionedIn(layers)) {
      const u = q.get('SELECT id FROM users WHERE username=?', un);
      if (!u || u.id === req.uid || !canSeeUser(u.id, req.uid) || isBlockedEither(u.id, req.uid)) continue;
      notify(u.id, req.uid, 'story_mention', { text: String(s.id) });
      if (!s.close_friends) {
        try {
          sendMessageInternal(req.uid, directConversation(req.uid, u.id).id, { kind: 'story_mention', text: '', story_id: s.id, media_url: preview });
        } catch (e) {
          if (!(e && e.status)) throw e;
        }
      }
    }
  }
  // hamkorlar: taklif kartasi chatga boradi, tasdiqlasa — story ularning story'sida ham chiqadi
  for (const un of [...new Set((Array.isArray(req.body.collabs) ? req.body.collabs : []).map((x) => String(x).toLowerCase().slice(0, 40)))].slice(0, 5)) {
    const u = q.get('SELECT id FROM users WHERE username=?', un);
    if (!u || u.id === req.uid || isBlockedEither(u.id, req.uid) || !allows(u.id, 'mention', req.uid)) continue;
    q.run("INSERT OR IGNORE INTO story_collabs(story_id,user_id,status,created_at) VALUES(?,?,'pending',?)", s.id, u.id, t);
    try {
      sendMessageInternal(req.uid, directConversation(req.uid, u.id).id, {
        kind: 'story_collab', text: '', story_id: s.id, media_url: preview, meta: JSON.stringify({ uid: u.id }),
      });
    } catch (e) {
      if (!(e && e.status)) throw e;
    }
    notify(u.id, req.uid, 'story_collab', { text: String(s.id) });
  }
  res.json({ story: serializeStory(req.uid, s) });
});

// Hamkorlik taklifiga javob: qabul qilsa — story uning story'sida ham chiqadi (asl story bilan bog'liq)
r.post('/:id/collab/:action(accept|decline)', (req, res) => {
  const s = q.get('SELECT * FROM stories WHERE id=?', int(req.params.id));
  const row = s && q.get('SELECT * FROM story_collabs WHERE story_id=? AND user_id=?', s.id, req.uid);
  if (!s || !row) fail(404, 'invite_not_found');
  let story = null;
  if (req.params.action === 'accept') {
    if (s.expires_at < now()) fail(410, 'story_expired');
    if (row.status !== 'accepted') {
      q.run("UPDATE story_collabs SET status='accepted' WHERE story_id=? AND user_id=?", s.id, req.uid);
      const info = q.run(
        `INSERT INTO stories(user_id,url,kind,caption,close_friends,created_at,expires_at,thumb,post_id,layers,origin_id,origin_kind)
         VALUES(?,?,?,?,0,?,?,?,?,?,?,'collab')`,
        req.uid, s.url, s.kind, s.caption, now(), s.expires_at, s.thumb || '', s.post_id, s.layers || '', s.id,
      );
      story = serializeStory(req.uid, q.get('SELECT * FROM stories WHERE id=?', info.lastInsertRowid));
      notify(s.user_id, req.uid, 'collab_accept', { text: String(s.id) });
    }
  } else {
    q.run("UPDATE story_collabs SET status='declined' WHERE story_id=? AND user_id=?", s.id, req.uid);
  }
  const { serializeMessage } = require('./dm');
  const { push } = require('../core');
  for (const m of q.all("SELECT * FROM messages WHERE kind='story_collab' AND story_id=? AND deleted=0", s.id)) {
    for (const mem of q.all('SELECT user_id FROM conv_members WHERE conv_id=?', m.conv_id)) {
      push(mem.user_id, 'message_update', { message: serializeMessage(mem.user_id, m) });
    }
  }
  res.json({ ok: true, story });
});

function loadStory(viewer, id) {
  const s = q.get('SELECT * FROM stories WHERE id=?', int(id));
  if (!s) fail(404, 'story_not_found');
  if (s.user_id !== viewer) {
    if (!canSeeUser(viewer, s.user_id) || s.expires_at < now()) fail(404, 'story_not_found');
    if (s.close_friends && !q.get('SELECT 1 FROM close_friends WHERE user_id=? AND friend_id=?', s.user_id, viewer)) {
      fail(404, 'story_not_found');
    }
    if (q.get('SELECT 1 FROM story_hidden WHERE owner_id=? AND user_id=?', s.user_id, viewer)) fail(404, 'story_not_found');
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
    `SELECT u.*, v.liked, v.reaction, v.at, (SELECT opt FROM story_votes sv WHERE sv.story_id=v.story_id AND sv.user_id=v.user_id) AS vote,
            EXISTS(SELECT 1 FROM story_hidden h WHERE h.owner_id=? AND h.user_id=u.id) AS hidden,
            EXISTS(SELECT 1 FROM follows f WHERE f.follower_id=u.id AND f.followee_id=? AND f.status='accepted') AS follower
     FROM story_views v JOIN users u ON u.id=v.user_id
     WHERE v.story_id=? AND v.user_id<>? ORDER BY v.liked DESC, v.at DESC`,
    req.uid, req.uid, s.id, req.uid,
  );
  res.json({
    viewers: rows.map((u) => ({
      user: userMini(u), liked: !!u.liked, reaction: u.reaction, vote: u.vote, at: u.at, hidden: !!u.hidden, follower: !!u.follower,
    })),
  });
});

// Story'ni shu odamdan yashirish / qayta ko'rsatish (hamma storylarim uchun)
r.post('/hidden/:userId', (req, res) => {
  const id = int(req.params.userId);
  if (id === req.uid || !q.get('SELECT 1 FROM users WHERE id=?', id)) fail(404, 'user_not_found');
  q.run('INSERT OR IGNORE INTO story_hidden(owner_id,user_id,created_at) VALUES(?,?,?)', req.uid, id, now());
  res.json({ ok: true });
});
r.delete('/hidden/:userId', (req, res) => {
  q.run('DELETE FROM story_hidden WHERE owner_id=? AND user_id=?', req.uid, int(req.params.userId));
  res.json({ ok: true });
});

r.delete('/:id', (req, res) => {
  const s = q.get('SELECT * FROM stories WHERE id=? AND user_id=?', int(req.params.id), req.uid);
  if (!s) fail(404, 'story_not_found');
  q.run('DELETE FROM stories WHERE id=?', s.id);
  // hamkorlarga qo'shilgan nusxalar ham o'chadi
  q.run("DELETE FROM stories WHERE origin_id=? AND origin_kind='collab'", s.id);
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
