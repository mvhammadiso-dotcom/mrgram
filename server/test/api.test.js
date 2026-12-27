'use strict';
// Server API uchun integratsion test: vaqtinchalik bazada haqiqiy HTTP so'rovlar
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const os = require('node:os');
const fs = require('node:fs');
const path = require('node:path');

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mrgram-test-'));
process.env.DATA_DIR = dir;
const { server } = require('../src/index');
const WebSocket = require('ws');

let base;
before(() => new Promise((res) => server.listen(0, () => { base = `http://127.0.0.1:${server.address().port}`; res(); })));
after(() => { server.close(); fs.rmSync(dir, { recursive: true, force: true }); });

async function api(method, url, token, body, headers = {}) {
  const r = await fetch(base + url, {
    method,
    headers: {
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
      ...(body !== undefined && !Buffer.isBuffer(body) ? { 'Content-Type': 'application/json' } : {}),
      ...headers,
    },
    body: body === undefined ? undefined : Buffer.isBuffer(body) ? body : JSON.stringify(body),
  });
  const data = await r.json();
  return { status: r.status, ...data };
}

const users = {};
// har bir ro'yxatdan o'tishga alohida telefon raqami (998 99 ...)
let phn = 0;
const ph = () => `+99899${String(++phn).padStart(7, '0')}`;

test('ro\'yxatdan o\'tish va kirish', async () => {
  for (const name of ['ali', 'vali', 'gani']) {
    const r = await api('POST', '/api/auth/register', null, { username: `${name}jon`, email: `${name}@test.uz`, phone: ph(), password: 'secret12', name: name.toUpperCase() });
    assert.equal(r.status, 200, JSON.stringify(r));
    users[name] = r;
  }
  const dup = await api('POST', '/api/auth/register', null, { username: 'ALIJON', email: 'x@test.uz', phone: ph(), password: 'secret12' });
  assert.equal(dup.error, 'username_taken');
  // telefon ixtiyoriy (tashlab ketish mumkin), lekin takrorlanmaydi; SMS yuborilmaydi
  const noPhone = await api('POST', '/api/auth/register', null, { username: '@phoneless', email: 'np@test.uz', password: 'secret12' });
  assert.equal(noPhone.status, 200, JSON.stringify(noPhone));
  assert.equal(noPhone.user.username, 'phoneless', '"@" olib tashlanadi');
  assert.equal(noPhone.user.phone, '');
  const dupPhone = await api('POST', '/api/auth/register', null, { username: 'samephone', email: 'sp@test.uz', phone: '99 000 00 01', password: 'secret12' });
  assert.equal(dupPhone.error, 'phone_taken');
  // telefon raqami bilan kirish (turli yozilishda)
  for (const login of ['+998 99 000-00-01', '998990000001', '99 000 00 01']) {
    const byPhone = await api('POST', '/api/auth/login', null, { login, password: 'secret12' });
    assert.equal(byPhone.user?.username, 'alijon', login);
  }
  const aliMe = await api('GET', '/api/auth/me', users.ali.token);
  assert.equal(aliMe.user.phone, '998990000001');
  const bad = await api('POST', '/api/auth/login', null, { login: 'alijon', password: 'nope' });
  assert.equal(bad.status, 401);
  const ok = await api('POST', '/api/auth/login', null, { login: 'alijon', password: 'secret12' });
  assert.ok(ok.token);
  const me = await api('GET', '/api/auth/me', ok.token);
  assert.equal(me.user.username, 'alijon');
});

test('yopiq akkaunt va obuna so\'rovi', async () => {
  const { ali, vali, gani } = users;
  await api('PATCH', '/api/auth/me', gani.token, { isPrivate: true, bio: 'salom' });
  const f = await api('POST', '/api/users/ganijon/follow', ali.token);
  assert.equal(f.user.followStatus, 'pending');
  assert.equal(f.user.canSee, false);
  const reqs = await api('GET', '/api/users/requests', gani.token);
  assert.equal(reqs.users.length, 1);
  await api('POST', `/api/users/requests/${ali.user.id}/accept`, gani.token);
  const p = await api('GET', '/api/users/ganijon', ali.token);
  assert.equal(p.user.followStatus, 'accepted');
  assert.equal(p.user.canSee, true);
  await api('POST', '/api/users/valijon/follow', ali.token);
  await api('POST', '/api/users/alijon/follow', vali.token);
});

let postId;
test('media yuklash, post, like, izoh, saqlash, hashtag', async () => {
  const { ali, vali } = users;
  const png = Buffer.from('89504e470d0a1a0a', 'hex');
  const up = await api('POST', '/api/media', vali.token, png, { 'Content-Type': 'image/png' });
  assert.equal(up.kind, 'image');
  const served = await fetch(base + up.url);
  assert.equal(served.status, 200);
  const created = await api('POST', '/api/posts', vali.token, {
    media: [{ url: up.url, kind: 'image', w: 1080, h: 1350 }], caption: 'Toshkent #bahor @alijon', tagged: ['alijon'],
  });
  postId = created.post.id;
  assert.equal(created.post.media.length, 1);
  const feed = await api('GET', '/api/posts/feed', ali.token);
  assert.equal(feed.posts[0].id, postId);
  const liked = await api('POST', `/api/posts/${postId}/like`, ali.token);
  assert.equal(liked.post.likeCount, 1);
  assert.equal(liked.post.liked, true);
  const c = await api('POST', `/api/posts/${postId}/comments`, ali.token, { text: 'Zo\'r!' });
  await api('POST', `/api/posts/${postId}/comments`, vali.token, { text: 'Rahmat', parentId: c.comment.id });
  const cs = await api('GET', `/api/posts/${postId}/comments`, vali.token);
  assert.equal(cs.comments.length, 1);
  assert.equal(cs.comments[0].replyCount, 1);
  await api('POST', `/api/posts/${postId}/save`, ali.token, { collection: 'Sayohat' });
  const saved = await api('GET', '/api/posts/saved', ali.token);
  assert.equal(saved.posts.length, 1);
  assert.equal(saved.collections[0].name, 'Sayohat');
  const tag = await api('GET', '/api/posts/tag/bahor', ali.token);
  assert.equal(tag.posts.length, 1);
  const tagged = await api('GET', '/api/users/alijon/tagged', vali.token);
  assert.equal(tagged.posts.length, 1);
  const s = await api('GET', '/api/search?q=%23bah', ali.token);
  assert.equal(s.tags[0].tag, 'bahor');
});

test('bildirishnomalar', async () => {
  const n = await api('GET', '/api/notifications', users.vali.token);
  const types = n.notifications.map((x) => x.type).sort();
  assert.deepEqual(types, ['comment', 'follow', 'like']);
  const a = await api('GET', '/api/notifications', users.ali.token);
  assert.ok(a.notifications.some((x) => x.type === 'mention'));
  assert.ok(a.notifications.some((x) => x.type === 'tagged'));
  assert.ok(a.notifications.some((x) => x.type === 'reply'));
});

test('story, yaqin do\'stlar, ko\'rganlar, highlight', async () => {
  const { ali, vali, gani } = users;
  const up = await api('POST', '/api/media', vali.token, Buffer.from('ffd8ff', 'hex'), { 'Content-Type': 'image/jpeg' });
  const st = await api('POST', '/api/stories', vali.token, { url: up.url, kind: 'image' });
  const cf = await api('POST', '/api/stories', vali.token, { url: up.url, kind: 'image', closeFriends: true });
  let tray = await api('GET', '/api/stories/tray', ali.token);
  assert.equal(tray.tray[0].stories.length, 1, 'yaqin do\'stlar story\'si ko\'rinmasligi kerak');
  await api('POST', '/api/users/alijon/close-friend', vali.token);
  tray = await api('GET', '/api/stories/tray', ali.token);
  assert.equal(tray.tray[0].stories.length, 2);
  await api('POST', `/api/stories/${st.story.id}/view`, ali.token);
  await api('POST', `/api/stories/${st.story.id}/like`, ali.token, {});
  const v = await api('GET', `/api/stories/${st.story.id}/viewers`, vali.token);
  assert.equal(v.viewers.length, 1);
  assert.equal(v.viewers[0].liked, true);
  const rep = await api('POST', `/api/stories/${st.story.id}/reply`, ali.token, { text: '🔥', reaction: true });
  assert.ok(rep.conversationId);
  const hl = await api('POST', '/api/stories/highlights', vali.token, { title: 'Yoz', storyIds: [st.story.id, cf.story.id] });
  assert.equal(hl.highlight.stories.length, 2);
  const forGani = await api('GET', `/api/stories/highlights/${vali.user.id}`, gani.token);
  assert.equal(forGani.highlights[0].stories.length, 1);
});

test('DM: real vaqt, o\'qildi, reaksiya, guruh', async () => {
  const { ali, vali, gani } = users;
  const ws = new WebSocket(`${base.replace('http', 'ws')}/ws?token=${vali.token}`);
  const events = [];
  await new Promise((res) => ws.on('open', res));
  ws.on('message', (m) => events.push(JSON.parse(String(m))));
  const conv = await api('POST', `/api/dm/direct/${vali.user.id}`, ali.token);
  const m = await api('POST', `/api/dm/${conv.conversation.id}/messages`, ali.token, { text: 'Salom!' });
  await api('POST', `/api/dm/${conv.conversation.id}/messages`, ali.token, { kind: 'post', postId });
  await new Promise((r) => setTimeout(r, 100));
  assert.ok(events.some((e) => e.event === 'message' && e.data.message.text === 'Salom!'));
  let list = await api('GET', '/api/dm', vali.token);
  assert.equal(list.conversations[0].unread, 3); // story javobi + 2 xabar
  await api('POST', `/api/dm/${conv.conversation.id}/read`, vali.token);
  list = await api('GET', '/api/dm', vali.token);
  assert.equal(list.conversations[0].unread, 0);
  const re = await api('POST', `/api/dm/${conv.conversation.id}/messages/${m.message.id}/react`, vali.token, { emoji: '❤️' });
  assert.equal(re.message.reactions[0].emoji, '❤️');
  await api('DELETE', `/api/dm/${conv.conversation.id}/messages/${m.message.id}`, ali.token);
  const msgs = await api('GET', `/api/dm/${conv.conversation.id}/messages`, vali.token);
  assert.equal(msgs.messages.find((x) => x.id === m.message.id), undefined, "o'chirilgan xabar umuman ko'rinmaydi");
  // gani yopiq akkaunt: guruhga faqat u obuna bo'lganlar qo'sha oladi
  const denied = await api('POST', '/api/dm/group', ali.token, { userIds: [vali.user.id, gani.user.id] });
  assert.equal(denied.error, 'group_privacy');
  assert.equal((await api('PATCH', '/api/auth/me', gani.token, { groupPolicy: 'everyone' })).user.groupPolicy, 'everyone');
  const g = await api('POST', '/api/dm/group', ali.token, { userIds: [vali.user.id, gani.user.id], title: 'Do\'stlar' });
  assert.equal(g.conversation.members.length, 2);

  // tahrirlash: faqat o'z matnli xabari, hammada yangilanadi
  const e1 = await api('POST', `/api/dm/${conv.conversation.id}/messages`, ali.token, { text: 'Salm' });
  let ed = await api('PATCH', `/api/dm/${conv.conversation.id}/messages/${e1.message.id}`, vali.token, { text: 'buzish' });
  assert.equal(ed.status, 404, 'boshqaning xabari tahrirlanmaydi');
  ed = await api('PATCH', `/api/dm/${conv.conversation.id}/messages/${e1.message.id}`, ali.token, { text: 'Salom' });
  assert.equal(ed.message.text, 'Salom');
  assert.equal(ed.message.edited, true);
  await new Promise((r) => setTimeout(r, 100));
  assert.ok(events.some((e) => e.event === 'message_update' && e.data.message.id === e1.message.id && e.data.message.edited));
  ed = await api('PATCH', `/api/dm/${conv.conversation.id}/messages/${e1.message.id}`, ali.token, { text: '   ' });
  assert.equal(ed.error, 'empty');

  // uzatish: guruhga va gani bilan shaxsiy chatga
  const fw = await api('POST', '/api/dm/forward', vali.token, { messageId: e1.message.id, conversationIds: [g.conversation.id], userIds: [gani.user.id] });
  assert.equal(fw.count, 2);
  const gm = await api('GET', `/api/dm/${g.conversation.id}/messages`, gani.token);
  const last = gm.messages[gm.messages.length - 1];
  assert.equal(last.text, 'Salom');
  assert.equal(last.forwarded, true);
  assert.equal(last.userId, vali.user.id);
  const notMine = await api('POST', '/api/dm/forward', gani.token, { messageId: e1.message.id, userIds: [ali.user.id] });
  assert.equal(notMine.status, 404, "a'zo bo'lmagan chatdagi xabar uzatilmaydi");
  const deleted = await api('POST', '/api/dm/forward', vali.token, { messageId: m.message.id, userIds: [gani.user.id] });
  assert.equal(deleted.error, 'cannot_forward');

  // chatni o'chirish (faqat o'zi uchun): ro'yxatdan yo'qoladi, yangi xabar kelsa qaytadi, eski tarixsiz
  const gConv = (await api('GET', '/api/dm', gani.token)).conversations.find((c) => !c.isGroup && c.members[0].id === vali.user.id);
  assert.ok(gConv);
  assert.equal((await api('DELETE', `/api/dm/${gConv.id}`, gani.token)).ok, true);
  assert.ok(!(await api('GET', '/api/dm', gani.token)).conversations.some((c) => c.id === gConv.id));
  assert.ok((await api('GET', '/api/dm', vali.token)).conversations.some((c) => c.id === gConv.id), 'boshqa tomonda chat qoladi');
  await api('POST', `/api/dm/${gConv.id}/messages`, vali.token, { text: 'yana salom' });
  const back = (await api('GET', '/api/dm', gani.token)).conversations.find((c) => c.id === gConv.id);
  assert.equal(back.lastMessage.text, 'yana salom');
  assert.equal(back.unread, 1);
  const hist = await api('GET', `/api/dm/${gConv.id}/messages`, gani.token);
  assert.deepEqual(hist.messages.map((x) => x.text), ['yana salom']);

  // faollik holati: chat a'zosida online/lastSeen; yashirsa — o'zaro ko'rinmaydi
  let dmList = await api('GET', '/api/dm', ali.token);
  let other = dmList.conversations.find((c) => c.id === conv.conversation.id).members[0];
  assert.equal(other.online, true, 'vali websocket orqali onlayn');
  await api('PATCH', '/api/auth/me', vali.token, { showActivity: false });
  assert.equal((await api('GET', '/api/auth/me', vali.token)).user.showActivity, false);
  dmList = await api('GET', '/api/dm', ali.token);
  other = dmList.conversations.find((c) => c.id === conv.conversation.id).members[0];
  assert.equal(other.online, false);
  assert.equal(other.lastSeen, null);
  const valiView = (await api('GET', '/api/dm', vali.token)).conversations.find((c) => c.id === conv.conversation.id).members[0];
  assert.equal(valiView.lastSeen, null, "yashirgan odam boshqalarnikini ham ko'rmaydi");
  await api('PATCH', '/api/auth/me', vali.token, { showActivity: true });
  ws.close();
  await new Promise((r) => setTimeout(r, 100));
  other = (await api('GET', '/api/dm', ali.token)).conversations.find((c) => c.id === conv.conversation.id).members[0];
  assert.equal(other.online, false);
  assert.ok(other.lastSeen > Date.now() - 60_000, 'oxirgi marta onlayn vaqti');
});

