'use strict';
// Umumiy yordamchilar: autentifikatsiya, ko'rinish huquqlari, serializatsiya, real vaqt
const crypto = require('node:crypto');
const { q } = require('./db');
const pushes = require('./push');

const now = () => Date.now();

class HttpError extends Error {
  constructor(status, code, message) {
    super(message || code);
    this.status = status;
    this.code = code;
  }
}
const fail = (status, code, message) => { throw new HttpError(status, code, message); };

// ---------- parol va sessiya ----------
function hashPassword(pass) {
  const salt = crypto.randomBytes(16).toString('hex');
  const h = crypto.scryptSync(pass, salt, 64).toString('hex');
  return `${salt}:${h}`;
}
function checkPassword(pass, stored) {
  const [salt, h] = String(stored).split(':');
  if (!salt || !h) return false;
  const a = Buffer.from(h, 'hex');
  const b = crypto.scryptSync(pass, salt, 64);
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}
/** Qurilma nomi: ilova yuboradigan X-Mrgram-Device sarlavhasi, bo'lmasa brauzer ma'lumotidan taxmin */
function deviceOf(req) {
  if (!req || !req.headers) return '';
  // ilova "Android - mrgram 9.0.4" yuboradi (sarlavhada faqat ASCII) — ro'yxatda "Android · mrgram 9.0.4"
  const h = String(req.headers['x-mrgram-device'] || '').replace(/[^\p{L}\p{N} .·()_/-]/gu, '').trim().slice(0, 60)
    .replace(' - mrgram ', ' · mrgram ');
  if (h) return h;
  const ua = String(req.headers['user-agent'] || '');
  const os = /Android/i.test(ua) ? 'Android' : /iPhone|iPad/i.test(ua) ? 'iOS' : /Windows/i.test(ua) ? 'Windows'
    : /Mac OS/i.test(ua) ? 'Mac' : /Linux/i.test(ua) ? 'Linux' : '';
  const br = /Edg\//.test(ua) ? 'Edge' : /OPR\//.test(ua) ? 'Opera' : /Chrome\//.test(ua) ? 'Chrome'
    : /Firefox\//.test(ua) ? 'Firefox' : /Safari\//.test(ua) ? 'Safari' : '';
  return [os, br].filter(Boolean).join(' · ');
}

function createSession(userId, req) {
  const token = crypto.randomBytes(32).toString('hex');
  const t = now();
  q.run('INSERT INTO sessions(token,user_id,created_at,device,last_active) VALUES(?,?,?,?,?)', token, userId, t, deviceOf(req), t);
  return token;
}

// sessiya va foydalanuvchining oxirgi faolligi (bazaga ko'pi bilan daqiqasiga bir marta yoziladi)
const activityWritten = new Map();
function touchActivity(token, uid) {
  const t = now();
  if (t - (activityWritten.get(token) || 0) < 60_000) return;
  activityWritten.set(token, t);
  q.run('UPDATE sessions SET last_active=? WHERE token=?', t, token);
  q.run('UPDATE users SET last_seen=? WHERE id=?', t, uid);
}
function userIdByToken(token) {
  if (!token) return null;
  const s = q.get(
    'SELECT s.user_id FROM sessions s JOIN users u ON u.id=s.user_id WHERE s.token=? AND u.banned=0', String(token),
  );
  return s ? s.user_id : null;
}

/** Express middleware: Authorization: Bearer <token> */
function auth(req, _res, next) {
  const h = req.headers.authorization || '';
  const token = h.startsWith('Bearer ') ? h.slice(7) : req.query.token;
  const uid = userIdByToken(token);
  if (!uid) return next(new HttpError(401, 'unauthorized'));
  req.uid = uid;
  req.token = token;
  touchActivity(token, uid);
  next();
}

// ---------- munosabatlar ----------
function isBlockedEither(a, b) {
  return !!q.get(
    'SELECT 1 FROM blocks WHERE (blocker_id=? AND blocked_id=?) OR (blocker_id=? AND blocked_id=?)',
    a, b, b, a,
  );
}
function followStatus(follower, followee) {
  const r = q.get('SELECT status FROM follows WHERE follower_id=? AND followee_id=?', follower, followee);
  return r ? r.status : 'none';
}
/** viewer shu foydalanuvchining kontentini ko'ra oladimi */
function canSeeUser(viewer, owner) {
  if (viewer === owner) return true;
  if (isBlockedEither(viewer, owner)) return false;
  const u = q.get('SELECT is_private FROM users WHERE id=?', owner);
  if (!u) return false;
  if (!u.is_private) return true;
  // yopiq akkaunt: u tasdiqlagan obunachilar va uning o'zi obuna bo'lganlar ko'radi
  return followStatus(viewer, owner) === 'accepted' || followStatus(owner, viewer) === 'accepted';
}

