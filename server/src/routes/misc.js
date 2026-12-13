'use strict';
// Bildirishnomalar, qidiruv, media yuklash, shikoyatlar
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const express = require('express');
const { q, MEDIA_DIR } = require('../db');
const { uploadMedia } = require('../storage');
const pushes = require('../push');
const { now, fail, auth, userMini, storyMini, followStatus, serializeNotification, int, str } = require('../core');

const r = express.Router();

/** Media yuklash uchun: oddiy foydalanuvchi yoki admin tokeni */
function authOrAdmin(req, res, next) {
  const h = req.headers.authorization || '';
  const token = h.startsWith('Bearer ') ? h.slice(7) : '';
  if (token.startsWith('adm_') && q.get('SELECT 1 FROM admin_sessions WHERE token=?', token)) return next();
  return auth(req, res, next);
}

// ---------- media yuklash ----------
// Fayl so'rov tanasida xom holda yuboriladi; turi Content-Type sarlavhasidan olinadi.
const TYPES = {
  'image/jpeg': ['jpg', 'image'],
  'image/png': ['png', 'image'],
  'image/webp': ['webp', 'image'],
  'image/gif': ['gif', 'image'],
  'image/heic': ['heic', 'image'],
  'video/mp4': ['mp4', 'video'],
  'video/quicktime': ['mov', 'video'],
  'video/webm': ['webm', 'video'],
  'audio/mp4': ['m4a', 'audio'],
  'audio/aac': ['aac', 'audio'],
  'audio/mpeg': ['mp3', 'audio'],
  'audio/ogg': ['ogg', 'audio'],
  'audio/webm': ['weba', 'audio'],
  // chatda yuboriladigan hujjatlar (doim yuklab olish sifatida beriladi, brauzerda ochilmaydi)
  'application/pdf': ['pdf', 'file'],
  'application/zip': ['zip', 'file'],
  'application/x-zip-compressed': ['zip', 'file'],
  'application/vnd.rar': ['rar', 'file'],
  'application/x-rar-compressed': ['rar', 'file'],
  'application/x-7z-compressed': ['7z', 'file'],
  'application/msword': ['doc', 'file'],
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document': ['docx', 'file'],
  'application/vnd.ms-excel': ['xls', 'file'],
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet': ['xlsx', 'file'],
  'application/vnd.ms-powerpoint': ['ppt', 'file'],
  'application/vnd.openxmlformats-officedocument.presentationml.presentation': ['pptx', 'file'],
  'text/plain': ['txt', 'file'],
  'text/csv': ['csv', 'file'],
  'application/vnd.android.package-archive': ['apk', 'file'],
  'application/octet-stream': ['bin', 'file'],
};
/** Hujjat kengaytmalari: /media dan "attachment" sifatida beriladi */
const FILE_EXTS = new Set(Object.values(TYPES).filter((t) => t[1] === 'file').map((t) => t[0]));
r.FILE_EXTS = FILE_EXTS;
const MAX_MB = int(process.env.MAX_UPLOAD_MB, 500);
/**
 * Fayl yuklash: asl holida (sifati o'zgarmasdan). Xotiraga to'liq o'qilmaydi — to'g'ridan-to'g'ri
 * diskka oqim bilan yoziladi, shuning uchun katta (4K) videolar ham server xotirasini to'ldirmaydi.
 */
r.post('/media', authOrAdmin, (req, res) => {
  const ct = String(req.headers['content-type'] || '').split(';')[0].trim().toLowerCase();
  const t = TYPES[ct];
  if (!t) fail(415, 'unsupported_media');
  const max = MAX_MB * 1024 * 1024;
  if (Number(req.headers['content-length'] || 0) > max) fail(413, 'too_large');
  const name = `${Date.now().toString(36)}${crypto.randomBytes(8).toString('hex')}.${t[0]}`;
  const dest = path.join(MEDIA_DIR, name);
  const tmp = `${dest}.part`;
  const out = fs.createWriteStream(tmp);
  let size = 0;
  let done = false;
  const stop = (status, error) => {
    if (done) return;
    done = true;
    req.unpipe(out);
    out.destroy();
    fs.rm(tmp, { force: true }, () => {});
    req.resume();
    if (!res.headersSent) res.status(status).json({ error });
  };
  req.on('data', (chunk) => {
    size += chunk.length;
    if (size > max) stop(413, 'too_large');
  });
  req.on('aborted', () => stop(400, 'aborted'));
  out.on('error', () => stop(500, 'write_failed'));
  out.on('finish', () => {
    if (done) return;
    done = true;
    if (!size) {
      fs.rm(tmp, { force: true }, () => {});
      return res.status(400).json({ error: 'empty' });
    }
    fs.renameSync(tmp, dest);
    // bulutli zaxira sozlangan bo'lsa — fayl u yerga ham yozilgach javob beramiz
    uploadMedia(name, dest).then(() => res.json({ url: `/media/${name}`, kind: t[1], size }));
  });
  req.pipe(out);
});