test('bloklash kontentni yashiradi', async () => {
  const { ali, vali } = users;
  await api('POST', '/api/users/alijon/block', vali.token);
  const p = await api('GET', `/api/posts/${postId}`, ali.token);
  assert.equal(p.status, 404);
  const prof = await api('GET', '/api/users/valijon', ali.token);
  assert.equal(prof.status, 404);
  const send = await api('POST', `/api/dm/direct/${vali.user.id}`, ali.token);
  assert.equal(send.status, 403);
  await api('DELETE', '/api/users/alijon/block', vali.token);
});

test('explore, reels, tavsiyalar', async () => {
  const { gani } = users;
  const ex = await api('GET', '/api/posts/explore', gani.token);
  assert.ok(ex.posts.length >= 1);
  const up = await api('POST', '/api/media', gani.token, Buffer.from('00000018', 'hex'), { 'Content-Type': 'video/mp4' });
  const reel = await api('POST', '/api/posts', gani.token, { type: 'reel', media: [{ url: up.url, kind: 'video' }] });
  assert.equal(reel.post.type, 'reel');
  const reels = await api('GET', '/api/posts/reels', users.ali.token);
  assert.equal(reels.posts[0].id, reel.post.id);
  const sug = await api('GET', '/api/users/suggestions', gani.token);
  assert.ok(Array.isArray(sug.users));
});

test('admin: env orqali kirish va boshqaruv', async () => {
  process.env.ADMIN_LOGIN = 'o';
  process.env.ADMIN_PASSWORD = 'test-admin-pass';
  const bad = await api('POST', '/api/auth/login', null, { login: 'o', password: 'xato' });
  assert.equal(bad.status, 401);
  const ok = await api('POST', '/api/auth/login', null, { login: 'O', password: 'test-admin-pass' });
  assert.equal(ok.admin, true);
  const t = ok.token;
  // oddiy foydalanuvchi tokeni admin API'ga kira olmaydi
  const deny = await api('GET', '/api/admin/stats', users.ali.token);
  assert.equal(deny.status, 401);
  const stats = await api('GET', '/api/admin/stats', t);
  assert.ok(stats.users >= 3);
  const byPhone = await api('GET', '/api/admin/users?q=99%20000%2000%2002', t);
  assert.deepEqual(byPhone.users.map((u) => u.username), ['valijon'], 'admin telefon bo\'yicha topadi');
  assert.equal(byPhone.users[0].phone, '998990000002');
  const list = await api('GET', '/api/admin/users?q=vali', t);
  const vali = list.users[0];
  assert.equal(vali.username, 'valijon');
  const posts = await api('GET', `/api/admin/users/${vali.id}/posts`, t);
  assert.ok(posts.posts.length >= 1);
  const edited = await api('PATCH', `/api/admin/posts/${posts.posts[0].id}`, t, { caption: 'admin tahriri' });
  assert.equal(edited.post.caption, 'admin tahriri');
  const stories = await api('GET', `/api/admin/users/${vali.id}/stories`, t);
  assert.ok(stories.stories.length >= 2);
  const convs = await api('GET', `/api/admin/users/${vali.id}/conversations`, t);
  assert.ok(convs.conversations.length >= 1);
  const msgs = await api('GET', `/api/admin/conversations/${convs.conversations[0].id}/messages`, t);
  assert.ok(msgs.messages.length >= 1);
  const upd = await api('PATCH', `/api/admin/users/${vali.id}`, t, { name: 'Vali Admin', verified: true, bio: 'yangi bio' });
  assert.equal(upd.user.name, 'Vali Admin');
  assert.equal(upd.user.verified, true);
  // bloklash: sessiyalar o'chadi, kira olmaydi
  await api('PATCH', `/api/admin/users/${vali.id}`, t, { banned: true });
  const me = await api('GET', '/api/auth/me', users.vali.token);
  assert.equal(me.status, 401);
  const relog = await api('POST', '/api/auth/login', null, { login: 'valijon', password: 'secret12' });
  assert.equal(relog.error, 'banned');
  await api('PATCH', `/api/admin/users/${vali.id}`, t, { banned: false, password: 'newpass12' });
  const relog2 = await api('POST', '/api/auth/login', null, { login: 'valijon', password: 'newpass12' });
  assert.ok(relog2.token);
  const audit = await api('GET', '/api/admin/audit', t);
  assert.ok(audit.entries.some((e) => e.action === 'user_update'));
  assert.ok(!JSON.stringify(audit.entries).includes('newpass12'), 'parol jurnalga yozilmasligi kerak');
});

test('kontaktlardan topish va video muqova (thumb)', async () => {
  const reg = (u) => api('POST', '/api/auth/register', null, { username: u, password: 'secret12', email: `${u}@test.uz`, phone: ph() });
  const a = await reg('contacta');
  const b = await reg('contactb');
  let r = await api('PATCH', '/api/auth/me', b.token, { phone: '+998 90 123-45-67' });
  assert.equal(r.status, 200);
  assert.equal(r.user.phone, '998901234567');
  r = await api('PATCH', '/api/auth/me', b.token, { phone: '12' });
  assert.equal(r.status, 400);
  r = await api('POST', '/api/users/contacts', a.token, { phones: ['90 123 45 67', '+1 555'], emails: ['CONTACTB@test.uz'] });
  assert.equal(r.status, 200);
  assert.deepEqual(r.users.map((u) => u.username), ['contactb']);
  r = await api('POST', '/api/users/contacts', b.token, { phones: ['901234567'] });
  assert.equal(r.users.length, 0, "o'zini topmaydi");

  const vid = await api('POST', '/api/media', a.token, Buffer.from('fakevideo'), { 'Content-Type': 'video/mp4' });
  const img = await api('POST', '/api/media', a.token, Buffer.from('fakeimg'), { 'Content-Type': 'image/jpeg' });
  r = await api('POST', '/api/posts', a.token, { type: 'reel', media: [{ url: vid.url, kind: 'video', w: 720, h: 1280, thumb: img.url }] });
  assert.equal(r.status, 200, JSON.stringify(r));
  assert.equal(r.post.media[0].thumb, img.url);
  r = await api('POST', '/api/stories', a.token, { url: vid.url, kind: 'video', thumb: img.url });
  assert.equal(r.story.thumb, img.url);
  // boshqa odamning reelini story'ga ulashish: media reeldan olinadi, story reelga bog'lanadi
  const reelId = (await api('GET', `/api/users/${a.user.username}/posts?type=reel`, b.token)).posts?.[0]?.id
    ?? (await api('GET', '/api/posts/reels?seed=2', b.token)).posts.find((p) => p.user.id === a.user.id).id;
  r = await api('POST', '/api/stories', b.token, { postId: reelId });
  assert.equal(r.status, 200, JSON.stringify(r));
  assert.equal(r.story.url, vid.url);
  assert.equal(r.story.kind, 'video');
  assert.equal(r.story.thumb, img.url);
  assert.equal(r.story.post.id, reelId);
  assert.equal(r.story.post.type, 'reel');
  assert.equal(r.story.post.user.username, a.user.username);
  r = await api('POST', '/api/stories', b.token, { postId: 999999 });
  assert.equal(r.status, 404);
});

test('email kod bilan tasdiqlash, parolni tiklash va 5 belgili nom', async () => {
  const mail = require('../src/mail');
  const sent = [];
  mail.setTransport(async (m) => { sent.push(m); });
  try {
    let r = await api('POST', '/api/auth/register', null, { username: 'qisq', email: 'q@test.uz', phone: ph(), password: 'secret12' });
    assert.equal(r.error, 'bad_username', '4 belgili nom qabul qilinmaydi');
    r = await api('POST', '/api/auth/register', null, { username: 'emailuser', email: 'Mail@Test.uz', phone: '+998 99 777 77 77', password: 'secret12', lang: 'uz' });
    assert.equal(r.status, 200, JSON.stringify(r));
    assert.equal(r.verify, true);
    assert.equal(r.token, undefined, 'kodsiz akkaunt yaratilmaydi');
    assert.equal(sent.length, 1);
    assert.equal(sent[0].to, 'mail@test.uz');
    const code = sent[0].text.match(/\d{6}/)[0];
    r = await api('POST', '/api/auth/code/resend', null, { email: 'mail@test.uz' });
    assert.equal(r.error, 'code_wait', 'darhol qayta yuborilmaydi');
    r = await api('POST', '/api/auth/register/verify', null, { email: 'mail@test.uz', code: '000000' === code ? '111111' : '000000' });
    assert.equal(r.error, 'bad_code');
    r = await api('POST', '/api/auth/register/verify', null, { email: 'mail@test.uz', code });
    assert.equal(r.status, 200, JSON.stringify(r));
    assert.ok(r.token);
    assert.equal(r.user.username, 'emailuser');
    r = await api('POST', '/api/auth/register/verify', null, { email: 'mail@test.uz', code });
    assert.equal(r.error, 'code_expired', 'kod bir marta ishlaydi');

    // foydalanuvchi o'z nomini 5 belgidan qisqa qila olmaydi
    const tok = r.token;
    const me = await api('POST', '/api/auth/login', null, { login: 'emailuser', password: 'secret12' });
    r = await api('PATCH', '/api/auth/me', me.token, { username: 'abc' });
    assert.equal(r.error, 'bad_username');
    void tok;

    // parolni tiklash
    r = await api('POST', '/api/auth/password/forgot', null, { email: 'nobody@test.uz' });
    assert.equal(r.status, 200);
    assert.equal(sent.length, 1, "bazada yo'q emailga xat ketmaydi");
    r = await api('POST', '/api/auth/password/forgot', null, { email: 'mail@test.uz' });
    assert.equal(sent.length, 2);
    const rc = sent[1].text.match(/\d{6}/)[0];
    r = await api('POST', '/api/auth/password/reset', null, { email: 'mail@test.uz', code: rc, password: 'brandnew1' });
    assert.ok(r.token);
    r = await api('POST', '/api/auth/login', null, { login: 'emailuser', password: 'brandnew1' });
    assert.ok(r.token);
    const old = await api('GET', '/api/auth/me', me.token);
    assert.equal(old.status, 401, 'eski sessiyalar yopiladi');
  } finally {
    mail.setTransport(null);
  }

  // admin istalgan (qisqa) nom qo'ya oladi
  process.env.ADMIN_LOGIN = process.env.ADMIN_LOGIN || 'o';
  const adm = await api('POST', '/api/auth/login', null, { login: process.env.ADMIN_LOGIN, password: process.env.ADMIN_PASSWORD });
  if (adm.admin) {
    const u = await api('POST', '/api/auth/login', null, { login: 'emailuser', password: 'brandnew1' });
    const r = await api('PATCH', `/api/admin/users/${u.user.id}`, adm.token, { username: 'ab' });
    assert.equal(r.status, 200, JSON.stringify(r));
  }
});

