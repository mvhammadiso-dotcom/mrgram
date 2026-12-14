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

let account = loadAccount();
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
  n_follow: ['sizga obuna böldi', 'подписался(-ась) на вас', 'started following you'],
  n_follow_request: ['sizga obuna bölişni söradi', 'хочет подписаться на вас', 'requested to follow you'],
  n_follow_accepted: ['obuna sörovingizni qabul qildi', 'принял(а) ваш запрос', 'accepted your follow request'],
  n_mention: ['sizni eslatib ötdi:', 'упомянул(а) вас:', 'mentioned you:'],
  n_tagged: ['sizni postda belgiladi', 'отметил(а) вас на фото', 'tagged you in a post'],
  n_comment_like: ['izohingizni yoqtirdi:', 'нравится ваш комментарий:', 'liked your comment:'],
  n_story_like: ['storyʼingizni yoqtirdi', 'нравится ваша история', 'liked your story'],
  n_story_mention: ['sizni storyʼda eslatib ötdi', 'упомянул(а) вас в истории', 'mentioned you in their story'],
  n_story_answer: ['storyʼdagi savolingizga javob berdi:', 'ответил(а) на ваш вопрос:', 'answered your question:'],
  // tizim xabarlari (ism qo'shilmaydi)
  n_verify_sent: [
    'Tasdiqlaş arizangiz yuborildi. 48–72 soat içida körib çiqiladi, undan oldin ham tasdiqlanişi mumkin.',
    'Заявка на подтверждение отправлена. Рассмотрим за 48–72 часа, возможно и раньше.',
    'Your verification request was sent. It will be reviewed within 48–72 hours, possibly sooner.',
  ],
  n_verify_ok: ['Tabriklaymiz! Akkauntingiz tasdiqlandi ✓', 'Поздравляем! Ваш аккаунт подтверждён ✓', 'Congratulations! Your account is verified ✓'],
  n_verify_no: ['Tasdiqlaş arizangiz rad etildi.', 'Заявка на подтверждение отклонена.', 'Your verification request was declined.'],
  n_verify_new: ['tasdiqlaş arizasi yubordi', 'отправил(а) заявку на подтверждение', 'sent a verification request'],
  n_support_reply: ['Support şikoyatingizga javob berdi:', 'Поддержка ответила на вашу жалобу:', 'Support replied to your report:'],
  n_report_new: ['şikoyat yubordi', 'отправил(а) жалобу', 'sent a report'],
  n_repost: ['postingizni repost qildi', 'сделал(а) репост вашей публикации', 'reposted your post'],
  n_collab_invite: ['sizni postga hamkor sifatida taklif qildi', 'пригласил(а) вас в соавторы публикации', 'invited you to collaborate on a post'],
  n_collab_accept: ['hamkorlik taklifingizni qabul qildi', 'принял(а) ваше приглашение в соавторы', 'accepted your collaboration invite'],
  n_story_collab: ['sizni storyʼga hamkor sifatida taklif qildi', 'пригласил(а) вас в соавторы истории', 'invited you to collaborate on a story'],
  n_note_like: ['zametkangizni yoqtirdi', 'нравится ваша заметка', 'liked your note'],
  sent_photo: ['Rasm yubordi', 'Отправил(а) фото', 'Sent a photo'],
  sent_video: ['Video yubordi', 'Отправил(а) видео', 'Sent a video'],
  sent_voice: ['Ovozli xabar', 'Голосовое сообщение', 'Voice message'],
  sent_post: ['Post ulaşdi', 'Поделился(-ась) публикацией', 'Shared a post'],
  sent_file: ['Fayl', 'Файл', 'File'],
  sent_location: ['Joylaşuv', 'Местоположение', 'Location'],
  asked_location: ['Joylaşuvingizni söradi', 'Просит ваше местоположение', 'Asked for your location'],
  sent_gif: ['GIF', 'GIF', 'GIF'],
  replied_story: ['Storyʼga javob berdi', 'Ответил(а) на историю', 'Replied to a story'],
  replied_note: ['Zametkangizga javob berdi', 'Ответил(а) на вашу заметку', 'Replied to your note'],
  mentioned_story: ['Sizni storyʼda belgiladi', 'Упомянул(а) вас в истории', 'Mentioned you in their story'],
  collab_post: ['Postga hamkorlik taklifi', 'Приглашение в соавторы публикации', 'Collaboration invite for a post'],
  collab_story: ['Storyʼga hamkorlik taklifi', 'Приглашение в соавторы истории', 'Collaboration invite for a story'],
  sent_once: ['Bir marta köriladigan media', 'Медиа для однократного просмотра', 'View-once media'],
};
const LANGS = ['uz', 'ru', 'en'];
const tr = (lang, key) => (T[key] || [key])[Math.max(0, LANGS.indexOf(lang))] || key;

