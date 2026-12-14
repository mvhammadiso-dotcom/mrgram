'use strict';
// Xodimlar (admin va rasmiy @mrgram akkaunti): tasdiqlash arizalari va shikoyatlarni ko'rib chiqadi
const { q } = require('./db');
const { now, HttpError, userIdByToken, push, serializeNotification } = require('./core');
const pushes = require('./push');

/** Rasmiy akkaunt(lar) nomi: STAFF_USERNAMES (vergul bilan), standart — mrgram */
const staffNames = () =>
  String(process.env.STAFF_USERNAMES || 'mrgram')
    .toLowerCase()
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);

function isStaffUser(uid) {
  if (!uid) return false;
  const u = q.get('SELECT username, is_staff FROM users WHERE id=?', uid);
  return !!u && (!!u.is_staff || staffNames().includes(String(u.username).toLowerCase()));
}

/** Xodim foydalanuvchilar (ularga yangi ariza va shikoyat haqida xabar boradi) */
function staffUserIds() {
  const names = staffNames();
  const rows = q.all(
    `SELECT id FROM users WHERE banned=0 AND (is_staff=1 OR LOWER(username) IN (${names.map(() => '?').join(',') || "''"}))`,
    ...names,
  );
  return rows.map((r) => r.id);
}

/** Bildirishnoma kimdan: rasmiy @mrgram akkaunti (bo'lmasa — foydalanuvchining o'zi) */
function systemActorId(fallback) {
  const u = q.get('SELECT id FROM users WHERE LOWER(username)=?', staffNames()[0] || 'mrgram');
  return u ? u.id : fallback;
}

/** Tizim bildirishnomasi (ariza yuborildi / tasdiqlandi / Support javobi) */
function systemNotify(userId, type, text = '') {
  const actor = systemActorId(userId);
  const r = q.run('INSERT INTO notifications(user_id,actor_id,type,text,created_at) VALUES(?,?,?,?,?)', userId, actor, type, String(text).slice(0, 500), now());
  const n = q.get('SELECT * FROM notifications WHERE id=?', r.lastInsertRowid);
  push(userId, 'notification', serializeNotification(userId, n));
  pushes.pushNotification(userId, n, q.get('SELECT id, username, avatar, verified FROM users WHERE id=?', actor));
}

/**
 * Express middleware: admin sessiyasi (adm_...) yoki xodim foydalanuvchi tokeni.
 * req.staff = { admin, uid }
 */
function staffAuth(req, _res, next) {
  const h = req.headers.authorization || '';
  const token = h.startsWith('Bearer ') ? h.slice(7) : '';
  if (token.startsWith('adm_')) {
    const s = q.get('SELECT 1 FROM admin_sessions WHERE token=? AND created_at>?', token, now() - 7 * 24 * 3600 * 1000);
    if (!s || !process.env.ADMIN_LOGIN || !process.env.ADMIN_PASSWORD) return next(new HttpError(401, 'unauthorized'));
    req.staff = { admin: true, uid: 0 };
    return next();
  }
  const uid = userIdByToken(token);
  if (!uid) return next(new HttpError(401, 'unauthorized'));
  if (!isStaffUser(uid)) return next(new HttpError(403, 'forbidden'));
  req.uid = uid;
  req.staff = { admin: false, uid };
  next();
}

/** Token egasi xodimmi (fayl ko'rish uchun: xodim yoki egasining o'zi) */
function viewerOf(req) {
  const h = req.headers.authorization || '';
  const token = h.startsWith('Bearer ') ? h.slice(7) : '';
  if (token.startsWith('adm_')) {
    const s = q.get('SELECT 1 FROM admin_sessions WHERE token=? AND created_at>?', token, now() - 7 * 24 * 3600 * 1000);
    return s ? { staff: true, uid: 0 } : null;
  }
  const uid = userIdByToken(token);
  return uid ? { staff: isStaffUser(uid), uid } : null;
}

module.exports = { staffNames, isStaffUser, staffUserIds, systemActorId, systemNotify, staffAuth, viewerOf };