/**
 * Maxfiylik sozlamasi bo'yicha ruxsat (kim yoza oladi, guruhga qo'sha oladi, story'da belgilay oladi):
 * 'everyone' — hamma; 'followers' — menga obuna bo'lganlar (va men obuna bo'lganlar); 'following' — men obuna bo'lganlar.
 */
const POLICIES = ['following', 'followers', 'everyone'];
function allowedBy(policy, owner, actor) {
  if (owner === actor) return true;
  if (isBlockedEither(owner, actor)) return false;
  const p = POLICIES.includes(policy) ? policy : 'everyone';
  if (p === 'everyone') return true;
  if (followStatus(owner, actor) === 'accepted') return true;
  return p === 'followers' && followStatus(actor, owner) === 'accepted';
}
function policyOf(uid, kind) {
  const col = { dm: 'dm_policy', group: 'group_policy', mention: 'mention_policy' }[kind];
  const u = q.get(`SELECT ${col} AS p FROM users WHERE id=?`, uid);
  return u ? u.p : 'everyone';
}
const allows = (owner, kind, actor) => allowedBy(policyOf(owner, kind), owner, actor);

// ---------- serializatsiya ----------
function userMini(u) {
  if (!u) return null;
  return { id: u.id, username: u.username, name: u.name, avatar: u.avatar, verified: !!u.verified, isPrivate: !!u.is_private };
}
function userById(id) {
  return q.get('SELECT * FROM users WHERE id=?', id);
}
function miniById(id) {
  return userMini(userById(id));
}

function hasActiveStory(viewer, ownerId) {
  const t = now();
  const r = q.get(
    `SELECT id FROM stories WHERE user_id=? AND expires_at>? AND
      (close_friends=0 OR user_id=? OR EXISTS(SELECT 1 FROM close_friends WHERE user_id=stories.user_id AND friend_id=?))
      AND (user_id=? OR NOT EXISTS(SELECT 1 FROM story_hidden h WHERE h.owner_id=stories.user_id AND h.user_id=?))
     ORDER BY id DESC LIMIT 1`,
    ownerId, t, viewer, viewer, viewer, viewer,
  );
  if (!r) return 'none';
  const unseen = q.get(
    `SELECT 1 FROM stories s WHERE s.user_id=? AND s.expires_at>? AND
      NOT EXISTS(SELECT 1 FROM story_views v WHERE v.story_id=s.id AND v.user_id=?)
      AND (s.close_friends=0 OR s.user_id=? OR EXISTS(SELECT 1 FROM close_friends WHERE user_id=s.user_id AND friend_id=?))`,
    ownerId, t, viewer, viewer, viewer,
  );
  return unseen ? 'unseen' : 'seen';
}

/** Story halqasi uchun: holati va eng oxirgi story id'si (ilova ko'rib bo'lgach halqani darhol o'chiradi) */
function storyOf(viewer, ownerId) {
  const state = hasActiveStory(viewer, ownerId);
  if (state === 'none') return { story: 'none', storyMax: 0 };
  const m = q.get(
    `SELECT MAX(id) AS m FROM stories WHERE user_id=? AND expires_at>? AND
      (close_friends=0 OR user_id=? OR EXISTS(SELECT 1 FROM close_friends WHERE user_id=stories.user_id AND friend_id=?))`,
    ownerId, now(), viewer, viewer,
  );
  return { story: state, storyMax: (m && m.m) || 0 };
}
/** Avatar ko'rinadigan har joy uchun: qisqa ma'lumot + story halqasi */
function storyMini(viewer, idOrUser) {
  const u = typeof idOrUser === 'object' ? idOrUser : userById(idOrUser);
  if (!u) return null;
  return { ...userMini(u), ...(viewer ? storyOf(viewer, u.id) : {}) };
}

function mutedFlags(viewer, uid) {
  const m = viewer !== uid ? q.get('SELECT posts, stories FROM mutes WHERE user_id=? AND muted_id=?', viewer, uid) : null;
  return { mutedPosts: !!(m && m.posts), mutedStories: !!(m && m.stories) };
}

