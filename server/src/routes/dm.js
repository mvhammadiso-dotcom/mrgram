'use strict';
// Direct xabarlar: shaxsiy va guruh chatlari, real vaqtda
const path = require('node:path');
const express = require('express');
const { q, tx } = require('../db');
const {
  now, fail, auth, userMini, miniById, storyMini, isBlockedEither, presence, push, serializePost, canSeeUser, allows, int, str,
} = require('../core');
const { pushMessage, pushClear } = require('../push');
const gifs = require('./gifs');

const r = express.Router();

function members(convId) {
  return q.all('SELECT user_id, last_read, muted, hidden_before, folder, status, nickname FROM conv_members WHERE conv_id=?', convId);
}

/** Yo'qoladigan xabarlar: muddati o'tganlari hech qayerda ko'rinmaydi (keyin bazadan ham o'chiriladi) */
const ALIVE = '(expires_at IS NULL OR expires_at > ?)';

/** Chat mavzulari (ikkala tomonda bir xil) va yo'qoladigan xabarlar muddatlari (soniya) */
const THEMES = ['', 'aurora', 'ocean', 'violet', 'mint', 'sunset', 'berry'];
const DISAPPEAR = [0, 3600, 86400, 604800];
function isMember(convId, uid) {
  return !!q.get('SELECT 1 FROM conv_members WHERE conv_id=? AND user_id=?', convId, uid);
}

function directConversation(a, b) {
  const ex = q.get(
    `SELECT c.* FROM conversations c
     WHERE c.is_group=0
       AND EXISTS(SELECT 1 FROM conv_members WHERE conv_id=c.id AND user_id=?)
       AND EXISTS(SELECT 1 FROM conv_members WHERE conv_id=c.id AND user_id=?)
       AND (SELECT COUNT(*) FROM conv_members WHERE conv_id=c.id)=2`,
    a, b,
  );
  if (ex) return ex;
  return tx(() => {
    const t = now();
    const info = q.run('INSERT INTO conversations(is_group,created_by,updated_at,created_at) VALUES(0,?,?,?)', a, t, t);
    const id = Number(info.lastInsertRowid);
    q.run('INSERT INTO conv_members(conv_id,user_id) VALUES(?,?)', id, a);
    q.run('INSERT INTO conv_members(conv_id,user_id) VALUES(?,?)', id, b);
    return q.get('SELECT * FROM conversations WHERE id=?', id);
  });
}