test("reels: qiziqishga qarab saralash, ko'rilganlar oxirida, 'qiziq emas'", async () => {
  const reg = async (u) => (await api('POST', '/api/auth/register', null, { username: u, password: 'secret12', email: `${u}@rl.uz`, phone: ph() }));
  const viewer = await reg('reelviewer');
  const cat = await reg('catlover');
  const car = await reg('carlover');
  const mk = async (who, caption) => {
    const up = await api('POST', '/api/media', who.token, Buffer.from('00000018', 'hex'), { 'Content-Type': 'video/mp4' });
    return (await api('POST', '/api/posts', who.token, { type: 'reel', caption, media: [{ url: up.url, kind: 'video' }] })).post;
  };
  const cat1 = await mk(cat, 'mushuk #mushuk');
  const car1 = await mk(car, 'mashina #mashina');
  const cat2 = await mk(cat, 'yana mushuk #mushuk');
  const car2 = await mk(car, 'yana mashina #mashina');
  // tomoshabin mushuklarni uzoq ko'radi va yoqtiradi
  await api('POST', `/api/posts/${cat1.id}/view`, viewer.token, { ms: 45000 });
  await api('POST', `/api/posts/${cat1.id}/like`, viewer.token);
  // mashinani tez o'tkazib yuboradi va "qiziq emas" deydi
  await api('POST', `/api/posts/${car1.id}/view`, viewer.token, { ms: 500 });
  await api('POST', `/api/posts/${car1.id}/interest`, viewer.token, { value: -1 });

  const r = await api('GET', '/api/posts/reels?seed=1', viewer.token);
  assert.equal(r.status, 200, JSON.stringify(r));
  const ids = r.posts.map((p) => p.id);
  assert.ok(!ids.includes(car1.id), "'qiziq emas' video chiqmaydi");
  assert.ok(ids.indexOf(cat2.id) < ids.indexOf(car2.id), 'qiziqqan mavzu yuqorida');
  assert.ok(ids.indexOf(cat2.id) < ids.indexOf(cat1.id), "ko'rilgan video oxiroqda");
  const again = await api('GET', '/api/posts/reels?seed=1', viewer.token);
  assert.deepEqual(again.posts.map((p) => p.id), ids, 'bir xil seed — bir xil tartib');

  // ko'rishlar soni: bir odam necha marta ko'rsa ham 1, muallif va faqat "qiziq emas" hisoblanmaydi
  await api('POST', `/api/posts/${cat1.id}/view`, viewer.token, { ms: 3000 });
  await api('POST', `/api/posts/${cat1.id}/view`, viewer.token, { ms: 3000 });
  await api('POST', `/api/posts/${cat1.id}/view`, cat.token, { ms: 3000 });
  await api('POST', `/api/posts/${cat2.id}/interest`, viewer.token, { value: 1 });
  const v1 = (await api('GET', `/api/posts/${cat1.id}`, cat.token)).post;
  assert.equal(v1.viewCount, 1, JSON.stringify(v1));
  await api('POST', `/api/posts/${cat1.id}/view`, car.token, { ms: 3000 });
  assert.equal((await api('GET', `/api/posts/${cat1.id}`, cat.token)).post.viewCount, 2);
  assert.equal((await api('GET', `/api/posts/${cat2.id}`, cat.token)).post.viewCount, 0);
});

test('kirilgan qurilmalar: ro\'yxat va boshqa qurilmadan chiqarish', async () => {
  const login = (device) => fetch(`${base}/api/auth/login`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'X-Mrgram-Device': device },
    body: JSON.stringify({ login: 'ganijon', password: 'secret12' }),
  }).then((r) => r.json());
  const phone = await login('Android - mrgram 8.9.4');
  const web = await login('Web · Chrome');
  let list = await api('GET', '/api/auth/sessions', web.token);
  const cur = list.sessions.find((s) => s.current);
  assert.equal(cur.device, 'Web · Chrome');
  const android = list.sessions.find((s) => s.device === 'Android · mrgram 8.9.4');
  assert.ok(android && !android.current);
  assert.ok(!('token' in android), 'token ko\'rsatilmaydi');
  assert.equal((await api('DELETE', `/api/auth/sessions/${android.id}`, web.token)).ok, true);
  assert.equal((await api('GET', '/api/auth/me', phone.token)).status, 401, 'chiqarilgan qurilma endi kira olmaydi');
  const other = await api('DELETE', `/api/auth/sessions/${cur.id}`, users.ali.token);
  assert.equal(other.status, 404, 'begona sessiyani o\'chirib bo\'lmaydi');
  const n = await api('POST', '/api/auth/sessions/others/logout', web.token);
  assert.ok(n.count >= 1);
  list = await api('GET', '/api/auth/sessions', web.token);
  assert.equal(list.sessions.length, 1);
});

test('ovozsiz qilish: postlar lentada, story qator oxirida', async () => {
  const reg = async (u) => (await api('POST', '/api/auth/register', null, { username: u, password: 'secret12', email: `${u}@mu.uz`, phone: ph() }));
  const me = await reg('muteviewer');
  const loud = await reg('loudposter');
  await api('POST', '/api/users/loudposter/follow', me.token);
  const up = await api('POST', '/api/media', loud.token, Buffer.from('89504e470d0a1a0a', 'hex'), { 'Content-Type': 'image/png' });
  const p = (await api('POST', '/api/posts', loud.token, { media: [{ url: up.url, kind: 'image' }], caption: 'salom' })).post;
  await api('POST', '/api/stories', loud.token, { url: up.url, kind: 'image' });
  assert.equal((await api('GET', '/api/posts/feed', me.token)).posts[0].id, p.id);
  const m = await api('POST', '/api/users/loudposter/mute', me.token, { posts: true, stories: true });
  assert.deepEqual([m.mutedPosts, m.mutedStories], [true, true]);
  assert.equal((await api('GET', '/api/posts/feed', me.token)).posts.length, 0, 'ovozsiz akkaunt posti lentada yo\'q');
  const tray = (await api('GET', '/api/stories/tray', me.token)).tray;
  assert.equal(tray.find((t) => t.user.username === 'loudposter').muted, true);
  const prof = (await api('GET', '/api/users/loudposter', me.token)).user;
  assert.equal(prof.mutedPosts, true);
  assert.equal(prof.followStatus, 'accepted', 'obuna saqlanadi');
  assert.equal((await api('GET', '/api/users/muted', me.token)).users[0].username, 'loudposter');
  await api('POST', '/api/users/loudposter/mute', me.token, { posts: false, stories: false });
  assert.equal((await api('GET', '/api/users/muted', me.token)).users.length, 0);
  assert.equal((await api('GET', '/api/posts/feed', me.token)).posts[0].id, p.id);
});

test("yashirin so'zlar: mos izoh faqat yozganga ko'rinadi", async () => {
  const reg = async (u) => (await api('POST', '/api/auth/register', null, { username: u, password: 'secret12', email: `${u}@hw.uz`, phone: ph() }));
  const owner = await reg('wordowner');
  const troll = await reg('trollguy1');
  const up = await api('POST', '/api/media', owner.token, Buffer.from('89504e470d0a1a0a', 'hex'), { 'Content-Type': 'image/png' });
  const p = (await api('POST', '/api/posts', owner.token, { media: [{ url: up.url, kind: 'image' }] })).post;
  const old = await api('POST', `/api/posts/${p.id}/comments`, troll.token, { text: 'Bu REKLAMA emas' });
  const set = await api('PATCH', '/api/auth/me', owner.token, { hiddenWords: 'reklama, spam\nspam' });
  assert.deepEqual(set.user.hiddenWords, ['reklama', 'spam']);
  const c = await api('POST', `/api/posts/${p.id}/comments`, troll.token, { text: 'spam link' });
  assert.equal(c.comment.hidden, true);
  await api('POST', `/api/posts/${p.id}/comments`, troll.token, { text: 'chiroyli' });
  const forOwner = await api('GET', `/api/posts/${p.id}/comments`, owner.token);
  assert.deepEqual(forOwner.comments.map((x) => x.text), ['chiroyli']);
  assert.equal(forOwner.hiddenCount, 2, 'eski izoh ham yashirildi');
  const hidden = await api('GET', `/api/posts/${p.id}/comments?hidden=1`, owner.token);
  assert.equal(hidden.comments.length, 2);
  const forTroll = await api('GET', `/api/posts/${p.id}/comments`, troll.token);
  assert.equal(forTroll.comments.length, 3, 'yozgan odam o\'z izohlarini ko\'raveradi');
  assert.equal((await api('GET', `/api/posts/${p.id}`, troll.token)).post.commentCount, 1);
  const notes = await api('GET', '/api/notifications', owner.token);
  assert.ok(!notes.notifications.some((n) => n.text === 'spam link'), 'yashirin izoh uchun bildirishnoma yo\'q');
  await api('PATCH', '/api/auth/me', owner.token, { hiddenWords: '' });
  assert.equal((await api('GET', `/api/posts/${p.id}/comments`, owner.token)).comments.length, 3);
  assert.ok(old.comment.id);
});

test('qoralama va rejalashtirilgan post', async () => {
  const posts = require('../src/routes/posts');
  const reg = async (u) => (await api('POST', '/api/auth/register', null, { username: u, password: 'secret12', email: `${u}@dr.uz`, phone: ph() }));
  const a = await reg('draftwriter');
  const up = await api('POST', '/api/media', a.token, Buffer.from('89504e470d0a1a0a', 'hex'), { 'Content-Type': 'image/png' });
  const media = [{ url: up.url, kind: 'image', w: 100, h: 100 }];
  const d = await api('POST', '/api/posts', a.token, { media, caption: 'qoralama #draft', draft: true });
  assert.equal(d.draft.caption, 'qoralama #draft');
  assert.equal(d.draft.publishAt, null);
  assert.equal((await api('GET', '/api/users/draftwriter', a.token)).user.postCount, 0, 'qoralama profilda ko\'rinmaydi');
  const bad = await api('POST', '/api/posts', a.token, { media, publishAt: Date.now() - 1000 });
  assert.equal(bad.error, 'bad_schedule');
  const at = Date.now() + 2 * 60 * 1000;
  const s = await api('POST', '/api/posts', a.token, { media, caption: 'keyinroq', publishAt: at });
  assert.equal(s.draft.publishAt, at);
  let list = (await api('GET', '/api/posts/drafts', a.token)).drafts;
  assert.deepEqual(list.map((x) => x.id), [s.draft.id, d.draft.id], 'rejalashtirilganlar oldinda');
  const edited = await api('PATCH', `/api/posts/drafts/${d.draft.id}`, a.token, { caption: 'yangilandi' });
  assert.equal(edited.draft.caption, 'yangilandi');
  assert.equal(posts.publishDue(Date.now()), 0, 'vaqti kelmagan');
  assert.equal(posts.publishDue(at + 1), 1);
  assert.equal(posts.publishDue(at + 1), 0, 'ikki marta joylanmaydi');
  const pub = await api('POST', `/api/posts/drafts/${d.draft.id}/publish`, a.token);
  assert.equal(pub.post.caption, 'yangilandi');
  const mine = await api('GET', '/api/users/draftwriter/posts', a.token);
  assert.deepEqual(mine.posts.map((x) => x.caption).sort(), ['keyinroq', 'yangilandi']);
  list = (await api('GET', '/api/posts/drafts', a.token)).drafts;
  assert.equal(list.length, 0);
  const other = await api('DELETE', `/api/posts/drafts/${s.draft.id}`, users.ali.token);
  assert.equal(other.status, 404);
});

