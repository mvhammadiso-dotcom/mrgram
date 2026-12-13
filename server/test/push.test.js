'use strict';
// Push (FCM) yuborish: haqiqiy Google serverlari o'rniga soxta fetch — so'rovlar to'g'ri tuzilganini tekshiradi
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const os = require('node:os');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mrgram-push-'));
process.env.DATA_DIR = dir;
const { publicKey, privateKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
process.env.FCM_SERVICE_ACCOUNT = Buffer.from(
  JSON.stringify({
    project_id: 'demo-project',
    client_email: 'push@demo-project.iam.gserviceaccount.com',
    private_key: privateKey.export({ type: 'pkcs8', format: 'pem' }),
    token_uri: 'https://oauth2.googleapis.com/token',
  }),
).toString('base64');

const sent = [];
const realFetch = global.fetch;
global.fetch = async (url, opts = {}) => {
  const u = String(url);
  if (u.startsWith('https://oauth2.googleapis.com/')) {
    const assertion = new URLSearchParams(opts.body).get('assertion');
    const [h, c, s] = assertion.split('.');
    const ok = crypto.createVerify('RSA-SHA256').update(`${h}.${c}`).verify(publicKey, Buffer.from(s, 'base64url'));
    assert.ok(ok, "JWT imzosi noto'g'ri");
    return new Response(JSON.stringify({ access_token: 'at-1', expires_in: 3600 }), { status: 200 });
  }
  if (u.startsWith('https://fcm.googleapis.com/')) {
    assert.equal(opts.headers.authorization, 'Bearer at-1');
    assert.ok(u.includes('/projects/demo-project/messages:send'));
    sent.push(JSON.parse(opts.body).message);
    return new Response('{}', { status: 200 });
  }
  return realFetch(url, opts);
};

const { server } = require('../src/index');
let base;
before(() => new Promise((res) => server.listen(0, () => { base = `http://127.0.0.1:${server.address().port}`; res(); })));
after(() => { server.close(); fs.rmSync(dir, { recursive: true, force: true }); });

async function api(method, url, token, body) {
  const r = await realFetch(base + url, {
    method,
    headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { status: r.status, ...(await r.json()) };
}
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

test('obuna, like va xabar telefonga push bo\'lib boradi; chiqishda to\'xtaydi', async () => {
  const a = await api('POST', '/api/auth/register', null, { username: 'pushali', email: 'pa@test.uz', phone: '+998990000101', password: 'secret12' });
  const b = await api('POST', '/api/auth/register', null, { username: 'pushvali', email: 'pv@test.uz', phone: '+998990000102', password: 'secret12' });
  const reg = await api('POST', '/api/push/token', a.token, { token: 'device-A', lang: 'ru' });
  assert.equal(reg.enabled, true);

  await api('POST', '/api/users/pushali/follow', b.token);
  await wait(50);
  assert.equal(sent.length, 1);
  assert.equal(sent[0].token, 'device-A');
  assert.equal(sent[0].notification.body, 'pushvali подписался(-ась) на вас');
  assert.equal(sent[0].data.payload, 'notifications');
  assert.equal(sent[0].android.notification.channel_id, 'activity');

  const c = await api('POST', `/api/dm/direct/${a.user.id}`, b.token);
  await api('POST', `/api/dm/${c.conversation.id}/messages`, b.token, { text: 'Salom!' });
  await wait(50);
  assert.equal(sent.length, 2);
  assert.equal(sent[1].notification.title, 'pushvali');
  assert.equal(sent[1].notification.body, 'Salom!');
  assert.equal(sent[1].data.payload, `chat:${c.conversation.id}`);

  // o'z xabari o'ziga push bo'lmaydi
  await api('POST', `/api/dm/${c.conversation.id}/messages`, a.token, { text: 'Va alaykum' });
  await wait(50);
  assert.equal(sent.length, 2);

  // chiqqandan keyin — push yo'q
  await api('POST', '/api/auth/logout', a.token);
  await api('POST', `/api/dm/${c.conversation.id}/messages`, b.token, { text: 'Yana' });
  await wait(50);
  assert.equal(sent.length, 2);
});

test("yangi ilova (native) — faqat data xabari: yuboruvchi, avatar, suhbat ma'lumoti bilan", async () => {
  const a = await api('POST', '/api/auth/register', null, { username: 'nativeali', email: 'na@test.uz', phone: '+998990000111', password: 'secret12' });
  const b = await api('POST', '/api/auth/register', null, { username: 'nativevali', email: 'nv@test.uz', phone: '+998990000112', password: 'secret12' });
  await api('PATCH', '/api/auth/me', b.token, { avatar: '/media/av.jpg' });
  await api('POST', '/api/push/token', a.token, { token: 'device-N', lang: 'uz', native: true });
  const before = sent.length;
  const c = await api('POST', `/api/dm/direct/${a.user.id}`, b.token);
  await api('POST', `/api/dm/${c.conversation.id}/messages`, b.token, { text: 'Salom!' });
  await wait(50);
  assert.equal(sent.length, before + 1);
  const m = sent.at(-1);
  assert.equal(m.token, 'device-N');
  assert.equal(m.notification, undefined);
  assert.equal(m.android.priority, 'high');
  assert.equal(m.data.mg, '1');
  assert.equal(m.data.type, 'msg');
  assert.equal(m.data.body, 'Salom!');
  assert.equal(m.data.sender, 'nativevali');
  assert.equal(m.data.conv, String(c.conversation.id));
  assert.equal(m.data.group, '0');
  assert.ok(/^https?:\/\/.+\/media\/av\.jpg$/.test(m.data.avatar));
  assert.ok(Object.values(m.data).every((v) => typeof v === 'string'));

  await api('POST', '/api/users/nativeali/follow', b.token);
  await wait(50);
  const f = sent.at(-1);
  assert.equal(f.data.type, 'activity');
  assert.equal(f.data.payload, 'notifications');
  assert.ok(f.data.body.includes('nativevali'));
});