function serializeMessage(viewer, m) {
  const reactions = q.all('SELECT user_id, emoji FROM message_reactions WHERE message_id=?', m.id)
    .map((x) => ({ userId: x.user_id, emoji: x.emoji }));
  let post = null;
  if (m.post_id) {
    const p = q.get('SELECT * FROM posts WHERE id=?', m.post_id);
    if (p && canSeeUser(viewer, p.user_id)) post = serializePost(viewer, p);
  }
  let reply = null;
  if (m.reply_to) {
    const rm = q.get('SELECT * FROM messages WHERE id=? AND deleted=0', m.reply_to);
    if (rm) reply = { id: rm.id, userId: rm.user_id, text: rm.deleted ? '' : rm.text, kind: rm.kind, deleted: !!rm.deleted };
  }
  const meta = m.deleted || !m.meta ? null : JSON.parse(m.meta);
  // bir/ikki/besh marta ko'riladigan media: manzil ro'yxatda berilmaydi — faqat /open orqali
  let limited = null;
  if (!m.deleted && m.view_limit > 0) {
    if (m.user_id === viewer) {
      const opened = q.get('SELECT COUNT(*) AS c FROM message_views WHERE message_id=? AND count>0', m.id).c;
      limited = { viewLimit: m.view_limit, viewsLeft: 0, opened };
    } else {
      const v = q.get('SELECT count FROM message_views WHERE message_id=? AND user_id=?', m.id, viewer);
      limited = { viewLimit: m.view_limit, viewsLeft: Math.max(0, m.view_limit - (v ? v.count : 0)), opened: v && v.count > 0 ? 1 : 0 };
    }
  }
  // hamkorlik taklifi: taklif qilingan odamning javobi (kutilmoqda / qabul qildi / rad etdi)
  let collabStatus;
  if (!m.deleted && meta && meta.uid && (m.kind === 'collab_invite' || m.kind === 'story_collab')) {
    const row = m.kind === 'collab_invite'
      ? q.get('SELECT status FROM post_collabs WHERE post_id=? AND user_id=?', m.post_id || 0, meta.uid)
      : q.get('SELECT status FROM story_collabs WHERE story_id=? AND user_id=?', m.story_id || 0, meta.uid);
    collabStatus = row ? row.status : 'declined';
  }
  return {
    id: m.id,
    conversationId: m.conv_id,
    userId: m.user_id,
    kind: m.deleted ? 'deleted' : m.kind,
    text: m.deleted ? '' : m.text,
    mediaUrl: m.deleted || limited ? '' : m.media_url,
    ...(limited || {}),
    ...(collabStatus ? { collabStatus } : {}),
    post,
    storyId: m.story_id,
    reply,
    reactions,
    meta,
    edited: !m.deleted && !!m.edited_at,
    forwarded: !m.deleted && !!m.forwarded,
    ...(m.expires_at ? { expiresAt: m.expires_at } : {}),
    createdAt: m.created_at,
  };
}

function serializeConversation(viewer, c) {
  const mem = members(c.id);
  const me = mem.find((x) => x.user_id === viewer);
  const others = mem.filter((x) => x.user_id !== viewer);
  // o'chirilgan xabarlar va foydalanuvchi o'zi uchun tozalagan tarix ko'rinmaydi
  const hidden = me ? me.hidden_before : 0;
  const t = now();
  const last = q.get(`SELECT * FROM messages WHERE conv_id=? AND id>? AND deleted=0 AND ${ALIVE} ORDER BY id DESC LIMIT 1`, c.id, hidden, t);
  const unread = q.get(
    `SELECT COUNT(*) AS c FROM messages WHERE conv_id=? AND id>? AND deleted=0 AND user_id<>? AND ${ALIVE}`,
    c.id, Math.max(me ? me.last_read : 0, hidden), viewer, t,
  ).c;
  // boshqalar o'qigan oxirgi xabar ("Ko'rildi"); so'rovni hali qabul qilmagan odam o'qigani ko'rinmaydi
  const readOf = (x) => (x.status === 'request' ? 0 : x.last_read);
  const seenBy = others.length ? Math.min(...others.map(readOf)) : 0;
  return {
    id: c.id,
    isGroup: !!c.is_group,
    title: c.title,
    members: others.map((x) => ({
      ...storyMini(viewer, x.user_id), ...presence(viewer, x.user_id), lastRead: readOf(x), nickname: x.nickname || '',
    })),
    myNickname: me ? me.nickname || '' : '',
    theme: c.theme || '',
    disappear: c.disappear || 0,
    lastMessage: last ? serializeMessage(viewer, last) : null,
    unread,
    muted: !!(me && me.muted),
    seenUpTo: seenBy,
    // "General" papkasi; xabar so'rovi (men hali qabul qilmaganman) va javob kutilmoqda (u hali qabul qilmagan)
    folder: me && me.folder === 'general' ? 'general' : 'primary',
    request: !!(me && me.status === 'request'),
    pending: !c.is_group && others.some((x) => x.status === 'request'),
    updatedAt: c.updated_at,
  };
}

