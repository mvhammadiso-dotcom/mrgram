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
        return res.end();
      }
      if (req.method === 'GET' && objects.has(key)) return res.end(objects.get(key));
      res.statusCode = 404;
      res.end('<Error><Code>NoSuchKey</Code></Error>');
    });
  });
  return new Promise((resolve) => srv.listen(0, () => resolve({ srv, objects, buckets, port: srv.address().port })));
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
    const handed = objects.get('/mrg/db/mrgram.db');
    db.exec('INSERT INTO t VALUES (\'kechikkan\')');
    assert.equal(await b.flush(), false, 'topshirilgandan keyin yuklanmaydi');
    assert.equal(objects.get('/mrg/db/mrgram.db'), handed);
    b.resume();
    assert.equal(await b.flush(), true, 'topshirish bekor bo\'lsa — davom etadi');
    db.exec('DELETE FROM t WHERE rowid > 2');
    assert.equal(await b.flush(), true);
    b.stop();
    db.close();
    assert.ok(objects.has('/mrg/db/mrgram.db'));
    assert.ok([...objects.keys()].some((k) => k.startsWith('/mrg/db/daily/')));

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