function userFull(viewer, u) {
  const counts = q.get(
    `SELECT
      (SELECT COUNT(*) FROM posts WHERE user_id=? AND archived=0) AS posts,
      (SELECT COUNT(*) FROM follows WHERE followee_id=? AND status='accepted') AS followers,
      (SELECT COUNT(*) FROM follows WHERE follower_id=? AND status='accepted') AS following`,
    u.id, u.id, u.id,
  );
  const mutual = viewer !== u.id
    ? q.all(
      `SELECT u.* FROM follows f JOIN users u ON u.id=f.follower_id
       WHERE f.followee_id=? AND f.status='accepted' AND f.follower_id IN
         (SELECT followee_id FROM follows WHERE follower_id=? AND status='accepted') LIMIT 3`,
      u.id, viewer,
    ).map(userMini)
    : [];
  return {
    ...userMini(u),
    bio: u.bio,
    website: u.website,
    createdAt: u.created_at,
    postCount: counts.posts,
    followerCount: counts.followers,
    followingCount: counts.following,
    followStatus: viewer === u.id ? 'self' : followStatus(viewer, u.id),
    followsYou: viewer !== u.id && followStatus(u.id, viewer) === 'accepted',
    blocked: !!q.get('SELECT 1 FROM blocks WHERE blocker_id=? AND blocked_id=?', viewer, u.id),
    closeFriend: !!q.get('SELECT 1 FROM close_friends WHERE user_id=? AND friend_id=?', viewer, u.id),
    ...mutedFlags(viewer, u.id),
    canSee: canSeeUser(viewer, u.id),
    ...storyOf(viewer, u.id),
    mutual,
  };
}

function serializePost(viewer, p) {
  if (!p) return null;
  const media = q.all('SELECT url,kind,w,h,thumb FROM post_media WHERE post_id=? ORDER BY idx', p.id);
  const c = q.get(
    `SELECT (SELECT COUNT(*) FROM likes WHERE post_id=?) AS likes,
            (SELECT COUNT(*) FROM comments WHERE post_id=? AND hidden=0) AS comments,
            EXISTS(SELECT 1 FROM likes WHERE post_id=? AND user_id=?) AS liked,
            EXISTS(SELECT 1 FROM saves WHERE post_id=? AND user_id=?) AS saved,
            (SELECT COUNT(*) FROM post_views WHERE post_id=? AND user_id<>? AND count>0) AS views,
            (SELECT COUNT(*) FROM messages WHERE post_id=? AND kind='post' AND deleted=0)
              + (SELECT COUNT(*) FROM stories WHERE post_id=?) AS shares`,
    p.id, p.id, p.id, viewer, p.id, viewer, p.id, p.user_id, p.id, p.id,
  );
  // like bosgan do'stlardan biri ("... va boshqalar yoqtirdi")
  const likedBy = q.get(
    `SELECT u.* FROM likes l JOIN users u ON u.id=l.user_id
     WHERE l.post_id=? AND l.user_id IN (SELECT followee_id FROM follows WHERE follower_id=? AND status='accepted')
     ORDER BY l.created_at DESC LIMIT 1`,
    p.id, viewer,
  );
  const tagged = q.all(
    'SELECT u.* FROM post_user_tags t JOIN users u ON u.id=t.user_id WHERE t.post_id=?', p.id,
  ).map(userMini);
  const owner = userById(p.user_id);
  // repostlar: soni, men repost qilganmanmi, va obuna bo'lganlarimdan kimlar repost qilgan (avatarlari)
  const rp = q.get(
    'SELECT (SELECT COUNT(*) FROM reposts WHERE post_id=?) AS n, EXISTS(SELECT 1 FROM reposts WHERE post_id=? AND user_id=?) AS mine',
    p.id, p.id, viewer || 0,
  );
  const repostedBy = viewer
    ? q.all(
      `SELECT u.* FROM reposts r JOIN users u ON u.id=r.user_id WHERE r.post_id=? AND
         (r.user_id=? OR r.user_id IN (SELECT followee_id FROM follows WHERE follower_id=? AND status='accepted'))
       ORDER BY r.created_at DESC LIMIT 3`,
      p.id, viewer, viewer,
    ).map((u) => storyMini(viewer, u))
    : [];
  // hamkorlar: tasdiqlaganlar hammaga ko'rinadi, kutilayotganlar — muallifga va taklif qilinganning o'ziga
  const collabs = q.all(
    `SELECT u.*, c.status AS cstatus FROM post_collabs c JOIN users u ON u.id=c.user_id
     WHERE c.post_id=? AND (c.status='accepted' OR ?=? OR c.user_id=?) ORDER BY c.created_at`,
    p.id, viewer || 0, p.user_id, viewer || 0,
  ).map((u) => ({ ...storyMini(viewer, u), status: u.cstatus }));
  return {
    id: p.id,
    type: p.type,
    user: {
      ...userMini(owner),
      ...(viewer ? storyOf(viewer, owner.id) : { story: 'none' }),
      followStatus: viewer === owner.id ? 'self' : viewer ? followStatus(viewer, owner.id) : 'none',
    },
    caption: p.caption,
    location: p.location,
    media,
    likeCount: p.likes_hidden && p.user_id !== viewer ? null : c.likes,
    commentCount: c.comments,
    // ko'rishlar soni (muallifning o'zi ko'rgani hisoblanmaydi)
    viewCount: c.views,
    // chatlarga yuborilgan va story'ga ulashilgan marta
    shareCount: c.shares,
    liked: !!c.liked,
    saved: !!c.saved,
    likedBy: userMini(likedBy),
    tagged,
    repostCount: rp.n,
    reposted: !!rp.mine,
    repostedBy,
    collabs,
    commentsOff: !!p.comments_off,
    likesHidden: !!p.likes_hidden,
    archived: !!p.archived,
    pinned: !!p.pinned,
    createdAt: p.created_at,
  };
}

