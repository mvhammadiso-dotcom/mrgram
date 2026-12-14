'use strict';
// Support: foydalanuvchi shikoyatlari va ularga xodimlar (admin, @mrgram) javobi.
// Foydalanuvchida Xabarlar tepasida "Support" ko'rinadi: shikoyati va javoblar.
// Ko'rinish qoidasi: o'qilmagan javob bo'lsa — ko'rinadi; aks holda hal qilinmagan shikoyat
// oxirgi harakatdan 1 soat o'tguncha ko'rinadi. Xodimlarda hammasi qoladi.
const express = require('express');
const { q } = require('../db');
const { now, fail, auth, int, str, push, userMini, userById } = require('../core');
const staff = require('../staff');
const pushes = require('../push');

const r = express.Router();
const HOUR = 3600 * 1000;

function replies(reportId) {
  return q.all('SELECT * FROM support_replies WHERE report_id=? ORDER BY id', reportId).map((x) => ({
    id: x.id,
    text: x.text,
    createdAt: x.created_at,
  }));
}

/** Shikoyat qilingan narsa haqida qisqa ma'lumot */
function target(type, id) {
  const out = { type, id, user: null, text: '', media: '' };
  if (type === 'user') out.user = userMini(userById(id));
  else if (type === 'post') {
    const p = q.get('SELECT user_id, caption FROM posts WHERE id=?', id);
    if (p) {
      out.user = userMini(userById(p.user_id));
      out.text = p.caption.slice(0, 200);
      const m = q.get('SELECT url, kind, thumb FROM post_media WHERE post_id=? ORDER BY idx LIMIT 1', id);
      out.media = m ? (m.kind === 'video' ? m.thumb || '' : m.url) : '';
    }
  } else if (type === 'comment') {
    const c = q.get('SELECT user_id, text FROM comments WHERE id=?', id);
    if (c) {
      out.user = userMini(userById(c.user_id));
      out.text = c.text.slice(0, 200);
    }
  } else if (type === 'story') {
    const s = q.get('SELECT user_id, url, kind, thumb FROM stories WHERE id=?', id);
    if (s) {
      out.user = userMini(userById(s.user_id));
      out.media = s.kind === 'video' ? s.thumb || '' : s.url;
    }
  } else if (type === 'message') {
    const m = q.get('SELECT user_id, text FROM messages WHERE id=?', id);
    if (m) {
      out.user = userMini(userById(m.user_id));
      out.text = m.text.slice(0, 200);
    }
  } else if (type === 'gif') {
    const g = q.get('SELECT user_id, url FROM gifs WHERE id=?', id);
    if (g) {
      out.user = g.user_id ? userMini(userById(g.user_id)) : null;
      out.media = g.url;
    }
  }
  return out;
}

const ticket = (x, forStaff) => ({
  id: x.id,
  reason: x.reason,
  resolved: !!x.resolved,
  createdAt: x.created_at,
  lastReplyAt: x.last_reply_at,
  unread: x.last_reply_at > x.user_read_at,
  target: target(x.target_type, x.target_id),
  replies: replies(x.id),
  ...(forStaff ? { reporter: userMini(userById(x.user_id)) } : {}),
});

const SELECT = `SELECT r.*, IFNULL(s.resolved,0) AS resolved FROM reports r LEFT JOIN report_status s ON s.report_id=r.id`;

/** Foydalanuvchiga hozir ko'rinadigan shikoyatlar */
function visibleFor(uid) {
  const t = now();
  return q
    .all(`${SELECT} WHERE r.user_id=? ORDER BY r.id DESC LIMIT 50`, uid)
    .filter((x) => x.last_reply_at > x.user_read_at || (!x.resolved && t - Math.max(x.created_at, x.last_reply_at) < HOUR));
}

// ---------- xodimlar ---------- (foydalanuvchi yo'llaridan oldin: "auth" ularni to'xtatmasin)
const OPEN = 'SELECT COUNT(*) AS c FROM reports r LEFT JOIN report_status s ON s.report_id=r.id WHERE IFNULL(s.resolved,0)=0';
r.get('/staff/summary', staff.staffAuth, (_req, res) => {
  res.json({
    verify: q.get("SELECT COUNT(*) AS c FROM verify_requests WHERE status='pending'").c,
    reports: q.get(`${OPEN} AND r.target_type<>'support'`).c,
    support: q.get(`${OPEN} AND r.target_type='support'`).c,
  });
});