function sendMessageInternal(uid, convId, m) {
  const c = q.get('SELECT * FROM conversations WHERE id=?', convId);
  if (!c || !isMember(convId, uid)) fail(404, 'conversation_not_found');
  const all = members(convId);
  const others = all.filter((x) => x.user_id !== uid);
  if (!c.is_group && others.length === 1 && m.kind !== 'system') {
    const other = others[0];
    if (isBlockedEither(uid, other.user_id)) fail(403, 'blocked');
    // so'rovni qabul qilmaguncha javob yozib bo'lmaydi
    if (all.find((x) => x.user_id === uid).status === 'request') fail(403, 'request_pending');
    // birinchi xabar: "kim yoza oladi" sozlamasi ruxsat bermasa — suhbat unda "So'rovlar"ga tushadi
    if (!q.get('SELECT 1 FROM messages WHERE conv_id=? LIMIT 1', convId) && !allows(other.user_id, 'dm', uid)) {
      q.run("UPDATE conv_members SET status='request' WHERE conv_id=? AND user_id=?", convId, other.user_id);
      other.status = 'request';
    }
  }
  const t = now();
  // yo'qoladigan xabarlar yoqilgan bo'lsa — o'chish vaqti yozib qo'yiladi (tizim xabarlaridan tashqari)
  const expires = c.disappear > 0 && m.kind !== 'system' ? t + c.disappear * 1000 : null;
  const info = q.run(
    `INSERT INTO messages(conv_id,user_id,kind,text,media_url,post_id,story_id,reply_to,forwarded,created_at,meta,view_limit,expires_at)
     VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)`,
    convId, uid, m.kind || 'text', m.text || '', m.media_url || '', m.post_id || null, m.story_id || null,
    m.reply_to || null, m.forwarded ? 1 : 0, t, m.meta || '', m.view_limit || 0, expires,
  );
  q.run('UPDATE conversations SET updated_at=? WHERE id=?', t, convId);
  q.run('UPDATE conv_members SET last_read=? WHERE conv_id=? AND user_id=?', Number(info.lastInsertRowid), convId, uid);
  const row = q.get('SELECT * FROM messages WHERE id=?', info.lastInsertRowid);
  const sender = q.get('SELECT id, username, avatar, verified FROM users WHERE id=?', uid);
  for (const mem of members(convId)) {
    push(mem.user_id, 'message', { message: serializeMessage(mem.user_id, row), conversation: serializeConversation(mem.user_id, c) });
    // ilova yopiq bo'lsa ham telefonga (o'chirib qo'yilgan suhbatlardan emas)
    if (mem.user_id !== uid && !mem.muted && row.kind !== 'system') {
      pushMessage(mem.user_id, c, row, sender, { request: mem.status === 'request' });
    }
  }
  return serializeMessage(uid, row);
}

r.use(auth);

r.get('/', (req, res) => {
  const rows = q.all(
    `SELECT c.* FROM conversations c JOIN conv_members m ON m.conv_id=c.id
     WHERE m.user_id=? AND ((c.is_group=1 AND m.hidden_before=0)
       OR EXISTS(SELECT 1 FROM messages WHERE conv_id=c.id AND id>m.hidden_before AND deleted=0))
     ORDER BY c.updated_at DESC LIMIT 200`,
    req.uid,
  );
  const conversations = rows.map((c) => serializeConversation(req.uid, c));
  res.json({
    conversations,
    unreadTotal: conversations.filter((c) => c.unread > 0 && !c.request).length,
    requests: conversations.filter((c) => c.request).length,
  });
});

// Foydalanuvchi bilan shaxsiy chatni ochish
r.post('/direct/:userId', (req, res) => {
  const other = int(req.params.userId);
  if (other === req.uid || !miniById(other)) fail(400, 'bad_user');
  if (isBlockedEither(req.uid, other)) fail(403, 'blocked');
  res.json({ conversation: serializeConversation(req.uid, directConversation(req.uid, other)) });
});

