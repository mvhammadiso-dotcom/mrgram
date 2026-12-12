// Telefonlarga push bildirishnoma (Firebase Cloud Messaging, HTTP v1 API).
// Ilova yopiq bo'lsa ham bildirishnoma darhol keladi.
//
// Sozlash (Render -> Environment): FCM_SERVICE_ACCOUNT = Firebase "service account" JSON fayli
// matni (yoki uning base64 ko'rinishi). Sozlanmagan bo'lsa — push yuborilmaydi, qolgan hammasi ishlayveradi.
const crypto = require('node:crypto');
const { q } = require('./db');

function loadAccount(env = process.env) {
  let raw = String(env.FCM_SERVICE_ACCOUNT || '').trim();
  if (!raw) return null;
  if (!raw.startsWith('{')) raw = Buffer.from(raw, 'base64').toString('utf8');
  try {
    const j = JSON.parse(raw);
    if (j.client_email && j.private_key && j.project_id) return j;
  } catch {}
  console.error("FCM_SERVICE_ACCOUNT noto'g'ri: Firebase service account JSON bo'lishi kerak");
  return null;
}

const account = loadAccount();
const enabled = () => !!account;

const b64url = (b) => Buffer.from(b).toString('base64').replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');

let cached = null;
async function accessToken() {
  if (cached && cached.exp > Date.now() + 60_000) return cached.token;
  const tokenUri = account.token_uri || 'https://oauth2.googleapis.com/token';
  const iat = Math.floor(Date.now() / 1000);
  const head = b64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claim = b64url(
    JSON.stringify({ iss: account.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud: tokenUri, iat, exp: iat + 3600 }),
  );
  const sig = b64url(crypto.createSign('RSA-SHA256').update(`${head}.${claim}`).sign(account.private_key));
  const r = await fetch(tokenUri, {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: `${head}.${claim}.${sig}` }),
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || !j.access_token) throw new Error(`oauth ${r.status} ${j.error_description || j.error || ''}`);
  cached = { token: j.access_token, exp: Date.now() + (Number(j.expires_in) || 3600) * 1000 };
  return cached.token;
}

async function sendOne(token, message) {
  const at = await accessToken();
  const r = await fetch(`https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`, {
    method: 'POST',
    headers: { authorization: `Bearer ${at}`, 'content-type': 'application/json' },
    body: JSON.stringify({ message: { token, ...message } }),
  });
  if (r.ok) return true;
  const j = await r.json().catch(() => ({}));
  const details = JSON.stringify(j.error?.details || []);
  // ilova o'chirilgan yoki token eskirgan — boshqa yubormaymiz
  if (r.status === 404 || details.includes('UNREGISTERED') || (r.status === 400 && /registration token/i.test(j.error?.message || ''))) {
    q.run('DELETE FROM push_tokens WHERE token=?', token);
  } else {
    console.error('FCM xatosi:', r.status, j.error?.message || '');
  }
  return false;
}

// ---------- matnlar (foydalanuvchi tilida) ----------
const T = {
  n_like: ['postingizni yoqtirdi', 'нравится ваша публикация', 'liked your post'],
  n_comment: ['izoh qoldirdi:', 'прокомментировал(а):', 'commented:'],
  n_reply: ['izohingizga javob berdi:', 'ответил(а) на ваш комментарий:', 'replied to your comment:'],
  n_follow: ["sizga obuna bo'ldi", 'подписался(-ась) на вас', 'started following you'],
  n_follow_request: ["sizga obuna bo'lishni so'radi", 'хочет подписаться на вас', 'requested to follow you'],
  n_follow_accepted: ["obuna so'rovingizni qabul qildi", 'принял(а) ваш запрос', 'accepted your follow request'],
  n_mention: ["sizni eslatib o'tdi:", 'упомянул(а) вас:', 'mentioned you:'],
  n_tagged: ['sizni postda belgiladi', 'отметил(а) вас на фото', 'tagged you in a post'],
  n_comment_like: ['izohingizni yoqtirdi:', 'нравится ваш комментарий:', 'liked your comment:'],
  n_story_like: ["story'ingizni yoqtirdi", 'нравится ваша история', 'liked your story'],
  sent_photo: ['Rasm yubordi', 'Отправил(а) фото', 'Sent a photo'],
  sent_video: ['Video yubordi', 'Отправил(а) видео', 'Sent a video'],
  sent_voice: ['Ovozli xabar', 'Голосовое сообщение', 'Voice message'],
  sent_post: ['Post ulashdi', 'Поделился(-ась) публикацией', 'Shared a post'],
  replied_story: ["Story'ga javob berdi", 'Ответил(а) на историю', 'Replied to a story'],
};
const LANGS = ['uz', 'ru', 'en'];
const tr = (lang, key) => (T[key] || [key])[Math.max(0, LANGS.indexOf(lang))] || key;