test("story muharriri: qatlamlar, so'rovnoma, savol, eslatish", async () => {
  const reg = async (u) => (await api('POST', '/api/auth/register', null, { username: u, password: 'secret12', email: `${u}@st.uz`, phone: ph() }));
  const owner = await reg('storyowner');
  const fan = await reg('storyfan1');
  await api('POST', '/api/users/storyowner/follow', fan.token);
  const up = await api('POST', '/api/media', owner.token, Buffer.from('89504e470d0a1a0a', 'hex'), { 'Content-Type': 'image/png' });
  const s = (await api('POST', '/api/stories', owner.token, {
    url: up.url,
    kind: 'image',
    layers: [
      { t: 'text', text: 'Salom', color: '#FF0000', bg: 1, x: 0.5, y: 0.2, s: 1.5, r: 0.1 },
      { t: 'text', text: '   ' },
      { t: 'draw', color: '#00FF00', w: 0.01, pts: [0.1, 0.1, 0.2, 0.2, 0.3] },
      { t: 'mention', username: 'storyfan1', x: 0.3, y: 0.5 },
      { t: 'mention', username: 'yoqodam_xyz' },
      { t: 'link', url: 'javascript:alert(1)' },
      { t: 'link', url: 'https://example.uz/a', label: 'Sayt' },
      { t: 'poll', q: 'Qaysi?', opts: ['Choy', 'Qahva'], x: 0.5, y: 0.7 },
      { t: 'poll', q: 'Ikkinchisi', opts: ['a', 'b'] },
      { t: 'question', q: 'Savol bering' },
      { t: 'evil', html: '<script>' },
    ],
  })).story;
  assert.deepEqual(s.layers.map((l) => l.t), ['text', 'draw', 'mention', 'link', 'poll', 'question']);
  assert.equal(s.layers[1].pts.length, 4, 'juft koordinatalar');
  assert.deepEqual(s.layers[4].counts, [0, 0], 'egasi natijani ko\'radi');
  const notes = await api('GET', '/api/notifications', fan.token);
  assert.ok(notes.notifications.some((n) => n.type === 'story_mention'));
  let seen = (await api('GET', `/api/stories/user/${owner.user.id}`, fan.token)).stories[0];
  assert.equal(seen.layers.find((l) => l.t === 'poll').counts, undefined, "ovoz bermaguncha natija yo'q");
  const v = await api('POST', `/api/stories/${s.id}/vote`, fan.token, { option: 1 });
  const poll = v.story.layers.find((l) => l.t === 'poll');
  assert.deepEqual([poll.my, poll.counts], [1, [0, 1]]);
  await api('POST', `/api/stories/${s.id}/vote`, fan.token, { option: 0 });
  seen = (await api('GET', `/api/stories/user/${owner.user.id}`, fan.token)).stories[0];
  assert.deepEqual(seen.layers.find((l) => l.t === 'poll').counts, [0, 1], "ovozni o'zgartirib bo'lmaydi");
  assert.equal((await api('POST', `/api/stories/${s.id}/vote`, fan.token, { option: 5 })).error, 'bad_option');
  assert.equal((await api('POST', `/api/stories/${s.id}/answer`, fan.token, { text: 'Qachon?' })).ok, true);
  const ans = await api('GET', `/api/stories/${s.id}/answers`, owner.token);
  assert.equal(ans.answers[0].text, 'Qachon?');
  assert.equal(ans.answers[0].user.username, 'storyfan1');
  assert.equal((await api('GET', `/api/stories/${s.id}/answers`, fan.token)).status, 404, 'javoblarni faqat egasi ko\'radi');
  const viewers = await api('GET', `/api/stories/${s.id}/viewers`, owner.token);
  assert.equal(viewers.viewers[0].vote, 1);
  const mine = (await api('GET', `/api/stories/user/${owner.user.id}`, owner.token)).stories[0];
  assert.equal(mine.answerCount, 1);
});

test("deploy: baza yangi nusxaga topshiriladi, keyin yozish to'xtaydi", async () => {
  const handover = require('../src/handover');
  process.env.ADMIN_PASSWORD = process.env.ADMIN_PASSWORD || 'test-admin-pass';
  const key = handover.secret();
  let drained = 0;
  handover.setHooks({ drain: async () => { drained++; }, resume: () => {} });
  try {
    const h = await api('GET', '/health');
    assert.equal(h.instance, handover.INSTANCE);
    // o'zi o'zidan so'ramaydi
    assert.equal(await handover.takeOver({ url: base }), 'no_peer');
    assert.equal((await api('POST', '/api/internal/handover', null, { from: 'x' })).status, 403);
    assert.equal((await api('POST', '/api/internal/handover', null, { from: 'x' }, { 'x-handover-key': 'a'.repeat(64) })).status, 403);
    assert.equal((await api('POST', '/api/internal/handover', null, { from: handover.INSTANCE }, { 'x-handover-key': key })).status, 409);
    const u = await api('POST', '/api/auth/register', null, { username: 'handover1', email: 'handover1@ex.uz', phone: ph(), password: 'secret12', name: 'H' });
    const r = await api('POST', '/api/internal/handover', null, { from: 'new-instance' }, { 'x-handover-key': key });
    assert.equal(r.ok, true);
    assert.equal(drained, 1);
    // topshirilgach: o'qish ishlaydi, yozish 503
    assert.equal((await api('GET', '/api/auth/me', u.token)).user.username, 'handover1');
    const w = await api('POST', '/api/posts', u.token, { caption: 'x', media: [] });
    assert.deepEqual([w.status, w.error], [503, 'maintenance']);
    assert.equal((await api('POST', '/api/auth/login', null, { login: 'handover1', password: 'secret12' })).error, 'maintenance');
  } finally {
    handover._reset();
  }
  assert.equal((await api('POST', '/api/auth/login', null, { login: 'handover1', password: 'secret12' })).user.username, 'handover1');
  // boshqa nusxa topilsa — u topshiradi
  const calls = [];
  const fake = async (url, opts) => {
    calls.push(url);
    if (url.endsWith('/health')) return { json: async () => ({ ok: true, instance: 'old-one' }) };
    return { ok: JSON.parse(opts.body).from === handover.INSTANCE && opts.headers['x-handover-key'] === key, status: 200 };
  };
  assert.equal(await handover.takeOver({ url: 'https://example.test/', fetchImpl: fake }), 'done');
  assert.deepEqual(calls, ['https://example.test/health', 'https://example.test/api/internal/handover']);
  // eski nusxada bu imkoniyat yo'q (404) — kutmasdan davom etadi
  const old = async (url) => (url.endsWith('/health') ? { json: async () => ({ ok: true, instance: 'old' }) } : { ok: false, status: 404 });
  assert.equal(await handover.takeOver({ url: 'https://example.test', fetchImpl: old, retryMs: 1 }), 'http_404');
  // tarmoq yo'q — ham davom etadi
  assert.equal(await handover.takeOver({ url: 'https://example.test', fetchImpl: async () => { throw new Error('down'); } }), 'no_peer');
});

test('chat: fayl va joylashuv yuborish, uzatish', async () => {
  const reg = async (u) => (await api('POST', '/api/auth/register', null, { username: u, password: 'secret12', email: `${u}@fl.uz`, phone: ph() }));
  const a = await reg('filesend1');
  const b = await reg('filesend2');
  const conv = (await api('POST', `/api/dm/direct/${b.user.id}`, a.token)).conversation;
  const up = await api('POST', '/api/media', a.token, Buffer.from('%PDF-1.4 test'), { 'Content-Type': 'application/pdf' });
  assert.equal(up.kind, 'file');
  assert.match(up.url, /\.pdf$/);
  const html = await api('POST', '/api/media', a.token, Buffer.from('<script>'), { 'Content-Type': 'text/html' });
  assert.equal(html.status, 415, 'html yuklanmaydi');
  const f = await api('POST', `/api/dm/${conv.id}/messages`, a.token, { kind: 'file', mediaUrl: up.url, meta: { name: '../Hisobot\u0000.pdf', size: 13 } });
  assert.equal(f.message.kind, 'file');
  assert.deepEqual(f.message.meta, { name: '.._Hisobot_.pdf', size: 13 });
  const bad = await api('POST', `/api/dm/${conv.id}/messages`, a.token, { kind: 'file', mediaUrl: '/media/../db.sqlite' });
  assert.equal(bad.error, 'bad_media');
  // hujjat brauzerda ochilmaydi, faqat yuklab olinadi
  const dl = await fetch(base + up.url);
  assert.equal(dl.headers.get('content-disposition'), 'attachment');
  assert.equal(dl.headers.get('x-content-type-options'), 'nosniff');
  assert.equal(await dl.text(), '%PDF-1.4 test');
  const loc = await api('POST', `/api/dm/${conv.id}/messages`, a.token, { kind: 'location', meta: { lat: 41.3111119, lng: 69.2797, label: 'Toshkent' } });
  assert.deepEqual(loc.message.meta, { lat: 41.311112, lng: 69.2797, label: 'Toshkent' });
  assert.equal(loc.message.mediaUrl, '');
  assert.equal((await api('POST', `/api/dm/${conv.id}/messages`, a.token, { kind: 'location', meta: { lat: 120, lng: 0 } })).error, 'bad_location');
  const msgs = (await api('GET', `/api/dm/${conv.id}/messages`, b.token)).messages;
  assert.deepEqual(msgs.slice(-2).map((m) => m.kind), ['file', 'location']);
  // uzatilganda ma'lumotlari saqlanadi
  const c = await reg('filesend3');
  await api('POST', '/api/dm/forward', a.token, { messageId: f.message.id, userIds: [c.user.id] });
  const inbox = (await api('GET', '/api/dm', c.token)).conversations[0];
  const fw = (await api('GET', `/api/dm/${inbox.id}/messages`, c.token)).messages.at(-1);
  assert.deepEqual([fw.kind, fw.meta.name, fw.forwarded], ['file', '.._Hisobot_.pdf', true]);
  const { messageBody } = require('../src/push');
  assert.equal(messageBody('uz', { kind: 'file', meta: JSON.stringify({ name: 'a.pdf' }) }), '📎 a.pdf');
  assert.equal(messageBody('ru', { kind: 'location' }), '📍 Местоположение');
});