// Xabarni boshqa chatlarga uzatish: {messageId, conversationIds?, userIds?} (ko'pi bilan 20 ta)
const FORWARDABLE = ['text', 'image', 'video', 'voice', 'post', 'file', 'location', 'gif'];
r.post('/forward', (req, res) => {
  const m = q.get('SELECT * FROM messages WHERE id=?', int(req.body.messageId));
  if (!m || !isMember(m.conv_id, req.uid)) fail(404, 'message_not_found');
  if (m.deleted || !FORWARDABLE.includes(m.kind) || m.view_limit > 0) fail(400, 'cannot_forward');
  if (m.post_id) {
    const p = q.get('SELECT user_id FROM posts WHERE id=?', m.post_id);
    if (!p || !canSeeUser(req.uid, p.user_id)) fail(404, 'post_not_found');
  }
  const targets = new Set();
  for (const id of (Array.isArray(req.body.conversationIds) ? req.body.conversationIds : []).map((x) => int(x))) {
    if (isMember(id, req.uid)) targets.add(id);
  }
  for (const id of (Array.isArray(req.body.userIds) ? req.body.userIds : []).map((x) => int(x))) {
    if (id !== req.uid && miniById(id) && !isBlockedEither(req.uid, id)) targets.add(directConversation(req.uid, id).id);
  }
  if (!targets.size) fail(400, 'no_recipients');
  if (targets.size > 20) fail(400, 'too_many_recipients');
  const sent = [];
  for (const convId of targets) {
    try {
      sent.push(sendMessageInternal(req.uid, convId, {
        kind: m.kind, text: m.text, media_url: m.media_url, post_id: m.post_id, meta: m.meta, forwarded: true,
      }));
    } catch (e) {
      if (!(e && e.status)) throw e; // bloklangan chat — o'tkazib yuboriladi
    }
  }
  res.json({ ok: true, count: sent.length });
});

// Guruh yaratish
r.post('/group', (req, res) => {
  const wanted = [...new Set((Array.isArray(req.body.userIds) ? req.body.userIds : []).map((x) => int(x)))]
    .filter((id) => id !== req.uid && miniById(id) && !isBlockedEither(req.uid, id));
  // "Meni kim guruhga qo'sha oladi" sozlamasi
  const ids = wanted.filter((id) => allows(id, 'group', req.uid));
  if (ids.length < 2) fail(wanted.length >= 2 ? 403 : 400, wanted.length >= 2 ? 'group_privacy' : 'need_two_members');
  const c = tx(() => {
    const t = now();
    const info = q.run('INSERT INTO conversations(is_group,title,created_by,updated_at,created_at) VALUES(1,?,?,?,?)',
      str(req.body.title, 60), req.uid, t, t);
    const id = Number(info.lastInsertRowid);
    for (const u of [req.uid, ...ids]) q.run('INSERT INTO conv_members(conv_id,user_id) VALUES(?,?)', id, u);
    return q.get('SELECT * FROM conversations WHERE id=?', id);
  });
  sendMessageInternal(req.uid, c.id, { kind: 'system', text: 'group_created' });
  res.json({ conversation: serializeConversation(req.uid, c), skipped: wanted.filter((id) => !ids.includes(id)) });
});

function loadConv(uid, id) {
  const c = q.get('SELECT * FROM conversations WHERE id=?', int(id));
  if (!c || !isMember(c.id, uid)) fail(404, 'conversation_not_found');
  return c;
}

r.get('/:id', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  res.json({ conversation: serializeConversation(req.uid, c) });
});