function serializeComment(viewer, c) {
  const r = q.get(
    `SELECT (SELECT COUNT(*) FROM comment_likes WHERE comment_id=?) AS likes,
            EXISTS(SELECT 1 FROM comment_likes WHERE comment_id=? AND user_id=?) AS liked,
            (SELECT COUNT(*) FROM comments WHERE parent_id=? AND hidden=0) AS replies`,
    c.id, c.id, viewer, c.id,
  );
  return {
    id: c.id,
    postId: c.post_id,
    parentId: c.parent_id,
    user: storyMini(viewer, c.user_id),
    text: c.text,
    media: c.media ? JSON.parse(c.media) : null,
    likeCount: r.likes,
    liked: !!r.liked,
    replyCount: r.replies,
    hidden: !!c.hidden,
    createdAt: c.created_at,
  };
}

// ---------- yashirin so'zlar ----------
/** "so'z1, so'z2\nso'z3" → ['so'z1','so'z2','so'z3'] (kichik harf, takrorsiz) */
function parseWords(text) {
  const out = new Set();
  for (const w of String(text || '').split(/[,\n]/)) {
    const t = w.trim().toLowerCase().slice(0, 40);
    if (t) out.add(t);
    if (out.size >= 200) break;
  }
  return [...out];
}
/** Izoh post egasining yashirin so'zlaridan biriga mos keladimi */
function matchesHidden(words, text) {
  if (!words.length) return false;
  const t = String(text).toLowerCase();
  return words.some((w) => t.includes(w));
}

