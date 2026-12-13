'use strict';
// 24 soatlik zametkalar: chatlar tepasida va profil rasmi ustida pufakcha.
// Kimga ko'rinadi: o'zaro obunachilar (bir-biriga obuna) yoki faqat yaqin do'stlar.
const express = require('express');
const { q } = require('../db');
const { now, fail, auth, int, str, storyMini, isBlockedEither, notify, unnotify } = require('../core');
const { sendMessageInternal, directConversation } = require('./dm');

const r = express.Router();
r.use(auth);

const DAY = 24 * 3600 * 1000;
const COLOR_RE = /^#[0-9a-fA-F]{6}$/;

function canSeeNote(viewer, n) {
  if (n.user_id === viewer) return true;
  if (isBlockedEither(viewer, n.user_id)) return false;
  if (n.audience === 'close') {
    return !!q.get('SELECT 1 FROM close_friends WHERE user_id=? AND friend_id=?', n.user_id, viewer);
  }
  return !!q.get(
    `SELECT 1 FROM follows a JOIN follows b ON b.follower_id=a.followee_id AND b.followee_id=a.follower_id
     WHERE a.follower_id=? AND a.followee_id=? AND a.status='accepted' AND b.status='accepted'`,
    viewer, n.user_id,
  );
}

function serializeNote(viewer, n) {
  const own = n.user_id === viewer;
  return {
    user: storyMini(viewer, n.user_id),
    text: n.text,
    color: n.color,
    emoji: n.emoji,
    gif: n.gif_url ? { url: n.gif_url, w: n.gif_w, h: n.gif_h } : null,
    location: n.location,
    liked: !own && !!q.get('SELECT 1 FROM note_likes WHERE owner_id=? AND user_id=?', n.user_id, viewer),
    ...(own
      ? { audience: n.audience, likeCount: q.get('SELECT COUNT(*) AS c FROM note_likes WHERE owner_id=?', n.user_id).c }
      : {}),
    createdAt: n.created_at,
    expiresAt: n.expires_at,
  };
}

/** Ko'rinadigan faol zametka yoki null (profil uchun) */
function noteOf(viewer, uid) {
  const n = q.get('SELECT * FROM notes WHERE user_id=? AND expires_at>?', uid, now());
  return n && canSeeNote(viewer, n) ? serializeNote(viewer, n) : null;
}

function activeNote(uid) {
  const n = q.get('SELECT * FROM notes WHERE user_id=? AND expires_at>?', int(uid), now());
  if (!n) fail(404, 'note_not_found');
  return n;
}

// Mening zametkam va o'zaro obunachilarim zametkalari (yangilari oldinda)
r.get('/', (req, res) => {
  const t = now();
  const mine = q.get('SELECT * FROM notes WHERE user_id=? AND expires_at>?', req.uid, t);
  const rows = q.all(
    `SELECT n.* FROM notes n WHERE n.expires_at>? AND n.user_id<>? AND n.user_id IN
       (SELECT a.followee_id FROM follows a JOIN follows b ON b.follower_id=a.followee_id AND b.followee_id=a.follower_id
        WHERE a.follower_id=? AND a.status='accepted' AND b.status='accepted')
     ORDER BY n.created_at DESC LIMIT 60`,
    t, req.uid, req.uid,
  ).filter((n) => canSeeNote(req.uid, n));
  res.json({ mine: mine ? serializeNote(req.uid, mine) : null, notes: rows.map((n) => serializeNote(req.uid, n)) });
});

r.get('/user/:id', (req, res) => {
  res.json({ note: noteOf(req.uid, int(req.params.id)) });
});

// Yangi zametka (eskisi almashtiriladi, yoqtirishlar nolga tushadi)
r.post('/', (req, res) => {
  const b = req.body || {};
  const text = str(b.text, 60).replace(/\s+/g, ' ').trim();
  const g = b.gif && typeof b.gif === 'object' ? b.gif : null;
  const gifUrl = g && typeof g.url === 'string' && /^(\/media\/|https:\/\/)/.test(g.url) ? g.url.slice(0, 500) : '';
  if (!text && !gifUrl) fail(400, 'empty');
  const t = now();
  q.run('DELETE FROM note_likes WHERE owner_id=?', req.uid);
  q.run(
    `INSERT INTO notes(user_id,text,color,emoji,gif_url,gif_w,gif_h,location,audience,created_at,expires_at)
     VALUES(?,?,?,?,?,?,?,?,?,?,?)
     ON CONFLICT(user_id) DO UPDATE SET text=excluded.text, color=excluded.color, emoji=excluded.emoji, gif_url=excluded.gif_url,
       gif_w=excluded.gif_w, gif_h=excluded.gif_h, location=excluded.location, audience=excluded.audience,
       created_at=excluded.created_at, expires_at=excluded.expires_at`,
    req.uid, text, typeof b.color === 'string' && COLOR_RE.test(b.color) ? b.color : '', str(b.emoji, 16),
    gifUrl, gifUrl ? Math.max(0, int(g.w)) : 0, gifUrl ? Math.max(0, int(g.h)) : 0, str(b.location, 80).trim(),
    b.audience === 'close' ? 'close' : 'mutual', t, t + DAY,
  );
  res.json({ note: serializeNote(req.uid, q.get('SELECT * FROM notes WHERE user_id=?', req.uid)) });
});

r.delete('/', (req, res) => {
  q.run('DELETE FROM notes WHERE user_id=?', req.uid);
  q.run('DELETE FROM note_likes WHERE owner_id=?', req.uid);
  res.json({ ok: true });
});

r.post('/:userId/like', (req, res) => {
  const n = activeNote(req.params.userId);
  if (n.user_id === req.uid || !canSeeNote(req.uid, n)) fail(404, 'note_not_found');
  q.run('INSERT OR IGNORE INTO note_likes(owner_id,user_id,created_at) VALUES(?,?,?)', n.user_id, req.uid, now());
  notify(n.user_id, req.uid, 'note_like', { text: n.text.slice(0, 60) });
  res.json({ note: serializeNote(req.uid, n) });
});
r.delete('/:userId/like', (req, res) => {
  const n = activeNote(req.params.userId);
  q.run('DELETE FROM note_likes WHERE owner_id=? AND user_id=?', n.user_id, req.uid);
  unnotify(n.user_id, req.uid, 'note_like');
  res.json({ note: serializeNote(req.uid, n) });
});

// Zametkaga javob — chatga boradi ("Zametkangizga javob berdi")
r.post('/:userId/reply', (req, res) => {
  const n = activeNote(req.params.userId);
  if (n.user_id === req.uid || !canSeeNote(req.uid, n)) fail(404, 'note_not_found');
  const text = str(req.body.text, 1000).trim();
  if (!text) fail(400, 'empty');
  const conv = directConversation(req.uid, n.user_id);
  const msg = sendMessageInternal(req.uid, conv.id, {
    kind: 'note_reply',
    text,
    media_url: n.gif_url && n.gif_url.startsWith('/media/') ? n.gif_url : '',
    meta: JSON.stringify({ note: n.text, emoji: n.emoji, color: n.color, gif: n.gif_url }),
  });
  res.json({ ok: true, conversationId: conv.id, message: msg });
});

module.exports = r;
module.exports.noteOf = noteOf;
