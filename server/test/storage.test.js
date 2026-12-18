'use strict';
// Tashqi zaxira (S3) testlari: soxta S3 server bilan
const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { DatabaseSync } = require('node:sqlite');
const { signV4, config, Storage, restoreDb, startDbBackup, mediaFallback, uploadMedia } = require('../src/storage');

test('AWS SigV4: rasmiy namunadagi imzo', () => {
  // AWS hujjatidagi "GET Object" namunasi
  const auth = signV4({
    method: 'GET',
    path: '/test.txt',
    headers: {
      host: 'examplebucket.s3.amazonaws.com',
      range: 'bytes=0-9',
      'x-amz-content-sha256': 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      'x-amz-date': '20130524T000000Z',
    },
    payloadHash: 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    accessKey: 'AKIAIOSFODNN7EXAMPLE',
    secretKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
    region: 'us-east-1',
    amzDate: '20130524T000000Z',
  });
  assert.match(auth, /Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41$/);
  assert.match(auth, /SignedHeaders=host;range;x-amz-content-sha256;x-amz-date/);
});

test('config: mintaqa endpoint\'dan olinadi, env bo\'lmasa o\'chiq', () => {
  assert.equal(config({}), null);
  const c = config({ S3_ENDPOINT: 's3.us-west-004.backblazeb2.com', S3_BUCKET: 'b', S3_ACCESS_KEY_ID: 'k', S3_SECRET_ACCESS_KEY: 's' });
  assert.equal(c.region, 'us-west-004');
  assert.equal(c.endpoint, 'https://s3.us-west-004.backblazeb2.com');
  const r2 = config({ S3_ENDPOINT: 'https://abc.r2.cloudflarestorage.com/', S3_BUCKET: 'b', S3_ACCESS_KEY_ID: 'k', S3_SECRET_ACCESS_KEY: 's' });
  assert.equal(r2.region, 'auto');
});

function fakeS3() {
  const objects = new Map();
  // oxirgi o'zgarish vaqti (HEAD Last-Modified uchun)
  const times = new Map();
  const buckets = new Set();
  const srv = http.createServer((req, res) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      if (!/^AWS4-HMAC-SHA256 Credential=key\//.test(req.headers.authorization || '')) {
        res.statusCode = 403;
        return res.end('no auth');
      }
      const key = decodeURIComponent(req.url);
      const [, bucket, rest] = /^\/([^/]+)(\/.*)?$/.exec(key) || [];
      if (!rest) {
        // bucket darajasidagi so'rovlar
        if (req.method === 'PUT') buckets.add(bucket);
        else if (!buckets.has(bucket)) res.statusCode = 404;
        return res.end();
      }
      if (!buckets.has(bucket)) {
        res.statusCode = 404;
        return res.end('<Error><Code>NoSuchBucket</Code></Error>');
      }
      if (req.method === 'PUT') {
        objects.set(key, Buffer.concat(chunks));
        times.set(key, Date.now());
        return res.end();
      }
      if (req.method === 'GET' && objects.has(key)) return res.end(objects.get(key));
      if (req.method === 'HEAD' && objects.has(key)) {
        res.setHeader('content-length', objects.get(key).length);
        res.setHeader('last-modified', new Date(times.get(key)).toUTCString());
        return res.end();
      }
      res.statusCode = 404;
      res.end('<Error><Code>NoSuchKey</Code></Error>');
    });
  });
  return new Promise((resolve) => srv.listen(0, () => resolve({ srv, objects, times, buckets, port: srv.address().port })));
}