/** kind=support — Supportga yozilgan xabarlar; kind=reports — shikoyatlar; berilmasa — hammasi */
r.get('/staff', staff.staffAuth, (req, res) => {
  const open = req.query.status !== 'resolved';
  const kind = req.query.kind === 'support' ? " AND r.target_type='support'" : req.query.kind === 'reports' ? " AND r.target_type<>'support'" : '';
  const rows = q.all(`${SELECT} WHERE IFNULL(s.resolved,0)=?${kind} ORDER BY r.id ${open ? 'ASC' : 'DESC'} LIMIT 200`, open ? 0 : 1);
  res.json({ tickets: rows.map((x) => ticket(x, true)) });
});

function loadTicket(id) {
  const x = q.get(`${SELECT} WHERE r.id=?`, int(id));
  if (!x) fail(404, 'not_found');
  return x;
}

function resolve(id) {
  q.run('INSERT INTO report_status(report_id,resolved) VALUES(?,1) ON CONFLICT(report_id) DO UPDATE SET resolved=1', id);
}

r.post('/staff/:id/reply', staff.staffAuth, (req, res) => {
  const x = loadTicket(req.params.id);
  const text = str(req.body && req.body.text, 2000).trim();
  if (!text) fail(400, 'empty');
  const t = now();
  q.run('INSERT INTO support_replies(report_id,staff_id,text,created_at) VALUES(?,?,?,?)', x.id, req.staff.uid || 0, text, t);
  q.run('UPDATE reports SET last_reply_at=? WHERE id=?', t, x.id);
  if (req.body.resolve) resolve(x.id);
  // foydalanuvchiga: bildirishnoma va Xabarlar'dagi Support yangilanadi
  staff.systemNotify(x.user_id, 'support_reply', text);
  push(x.user_id, 'support', { ticketId: x.id });
  res.json({ ticket: ticket(loadTicket(x.id), true) });
});

r.post('/staff/:id/resolve', staff.staffAuth, (req, res) => {
  const x = loadTicket(req.params.id);
  resolve(x.id);
  push(x.user_id, 'support', { ticketId: x.id });
  res.json({ ticket: ticket(loadTicket(x.id), true) });
});

// ---------- foydalanuvchi ----------
/** Supportga yozish: sozlamalardan yoki telefonni silkitganda. Xodimlar (admin, @mrgram) javob beradi */
r.post('/', auth, (req, res) => {
  const text = str(req.body && req.body.text, 2000).trim();
  if (!text) fail(400, 'empty');
  // spam bo'lmasin: soatiga 10 tagacha
  const recent = q.get("SELECT COUNT(*) AS c FROM reports WHERE user_id=? AND target_type='support' AND created_at>?", req.uid, now() - HOUR).c;
  if (recent >= 10) fail(429, 'too_many_requests');
  const info = q.run("INSERT INTO reports(user_id,target_type,target_id,reason,created_at) VALUES(?,'support',0,?,?)", req.uid, text, now());
  const me = q.get('SELECT username FROM users WHERE id=?', req.uid);
  for (const sid of staff.staffUserIds()) {
    if (sid === req.uid) continue;
    pushes.sendToUser(sid, () => ({ title: 'mrgram Support', body: `${me.username}: ${text.slice(0, 120)}` }), {
      payload: 'staff:support',
      tag: `support${info.lastInsertRowid}`,
    });
    push(sid, 'support_staff', { ticketId: info.lastInsertRowid });
  }
  res.json({ ticket: ticket(loadTicket(info.lastInsertRowid), false) });
});

r.get('/', auth, (req, res) => {
  const list = visibleFor(req.uid);
  res.json({ tickets: list.map((x) => ticket(x, false)), unread: list.filter((x) => x.last_reply_at > x.user_read_at).length });
});

/** Support oynasi ochildi — javoblar o'qildi (hal qilinganlari endi yo'qoladi) */
r.post('/read', auth, (req, res) => {
  q.run('UPDATE reports SET user_read_at=? WHERE user_id=? AND last_reply_at>user_read_at', now(), req.uid);
  res.json({ ok: true });
});

module.exports = r;