r.patch('/:id', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  if (req.body.title !== undefined && c.is_group) q.run('UPDATE conversations SET title=? WHERE id=?', str(req.body.title, 60), c.id);
  if (req.body.muted !== undefined) q.run('UPDATE conv_members SET muted=? WHERE conv_id=? AND user_id=?', req.body.muted ? 1 : 0, c.id, req.uid);
  if (req.body.folder !== undefined) {
    if (!['primary', 'general'].includes(req.body.folder)) fail(400, 'bad_folder');
    q.run('UPDATE conv_members SET folder=? WHERE conv_id=? AND user_id=?', req.body.folder, c.id, req.uid);
  }
  // mavzu va yo'qoladigan xabarlar — hamma a'zolar uchun; o'zgarganini chatda tizim xabari bildiradi
  if (req.body.theme !== undefined && String(req.body.theme) !== (c.theme || '')) {
    const theme = String(req.body.theme);
    if (!THEMES.includes(theme)) fail(400, 'bad_theme');
    q.run('UPDATE conversations SET theme=? WHERE id=?', theme, c.id);
    sendMessageInternal(req.uid, c.id, { kind: 'system', text: 'sys_theme', meta: JSON.stringify({ theme }) });
  }
  if (req.body.disappear !== undefined && int(req.body.disappear, 0) !== (c.disappear || 0)) {
    const sec = int(req.body.disappear, 0);
    if (!DISAPPEAR.includes(sec)) fail(400, 'bad_disappear');
    q.run('UPDATE conversations SET disappear=? WHERE id=?', sec, c.id);
    sendMessageInternal(req.uid, c.id, { kind: 'system', text: 'sys_disappear', meta: JSON.stringify({ sec }) });
  }
  res.json({ conversation: serializeConversation(req.uid, q.get('SELECT * FROM conversations WHERE id=?', c.id)) });
});

// Taxallus: chatdagi istalgan a'zoga (o'zimga ham) — shu chatning hamma a'zolariga ko'rinadi
r.post('/:id/nickname', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  const target = int(req.body.userId, 0);
  if (!isMember(c.id, target)) fail(404, 'user_not_found');
  const nick = str(req.body.nickname, 30).replace(/[\x00-\x1f]/g, '').trim();
  const prev = q.get('SELECT nickname FROM conv_members WHERE conv_id=? AND user_id=?', c.id, target).nickname;
  if (nick !== prev) {
    q.run('UPDATE conv_members SET nickname=? WHERE conv_id=? AND user_id=?', nick, c.id, target);
    sendMessageInternal(req.uid, c.id, { kind: 'system', text: 'sys_nickname', meta: JSON.stringify({ uid: target, nickname: nick }) });
  }
  res.json({ conversation: serializeConversation(req.uid, q.get('SELECT * FROM conversations WHERE id=?', c.id)) });
});

// Chat ichida qidiruv (matnli xabarlar, yangilari birinchi)
r.get('/:id/search', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  const term = str(req.query.q, 80).trim();
  if (!term) return res.json({ messages: [] });
  const hidden = q.get('SELECT hidden_before FROM conv_members WHERE conv_id=? AND user_id=?', c.id, req.uid).hidden_before;
  const like = `%${term.replace(/[\\%_]/g, (x) => `\\${x}`)}%`;
  const rows = q.all(
    `SELECT * FROM messages WHERE conv_id=? AND id>? AND deleted=0 AND kind='text' AND ${ALIVE}
       AND text LIKE ? ESCAPE '\\' ORDER BY id DESC LIMIT 60`,
    c.id, hidden, now(), like,
  );
  res.json({ messages: rows.map((m) => serializeMessage(req.uid, m)) });
});

// Chatdagi umumiy rasm/video/GIF'lar (bir marta ko'riladiganlar kirmaydi)
r.get('/:id/media', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  const before = int(req.query.before, 0) || Number.MAX_SAFE_INTEGER;
  const hidden = q.get('SELECT hidden_before FROM conv_members WHERE conv_id=? AND user_id=?', c.id, req.uid).hidden_before;
  const rows = q.all(
    `SELECT * FROM messages WHERE conv_id=? AND id<? AND id>? AND deleted=0 AND view_limit=0
       AND kind IN ('image','video','gif') AND ${ALIVE} ORDER BY id DESC LIMIT 60`,
    c.id, before, hidden, now(),
  );
  res.json({ messages: rows.map((m) => serializeMessage(req.uid, m)), more: rows.length === 60 });
});