const WITH_TEXT = new Set(['comment', 'reply', 'mention', 'comment_like', 'story_answer', 'verify_no', 'support_reply']);
/** Tizim bildirishnomalari: oldiga kimdir ismi qo'yilmaydi */
const SYSTEM = new Set(['verify_sent', 'verify_ok', 'verify_no', 'support_reply']);
function notificationBody(lang, actor, type, text) {
  let s = SYSTEM.has(type) ? tr(lang, `n_${type}`) : `${actor} ${tr(lang, `n_${type}`)}`;
  if (text && WITH_TEXT.has(type)) s += ` ${text}`;
  return s;
}
function messageBody(lang, m) {
  switch (m.kind) {
    case 'image':
      return m.view_limit ? tr(lang, 'sent_once') : tr(lang, 'sent_photo');
    case 'video':
      return m.view_limit ? tr(lang, 'sent_once') : tr(lang, 'sent_video');
    case 'voice':
      return tr(lang, 'sent_voice');
    case 'post':
      return tr(lang, 'sent_post');
    case 'file': {
      let name = '';
      try { name = JSON.parse(m.meta || '{}').name || ''; } catch { name = ''; }
      return `📎 ${name || tr(lang, 'sent_file')}`;
    }
    case 'location':
      return `📍 ${tr(lang, 'sent_location')}`;
    case 'gif':
      return `🎞️ ${tr(lang, 'sent_gif')}`;
    case 'location_request':
      return `📍 ${tr(lang, 'asked_location')}`;
    case 'like':
      return '❤️';
    case 'story_reply':
      return `${tr(lang, 'replied_story')}: ${m.text || ''}`;
    case 'note_reply':
      return `${tr(lang, 'replied_note')}: ${m.text || ''}`;
    case 'story_mention':
      return tr(lang, 'mentioned_story');
    case 'collab_invite':
      return tr(lang, 'collab_post');
    case 'story_collab':
      return tr(lang, 'collab_story');
    default:
      return m.text || '';
  }
}

/**
 * Foydalanuvchining barcha qurilmalariga yuborish. `build(lang)` — shu tildagi {title, body}.
 * Faqat hali amal qilayotgan sessiya bilan ro'yxatdan o'tgan tokenlarga yuboriladi.
 */