// ---------- matndan hashtag va mention ajratish ----------
function extractTags(text) {
  const out = new Set();
  for (const m of String(text).matchAll(/#([\p{L}\p{N}_]{1,50})/gu)) out.add(m[1].toLowerCase());
  return [...out];
}
function extractMentions(text) {
  const out = new Set();
  for (const m of String(text).matchAll(/@([A-Za-z0-9._]{1,30})/g)) out.add(m[1].toLowerCase());
  return [...out];
}

// ---------- real vaqt (WebSocket) ----------
const sockets = new Map(); // userId -> Set<ws>
function addSocket(uid, ws) {
  if (!sockets.has(uid)) sockets.set(uid, new Set());
  sockets.get(uid).add(ws);
  q.run('UPDATE users SET last_seen=? WHERE id=?', now(), uid);
}
function removeSocket(uid, ws) {
  const s = sockets.get(uid);
  if (!s) return;
  s.delete(ws);
  if (!s.size) {
    sockets.delete(uid);
    q.run('UPDATE users SET last_seen=? WHERE id=?', now(), uid);
  }
}
function isOnline(uid) {
  return sockets.has(uid);
}

/**
 * Faollik holati: {online, lastSeen}. Kimdir holatini yashirsa, uni hech kim ko'rmaydi
 * va o'zi ham boshqalarnikini ko'rmaydi (o'zaro).
 */
function presence(viewer, uid) {
  const u = q.get('SELECT show_activity, last_seen FROM users WHERE id=?', uid);
  const v = viewer === uid ? u : q.get('SELECT show_activity FROM users WHERE id=?', viewer);
  if (!u || !u.show_activity || !v || !v.show_activity) return { online: false, lastSeen: null };
  const online = isOnline(uid);
  return { online, lastSeen: online ? now() : u.last_seen || null };
}
function push(uid, event, data) {
  const s = sockets.get(uid);
  if (!s) return;
  const msg = JSON.stringify({ event, data });
  for (const ws of s) if (ws.readyState === 1) ws.send(msg);
}

// ---------- bildirishnomalar ----------
function notify(userId, actorId, type, extra = {}) {
  if (userId === actorId) return;
  if (isBlockedEither(userId, actorId)) return;
  // takroriy like/follow bildirishnomalarini yangilash
  if (['like', 'follow', 'follow_request', 'comment_like'].includes(type)) {
    q.run(
      'DELETE FROM notifications WHERE user_id=? AND actor_id=? AND type=? AND IFNULL(post_id,0)=? AND IFNULL(comment_id,0)=?',
      userId, actorId, type, extra.postId || 0, extra.commentId || 0,
    );
  }
  const r = q.run(
    'INSERT INTO notifications(user_id,actor_id,type,post_id,comment_id,text,created_at) VALUES(?,?,?,?,?,?,?)',
    userId, actorId, type, extra.postId || null, extra.commentId || null, extra.text || '', now(),
  );
  const n = q.get('SELECT * FROM notifications WHERE id=?', r.lastInsertRowid);
  push(userId, 'notification', serializeNotification(userId, n));
  // ilova yopiq bo'lsa ham telefonga
  const actor = q.get('SELECT id, username, avatar, verified FROM users WHERE id=?', actorId);
  pushes.pushNotification(userId, n, actor);
}
function unnotify(userId, actorId, type, extra = {}) {
  q.run(
    'DELETE FROM notifications WHERE user_id=? AND actor_id=? AND type=? AND IFNULL(post_id,0)=? AND IFNULL(comment_id,0)=?',
    userId, actorId, type, extra.postId || 0, extra.commentId || 0,
  );
}
function serializeNotification(viewer, n) {
  let thumb = null;
  if (n.post_id) {
    const m = q.get('SELECT url,kind,thumb FROM post_media WHERE post_id=? ORDER BY idx LIMIT 1', n.post_id);
    thumb = m ? (m.kind === 'video' && m.thumb ? m.thumb : m.url) : null;
  }
  return {
    id: n.id,
    type: n.type,
    actor: { ...storyMini(viewer, n.actor_id), followStatus: followStatus(viewer, n.actor_id) },
    postId: n.post_id,
    commentId: n.comment_id,
    text: n.text,
    thumb,
    read: !!n.read,
    createdAt: n.created_at,
  };
}

const int = (v, d = 0) => {
  const n = parseInt(v, 10);
  return Number.isFinite(n) ? n : d;
};
const str = (v, max = 2200) => String(v ?? '').slice(0, max);

/**
 * Telefon raqami: faqat raqamlar (+ belgisiz), 7..15 ta. O'zbek raqami 9 xonali yozilsa
 * (90 123 45 67) oldiga 998 qo'shiladi. Bo'sh bo'lsa ''.
 */
function normPhone(p) {
  let d = String(p ?? '').replace(/\D/g, '');
  if (!d) return '';
  if (d.length === 9) d = `998${d}`;
  if (d.length < 7 || d.length > 15) fail(400, 'bad_phone');
  return d;
}

/** Kirish maydoniga telefon yozilganmi (+998 90 123-45-67 kabi) — bo'lsa normallashtirilgan raqam */
function phoneFromLogin(s) {
  if (!/^\+?[\d\s()-]{7,22}$/.test(String(s || '').trim())) return '';
  try {
    return normPhone(s);
  } catch {
    return '';
  }
}

module.exports = {
  now, HttpError, fail, hashPassword, checkPassword, createSession, userIdByToken, auth,
  isBlockedEither, followStatus, canSeeUser, allowedBy, allows, POLICIES, userMini, userById, miniById, userFull, hasActiveStory, storyOf, storyMini,
  serializePost, serializeComment, serializeNotification, extractTags, extractMentions, parseWords, matchesHidden,
  addSocket, removeSocket, isOnline, presence, push, notify, unnotify, int, str, normPhone, phoneFromLogin, deviceOf,
};