r.use(auth);

// ---------- push (FCM) tokenlari ----------
// Telefon o'z tokenini yuboradi; javobda server push yubora oladimi (FCM sozlanganmi) — shu ko'rsatiladi
r.post('/push/token', (req, res) => {
  const token = str(req.body.token, 4096).trim();
  if (!token) fail(400, 'empty');
  const native = req.body.native === true ? 1 : int(req.body.native, 0);
  pushes.registerToken(req.uid, req.token, token, str(req.body.lang, 5), native);
  res.json({ ok: true, enabled: pushes.enabled() });
});
// faqat shu akkaunt uchun to'xtatiladi — telefondagi boshqa akkauntlarga push kelaveradi
r.post('/push/unregister', (req, res) => {
  const token = str(req.body.token, 4096).trim();
  if (token) pushes.removeToken(token, req.uid);
  res.json({ ok: true });
});

// ---------- bildirishnomalar ----------
r.get('/notifications', (req, res) => {
  const rows = q.all(
    `SELECT * FROM notifications WHERE user_id=? AND type<>'follow_request' ORDER BY id DESC LIMIT 200`, req.uid,
  );
  const requests = q.get("SELECT COUNT(*) AS c FROM follows WHERE followee_id=? AND status='pending'", req.uid).c;
  res.json({ notifications: rows.map((n) => serializeNotification(req.uid, n)), requestCount: requests });
});
r.get('/notifications/unread', (req, res) => {
  const c = q.get('SELECT COUNT(*) AS c FROM notifications WHERE user_id=? AND read=0', req.uid).c;
  res.json({ count: c });
});
r.post('/notifications/read', (req, res) => {
  q.run('UPDATE notifications SET read=1 WHERE user_id=?', req.uid);
  res.json({ ok: true });
});

// ---------- qidiruv ----------
r.get('/search', (req, res) => {
  const raw = String(req.query.q || '').trim();
  if (!raw) return res.json({ users: [], tags: [] });
  const term = raw.replace(/^[@#]/, '').toLowerCase();
  const like = `%${term}%`;
  const users = raw.startsWith('#') ? [] : q.all(
    `SELECT u.*, (SELECT COUNT(*) FROM follows WHERE followee_id=u.id AND status='accepted') AS fc FROM users u
     WHERE (LOWER(u.username) LIKE ? OR LOWER(u.name) LIKE ?)
       AND u.id NOT IN (SELECT blocker_id FROM blocks WHERE blocked_id=?)
     ORDER BY (LOWER(u.username)=?) DESC, (LOWER(u.username) LIKE ?) DESC, fc DESC LIMIT 30`,
    like, like, req.uid, term, `${term}%`,
  ).map((u) => ({ ...storyMini(req.uid, u), followStatus: u.id === req.uid ? 'self' : followStatus(req.uid, u.id), followerCount: u.fc }));
  const tags = raw.startsWith('@') ? [] : q.all(
    'SELECT tag, COUNT(*) AS count FROM post_tags WHERE tag LIKE ? GROUP BY tag ORDER BY count DESC LIMIT 20', `${term}%`,
  );
  res.json({ users, tags });
});

// ---------- shikoyat ----------
r.post('/report', (req, res) => {
  const type = ['post', 'comment', 'user', 'story', 'message', 'gif'].includes(req.body.type) ? req.body.type : null;
  if (!type) fail(400, 'bad_type');
  const info = q.run('INSERT INTO reports(user_id,target_type,target_id,reason,created_at) VALUES(?,?,?,?,?)',
    req.uid, type, int(req.body.id), str(req.body.reason, 300), now());
  if (type === 'gif') require('./gifs').reported(int(req.body.id));
  // xodimlarga (@mrgram) — yangi shikoyat
  const pushes = require('../push');
  const me = q.get('SELECT username FROM users WHERE id=?', req.uid);
  for (const sid of require('../staff').staffUserIds()) {
    if (sid === req.uid) continue;
    pushes.sendToUser(sid, (lang) => ({ title: 'mrgram', body: `${me.username}: ${pushes.tr(lang, 'n_report_new')}` }), {
      payload: 'staff:reports',
      tag: `report${info.lastInsertRowid}`,
    });
  }
  res.json({ ok: true });
});

module.exports = r;