// Rasmlar uchun to'liq manzil (telefon avatarni yuklab, bildirishnomada ko'rsatadi)
const PUBLIC_URL = String(process.env.PUBLIC_URL || process.env.RENDER_EXTERNAL_URL || 'https://mrgram.onrender.com').replace(/\/+$/, '');
const absUrl = (u) => (!u ? '' : /^https?:\/\//.test(u) ? u : `${PUBLIC_URL}${u.startsWith('/') ? '' : '/'}${u}`);

/**
 * Yangi ilova (native=1) uchun — faqat ma'lumot (data) xabari: telefon uni o'zi darhol, suhbat
 * ko'rinishida (avatar, yuboruvchi, bir chatning xabarlari bitta joyda) ko'rsatadi. Eski ilovalar
 * uchun — oddiy bildirishnoma xabari (FCM o'zi ko'rsatadi).
 */
function sendToUser(uid, build, { payload = 'notifications', tag, channel = 'activity', extra = {} } = {}) {
  if (!account) return;
  // bir telefonda bir nechta akkaunt bo'lsa — har biriga alohida yetkaziladi (qaysi akkauntga kelgani ko'rsatiladi)
  const rows = q.all(
    `SELECT p.token, p.lang, p.native,
       (SELECT COUNT(*) FROM push_tokens p2 JOIN sessions s2 ON s2.token = p2.session WHERE p2.token = p.token) AS accounts
     FROM push_tokens p JOIN sessions s ON s.token = p.session WHERE p.user_id=?`,
    uid,
  );
  if (!rows.length) return;
  const me = q.get('SELECT username FROM users WHERE id=?', uid);
  for (const row of rows) {
    const { title, body, plain } = build(row.lang);
    const t = String(title).slice(0, 100);
    const b = String(body).slice(0, 300);
    // suhbat ko'rinishida yuboruvchi alohida ko'rsatiladi — matn ismsiz
    const nb = String(plain ?? body).slice(0, 300);
    const message = row.native
      ? {
          data: {
            mg: '1',
            type: channel === 'messages' ? 'msg' : 'activity',
            title: t,
            body: nb,
            payload,
            tag: tag || payload,
            ts: String(Date.now()),
            // qaysi akkauntga kelgani (javob yozish va "o'qildi" shu akkaunt nomidan)
            uid: String(uid),
            account: me ? me.username : '',
            multi: row.accounts > 1 ? '1' : '0',
            lang: row.lang,
            ...Object.fromEntries(Object.entries(extra).map(([k, v]) => [k, String(v ?? '')])),
          },
          // yuqori ustuvorlik: telefon uxlab yotgan bo'lsa ham darhol uyg'otadi
          android: { priority: 'high', ttl: '86400s' },
        }
      : {
          notification: { title: t, body: b },
          data: { payload },
          android: {
            priority: 'high',
            ttl: '86400s',
            notification: {
              channel_id: channel,
              icon: 'ic_stat_mrgram',
              color: '#7A7A80',
              sound: 'default',
              notification_priority: 'PRIORITY_MAX',
              default_vibrate_timings: true,
              visibility: 'PRIVATE',
              ...(tag ? { tag } : {}),
            },
          },
        };
    sendOne(row.token, message).catch((e) => console.error('FCM:', e.message));
  }
}

/** Chat bildirishnomasi tegi: bitta suhbat, lekin har akkaunt uchun alohida */
const chatTag = (convId, uid) => `chat${convId}_${uid}`;

/**
 * Suhbat boshqa joyda o'qildi (ilovada yoki boshqa qurilmada) — telefondagi bildirishnoma olib tashlanadi.
 * Faqat buni tushunadigan yangi ilovaga (native >= 2) yuboriladi.
 */
function pushClear(uid, convId) {
  if (!account) return;
  const rows = q.all('SELECT p.token FROM push_tokens p JOIN sessions s ON s.token = p.session WHERE p.user_id=? AND p.native >= 2', uid);
  for (const row of rows) {
    const message = { data: { mg: '1', type: 'clear', tag: chatTag(convId, uid), uid: String(uid) }, android: { priority: 'normal', ttl: '3600s' } };
    sendOne(row.token, message).catch((e) => console.error('FCM:', e.message));
  }
}

/** Bildirishnomadagi ism: tasdiqlangan akkauntda yonida ✓ */
function shownName(u) {
  if (!u) return '';
  return u.verified ? `${u.username} ✓` : u.username;
}

function pushNotification(userId, n, actor) {
  const name = shownName(actor);
  sendToUser(userId, (lang) => ({ title: 'mrgram', body: notificationBody(lang, name, n.type, n.text) }), {
    // Support javobi — Xabarlar'dagi Support oynasi; tasdiqlash — tasdiqlash sahifasi
    payload: n.type === 'support_reply' ? 'support' : n.type.startsWith('verify_') ? 'verify' : 'notifications',
    tag: `n${n.id}`,
    extra: { avatar: absUrl(actor && actor.avatar), sender: name, nid: n.id },
  });
}

function pushMessage(userId, conv, msg, sender, opts = {}) {
  const name = shownName(sender);
  const title = conv.title || name || 'mrgram';
  const prefix = conv.is_group && name ? `${name}: ` : '';
  sendToUser(userId, (lang) => ({ title, body: prefix + messageBody(lang, msg), plain: messageBody(lang, msg) }), {
    payload: `chat:${conv.id}`,
    tag: chatTag(conv.id, userId),
    channel: 'messages',
    // telefon o'zi yuboruvchi nomi va avatarini ko'rsatadi — matnga ism qo'shilmaydi
    extra: {
      conv: conv.id,
      group: conv.is_group ? 1 : 0,
      convTitle: conv.title || '',
      sender: name,
      senderId: sender ? sender.id : '',
      avatar: absUrl(sender && sender.avatar),
      msgId: msg.id,
      // javob yozish faqat oddiy suhbatlarda; xabar so'rovida — qabul qilinmaguncha yo'q
      reply: opts.request ? 0 : 1,
      request: opts.request ? 1 : 0,
    },
  });
}

/**
 * Qurilma tokenini saqlash. Bitta telefonda bir nechta akkaunt bo'lsa — har biri alohida yoziladi,
 * shuning uchun hozir ochiq bo'lmagan akkauntlarga ham push keladi.
 * native: 0 — eski ilova (FCM o'zi ko'rsatadi), 1 — ilova o'zi ko'rsatadi, 2 — ko'p akkaunt, javob/o'qildi tugmalari.
 */
function registerToken(uid, session, token, lang, native = 0) {
  const nat = native === true ? 1 : Math.max(0, Math.min(9, Number(native) || 0));
  q.run(
    `INSERT INTO push_tokens(token,user_id,session,lang,updated_at,native) VALUES(?,?,?,?,?,?)
     ON CONFLICT(token,user_id) DO UPDATE SET session=excluded.session, lang=excluded.lang,
       updated_at=excluded.updated_at, native=excluded.native`,
    token, uid, session, LANGS.includes(lang) ? lang : 'uz', Date.now(), nat,
  );
  // eski ilova bir vaqtda bitta akkauntni biladi: tokendagi boshqa akkauntlar o'chiriladi (avvalgidek)
  if (nat < 2) q.run('DELETE FROM push_tokens WHERE token=? AND user_id<>?', token, uid);
}
/** uid berilsa — faqat shu akkaunt uchun (boshqa akkauntlarga push kelaveradi) */
function removeToken(token, uid) {
  if (uid) q.run('DELETE FROM push_tokens WHERE token=? AND user_id=?', token, uid);
  else q.run('DELETE FROM push_tokens WHERE token=?', token);
}

// faqat testlar uchun: soxta Firebase akkaunti (haqiqiy so'rov yuborilmaydi — fetch testda almashtiriladi)
const _test = {
  setAccount(a) {
    account = a;
    cached = a ? { token: 'test-access-token', exp: Number.MAX_SAFE_INTEGER } : null;
  },
};

module.exports = {
  _test,
  absUrl, enabled, pushNotification, pushMessage, pushClear, chatTag, registerToken, removeToken, notificationBody, messageBody, loadAccount,
  sendToUser, tr, SYSTEM,
};