// Guruhga a'zo qo'shish / guruhdan chiqish
r.post('/:id/members', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  if (!c.is_group) fail(400, 'not_group');
  const skipped = [];
  for (const id of (Array.isArray(req.body.userIds) ? req.body.userIds : []).map((x) => int(x))) {
    if (!miniById(id) || isBlockedEither(req.uid, id) || isMember(c.id, id)) continue;
    if (!allows(id, 'group', req.uid)) { skipped.push(id); continue; }
    q.run('INSERT OR IGNORE INTO conv_members(conv_id,user_id) VALUES(?,?)', c.id, id);
  }
  res.json({ conversation: serializeConversation(req.uid, c), skipped });
});

// Xabar so'rovini qabul qilish — endi javob yozish mumkin, "Ko'rildi" ham ko'rinadi
r.post('/:id/accept', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  const me = q.get('SELECT status, last_read FROM conv_members WHERE conv_id=? AND user_id=?', c.id, req.uid);
  if (me.status === 'request') {
    q.run("UPDATE conv_members SET status='accepted' WHERE conv_id=? AND user_id=?", c.id, req.uid);
    for (const mem of members(c.id)) {
      if (mem.user_id !== req.uid) push(mem.user_id, 'read', { conversationId: c.id, userId: req.uid, lastRead: me.last_read });
    }
  }
  res.json({ conversation: serializeConversation(req.uid, c) });
});
r.delete('/:id/members/me', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  if (c.is_group) sendMessageInternal(req.uid, c.id, { kind: 'system', text: 'left_group' });
  q.run('DELETE FROM conv_members WHERE conv_id=? AND user_id=?', c.id, req.uid);
  if (!q.get('SELECT 1 FROM conv_members WHERE conv_id=?', c.id)) q.run('DELETE FROM conversations WHERE id=?', c.id);
  res.json({ ok: true });
});

// Chatni o'chirish — faqat o'zi uchun: tarix yashiriladi, yangi xabar kelsa chat qayta paydo bo'ladi
r.delete('/:id', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  const last = q.get('SELECT MAX(id) AS m FROM messages WHERE conv_id=?', c.id).m || 0;
  q.run('UPDATE conv_members SET hidden_before=?, last_read=MAX(last_read, ?) WHERE conv_id=? AND user_id=?', last, last, c.id, req.uid);
  res.json({ ok: true });
});

r.get('/:id/messages', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  const before = int(req.query.before, 0) || Number.MAX_SAFE_INTEGER;
  const hidden = q.get('SELECT hidden_before FROM conv_members WHERE conv_id=? AND user_id=?', c.id, req.uid).hidden_before;
  const rows = q.all(
    `SELECT * FROM messages WHERE conv_id=? AND id<? AND id>? AND deleted=0 AND ${ALIVE} ORDER BY id DESC LIMIT 50`, c.id, before, hidden, now(),
  );
  res.json({ messages: rows.reverse().map((m) => serializeMessage(req.uid, m)) });
});

