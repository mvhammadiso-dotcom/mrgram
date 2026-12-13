'use strict';
// Tasdiqlash nishoni arizalari: hujjat (ID karta / pasport / haydovchilik guvohnomasi) rasmlari va yuz videosi.
// Hujjatlar ommaga ochiq /media'da emas — alohida papkada, faqat egasi va xodimlar ko'radi;
// ariza ko'rib chiqilgach o'chirib tashlanadi.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const express = require('express');
const { q } = require('../db');
const { PRIVATE_DIR } = require('../config');
const { now, fail, auth, int, str, userMini, userById } = require('../core');
const { storage } = require('../storage');
const staff = require('../staff');
const pushes = require('../push');

const r = express.Router();

const TYPES = {
  'image/jpeg': ['jpg', 'image'],
  'image/png': ['png', 'image'],
  'image/webp': ['webp', 'image'],
  'image/heic': ['heic', 'image'],
  'video/mp4': ['mp4', 'video'],
  'video/quicktime': ['mov', 'video'],
  'video/webm': ['webm', 'video'],
};
const DOCS = ['id_card', 'passport', 'license'];
const SAFE = /^[a-z0-9]{16,64}\.[a-z0-9]{2,5}$/;
const MAX = 120 * 1024 * 1024;

const privKey = (name) => `private/${name}`;

/** Fayl yuklash (xom tana): faqat o'zi uchun, ommaga ko'rinmaydi */
r.post('/upload', auth, (req, res) => {
  const ct = String(req.headers['content-type'] || '').split(';')[0].trim().toLowerCase();
  const t = TYPES[ct];
  if (!t) fail(415, 'unsupported_media');
  if (Number(req.headers['content-length'] || 0) > MAX) fail(413, 'too_large');
  const name = `${Date.now().toString(36)}${crypto.randomBytes(10).toString('hex')}.${t[0]}`;
  const dest = path.join(PRIVATE_DIR, name);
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
  req.on('data', (c) => {
    size += c.length;
    if (size > MAX) stop(413, 'too_large');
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
    q.run('INSERT INTO private_files(name,user_id,kind,created_at) VALUES(?,?,?,?)', name, req.uid, t[1], now());
    const reply = () => res.json({ file: name, kind: t[1] });
    // bulut sozlangan bo'lsa — u yerga ham (Render qayta ishga tushganda yo'qolmasin)
    if (!storage.enabled) return reply();
    storage.putFile(privKey(name), dest).then(reply, (e) => {
      console.error('hujjat zaxira xatosi:', e.message);
      reply();
    });
  });
  req.pipe(out);
});

/** Faylni ko'rish: faqat egasi yoki xodim */
r.get('/file/:name', async (req, res, next) => {
  try {
    const name = String(req.params.name);
    if (!SAFE.test(name)) fail(404, 'not_found');
    const v = staff.viewerOf(req);
    if (!v) fail(401, 'unauthorized');
    const row = q.get('SELECT * FROM private_files WHERE name=?', name);
    if (!row || (!v.staff && row.user_id !== v.uid)) fail(404, 'not_found');
    const file = path.join(PRIVATE_DIR, name);
    if (!fs.existsSync(file) && !(storage.enabled && (await storage.getToFile(privKey(name), file)))) fail(404, 'not_found');
    res.set('Cache-Control', 'private, no-store');
    res.sendFile(file);
  } catch (e) {
    next(e);
  }
});

function removeFiles(...names) {
  for (const n of names.filter(Boolean)) {
    q.run('DELETE FROM private_files WHERE name=?', n);
    fs.rm(path.join(PRIVATE_DIR, n), { force: true }, () => {});
    if (storage.enabled) storage.del(privKey(n)).catch((e) => console.error('hujjat o\'chirish xatosi:', e.message));
  }
}

const serialize = (x, full) => ({
  id: x.id,
  status: x.status,
  docType: x.doc_type,
  note: x.note,
  createdAt: x.created_at,
  reviewedAt: x.reviewed_at,
  ...(full
    ? {
        user: userMini(userById(x.user_id)),
        firstName: x.first_name,
        lastName: x.last_name,
        patronymic: x.patronymic,
        birthDate: x.birth_date,
        front: x.front,
        back: x.back,
        video: x.video,
        check: x.doc_check ? JSON.parse(x.doc_check) : null,
      }
    : {}),
});

function validDate(v) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(v || ''));
  if (!m) return false;
  const d = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
  return d.getUTCFullYear() === +m[1] && d.getUTCMonth() === +m[2] - 1 && d.getUTCDate() === +m[3] && +m[1] >= 1900 && d.getTime() < Date.now();
}