const WITH_TEXT = new Set(['comment', 'reply', 'mention', 'comment_like']);
function notificationBody(lang, actor, type, text) {
  let s = `${actor} ${tr(lang, `n_${type}`)}`;
  if (text && WITH_TEXT.has(type)) s += ` ${text}`;
  return s;
}
function messageBody(lang, m) {
  switch (m.kind) {
    case 'image':
      return tr(lang, 'sent_photo');
    case 'video':
      return tr(lang, 'sent_video');
    case 'voice':
      return tr(lang, 'sent_voice');
    case 'post':
      return tr(lang, 'sent_post');
    case 'like':
      return '❤️';
    case 'story_reply':
      return `${tr(lang, 'replied_story')}: ${m.text || ''}`;
    default:
      return m.text || '';
  }
}

/**
 * Foydalanuvchining barcha qurilmalariga yuborish. `build(lang)` — shu tildagi {title, body}.
 * Faqat hali amal qilayotgan sessiya bilan ro'yxatdan o'tgan tokenlarga yuboriladi.
 */
function sendToUser(uid, build, { payload = 'notifications', tag, channel = 'activity' } = {}) {
  if (!account) return;
  const rows = q.all('SELECT p.token, p.lang FROM push_tokens p JOIN sessions s ON s.token = p.session WHERE p.user_id=?', uid);
  for (const row of rows) {
    const { title, body } = build(row.lang);
    sendOne(row.token, {
      notification: { title: String(title).slice(0, 100), body: String(body).slice(0, 300) },
      data: { payload },
      android: {
        priority: 'high',
        notification: { channel_id: channel, icon: 'ic_stat_mrgram', color: '#7A7A80', sound: 'default', ...(tag ? { tag } : {}) },
      },
    }).catch((e) => console.error('FCM:', e.message));
  }
}

function pushNotification(userId, n, actorName) {
  sendToUser(userId, (lang) => ({ title: 'mrgram', body: notificationBody(lang, actorName, n.type, n.text) }), { payload: 'notifications', tag: `n${n.id}` });
}

function pushMessage(userId, conv, msg, senderName) {
  const title = conv.title || senderName || 'mrgram';
  const prefix = conv.is_group && senderName ? `${senderName}: ` : '';
  sendToUser(userId, (lang) => ({ title, body: prefix + messageBody(lang, msg) }), { payload: `chat:${conv.id}`, tag: `chat${conv.id}`, channel: 'messages' });
}

/** Qurilma tokenini saqlash (bir qurilma — bitta faol akkaunt) */
function registerToken(uid, session, token, lang) {
  q.run(
    `INSERT INTO push_tokens(token,user_id,session,lang,updated_at) VALUES(?,?,?,?,?)
     ON CONFLICT(token) DO UPDATE SET user_id=excluded.user_id, session=excluded.session, lang=excluded.lang, updated_at=excluded.updated_at`,
    token, uid, session, LANGS.includes(lang) ? lang : 'uz', Date.now(),
  );
}
function removeToken(token) {
  q.run('DELETE FROM push_tokens WHERE token=?', token);
}

module.exports = { enabled, pushNotification, pushMessage, registerToken, removeToken, notificationBody, messageBody, loadAccount };