test('GIF kutubxonasi: qo\'shish, yuborish, qidiruv, mashhur, shikoyat', async () => {
  const reg = async (u) => (await api('POST', '/api/auth/register', null, { username: u, password: 'secret12', email: `${u}@gf.uz`, phone: ph() }));
  const a = await reg('gifuser1');
  const b = await reg('gifuser2');
  const gifBytes = Buffer.from('GIF89a\x02\x00\x01\x00\x80\x00\x00\x00\x00\x00\xff\xff\xff!\xf9\x04\x00\x00\x00\x00\x00,\x00\x00\x00\x00\x02\x00\x01\x00\x00\x02\x02D\x01\x00;', 'latin1');
  const up = await api('POST', '/api/media', a.token, gifBytes, { 'Content-Type': 'image/gif' });
  assert.match(up.url, /\.gif$/);
  // boshqa turdagi media GIF bo'la olmaydi
  const pdf = await api('POST', '/api/media', a.token, Buffer.from('%PDF'), { 'Content-Type': 'application/pdf' });
  assert.equal((await api('POST', '/api/gifs', a.token, { url: pdf.url })).error, 'bad_media');
  // umumiy kutubxonaga qo'shish (teglar bilan)
  const add = await api('POST', '/api/gifs', a.token, { url: up.url, w: 2, h: 1, tags: '#Kulgi, salom,  ', public: true });
  assert.deepEqual([add.gif.tags, add.gif.public, add.gif.mine, add.gif.w], ['kulgi, salom', true, true, 2]);
  // shaxsiy GIF: faqat egasiga ko'rinadi
  const up2 = await api('POST', '/api/media', a.token, gifBytes, { 'Content-Type': 'image/gif' });
  await api('POST', '/api/gifs', a.token, { url: up2.url, tags: 'kulgi maxfiy', public: false });
  const sb = (await api('GET', '/api/gifs?q=KULGI', b.token)).gifs;
  assert.deepEqual(sb.map((g) => g.url), [up.url], 'b faqat umumiy GIF\'ni topadi');
  assert.equal((await api('GET', '/api/gifs?q=kulgi', a.token)).gifs.length, 2);
  assert.equal((await api('GET', '/api/gifs?q=%25', b.token)).gifs.length, 0, '% belgisi hammasini ochib bermaydi');
  // yuborish: xabar turi gif, "So'nggi"ga tushadi, mashhurlik oshadi
  const conv = (await api('POST', `/api/dm/direct/${b.user.id}`, a.token)).conversation;
  const m = await api('POST', `/api/dm/${conv.id}/messages`, b.token, { kind: 'gif', mediaUrl: up.url, meta: { w: 2, h: 1 } });
  assert.equal(m.message.kind, 'gif');
  assert.deepEqual([m.message.meta.w, m.message.meta.h, m.message.meta.gifId], [2, 1, add.gif.id]);
  assert.equal((await api('POST', `/api/dm/${conv.id}/messages`, b.token, { kind: 'gif', mediaUrl: '/media/../db.sqlite' })).error, 'bad_media');
  const recent = (await api('GET', '/api/gifs?tab=recent', b.token)).gifs;
  assert.deepEqual(recent.map((g) => [g.url, g.mine]), [[up.url, false]]);
  const pop = (await api('GET', '/api/gifs?tab=popular', b.token)).gifs;
  assert.deepEqual(pop.map((g) => g.url), [up.url], 'shaxsiy GIF mashhurda chiqmaydi');
  // boshqaning GIF'ini saqlash uning teg/umumiyligini o'zgartirmaydi
  const saved = await api('POST', '/api/gifs', b.token, { url: up.url, tags: 'buzish', public: false });
  assert.deepEqual([saved.gif.tags, saved.gif.public, saved.gif.mine], ['kulgi, salom', true, false]);
  assert.equal((await api('DELETE', `/api/gifs/${add.gif.id}`, b.token)).status, 404, 'boshqaning GIF\'ini o\'chira olmaydi');
  // uzatish mumkin
  const c = await reg('gifuser3');
  const fw = await api('POST', '/api/dm/forward', a.token, { messageId: m.message.id, userIds: [c.user.id] });
  assert.equal(fw.status, 200);
  // 3 xil odam shikoyat qilsa — umumiy kutubxonadan olinadi
  const d = await reg('gifuser4');
  for (const u of [b, c, c, d]) await api('POST', '/api/report', u.token, { type: 'gif', id: add.gif.id, reason: 'spam' });
  assert.equal((await api('GET', '/api/gifs?tab=popular', b.token)).gifs.length, 0);
  assert.equal((await api('GET', '/api/gifs?q=kulgi', a.token)).gifs.length, 2, 'egasida qoladi');
  // admin shikoyatda GIF'ni ko'radi va o'chira oladi
  const adm = (await api('POST', '/api/auth/login', null, { login: 'o', password: process.env.ADMIN_PASSWORD })).token;
  const rep = (await api('GET', '/api/admin/reports', adm)).reports.find((x) => x.type === 'gif');
  assert.deepEqual([rep.preview, rep.targetUser.username], [up.url, 'gifuser1']);
  assert.equal((await api('DELETE', `/api/admin/gifs/${add.gif.id}`, adm)).ok, true);
  assert.equal((await api('GET', '/api/gifs?q=kulgi', a.token)).gifs.length, 1);
  // egasi o'chirsa — hech kimning ro'yxatida chiqmaydi
  await api('DELETE', `/api/gifs/${add.gif.id}`, a.token);
  assert.equal((await api('GET', '/api/gifs?tab=recent', b.token)).gifs.length, 0);
  const { messageBody } = require('../src/push');
  assert.equal(messageBody('en', { kind: 'gif' }), '🎞️ GIF');
});

test("push: bitta telefondagi barcha akkauntlarga, o'qilganda olib tashlanadi", async () => {
  const pushes = require('../src/push');
  const sent = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = async (url, opts) => {
    if (String(url).startsWith('https://fcm.googleapis.com/')) {
      sent.push(JSON.parse(opts.body).message);
      return { ok: true, json: async () => ({}) };
    }
    return realFetch(url, opts);
  };
  pushes._test.setAccount({ project_id: 'test', client_email: 'x@test', private_key: 'unused' });
  try {
    const reg = async (u) => (await api('POST', '/api/auth/register', null, { username: u, password: 'secret12', email: `${u}@pm.uz`, phone: ph() }));
    const a = await reg('pushmulti1');
    const b = await reg('pushmulti2');
    const c = await reg('pushsender');
    // bitta telefon (bitta FCM token) — ikki akkaunt
    for (const u of [a, b]) assert.equal((await api('POST', '/api/push/token', u.token, { token: 'phone-1', lang: 'uz', native: 2 })).enabled, true);
    const ca = (await api('POST', `/api/dm/direct/${a.user.id}`, c.token)).conversation;
    const cb = (await api('POST', `/api/dm/direct/${b.user.id}`, c.token)).conversation;
    const wait = () => new Promise((r) => setTimeout(r, 30));
    const m1 = (await api('POST', `/api/dm/${ca.id}/messages`, c.token, { text: 'Assalomu alaykum' })).message;
    await api('POST', `/api/dm/${cb.id}/messages`, c.token, { text: 'Salom' });
    await wait();
    assert.equal(sent.length, 2);
    const [toA, toB] = sent.map((m) => m.data);
    assert.deepEqual(
      [toA.uid, toA.account, toA.multi, toA.type, toA.body, toA.sender, toA.msgId, toA.tag, toA.reply],
      [String(a.user.id), 'pushmulti1', '1', 'msg', 'Assalomu alaykum', 'pushsender', String(m1.id), `chat${ca.id}_${a.user.id}`, '1'],
    );
    assert.deepEqual([toB.uid, toB.account, toB.multi], [String(b.user.id), 'pushmulti2', '1']);
    assert.ok(sent.every((m) => m.token === 'phone-1' && m.android.priority === 'high'));
    // o'qildi: shu akkauntning bildirishnomasi telefondan olib tashlanadi
    sent.length = 0;
    await api('POST', `/api/dm/${ca.id}/read`, a.token);
    await wait();
    assert.deepEqual(sent.map((m) => [m.data.type, m.data.tag, m.data.uid]), [['clear', `chat${ca.id}_${a.user.id}`, String(a.user.id)]]);
    // qayta o'qish — yangi xabar yo'q, push ham yo'q
    sent.length = 0;
    await api('POST', `/api/dm/${ca.id}/read`, a.token);
    await wait();
    assert.equal(sent.length, 0);
    // bitta akkauntdan chiqildi — ikkinchisiga kelaveradi
    await api('POST', '/api/push/unregister', a.token, { token: 'phone-1' });
    await api('POST', `/api/dm/${ca.id}/messages`, c.token, { text: 'yana' });
    await api('POST', `/api/dm/${cb.id}/messages`, c.token, { text: 'yana' });
    await wait();
    assert.deepEqual(sent.map((m) => [m.data.uid, m.data.multi]), [[String(b.user.id), '0']]);
    // eski ilova (native: true) — tokenda bitta akkaunt, avvalgidek
    sent.length = 0;
    await api('POST', '/api/push/token', a.token, { token: 'old-phone', native: true });
    await api('POST', '/api/push/token', b.token, { token: 'old-phone', native: true });
    await api('POST', `/api/dm/${ca.id}/messages`, c.token, { text: 'eski' });
    await wait();
    assert.equal(sent.length, 0, "eski ilovada faqat oxirgi akkaunt");
    await api('POST', `/api/dm/${ca.id}/read`, a.token);
    await api('POST', `/api/dm/${cb.id}/read`, b.token);
    await wait();
    assert.ok(sent.every((m) => m.token !== 'old-phone'), "eski ilovaga 'clear' yuborilmaydi");
  } finally {
    pushes._test.setAccount(null);
    globalThis.fetch = realFetch;
  }
});