// ---------- foydalanuvchi ----------
r.get('/', auth, (req, res) => {
  const u = q.get('SELECT verified FROM users WHERE id=?', req.uid);
  const last = q.get('SELECT * FROM verify_requests WHERE user_id=? ORDER BY id DESC LIMIT 1', req.uid);
  res.json({ verified: !!u.verified, request: last ? serialize(last, false) : null });
});

r.post('/', auth, (req, res) => {
  const b = req.body || {};
  if (q.get('SELECT verified FROM users WHERE id=?', req.uid).verified) fail(400, 'already_verified');
  if (q.get("SELECT 1 FROM verify_requests WHERE user_id=? AND status='pending'", req.uid)) fail(409, 'verify_pending');
  const docType = DOCS.includes(b.docType) ? b.docType : null;
  if (!docType) fail(400, 'bad_doc_type');
  const first = str(b.firstName, 60).trim();
  const last = str(b.lastName, 60).trim();
  if (!first || !last) fail(400, 'name_required');
  if (!validDate(b.birthDate)) fail(400, 'bad_birthday');
  const own = (name, kind) => {
    const row = name && q.get('SELECT * FROM private_files WHERE name=? AND user_id=?', String(name), req.uid);
    return row && row.kind === kind ? row.name : null;
  };
  const front = own(b.front, 'image');
  const back = b.back ? own(b.back, 'image') : '';
  const video = own(b.video, 'video');
  if (!front || back === null || (!back && docType !== 'passport')) fail(400, 'doc_photos_required');
  if (!video) fail(400, 'face_video_required');
  // ilovadagi avtomatik tekshiruv natijasi (hujjatdagi matn bilan ism/sana mos keldimi) — xodimga yordam
  let check = '';
  if (b.check && typeof b.check === 'object') {
    const c = b.check;
    check = JSON.stringify({
      name: !!c.name,
      surname: !!c.surname,
      birthDate: !!c.birthDate,
      face: !!c.face,
      turns: Math.max(0, Math.min(9, int(c.turns, 0))),
    });
  }
  const info = q.run(
    `INSERT INTO verify_requests(user_id,doc_type,first_name,last_name,patronymic,birth_date,front,back,video,doc_check,created_at)
     VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
    req.uid, docType, first, last, str(b.patronymic, 60).trim(), b.birthDate, front, back, video, check, now(),
  );
  staff.systemNotify(req.uid, 'verify_sent');
  // xodimlarga (@mrgram) — yangi ariza
  const me = q.get('SELECT id, username, avatar FROM users WHERE id=?', req.uid);
  for (const sid of staff.staffUserIds()) {
    if (sid === req.uid) continue;
    pushes.sendToUser(sid, (lang) => ({ title: 'mrgram', body: `${me.username}: ${pushes.tr(lang, 'n_verify_new')}` }), {
      payload: 'staff:verify',
      tag: `verify${info.lastInsertRowid}`,
      extra: { avatar: '', sender: me.username },
    });
  }
  res.json({ request: serialize(q.get('SELECT * FROM verify_requests WHERE id=?', info.lastInsertRowid), false) });
});

// ---------- xodimlar ----------
r.get('/requests', staff.staffAuth, (req, res) => {
  const status = ['pending', 'approved', 'rejected'].includes(req.query.status) ? req.query.status : 'pending';
  const rows = q.all('SELECT * FROM verify_requests WHERE status=? ORDER BY id ' + (status === 'pending' ? 'ASC' : 'DESC') + ' LIMIT 200', status);
  res.json({ requests: rows.map((x) => serialize(x, true)) });
});

function decide(req, status) {
  const x = q.get('SELECT * FROM verify_requests WHERE id=?', int(req.params.id));
  if (!x) fail(404, 'not_found');
  if (x.status !== 'pending') fail(409, 'already_reviewed');
  const reviewer = req.staff.admin ? 'admin' : q.get('SELECT username FROM users WHERE id=?', req.staff.uid).username;
  const note = str(req.body && req.body.note, 300).trim();
  q.run('UPDATE verify_requests SET status=?, note=?, reviewer=?, reviewed_at=? WHERE id=?', status, note, reviewer, now(), x.id);
  if (status === 'approved') q.run('UPDATE users SET verified=1 WHERE id=?', x.user_id);
  // hujjat rasmlari va video endi kerak emas — o'chiriladi
  removeFiles(x.front, x.back, x.video);
  q.run("UPDATE verify_requests SET front='', back='', video='' WHERE id=?", x.id);
  staff.systemNotify(x.user_id, status === 'approved' ? 'verify_ok' : 'verify_no', note);
  return q.get('SELECT * FROM verify_requests WHERE id=?', x.id);
}
r.post('/requests/:id/approve', staff.staffAuth, (req, res) => res.json({ request: serialize(decide(req, 'approved'), true) }));
r.post('/requests/:id/reject', staff.staffAuth, (req, res) => res.json({ request: serialize(decide(req, 'rejected'), true) }));

module.exports = r;