r.post('/:id/messages', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  const b = req.body;
  const kind = ['text', 'image', 'video', 'voice', 'post', 'like', 'file', 'location', 'gif', 'location_request'].includes(b.kind) ? b.kind : 'text';
  const text = str(b.text, 4000);
  const media = str(b.mediaUrl, 300);
  if (kind === 'text' && !text.trim()) fail(400, 'empty');
  if (['image', 'video', 'voice', 'file'].includes(kind) && !/^\/media\/[a-z0-9]{16,64}\.[a-z0-9]{2,5}$/.test(media)) fail(400, 'bad_media');
  let meta = '';
  if (kind === 'file') {
    const m = b.meta || {};
    const name = str(m.name, 120).replace(/[\\/\x00-\x1f]/g, '_').trim() || path.basename(media);
    const size = Math.max(0, int(m.size, 0));
    meta = JSON.stringify({ name, size });
  } else if (kind === 'location') {
    const m = b.meta || {};
    const lat = Number(m.lat), lng = Number(m.lng);
    if (!Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat) > 90 || Math.abs(lng) > 180) fail(400, 'bad_location');
    meta = JSON.stringify({ lat: Math.round(lat * 1e6) / 1e6, lng: Math.round(lng * 1e6) / 1e6, label: str(m.label, 120) });
  } else if (kind === 'voice') {
    // davomiylik (ms) va to'lqin shakli (0..100, ko'pi bilan 48 ta ustun)
    const m = b.meta || {};
    const dur = Math.min(15 * 60 * 1000, Math.max(0, int(m.dur, 0)));
    const wave = (Array.isArray(m.wave) ? m.wave : []).slice(0, 48).map((x) => Math.min(100, Math.max(0, int(x, 0))));
    meta = JSON.stringify({ dur, wave });
  } else if (kind === 'gif') {
    // GIF kutubxonaga yoziladi (yuboruvchining "So'nggi"siga, foydalanish soni oshadi)
    const m = b.meta || {};
    const g = gifs.useGif(req.uid, media, m.w, m.h);
    meta = JSON.stringify({ w: g.w, h: g.h, gifId: g.id });
  }
  let postId = null;
  if (kind === 'post') {
    const p = q.get('SELECT * FROM posts WHERE id=?', int(b.postId));
    if (!p || !canSeeUser(req.uid, p.user_id)) fail(404, 'post_not_found');
    postId = p.id;
  }
  let replyTo = null;
  if (b.replyTo) {
    const rm = q.get('SELECT id FROM messages WHERE id=? AND conv_id=?', int(b.replyTo), c.id);
    replyTo = rm ? rm.id : null;
  }
  // rasm/video: 1, 2 yoki 5 marta ko'riladigan (0 — doimiy, yuklab olsa bo'ladi)
  const viewLimit = ['image', 'video'].includes(kind) && [1, 2, 5].includes(int(b.viewLimit, 0)) ? int(b.viewLimit, 0) : 0;
  res.json({
    message: sendMessageInternal(req.uid, c.id, {
      kind, text, media_url: kind === 'location' ? '' : media, post_id: postId, reply_to: replyTo, meta, view_limit: viewLimit,
    }),
  });
});

// Cheklangan media'ni ochish: har ochilishda bitta ko'rish ishlatiladi; tugasa — boshqa ochilmaydi
r.post('/:id/messages/:mid/open', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  const m = q.get('SELECT * FROM messages WHERE id=? AND conv_id=? AND deleted=0', int(req.params.mid), c.id);
  if (!m) fail(404, 'message_not_found');
  if (!m.view_limit) return res.json({ mediaUrl: m.media_url, viewsLeft: null });
  if (m.user_id === req.uid) fail(403, 'view_limited');
  const v = q.get('SELECT count FROM message_views WHERE message_id=? AND user_id=?', m.id, req.uid);
  const used = v ? v.count : 0;
  if (used >= m.view_limit) fail(410, 'view_expired');
  q.run(
    `INSERT INTO message_views(message_id,user_id,count,at) VALUES(?,?,1,?)
     ON CONFLICT(message_id,user_id) DO UPDATE SET count=count+1, at=excluded.at`,
    m.id, req.uid, now(),
  );
  for (const mem of members(c.id)) push(mem.user_id, 'message_update', { message: serializeMessage(mem.user_id, m) });
  res.json({ mediaUrl: m.media_url, viewsLeft: m.view_limit - used - 1 });
});