test('zaxira: baza yuklanadi, yangi serverda tiklanadi; media bulutdan olinadi', async () => {
  const { srv, objects, buckets, port } = await fakeS3();
  const s = new Storage(config({ S3_ENDPOINT: `http://127.0.0.1:${port}`, S3_BUCKET: 'mrg', S3_ACCESS_KEY_ID: 'key', S3_SECRET_ACCESS_KEY: 'secret' }));
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mrg-s3-'));
  try {
    // 1) birinchi server: zaxira bo'sh
    const dbFile = path.join(dir, 'a', 'mrgram.db');
    assert.equal(buckets.has('mrg'), false);
    assert.equal(await restoreDb(dbFile, s), 'empty');
    assert.ok(buckets.has('mrg'), 'bucket avtomatik yaratildi');
    assert.equal(await s.ensureBucket(), 'exists');
    fs.mkdirSync(path.dirname(dbFile), { recursive: true });
    const db = new DatabaseSync(dbFile);
    db.exec('PRAGMA journal_mode = WAL; CREATE TABLE t (v TEXT); INSERT INTO t VALUES (\'salom\')');
    const b = startDbBackup(db, { intervalSec: 3600, s, tmpDir: dir });
    assert.equal(await b.flush(), true);
    assert.equal(await b.flush(), false, 'o\'zgarish yo\'q — qayta yuklanmaydi');
    db.exec('INSERT INTO t VALUES (\'dunyo\')');
    assert.equal(await b.flush(), true);
    // deploy: topshirilgach bu nusxa zaxirani ustidan yozmaydi
    db.exec('INSERT INTO t VALUES (\'dunyo\')');
    assert.equal(await b.handoff(), true);
    const handed = objects.get('/mrg/db/mrgram.db.gz');
    db.exec('INSERT INTO t VALUES (\'kechikkan\')');
    assert.equal(await b.flush(), false, 'topshirilgandan keyin yuklanmaydi');
    assert.equal(objects.get('/mrg/db/mrgram.db.gz'), handed);
    b.resume();
    assert.equal(await b.flush(), true, 'topshirish bekor bo\'lsa — davom etadi');
    db.exec('DELETE FROM t WHERE rowid > 2');
    assert.equal(await b.flush(), true);
    b.stop();
    db.close();
    // zaxira siqilgan (gzip) holda; eski kalitda — eski kodli server tiklay olmaydigan kichik belgi
    assert.deepEqual([...objects.get('/mrg/db/mrgram.db.gz').subarray(0, 2)], [0x1f, 0x8b]);
    assert.ok(objects.get('/mrg/db/mrgram.db').length < 200);
    assert.ok([...objects.keys()].some((k) => /^\/mrg\/db\/daily\/\d{4}-\d\d-\d\d\.db\.gz$/.test(k)));

    // 2) yangi (bo'sh diskli) server: zaxiradan tiklanadi
    const dbFile2 = path.join(dir, 'b', 'mrgram.db');
    assert.equal(await restoreDb(dbFile2, s), 'restored');
    const db2 = new DatabaseSync(dbFile2);
    assert.deepEqual(db2.prepare('SELECT v FROM t ORDER BY rowid').all().map((r) => r.v), ['salom', 'dunyo']);
    db2.close();
    // mahalliy baza bor bo'lsa tegilmaydi
    assert.equal(await restoreDb(dbFile2, s), 'local');

    // 3) media: yuklash va diskda yo'q bo'lsa bulutdan olish
    const name = 'mj3k2abc0123456789abcdef.jpg';
    await uploadMedia(name, Buffer.from('rasm'), s);
    assert.equal(String(objects.get(`/mrg/media/${name}`)), 'rasm');
    const mediaDir = path.join(dir, 'media');
    fs.mkdirSync(mediaDir);
    const mw = mediaFallback(mediaDir, s);
    const sent = await new Promise((resolve, reject) => {
      // diskka yozilgach qismlab beriladigan sendFile bilan javob beradi
      const res = { sendFile: (f) => resolve(fs.readFileSync(f)) };
      mw({ method: 'GET', path: `/${name}` }, res, () => reject(new Error('next() chaqirilmasligi kerak edi')));
    });
    assert.equal(String(sent), 'rasm');
    assert.ok(fs.existsSync(path.join(mediaDir, name)), 'diskka keshlanadi');

    // bir xil rasmga bir vaqtda bir necha so'rov (web sahifa avatarni bir necha joyda so'raydi) — hammasiga beriladi
    const many = 'mj3k2abc0123456789abcdea.png';
    const bytes = Buffer.alloc(200 * 1024, 9);
    await uploadMedia(many, bytes, s);
    const results = await Promise.all(
      Array.from({ length: 6 }, () =>
        new Promise((resolve) => {
          const res = { sendFile: (f) => resolve(fs.readFileSync(f).length) };
          mw({ method: 'GET', path: `/${many}` }, res, () => resolve('next'));
        }),
      ),
    );
    assert.deepEqual(results, Array(6).fill(bytes.length), JSON.stringify(results));

    // katta fayl diskdan oqim bilan yuklanadi
    const big = path.join(dir, 'big.mp4');
    fs.writeFileSync(big, Buffer.alloc(3 * 1024 * 1024, 7));
    const bigName = 'mj3k2abc0123456789abcdee.mp4';
    await uploadMedia(bigName, big, s);
    assert.equal(objects.get(`/mrg/media/${bigName}`).length, 3 * 1024 * 1024);
    // xavfli nom — o'tkazib yuboriladi
    await new Promise((resolve) => mw({ method: 'GET', path: '/../secret.db' }, {}, resolve));
  } finally {
    srv.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("zaxira: eski (siqilmagan) nusxadan tiklash; ikkalasi bo'lsa eng yangisi olinadi", async () => {
  const { srv, objects, times, port } = await fakeS3();
  const s = new Storage(config({ S3_ENDPOINT: `http://127.0.0.1:${port}`, S3_BUCKET: 'mrg', S3_ACCESS_KEY_ID: 'key', S3_SECRET_ACCESS_KEY: 'secret' }));
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mrg-s3o-'));
  const makeDb = (file, v) => {
    const d = new DatabaseSync(file);
    d.exec(`CREATE TABLE t (v TEXT); INSERT INTO t VALUES ('${v}')`);
    d.close();
    return fs.readFileSync(file);
  };
  const read = (file) => {
    const d = new DatabaseSync(file);
    const v = d.prepare('SELECT v FROM t').get().v;
    d.close();
    return v;
  };
  try {
    await s.ensureBucket();
    // eski server faqat siqilmagan nusxa qoldirgan — yangi kod uni tiklay oladi (Render -> Oracle o'tishi)
    await s.put('db/mrgram.db', makeDb(path.join(dir, 'old.db'), 'eski'));
    assert.equal(await restoreDb(path.join(dir, 'a', 'm.db'), s), 'restored');
    assert.equal(read(path.join(dir, 'a', 'm.db')), 'eski');

    // yangi kod siqilganini yozadi va eski kalitga belgi qo'yadi — endi siqilgani tiklanadi
    const db = new DatabaseSync(path.join(dir, 'a', 'm.db'));
    db.exec("UPDATE t SET v = 'yangi'");
    const b = startDbBackup(db, { intervalSec: 3600, s, tmpDir: dir });
    assert.equal(await b.flush(), true);
    b.stop();
    db.close();
    assert.equal(await restoreDb(path.join(dir, 'b', 'm.db'), s), 'restored');
    assert.equal(read(path.join(dir, 'b', 'm.db')), 'yangi');

    // eski kodli server keyinroq yana siqilmaganini yozgan bo'lsa (masalan, deploy bekor bo'ldi) — o'sha yangiroq
    await s.put('db/mrgram.db', makeDb(path.join(dir, 'old2.db'), 'keyingi'));
    times.set('/mrg/db/mrgram.db', times.get('/mrg/db/mrgram.db.gz') + 5000);
    assert.equal(await restoreDb(path.join(dir, 'c', 'm.db'), s), 'restored');
    assert.equal(read(path.join(dir, 'c', 'm.db')), 'keyingi');

    // zaxiradagi fayl baza bo'lmasa — bo'sh baza bilan ishga tushmaymiz
    objects.set('/mrg/db/mrgram.db', Buffer.alloc(8192, 1));
    await assert.rejects(restoreDb(path.join(dir, 'd', 'm.db'), s), /SQLite/);
  } finally {
    srv.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("asosiy server qulfi: yangi server egallaydi, eskisi topshiradi va faqat yo'naltiradi", async () => {
  const primary = require('../src/primary');
  const redirect = require('../src/redirect');
  const { srv, port } = await fakeS3();
  const s = new Storage(config({ S3_ENDPOINT: `http://127.0.0.1:${port}`, S3_BUCKET: 'mrg', S3_ACCESS_KEY_ID: 'key', S3_SECRET_ACCESS_KEY: 'secret' }));
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mrg-pri-'));
  const oldEnv = { RENDER_EXTERNAL_URL: 'https://old.example.com' };
  const newEnv = { PRIMARY: '1', PUBLIC_URL: 'https://new.example.com/' };
  const log = () => {};
  try {
    await s.ensureBucket();
    // qulf yo'q — hamma oddiy ishlaydi (hozirgi holat)
    assert.deepEqual(await primary.decide({ s, env: oldEnv, dataDir: dir, log }), { mode: 'normal' });
    // S3 sozlanmagan — har doim oddiy
    assert.deepEqual(await primary.decide({ s: new Storage(null), env: newEnv, dataDir: dir, log }), { mode: 'normal' });
    // PRIMARY=1, lekin manzil yo'q — xato (bazaga tegmasdan to'xtaydi)
    await assert.rejects(primary.decide({ s, env: { PRIMARY: '1' }, dataDir: dir, log }), /PUBLIC_URL/);

    // eski server ishlab turibdi va kuzatadi; yangi server egallaydi va topshirishni kutadi
    let yielded = null;
    const stop = primary.watch({
      s,
      env: oldEnv,
      every: 20,
      onOther: async (target, claim) => {
        if (yielded) return;
        yielded = target;
        await primary.released({ s, env: oldEnv, dataDir: path.join(dir, 'old'), claim });
      },
    });
    fs.mkdirSync(path.join(dir, 'old'));
    fs.mkdirSync(path.join(dir, 'new'));
    const t0 = Date.now();
    const role = await primary.decide({ s, env: newEnv, dataDir: path.join(dir, 'new'), wait: 5000, poll: 20, log });
    stop();
    assert.equal(yielded, 'https://new.example.com');
    assert.ok(fs.existsSync(path.join(dir, 'old', 'yielded.json')), 'eski server belgisi');
    assert.deepEqual(role, { mode: 'normal', claimed: true, released: true });
    assert.ok(Date.now() - t0 < 4000, 'topshirilgach kutish tugaydi');
    // qayta ishga tushganda: o'zi asosiy — kutmaydi
    assert.deepEqual(await primary.decide({ s, env: newEnv, dataDir: dir, log }), { mode: 'normal' });
    // eski server qayta ishga tushsa — faqat yo'naltiradi
    assert.deepEqual(await primary.decide({ s, env: oldEnv, dataDir: dir, log }), { mode: 'redirect', target: 'https://new.example.com' });

    // topshirgan server PRIMARY=1 bilan qayta yoqilsa ham qayta tortib olmaydi (ikki server navbat bilan tortishmasin)
    fs.writeFileSync(path.join(dir, 'yielded.json'), JSON.stringify({ to: 'https://new.example.com' }));
    const back = await primary.decide({ s, env: { PRIMARY: '1', PUBLIC_URL: 'https://old.example.com' }, dataDir: dir, wait: 50, poll: 10, log });
    assert.deepEqual(back, { mode: 'redirect', target: 'https://new.example.com' });
    // belgi o'chirilsa — qayta egallaydi (hech kim topshirmasa, kutish vaqti tugagach davom etadi)
    fs.rmSync(path.join(dir, 'yielded.json'));
    const again = await primary.decide({ s, env: { PRIMARY: '1', PUBLIC_URL: 'https://old.example.com' }, dataDir: dir, wait: 50, poll: 10, log });
    assert.deepEqual(again, { mode: 'normal', claimed: true, released: false });

    // yo'naltirish rejimi: GET -> 302, POST -> 307, /health -> 200, bazaga tegilmaydi
    const r = redirect.start({ target: 'https://new.example.com', s, env: {}, port: 0 });
    await new Promise((res) => (r.listening ? res() : r.once('listening', res)));
    const base = `http://127.0.0.1:${r.address().port}`;
    const g = await fetch(`${base}/api/app/latest?x=1`, { redirect: 'manual' });
    assert.equal(g.status, 302);
    assert.equal(g.headers.get('location'), 'https://new.example.com/api/app/latest?x=1');
    const p = await fetch(`${base}/api/auth/login`, { method: 'POST', body: '{}', redirect: 'manual' });
    assert.equal(p.status, 307);
    const h = await (await fetch(`${base}/health`)).json();
    assert.equal(h.redirect, 'https://new.example.com');
    await new Promise((res) => r.close(res));
  } finally {
    srv.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