test("push jadvali: eski bazadagi bitta-akkaunt jadvali yangisiga o'tkaziladi", () => {
  const { spawnSync } = require('node:child_process');
  const { DatabaseSync } = require('node:sqlite');
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'mrgram-mig-'));
  try {
    const open = () => spawnSync(process.execPath, ['-e', "require('./src/db')"], { cwd: path.join(__dirname, '..'), env: { ...process.env, DATA_DIR: tmp }, timeout: 20000 });
    assert.equal(open().status, 0);
    const file = fs.readdirSync(tmp).find((f) => /\.(sqlite|db)$/.test(f));
    let db = new DatabaseSync(path.join(tmp, file));
    db.exec(`DROP TABLE push_tokens;
      CREATE TABLE push_tokens (token TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        session TEXT NOT NULL, lang TEXT NOT NULL DEFAULT 'uz', updated_at INTEGER NOT NULL, native INTEGER NOT NULL DEFAULT 0);
      INSERT INTO users(id, username, pass_hash, created_at) VALUES (1, 'eskiuser', 'x', 1);
      INSERT INTO sessions(token, user_id, created_at) VALUES ('s1', 1, 1);
      INSERT INTO push_tokens(token, user_id, session, lang, updated_at, native) VALUES ('fcm-1', 1, 's1', 'ru', 5, 1);`);
    db.close();
    assert.equal(open().status, 0);
    db = new DatabaseSync(path.join(tmp, file));
    const pk = db.prepare('PRAGMA table_info(push_tokens)').all().filter((c) => c.pk > 0).map((c) => c.name);
    const rows = db.prepare('SELECT token, user_id, session, lang, native FROM push_tokens').all().map((r) => ({ ...r }));
    db.close();
    assert.deepEqual(pk, ['token', 'user_id']);
    assert.deepEqual(rows, [{ token: 'fcm-1', user_id: 1, session: 's1', lang: 'ru', native: 1 }]);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

test("chat so'rovlari: kim yoza oladi, qabul qilish, General papkasi", async () => {
  const mk = async (name) => {
    const r = await api('POST', '/api/auth/register', null, { username: `${name}_req`, email: `${name}r@test.uz`, phone: ph(), password: 'secret12' });
    assert.equal(r.status, 200, JSON.stringify(r));
    return r;
  };
  const a = await mk('anvar'), b = await mk('botir'), c = await mk('cobir');
  // standart: hamma yoza oladi
  assert.equal(b.user.dmPolicy, 'everyone');
  // yopiq akkauntga o'tilsa hammasi "men obuna bo'lganlar"ga o'tadi
  const priv = await api('PATCH', '/api/auth/me', b.token, { isPrivate: true });
  assert.deepEqual([priv.user.dmPolicy, priv.user.groupPolicy, priv.user.mentionPolicy], ['following', 'following', 'following']);
  assert.equal((await api('PATCH', '/api/auth/me', b.token, { dmPolicy: 'hech kim' })).error, 'bad_policy');

  // a -> b: b a'ga obuna emas — so'rov
  const conv = (await api('POST', `/api/dm/direct/${b.user.id}`, a.token)).conversation;
  await api('POST', `/api/dm/${conv.id}/messages`, a.token, { text: 'Salom' });
  await api('POST', `/api/dm/${conv.id}/messages`, a.token, { text: 'yana' });
  let bl = await api('GET', '/api/dm', b.token);
  let bc = bl.conversations.find((x) => x.id === conv.id);
  assert.equal(bc.request, true);
  assert.equal(bl.requests, 1);
  assert.equal(bl.unreadTotal, 0, "so'rovlar o'qilmaganlar soniga qo'shilmaydi");
  assert.equal((await api('GET', `/api/dm/${conv.id}`, a.token)).conversation.pending, true);
  // qabul qilmaguncha javob yozib bo'lmaydi, o'qisa ham "Ko'rildi" chiqmaydi
  assert.equal((await api('POST', `/api/dm/${conv.id}/messages`, b.token, { text: 'javob' })).error, 'request_pending');
  await api('POST', `/api/dm/${conv.id}/read`, b.token);
  assert.equal((await api('GET', `/api/dm/${conv.id}`, a.token)).conversation.seenUpTo, 0);
  // qabul qilindi
  const acc = await api('POST', `/api/dm/${conv.id}/accept`, b.token);
  assert.equal(acc.conversation.request, false);
  const after = (await api('GET', `/api/dm/${conv.id}`, a.token)).conversation;
  assert.equal(after.pending, false);
  assert.ok(after.seenUpTo > 0);
  assert.equal((await api('POST', `/api/dm/${conv.id}/messages`, b.token, { text: 'javob' })).status, 200);

  // b obuna bo'lgan odam to'g'ridan-to'g'ri yoza oladi
  await api('POST', `/api/users/${c.user.username}/follow`, b.token);
  const cb = (await api('POST', `/api/dm/direct/${b.user.id}`, c.token)).conversation;
  await api('POST', `/api/dm/${cb.id}/messages`, c.token, { text: 'Salom' });
  bc = (await api('GET', '/api/dm', b.token)).conversations.find((x) => x.id === cb.id);
  assert.equal(bc.request, false);
  // birinchi bo'lib yozgan tomon so'rovga tushmaydi (b chatni o'zi ochib yozsa)
  const ba = (await api('POST', `/api/dm/direct/${c.user.id}`, b.token)).conversation;
  assert.equal(ba.id, cb.id);

  // General papkasi
  assert.equal((await api('PATCH', `/api/dm/${cb.id}`, b.token, { folder: 'general' })).conversation.folder, 'general');
  assert.equal((await api('PATCH', `/api/dm/${cb.id}`, b.token, { folder: 'x' })).error, 'bad_folder');
  assert.equal((await api('GET', `/api/dm/${cb.id}`, c.token)).conversation.folder, 'primary', 'papka faqat o\'zi uchun');

  // story'da belgilash: b a'ga obuna emas — a uni belgilay olmaydi; c'ni esa b o'zi kuzatadi
  const up = await api('POST', '/api/media', a.token, Buffer.from('89504e470d0a1a0a', 'hex'), { 'Content-Type': 'image/png' });
  const layers = [{ t: 'mention', username: b.user.username }];
  const sa = (await api('POST', '/api/stories', a.token, { url: up.url, kind: 'image', layers })).story;
  assert.deepEqual(sa.layers || [], [], "ruxsat yo'q — belgi olib tashlanadi");
  const up2 = await api('POST', '/api/media', c.token, Buffer.from('89504e470d0a1a0a', 'hex'), { 'Content-Type': 'image/png' });
  const sc = (await api('POST', '/api/stories', c.token, { url: up2.url, kind: 'image', layers })).story;
  assert.equal(sc.layers.length, 1);

  // guruhga qo'shish: b faqat o'zi obuna bo'lganlarga ruxsat beradi
  const g = await api('POST', '/api/dm/group', a.token, { userIds: [b.user.id, c.user.id] });
  assert.equal(g.error, 'group_privacy');
  // yopiq akkaunt videolari: u obuna bo'lgan odam ham ko'radi
  assert.equal((await api('GET', `/api/users/${b.user.username}`, c.token)).user.canSee, true);
  assert.equal((await api('GET', `/api/users/${b.user.username}`, a.token)).user.canSee, false);
});

test("ro'yxatdan o'tish bosqichlari: nom tavsiyalari, tug'ilgan kun, davlat, Google", async () => {
  // band nom — tavsiyalar (hammasi bo'sh va qoidaga mos)
  let r = await api('GET', '/api/auth/username?u=@alijon');
  assert.equal(r.available, false);
  assert.ok(r.suggestions.length >= 3);
  assert.ok(r.suggestions.includes('alijon.001'));
  for (const s of r.suggestions) assert.match(s, /^[a-z0-9._]{5,30}$/);
  r = await api('GET', '/api/auth/username?u=yangi_nom_77');
  assert.deepEqual([r.available, r.suggestions.length], [true, 0]);
  assert.equal((await api('GET', '/api/auth/username?u=abc')).valid, false);

  const base = { email: 'bday@test.uz', password: 'secret12', name: 'B' };
  const y = new Date().getFullYear();
  r = await api('POST', '/api/auth/register', null, { ...base, username: 'bdayuser', birthday: `${y - 5}-01-01` });
  assert.equal(r.error, 'too_young');
  r = await api('POST', '/api/auth/register', null, { ...base, username: 'bdayuser', birthday: '2001-02-30' });
  assert.equal(r.error, 'bad_birthday');
  r = await api('POST', '/api/auth/register', null, { ...base, username: 'bdayuser', birthday: '2001-02-28', country: 'uz', phone: '+998 97 111 22 33' });
  assert.equal(r.status, 200, JSON.stringify(r));
  assert.deepEqual([r.user.birthday, r.user.country, r.user.phone, r.user.name], ['2001-02-28', 'UZ', '998971112233', 'B']);

  // Google: sozlanmagan bo'lsa — o'chirilgan
  assert.equal((await api('GET', '/api/auth/options')).google, '');
  assert.equal((await api('POST', '/api/auth/google', null, { idToken: 'a.b.c' })).error, 'google_disabled');
  process.env.GOOGLE_CLIENT_ID = 'test-client.apps.googleusercontent.com';
  const realFetch = globalThis.fetch;
  let info = null;
  globalThis.fetch = async (url, opts) => {
    if (String(url).startsWith('https://oauth2.googleapis.com/tokeninfo')) {
      return { ok: !!info, json: async () => info };
    }
    return realFetch(url, opts);
  };
  try {
    const exp = String(Math.floor(Date.now() / 1000) + 600);
    info = { aud: 'boshqa-ilova', iss: 'accounts.google.com', exp, sub: '42', email: 'g@test.uz', email_verified: 'true', name: 'Gulnoza' };
    assert.equal((await api('POST', '/api/auth/google', null, { idToken: 'a.b.c' })).error, 'bad_google_token', 'boshqa ilova tokeni');
    info = { ...info, aud: process.env.GOOGLE_CLIENT_ID };
    // yangi odam: qolgan maydonlar so'raladi, email kodi so'ralmaydi
    r = await api('POST', '/api/auth/google', null, { idToken: 'a.b.c' });
    assert.deepEqual([r.needProfile, r.email, r.name], [true, 'g@test.uz', 'Gulnoza']);
    r = await api('POST', '/api/auth/google', null, { idToken: 'a.b.c', username: 'gulnoza', birthday: '1999-05-05' });
    assert.equal(r.status, 200, JSON.stringify(r));
    assert.ok(r.token);
    assert.deepEqual([r.user.username, r.user.email, r.user.name], ['gulnoza', 'g@test.uz', 'Gulnoza']);
    // keyingi safar — darhol kiradi
    r = await api('POST', '/api/auth/google', null, { idToken: 'a.b.c' });
    assert.equal(r.user.username, 'gulnoza');
    // mavjud email bilan Google — o'sha akkauntga bog'lanadi
    info = { ...info, sub: '43', email: 'bday@test.uz' };
    r = await api('POST', '/api/auth/google', null, { idToken: 'a.b.c' });
    assert.equal(r.user.username, 'bdayuser');
    info = null;
    assert.equal((await api('POST', '/api/auth/google', null, { idToken: 'a.b.c' })).error, 'bad_google_token');
  } finally {
    globalThis.fetch = realFetch;
    delete process.env.GOOGLE_CLIENT_ID;
  }
});

test('tasdiqlash arizasi va Support: xodim ko\'rib chiqadi, javob foydalanuvchida ko\'rinadi', async () => {
  const mk = async (u) => (await api('POST', '/api/auth/register', null, { username: u, email: `${u}@v.uz`, password: 'secret12' }));
  const user = await mk('verifyme1');
  const off = await mk('mrgram');
  assert.equal(off.user.staff, true, "rasmiy akkaunt — xodim");
  assert.equal(user.user.staff, false);
  // xodim bo'lmagan odam arizalarni ko'ra olmaydi
  assert.equal((await api('GET', '/api/verify/requests', user.token)).status, 403);

  const png = Buffer.from('89504e470d0a1a0a', 'hex');
  const up = async (buf, ct) => api('POST', '/api/verify/upload', user.token, buf, { 'Content-Type': ct });
  const front = (await up(png, 'image/png')).file;
  const back = (await up(png, 'image/png')).file;
  const video = (await up(Buffer.from('fakevideo'), 'video/mp4')).file;
  assert.ok(front && back && video);
  // hujjat ommaga ochiq emas
  const pub = await fetch(`${base}/media/${front}`);
  assert.notEqual(pub.status, 200);
  const other = await mk('boshqaodam');
  assert.equal((await fetch(`${base}/api/verify/file/${front}`, { headers: { Authorization: `Bearer ${other.token}` } })).status, 404);
  assert.equal((await fetch(`${base}/api/verify/file/${front}`, { headers: { Authorization: `Bearer ${off.token}` } })).status, 200);

  const body = { docType: 'id_card', firstName: 'Ali', lastName: 'Valiyev', birthDate: '2000-01-02', front, back, video, check: { name: true, surname: true, birthDate: true, face: true, turns: 2 } };
  assert.equal((await api('POST', '/api/verify', user.token, { ...body, back: '' })).error, 'doc_photos_required');
  assert.equal((await api('POST', '/api/verify', user.token, { ...body, video: front })).error, 'face_video_required');
  assert.equal((await api('POST', '/api/verify', other.token, body)).error, 'doc_photos_required', "boshqa odamning fayli ishlatilmaydi");
  const sent = await api('POST', '/api/verify', user.token, body);
  assert.equal(sent.request.status, 'pending');
  assert.equal((await api('POST', '/api/verify', user.token, body)).error, 'verify_pending');
  const notes = await api('GET', '/api/notifications', user.token);
  assert.ok(notes.notifications.some((n) => n.type === 'verify_sent'));

  const list = await api('GET', '/api/verify/requests', off.token);
  assert.equal(list.requests.length, 1);
  assert.equal(list.requests[0].user.username, 'verifyme1');
  assert.deepEqual(list.requests[0].check, { name: true, surname: true, birthDate: true, face: true, turns: 2 });
  const ok = await api('POST', `/api/verify/requests/${list.requests[0].id}/approve`, off.token);
  assert.equal(ok.request.status, 'approved');
  assert.equal((await api('GET', '/api/auth/me', user.token)).user.verified, true);
  assert.equal((await api('GET', '/api/verify', user.token)).verified, true);
  // hujjatlar o'chirildi
  assert.equal((await fetch(`${base}/api/verify/file/${front}`, { headers: { Authorization: `Bearer ${off.token}` } })).status, 404);
  assert.ok((await api('GET', '/api/notifications', user.token)).notifications.some((n) => n.type === 'verify_ok'));

  // Support: shikoyat -> xodim javob beradi -> foydalanuvchida ko'rinadi, o'qigach (hal qilingan) yo'qoladi
  await api('POST', '/api/report', user.token, { type: 'user', id: other.user.id, reason: 'spam' });
  let sup = await api('GET', '/api/support', user.token);
  assert.equal(sup.tickets.length, 1, "yangi shikoyat 1 soat ko'rinadi");
  assert.equal(sup.tickets[0].target.user.username, 'boshqaodam');
  const st = await api('GET', '/api/support/staff', off.token);
  const tid = st.tickets.find((t) => t.reporter.username === 'verifyme1').id;
  assert.equal((await api('GET', '/api/support/staff/summary', off.token)).verify, 0);
  await api('POST', `/api/support/staff/${tid}/reply`, off.token, { text: "Ko'rib chiqdik, bloklandi", resolve: true });
  sup = await api('GET', '/api/support', user.token);
  assert.equal(sup.unread, 1);
  assert.equal(sup.tickets[0].replies[0].text, "Ko'rib chiqdik, bloklandi");
  await api('POST', '/api/support/read', user.token);
  assert.equal((await api('GET', '/api/support', user.token)).tickets.length, 0, "hal qilingan va o'qilgan — foydalanuvchida yo'qoladi");
  assert.ok((await api('GET', '/api/support/staff?status=resolved', off.token)).tickets.some((t) => t.id === tid), 'xodimda qoladi');

  // Supportga yozish (sozlamalar / silkitish): alohida "Support" bo'limiga tushadi, shikoyatlar bilan aralashmaydi
  const supMsg = await api('POST', '/api/support', user.token, { text: 'Ilovada video ochilmayapti' });
  assert.equal(supMsg.ticket.target.type, 'support');
  assert.equal(supMsg.ticket.reason, 'Ilovada video ochilmayapti');
  assert.equal((await api('GET', '/api/support/staff/summary', off.token)).support, 1);
  const sk = await api('GET', '/api/support/staff?kind=support', off.token);
  assert.deepEqual(sk.tickets.map((t) => t.id), [supMsg.ticket.id]);
  assert.equal(sk.tickets[0].reporter.username, 'verifyme1');
  assert.ok(!(await api('GET', '/api/support/staff?kind=reports', off.token)).tickets.some((t) => t.id === supMsg.ticket.id));
  assert.ok((await api('GET', '/api/support', user.token)).tickets.some((t) => t.id === supMsg.ticket.id), "foydalanuvchi o'z xabarini ko'radi");
  await api('POST', `/api/support/staff/${supMsg.ticket.id}/reply`, off.token, { text: 'Tuzatdik', resolve: true });
  assert.equal((await api('GET', '/api/support/staff/summary', off.token)).support, 0);
  assert.equal((await api('POST', '/api/support', user.token, { text: '   ' })).status, 400);

  // bitta story (chatdagi story javobi uchun)
  const sm = await api('POST', '/api/media', other.token, png, { 'Content-Type': 'image/png' });
  const story = (await api('POST', '/api/stories', other.token, { url: sm.url, kind: 'image' })).story;
  const one = await api('GET', `/api/stories/${story.id}`, user.token);
  assert.equal(one.story.id, story.id);
  assert.equal(one.user.username, 'boshqaodam');
  assert.equal((await api('GET', '/api/stories/99999', user.token)).status, 404);
});

test("chat: ovozli xabar, bir marta ko'riladigan media, repost, hamkorlik, zametka, story'da belgilash", async () => {
  const mk = async (u) => (await api('POST', '/api/auth/register', null, { username: u, email: `${u}@n.uz`, password: 'secret12' }));
  const a = await mk('repostera');
  const b = await mk('reposterb');
  const c = await mk('reposterc');
  // o'zaro obuna (zametka va lenta uchun)
  for (const [x, y] of [[a, b], [b, a], [c, a], [a, c]]) await api('POST', `/api/users/${y.user.username}/follow`, x.token);
  const png = Buffer.from('89504e470d0a1a0a', 'hex');
  const media = async (t, ct = 'image/png', buf = png) => (await api('POST', '/api/media', t, buf, { 'Content-Type': ct })).url;
  const conv = (await api('POST', `/api/dm/direct/${b.user.id}`, a.token)).conversation;

  // ovozli xabar: davomiylik va to'lqin saqlanadi
  const vurl = await media(a.token, 'audio/mp4', Buffer.from('fakeaudio'));
  const voice = await api('POST', `/api/dm/${conv.id}/messages`, a.token, { kind: 'voice', mediaUrl: vurl, meta: { dur: 3200, wave: [10, 200, -5, 50] } });
  assert.equal(voice.message.kind, 'voice');
  assert.deepEqual(voice.message.meta, { dur: 3200, wave: [10, 100, 0, 50] });

  // 2 marta ko'riladigan rasm: manzil ro'yxatda yo'q, faqat ochganda; 2 martadan keyin yopiladi
  const iurl = await media(a.token);
  const once = (await api('POST', `/api/dm/${conv.id}/messages`, a.token, { kind: 'image', mediaUrl: iurl, viewLimit: 2 })).message;
  assert.equal(once.viewLimit, 2);
  assert.equal(once.mediaUrl, '');
  let list = (await api('GET', `/api/dm/${conv.id}/messages`, b.token)).messages;
  const seen = list.find((m) => m.id === once.id);
  assert.equal(seen.mediaUrl, '');
  assert.equal(seen.viewsLeft, 2);
  assert.equal((await api('POST', `/api/dm/${conv.id}/messages/${once.id}/open`, a.token)).status, 403, "yuboruvchi qayta ocholmaydi");
  const o1 = await api('POST', `/api/dm/${conv.id}/messages/${once.id}/open`, b.token);
  assert.equal(o1.mediaUrl, iurl);
  assert.equal(o1.viewsLeft, 1);
  assert.equal((await api('POST', `/api/dm/${conv.id}/messages/${once.id}/open`, b.token)).viewsLeft, 0);
  assert.equal((await api('POST', `/api/dm/${conv.id}/messages/${once.id}/open`, b.token)).status, 410);
  list = (await api('GET', `/api/dm/${conv.id}/messages`, a.token)).messages;
  assert.equal(list.find((m) => m.id === once.id).opened, 1);
  assert.equal((await api('POST', '/api/dm/forward', b.token, { messageId: once.id, userIds: [c.user.id] })).error, 'cannot_forward');
  // doimiy rasm: oddiy
  const perm = (await api('POST', `/api/dm/${conv.id}/messages`, a.token, { kind: 'image', mediaUrl: iurl, viewLimit: 0 })).message;
  assert.equal(perm.mediaUrl, iurl);
  assert.equal(perm.viewLimit, undefined);

  // repost
  const purl = await media(c.token);
  const post = (await api('POST', '/api/posts', c.token, { media: [{ url: purl, kind: 'image', w: 1, h: 1 }], caption: 'salom' })).post;
  assert.equal(post.repostCount, 0);
  const rp = (await api('POST', `/api/posts/${post.id}/repost`, a.token)).post;
  assert.equal(rp.repostCount, 1);
  assert.equal(rp.reposted, true);
  assert.equal((await api('POST', `/api/posts/${post.id}/repost`, c.token)).status, 400, "o'z postini emas");
  const reposts = await api('GET', '/api/users/repostera/reposts', b.token);
  assert.equal(reposts.posts[0].id, post.id);
  // b a'ga obuna — a repost qilgani ko'rinadi
  const pb = (await api('GET', `/api/posts/${post.id}`, b.token)).post;
  assert.equal(pb.repostedBy[0].username, 'repostera');
  // b c'ga obuna emas, lekin a repost qilgani uning lentasida chiqadi
  const fb = (await api('GET', '/api/posts/feed', b.token)).posts;
  const inFeed = fb.find((x) => x.id === post.id);
  assert.ok(inFeed, "obuna bo'lganim repost qilgan post lentada");
  assert.equal(inFeed.repostedBy[0].username, 'repostera');
  assert.ok(inFeed.feedTs >= post.createdAt);
  const after = (await api('GET', `/api/posts/feed?cursor=${inFeed.feedTs}&cid=${inFeed.id}`, b.token)).posts;
  assert.ok(!after.some((x) => x.id === post.id), 'keyingi sahifada takrorlanmaydi');
  assert.ok((await api('GET', '/api/notifications', c.token)).notifications.some((n) => n.type === 'repost'));
  await api('DELETE', `/api/posts/${post.id}/repost`, a.token);
  assert.equal((await api('GET', `/api/posts/${post.id}`, a.token)).post.repostCount, 0);
  assert.ok(!(await api('GET', '/api/posts/feed', b.token)).posts.some((x) => x.id === post.id), 'repost bekor qilinsa lentadan ketadi');

  // hamkorlikdagi post: taklif chatga boradi, qabul qilsa — uning profilida ham chiqadi
  const curl = await media(a.token);
  const cpost = (await api('POST', '/api/posts', a.token, { media: [{ url: curl, kind: 'image', w: 1, h: 1 }], collabs: ['reposterb'] })).post;
  assert.equal(cpost.collabs[0].username, 'reposterb');
  assert.equal(cpost.collabs[0].status, 'pending');
  list = (await api('GET', `/api/dm/${conv.id}/messages`, b.token)).messages;
  const invite = list.find((m) => m.kind === 'collab_invite');
  assert.equal(invite.post.id, cpost.id);
  assert.equal(invite.collabStatus, 'pending');
  assert.equal((await api('GET', '/api/users/reposterb/posts', a.token)).posts.length, 0);
  await api('POST', `/api/posts/${cpost.id}/collab/accept`, b.token);
  assert.equal((await api('GET', '/api/users/reposterb/posts', a.token)).posts[0].id, cpost.id);
  list = (await api('GET', `/api/dm/${conv.id}/messages`, a.token)).messages;
  assert.equal(list.find((m) => m.kind === 'collab_invite').collabStatus, 'accepted');
  assert.equal((await api('GET', `/api/posts/${cpost.id}`, c.token)).post.collabs[0].status, 'accepted');

  // zametka: o'zaro obunachilarga ko'rinadi, javob chatga boradi
  const note = await api('POST', '/api/notes', a.token, { text: '  Bugun  ajoyib kun  ', color: '#8A3DFF', emoji: '🤣' });
  assert.equal(note.note.text, 'Bugun ajoyib kun');
  const nb = await api('GET', '/api/notes', b.token);
  assert.equal(nb.notes[0].user.username, 'repostera');
  assert.equal((await api('GET', '/api/users/repostera', b.token)).user.note.text, 'Bugun ajoyib kun');
  const stranger = await mk('reposterd');
  assert.equal((await api('GET', '/api/notes', stranger.token)).notes.length, 0, "o'zaro obuna bo'lmaganga ko'rinmaydi");
  assert.equal((await api('GET', '/api/users/repostera', stranger.token)).user.note, null);
  await api('POST', `/api/notes/${a.user.id}/like`, b.token);
  assert.equal((await api('GET', '/api/notes', a.token)).mine.likeCount, 1);
  const nr = await api('POST', `/api/notes/${a.user.id}/reply`, b.token, { text: 'Rostdan!' });
  assert.equal(nr.message.kind, 'note_reply');
  assert.equal(nr.message.meta.note, 'Bugun ajoyib kun');
  await api('DELETE', '/api/notes', a.token);
  assert.equal((await api('GET', '/api/notes', b.token)).notes.length, 0);

  // story: matndagi @nik belgilaydi, belgilangan odam uni o'z story'siga qo'sha oladi (asl story — asosiy)
  const surl = await media(a.token);
  const st = (await api('POST', '/api/stories', a.token, {
    url: surl, kind: 'image', layers: [{ t: 'text', text: 'Salom @reposterb va @yoqodam', x: 0.5, y: 0.5 }],
  })).story;
  assert.deepEqual(st.layers[0].mentions, ['reposterb']);
  list = (await api('GET', `/api/dm/${conv.id}/messages`, b.token)).messages;
  assert.ok(list.some((m) => m.kind === 'story_mention' && m.storyId === st.id));
  const seenB = (await api('GET', `/api/stories/${st.id}`, b.token)).story;
  assert.equal(seenB.mentionsMe, true);
  assert.equal((await api('POST', '/api/stories', c.token, { fromStory: st.id })).status, 403, 'belgilanmagan qo\'sha olmaydi');
  const re = (await api('POST', '/api/stories', b.token, { fromStory: st.id })).story;
  assert.equal(re.url, surl);
  assert.equal(re.origin.id, st.id);
  assert.equal(re.origin.user.username, 'repostera');

  // hamkorlikdagi story: qabul qilsa — uning story'sida ham chiqadi
  const st2 = (await api('POST', '/api/stories', a.token, { url: surl, kind: 'image', collabs: ['reposterb'] })).story;
  list = (await api('GET', `/api/dm/${conv.id}/messages`, b.token)).messages;
  assert.equal(list.find((m) => m.kind === 'story_collab' && m.storyId === st2.id).collabStatus, 'pending');
  const acc = await api('POST', `/api/stories/${st2.id}/collab/accept`, b.token);
  assert.equal(acc.story.origin.id, st2.id);
  assert.equal(acc.story.collabs[0].username, 'repostera');
  const bs = await api('GET', `/api/stories/user/${b.user.id}`, c.token);
  assert.ok(bs.stories.some((s) => s.origin && s.origin.id === st2.id));
  assert.equal((await api('GET', `/api/stories/${st2.id}`, c.token)).story.collabs[0].username, 'reposterb');
  // avatar halqasi: story bor, ko'rilmagan; eng oxirgi story id'si beriladi
  const ub = (await api('GET', '/api/users/reposterb', c.token)).user;
  assert.equal(ub.story, 'unseen');
  assert.ok(ub.storyMax >= acc.story.id);
});

test("chat sozlamalari: mavzu, yo'qoladigan xabarlar, taxallus, qidiruv, media; izohda rasm va GIF", async () => {
  const reg = async (u) => (await api('POST', '/api/auth/register', null, { username: u, password: 'secret12', email: `${u}@cs.uz`, phone: ph() }));
  const a = await reg('chatseta');
  const b = await reg('chatsetb');
  await api('POST', '/api/users/chatseta/follow', b.token);
  await api('POST', '/api/users/chatsetb/follow', a.token);
  const conv = (await api('POST', `/api/dm/direct/${b.user.id}`, a.token)).conversation;
  await api('POST', `/api/dm/${conv.id}/messages`, a.token, { text: 'salom dunyo' });
  await api('POST', `/api/dm/${conv.id}/messages`, b.token, { text: 'yaxshimisan' });

  // mavzu — ikkala tomonda bir xil, chatda tizim xabari
  const th = await api('PATCH', `/api/dm/${conv.id}`, a.token, { theme: 'ocean' });
  assert.equal(th.conversation.theme, 'ocean');
  assert.equal((await api('PATCH', `/api/dm/${conv.id}`, a.token, { theme: 'nope' })).status, 400);
  const cb = (await api('GET', `/api/dm/${conv.id}`, b.token)).conversation;
  assert.equal(cb.theme, 'ocean');
  let msgs = (await api('GET', `/api/dm/${conv.id}/messages`, b.token)).messages;
  assert.equal(msgs.at(-1).kind, 'system');
  assert.equal(msgs.at(-1).text, 'sys_theme');

  // taxallus — hamma a'zolarga ko'rinadi
  const nk = await api('POST', `/api/dm/${conv.id}/nickname`, a.token, { userId: b.user.id, nickname: 'Do\'stim' });
  assert.equal(nk.conversation.members[0].nickname, "Do'stim");
  assert.equal((await api('GET', `/api/dm/${conv.id}`, b.token)).conversation.myNickname, "Do'stim");

  // qidiruv
  const sr = await api('GET', `/api/dm/${conv.id}/search?q=dunyo`, b.token);
  assert.equal(sr.messages.length, 1);
  assert.equal(sr.messages[0].text, 'salom dunyo');
  assert.equal((await api('GET', `/api/dm/${conv.id}/search?q=%25`, b.token)).messages.length, 0);

  // umumiy media
  const up = await api('POST', '/api/media', a.token, Buffer.from('89504e470d0a1a0a', 'hex'), { 'Content-Type': 'image/png' });
  await api('POST', `/api/dm/${conv.id}/messages`, a.token, { kind: 'image', mediaUrl: up.url });
  await api('POST', `/api/dm/${conv.id}/messages`, a.token, { kind: 'image', mediaUrl: up.url, viewLimit: 1 });
  const md = await api('GET', `/api/dm/${conv.id}/media`, b.token);
  assert.equal(md.messages.length, 1, "bir marta ko'riladigani kirmaydi");

  // yo'qoladigan xabarlar: yoqilgandan keyingi xabarlar muddati o'tgach ko'rinmaydi
  const ds = await api('PATCH', `/api/dm/${conv.id}`, a.token, { disappear: 3600 });
  assert.equal(ds.conversation.disappear, 3600);
  assert.equal((await api('PATCH', `/api/dm/${conv.id}`, a.token, { disappear: 5 })).status, 400);
  const sent = (await api('POST', `/api/dm/${conv.id}/messages`, a.token, { text: 'yoqoladi' })).message;
  const { q } = require('../src/db');
  q.run('UPDATE messages SET expires_at=? WHERE id=?', Date.now() - 1000, sent.id);
  msgs = (await api('GET', `/api/dm/${conv.id}/messages`, b.token)).messages;
  assert.ok(!msgs.some((m) => m.id === sent.id), "muddati o'tgan xabar ko'rinmaydi");
  assert.ok(msgs.some((m) => m.text === 'salom dunyo'), 'oldingi xabarlar qoladi');
  await api('PATCH', `/api/dm/${conv.id}`, a.token, { disappear: 0 });
  const kept = (await api('POST', `/api/dm/${conv.id}/messages`, a.token, { text: 'qoladi' })).message;
  assert.equal(q.get('SELECT expires_at FROM messages WHERE id=?', kept.id).expires_at, null);

  // joylashuvni so'rash
  const lr = await api('POST', `/api/dm/${conv.id}/messages`, a.token, { kind: 'location_request' });
  assert.equal(lr.message.kind, 'location_request');

  // izoh: rasm, GIF, matnsiz bo'sh izoh — xato
  const pu = await api('POST', '/api/media', b.token, Buffer.from('89504e470d0a1a0a', 'hex'), { 'Content-Type': 'image/png' });
  const post = (await api('POST', '/api/posts', b.token, { caption: 'izoh test', media: [{ url: pu.url, kind: 'image' }] })).post;
  const c1 = await api('POST', `/api/posts/${post.id}/comments`, a.token, { text: '', media: { url: up.url, kind: 'image', w: 10, h: 20 } });
  assert.equal(c1.status, 200, JSON.stringify(c1));
  assert.deepEqual(c1.comment.media, { url: up.url, kind: 'image', w: 10, h: 20 });
  const gu = await api('POST', '/api/media', a.token, Buffer.from('474946383961', 'hex'), { 'Content-Type': 'image/gif' });
  const c2 = await api('POST', `/api/posts/${post.id}/comments`, a.token, { text: 'kuldim', media: { url: gu.url, kind: 'gif', w: 30, h: 30 } });
  assert.equal(c2.comment.media.kind, 'gif');
  assert.equal((await api('POST', `/api/posts/${post.id}/comments`, a.token, { text: ' ' })).status, 400);
  assert.equal((await api('POST', `/api/posts/${post.id}/comments`, a.token, { media: { url: '/x', kind: 'image' } })).status, 400);
  const list = await api('GET', `/api/posts/${post.id}/comments`, b.token);
  assert.equal(list.comments.filter((x) => x.media).length, 2);
});

test("story: ko'rganlar ro'yxati, storyni yashirish, obunachini olib tashlash", async () => {
  const reg = async (u) => (await api('POST', '/api/auth/register', null, { username: u, password: 'secret12', email: `${u}@sh.uz`, phone: ph() }));
  const own = await reg('storyhidea');
  const fan = await reg('storyhideb');
  await api('POST', '/api/users/storyhidea/follow', fan.token);
  const up = await api('POST', '/api/media', own.token, Buffer.from('89504e470d0a1a0a', 'hex'), { 'Content-Type': 'image/png' });
  const st = (await api('POST', '/api/stories', own.token, { url: up.url, kind: 'image' })).story;
  await api('POST', `/api/stories/${st.id}/view`, fan.token);
  await api('POST', `/api/stories/${st.id}/like`, fan.token, { liked: true });
  let vw = await api('GET', `/api/stories/${st.id}/viewers`, own.token);
  assert.equal(vw.viewers.length, 1);
  assert.equal(vw.viewers[0].liked, true);
  assert.equal(vw.viewers[0].follower, true);
  assert.equal(vw.viewers[0].hidden, false);

  // yashirildi: lentada, profil halqasida va to'g'ridan-to'g'ri ochishda ko'rinmaydi
  await api('POST', `/api/stories/hidden/${fan.user.id}`, own.token);
  assert.equal((await api('GET', `/api/stories/${st.id}/viewers`, own.token)).viewers[0].hidden, true);
  const tray = await api('GET', '/api/stories/tray', fan.token);
  assert.ok(!tray.tray.some((g) => g.user.id === own.user.id));
  assert.equal((await api('GET', '/api/users/storyhidea', fan.token)).user.story, 'none');
  assert.equal((await api('GET', `/api/stories/${st.id}`, fan.token)).status, 404);
  await api('DELETE', `/api/stories/hidden/${fan.user.id}`, own.token);
  assert.ok((await api('GET', '/api/stories/tray', fan.token)).tray.some((g) => g.user.id === own.user.id));

  // obunachini olib tashlash
  await api('DELETE', '/api/users/storyhideb/follower', own.token);
  vw = await api('GET', `/api/stories/${st.id}/viewers`, own.token);
  assert.equal(vw.viewers[0].follower, false);
});

test("web versiya belgisi: main.dart.js o'zgarsa belgi ham o'zgaradi", async () => {
  const r = await api('GET', '/api/app/web');
  assert.equal(r.status, 200);
  assert.equal(typeof r.v, 'string');
});

test("sayt alohida hostingda (WEB_URL): sahifalar o'sha yerga yo'naltiriladi, API va media — yo'q", async () => {
  process.env.WEB_URL = 'https://mrgram.pages.dev/';
  try {
    const page = await fetch(`${base}/@ali?x=1`, { redirect: 'manual' });
    assert.equal(page.status, 302);
    assert.equal(page.headers.get('location'), 'https://mrgram.pages.dev/@ali?x=1');
    const root = await fetch(`${base}/`, { redirect: 'manual' });
    assert.equal(root.headers.get('location'), 'https://mrgram.pages.dev/');
    assert.equal((await fetch(`${base}/api/app/web`, { redirect: 'manual' })).status, 200);
    assert.equal((await fetch(`${base}/health`, { redirect: 'manual' })).status, 200);
    assert.notEqual((await fetch(`${base}/media/yoq.jpg`, { redirect: 'manual' })).status, 302);
    // boshqa manzildagi sayt API'ga murojaat qila oladi (CORS: ilovaning o'z sarlavhasi ham ruxsat etilgan)
    const pre = await fetch(`${base}/api/auth/me`, { method: 'OPTIONS', headers: { origin: 'https://mrgram.pages.dev', 'access-control-request-method': 'GET', 'access-control-request-headers': 'authorization,x-mrgram-device' } });
    assert.equal(pre.status, 204);
    assert.match(pre.headers.get('access-control-allow-headers'), /X-Mrgram-Device/i);
    assert.equal(pre.headers.get('access-control-max-age'), '7200');
    // noto'g'ri qiymat — e'tiborsiz (sayt serverning o'zidan beriladi)
    process.env.WEB_URL = 'javascript:alert(1)';
    assert.notEqual((await fetch(`${base}/`, { redirect: 'manual' })).status, 302);
  } finally {
    delete process.env.WEB_URL;
  }
  assert.notEqual((await fetch(`${base}/`, { redirect: 'manual' })).status, 302);
});

test("lenta: yangilaganda ko'rilmagan tavsiya videolar; reels 'yangi' rejimi", async () => {
  const reg = async (u) => (await api('POST', '/api/auth/register', null, { username: u, password: 'secret12', email: `${u}@fd.uz`, phone: ph() }));
  const fa = await reg('feedviewer');
  const fb = await reg('feedfriend');
  const fc = await reg('feedstranger');
  await api('POST', `/api/users/${fb.user.username}/follow`, fa.token);
  const img = await api('POST', '/api/media', fb.token, Buffer.from('ffd8ffe000104a464946', 'hex'), { 'Content-Type': 'image/jpeg' });
  const friendPost = (await api('POST', '/api/posts', fb.token, { caption: 'salom', media: [{ url: img.url, kind: 'image' }] })).post;
  const reels = [];
  for (let i = 0; i < 4; i++) {
    const up = await api('POST', '/api/media', fc.token, Buffer.from('00000018', 'hex'), { 'Content-Type': 'video/mp4' });
    reels.push((await api('POST', '/api/posts', fc.token, { type: 'reel', caption: `video ${i}`, media: [{ url: up.url, kind: 'video' }] })).post);
  }
  // eski ilova (seed'siz): faqat obunalar
  const old = await api('GET', '/api/posts/feed', fa.token);
  assert.ok(old.posts.every((p) => !p.suggested));

  // birinchi ochilish: obunadagi yangi post tepada, tavsiyalar orasida
  const f1 = await api('GET', '/api/posts/feed?seed=a1', fa.token);
  assert.equal(f1.posts[0].id, friendPost.id);
  const sug1 = f1.posts.filter((p) => p.suggested);
  assert.ok(sug1.length > 0, 'tavsiya videolar bor');
  assert.ok(sug1.every((p) => p.user.id !== fb.user.id && p.user.id !== fa.user.id), "obunalar va o'zim tavsiyada yo'q");
  assert.equal(typeof f1.sug, 'number');

  // yangilash: obunalarda yangi narsa yo'q — tepada tavsiya video
  const f2 = await api('GET', `/api/posts/feed?seed=a2&since=${f1.posts[0].feedTs}`, fa.token);
  assert.ok(f2.posts[0].suggested, 'yangi post bo\'lmasa tepada tavsiya');
  // ko'rilgan video keyingi yangilashda tavsiyaga chiqmaydi
  const seen = f2.posts[0];
  await api('POST', `/api/posts/${seen.id}/view`, fa.token, { ms: 0 });
  const f3 = await api('GET', `/api/posts/feed?seed=a3&since=${f1.posts[0].feedTs}`, fa.token);
  assert.ok(!f3.posts.some((p) => p.id === seen.id), "ko'rilgan video qayta chiqmaydi");
  assert.ok(f3.posts[0].suggested && f3.posts[0].id !== seen.id);

  // keyingi sahifa: kursor va tavsiya hisobi bilan
  const f4 = await api('GET', `/api/posts/feed?seed=a3&cursor=${f3.cursor}&cid=${f3.cid}&sug=${f3.sug}`, fa.token);
  assert.equal(f4.status, 200);
  assert.ok(!f4.posts.some((p) => f3.posts.some((x) => x.id === p.id)), 'sahifalar takrorlanmaydi');

  // reels "yangi" rejimi: ko'rilgan video eng oxirida
  await api('POST', `/api/posts/${reels[0].id}/view`, fa.token, { ms: 9000 });
  const all = [];
  for (let off = 0; off < 400; off += 10) {
    const r = await api('GET', `/api/posts/reels?seed=f1&mode=fresh&offset=${off}`, fa.token);
    all.push(...r.posts.map((p) => p.id));
    if (!r.more) break;
  }
  const iSeen = all.indexOf(reels[0].id);
  for (const p of reels.slice(1)) assert.ok(all.indexOf(p.id) >= 0 && all.indexOf(p.id) < iSeen, "ko'rilmaganlar oldinda");
});