r.post('/:id/read', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  const last = q.get('SELECT MAX(id) AS m FROM messages WHERE conv_id=?', c.id).m || 0;
  const prev = q.get('SELECT last_read FROM conv_members WHERE conv_id=? AND user_id=?', c.id, req.uid);
  q.run('UPDATE conv_members SET last_read=? WHERE conv_id=? AND user_id=?', last, c.id, req.uid);
  // o'qilmagan xabar bor edi — telefonlardagi shu suhbat bildirishnomasi olib tashlanadi
  if (prev && prev.last_read < last) pushClear(req.uid, c.id);
  const mine = q.get('SELECT status FROM conv_members WHERE conv_id=? AND user_id=?', c.id, req.uid);
  if (mine && mine.status === 'request') return res.json({ ok: true }); // so'rov: yuboruvchi "Ko'rildi"ni ko'rmaydi
  for (const mem of members(c.id)) {
    if (mem.user_id !== req.uid) push(mem.user_id, 'read', { conversationId: c.id, userId: req.uid, lastRead: last });
  }
  res.json({ ok: true });
});

r.post('/:id/messages/:mid/react', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  const m = q.get('SELECT * FROM messages WHERE id=? AND conv_id=?', int(req.params.mid), c.id);
  if (!m) fail(404, 'message_not_found');
  const emoji = str(req.body.emoji, 16);
  if (emoji) {
    q.run(`INSERT INTO message_reactions(message_id,user_id,emoji) VALUES(?,?,?)
           ON CONFLICT(message_id,user_id) DO UPDATE SET emoji=excluded.emoji`, m.id, req.uid, emoji);
  } else {
    q.run('DELETE FROM message_reactions WHERE message_id=? AND user_id=?', m.id, req.uid);
  }
  for (const mem of members(c.id)) push(mem.user_id, 'message_update', { message: serializeMessage(mem.user_id, m) });
  res.json({ message: serializeMessage(req.uid, m) });
});

// O'z matnli xabarini tahrirlash (hammada yangilanadi, "tahrirlangan" belgisi bilan)
r.patch('/:id/messages/:mid', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  const m = q.get('SELECT * FROM messages WHERE id=? AND conv_id=? AND user_id=?', int(req.params.mid), c.id, req.uid);
  if (!m || m.deleted) fail(404, 'message_not_found');
  if (m.kind !== 'text') fail(400, 'cannot_edit');
  const text = str(req.body.text, 4000);
  if (!text.trim()) fail(400, 'empty');
  if (text !== m.text) q.run('UPDATE messages SET text=?, edited_at=? WHERE id=?', text, now(), m.id);
  const row = q.get('SELECT * FROM messages WHERE id=?', m.id);
  for (const mem of members(c.id)) push(mem.user_id, 'message_update', { message: serializeMessage(mem.user_id, row) });
  res.json({ message: serializeMessage(req.uid, row) });
});

// Xabarni qaytarib olish (hamma uchun o'chirish)
r.delete('/:id/messages/:mid', (req, res) => {
  const c = loadConv(req.uid, req.params.id);
  const m = q.get('SELECT * FROM messages WHERE id=? AND conv_id=? AND user_id=?', int(req.params.mid), c.id, req.uid);
  if (!m) fail(404, 'message_not_found');
  q.run('UPDATE messages SET deleted=1 WHERE id=?', m.id);
  const row = q.get('SELECT * FROM messages WHERE id=?', m.id);
  for (const mem of members(c.id)) push(mem.user_id, 'message_update', { message: serializeMessage(mem.user_id, row) });
  res.json({ ok: true });
});

/** WebSocket orqali "yozmoqda..." signali */
function typing(uid, convId) {
  const id = int(convId);
  const me = q.get('SELECT status FROM conv_members WHERE conv_id=? AND user_id=?', id, uid);
  if (!me || me.status === 'request') return;
  for (const mem of members(id)) if (mem.user_id !== uid) push(mem.user_id, 'typing', { conversationId: id, userId: uid });
}

module.exports = r;
module.exports.directConversation = directConversation;
module.exports.sendMessageInternal = sendMessageInternal;
module.exports.serializeMessage = serializeMessage;
module.exports.typing = typing;
module.exports.userMini = userMini;
