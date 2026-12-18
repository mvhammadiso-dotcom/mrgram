'use strict';
// Tashqi zaxira: S3 bilan mos bulutli saqlash (Backblaze B2, Cloudflare R2, AWS S3 ...).
// Render bepul rejasida disk vaqtinchalik — server qayta ishga tushganda baza va rasmlar
// shu yerdan tiklanadi. Sozlanmagan bo'lsa (env yo'q) hech narsa qilmaydi.
//
// Env: S3_ENDPOINT, S3_BUCKET, S3_ACCESS_KEY_ID, S3_SECRET_ACCESS_KEY, S3_REGION (ixtiyoriy)
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const sha256 = (data) => crypto.createHash('sha256').update(data).digest('hex');
const hmac = (key, data) => crypto.createHmac('sha256', key).update(data).digest();

// RFC 3986 bo'yicha kodlash (S3 imzosi talab qiladi)
const enc = (s) => encodeURIComponent(s).replace(/[!'()*]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`);
const encPath = (p) => p.split('/').map(enc).join('/');

/**
 * AWS Signature V4 (faqat sarlavhalar orqali). headers — kichik harfli nomlar, host bo'lishi shart.
 * @returns {string} Authorization sarlavhasi
 */
function signV4({ method, path: p, query = '', headers, payloadHash, accessKey, secretKey, region, service = 's3', amzDate }) {
  const date = amzDate.slice(0, 8);
  const names = Object.keys(headers).map((h) => h.toLowerCase()).sort();
  const lower = Object.fromEntries(Object.entries(headers).map(([k, v]) => [k.toLowerCase(), String(v).trim()]));
  const canonicalHeaders = names.map((n) => `${n}:${lower[n]}\n`).join('');
  const signedHeaders = names.join(';');
  const canonical = [method, p, query, canonicalHeaders, signedHeaders, payloadHash].join('\n');
  const scope = `${date}/${region}/${service}/aws4_request`;
  const toSign = ['AWS4-HMAC-SHA256', amzDate, scope, sha256(canonical)].join('\n');
  const kDate = hmac(`AWS4${secretKey}`, date);
  const kSigning = hmac(hmac(hmac(kDate, region), service), 'aws4_request');
  const signature = crypto.createHmac('sha256', kSigning).update(toSign).digest('hex');
  return `AWS4-HMAC-SHA256 Credential=${accessKey}/${scope}, SignedHeaders=${signedHeaders}, Signature=${signature}`;
}

function config(env = process.env) {
  const endpoint = (env.S3_ENDPOINT || '').replace(/\/+$/, '');
  const bucket = env.S3_BUCKET || '';
  const accessKey = env.S3_ACCESS_KEY_ID || '';
  const secretKey = env.S3_SECRET_ACCESS_KEY || '';
  if (!endpoint || !bucket || !accessKey || !secretKey) return null;
  // Mintaqa: berilmasa endpoint'dan olinadi (s3.us-west-004.backblazeb2.com -> us-west-004), R2 uchun "auto"
  let region = env.S3_REGION || '';
  if (!region) {
    const m = /s3[.-]([a-z0-9-]+)\.(backblazeb2|amazonaws|wasabisys)\.com/.exec(endpoint);
    region = m ? m[1] : 'auto';
  }
  return { endpoint: /^https?:\/\//.test(endpoint) ? endpoint : `https://${endpoint}`, bucket, accessKey, secretKey, region };
}

class Storage {
  constructor(cfg) {
    this.cfg = cfg;
  }

  get enabled() {
    return !!this.cfg;
  }

  /**
   * body: Buffer yoki { file, size } — katta fayl xotiraga o'qilmasdan, diskdan oqim bilan yuboriladi
   * (imzoda UNSIGNED-PAYLOAD).
   */
  async _request(method, key, body) {
    const { endpoint, bucket, accessKey, secretKey, region } = this.cfg;
    const url = new URL(endpoint);
    // key === null — bucket'ning o'zi (HEAD/PUT bucket)
    const base = `${url.pathname.replace(/\/$/, '')}/${enc(bucket)}`;
    const p = key === null ? base : `${base}/${encPath(key)}`;
    const amzDate = new Date().toISOString().replace(/[:-]|\.\d{3}/g, '');
    const streamed = body && !Buffer.isBuffer(body) && body.file;
    const payloadHash = streamed ? 'UNSIGNED-PAYLOAD' : body ? sha256(body) : sha256('');
    const headers = { host: url.host, 'x-amz-content-sha256': payloadHash, 'x-amz-date': amzDate };
    if (body) headers['content-length'] = String(streamed ? body.size : body.length);
    const authorization = signV4({ method, path: p, headers, payloadHash, accessKey, secretKey, region, amzDate });
    const res = await fetch(`${url.protocol}//${url.host}${p}`, {
      method,
      headers: { ...headers, authorization },
      body: streamed ? fs.createReadStream(body.file) : body || undefined,
      ...(streamed ? { duplex: 'half' } : {}),
      // katta videolar uchun ko'proq vaqt
      signal: AbortSignal.timeout(streamed || method === 'GET' ? 15 * 60000 : 60000),
    });
    return res;
  }

  /** Diskdagi faylni oqim bilan yozish */
  async putFile(key, file) {
    const size = fs.statSync(file).size;
    return this.put(key, { file, size });
  }

  /** Faylni diskka oqim bilan olish; yo'q bo'lsa false */
  async getToFile(key, dest) {
    const res = await this._request('GET', key);
    if (res.status === 404) return false;
    if (!res.ok) throw new Error(`S3 GET ${key}: ${res.status} ${(await res.text()).slice(0, 200)}`);
    // har yuklash o'z vaqtinchalik faylida: bir vaqtdagi so'rovlar bir-birining faylini buzmasin
    const tmp = `${dest}.part${process.pid}.${crypto.randomBytes(4).toString('hex')}`;
    try {
      await require('node:stream/promises').pipeline(require('node:stream').Readable.fromWeb(res.body), fs.createWriteStream(tmp));
      const want = Number(res.headers.get('content-length'));
      const got = fs.statSync(tmp).size;
      if ((want && got !== want) || !got) throw new Error(`S3 GET ${key}: chala fayl (${got}/${want || '?'})`);
      fs.renameSync(tmp, dest);
    } finally {
      fs.rmSync(tmp, { force: true });
    }
    return true;
  }

  async put(key, body) {
    for (let attempt = 1; ; attempt++) {
      try {
        const res = await this._request('PUT', key, body);
        if (res.ok) return;
        throw new Error(`S3 PUT ${key}: ${res.status} ${(await res.text()).slice(0, 200)}`);
      } catch (e) {
        if (attempt >= 3) throw e;
        await new Promise((r) => setTimeout(r, 500 * attempt));
      }
    }
  }

  /**
   * Bucket yo'q bo'lsa yaratadi: foydalanuvchi uni saytda qo'lda ochishi shart emas.
   * Faqat aniq 404 (bucket yo'q) bo'lganda yaratiladi; 403 kabi javoblarda (kalit faqat bitta bucket'ga ruxsatli) tegilmaydi.
   */
  async ensureBucket() {
    const head = await this._request('HEAD', null);
    if (head.status !== 404) return head.ok ? 'exists' : 'unknown';
    const res = await this._request('PUT', null);
    if (res.ok || res.status === 409) return 'created';
    throw new Error(`S3 bucket "${this.cfg.bucket}" yaratib bo'lmadi: ${res.status} ${(await res.text()).slice(0, 200)}`);
  }

  /** Fayl bulutda bormi (HEAD) */
  async exists(key) {
    const res = await this._request('HEAD', key);
    if (res.status === 404) return false;
    if (!res.ok) throw new Error(`S3 HEAD ${key}: ${res.status}`);
    return true;
  }

  /** Fayl haqida (HEAD): { size, modified } yoki yo'q bo'lsa null */
  async head(key) {
    const res = await this._request('HEAD', key);
    if (res.status === 404) return null;
    if (!res.ok) throw new Error(`S3 HEAD ${key}: ${res.status}`);
    return { size: Number(res.headers.get('content-length')) || 0, modified: Date.parse(res.headers.get('last-modified') || '') || 0 };
  }

  /** Faylni o'chirish (yo'q bo'lsa ham xato emas) */
  async del(key) {
    const res = await this._request('DELETE', key);
    if (!res.ok && res.status !== 404) throw new Error(`S3 DELETE ${key}: ${res.status}`);
  }

  /** @returns {Promise<Buffer|null>} yo'q bo'lsa null */
  async get(key) {
    const res = await this._request('GET', key);
    if (res.status === 404) return null;
    if (!res.ok) throw new Error(`S3 GET ${key}: ${res.status} ${(await res.text()).slice(0, 200)}`);
    return Buffer.from(await res.arrayBuffer());
  }
}

const storage = new Storage(config());
// Baza zaxirasi siqilgan holda saqlanadi (gzip: 3-5 barobar kichik — Render trafigi kamayadi).
// Eski versiyalar yozgan siqilmagan nusxa (DB_KEY_OLD) tiklashda hamon o'qiladi.
const DB_KEY = 'db/mrgram.db.gz';
const DB_KEY_OLD = 'db/mrgram.db';
// Siqilgan zaxiraga o'tilgach eski kalit o'rniga shu kichik belgi yoziladi: eski kodli server
// (masalan, to'xtab qolgan nusxa qayta yoqilsa) eski bazani tiklab, ma'lumotni ikkiga bo'lib yubormasin.
const TOMBSTONE = Buffer.from("mrgram: baza zaxirasi db/mrgram.db.gz ga ko'chdi\n");
const SQLITE_MAGIC = Buffer.from('SQLite format 3\0');
const zlib = require('node:zlib');
const { promisify } = require('node:util');
const gzip = promisify(zlib.gzip);

/** Server ishga tushishidan oldin: mahalliy baza yo'q bo'lsa — zaxiradan tiklash (eng yangi nusxa) */
async function restoreDb(dbFile, s = storage) {
  if (!s.enabled) return 'disabled';
  if ((await s.ensureBucket()) === 'created') console.log(`zaxira: "${s.cfg.bucket}" bucket yaratildi`);
  if (fs.existsSync(dbFile) && fs.statSync(dbFile).size > 0) return 'local';
  const [gz, old] = await Promise.all([s.head(DB_KEY), s.head(DB_KEY_OLD)]);
  // eski kalitdagi belgi (yoki bo'sh fayl) baza emas; teng vaqtda siqilgani afzal
  const oldOk = old && old.size >= 4096;
  let buf = null;
  if (gz && (!oldOk || gz.modified >= old.modified)) {
    const raw = await s.get(DB_KEY);
    if (raw) buf = zlib.gunzipSync(raw);
  } else if (oldOk) {
    buf = await s.get(DB_KEY_OLD);
  }
  if (!buf) return 'empty';
  if (!buf.subarray(0, 16).equals(SQLITE_MAGIC)) throw new Error('zaxiradagi fayl SQLite baza emas');
  fs.mkdirSync(path.dirname(dbFile), { recursive: true });
  for (const ext of ['-wal', '-shm']) fs.rmSync(dbFile + ext, { force: true });
  fs.writeFileSync(dbFile, buf);
  return 'restored';
}

/**
 * Bazani davriy zaxiralash: o'zgarish bo'lsa — VACUUM INTO bilan izchil nusxa olib, siqib yuklash.
 * Har kuni bitta kunlik nusxa ham qoladi (db/daily/YYYY-MM-DD.db.gz).
 * Sukut bo'yicha 10 daqiqada bir marta (har yuklash serverdan chiquvchi trafik); server to'xtaganda
 * va deploy paytida oxirgi holat baribir majburan saqlanadi. Doimiy diskli serverda BACKUP_INTERVAL_SEC=3600.
 */
function startDbBackup(db, { intervalSec = Number(process.env.BACKUP_INTERVAL_SEC) || 600, s = storage, tmpDir = require('node:os').tmpdir() } = {}) {
  if (!s.enabled) return { flush: async () => {}, handoff: async () => false, resume: () => {}, stop: () => {} };
  const changes = db.prepare('SELECT total_changes() AS n');
  let last = -1;
  let lastDay = '';
  let running = null;
  let tombstoned = false;

  const backup = async (force = false) => {
    const n = changes.get().n;
    const day = new Date().toISOString().slice(0, 10);
    if (!force && n === last && day === lastDay) return false;
    const snap = path.join(tmpDir, `mrgram-snap-${process.pid}.db`);
    fs.rmSync(snap, { force: true });
    db.exec(`VACUUM INTO '${snap.replace(/'/g, "''")}'`);
    const buf = await gzip(fs.readFileSync(snap), { level: 6 });
    fs.rmSync(snap, { force: true });
    await s.put(DB_KEY, buf);
    if (!tombstoned) {
      await s.put(DB_KEY_OLD, TOMBSTONE);
      tombstoned = true;
    }
    if (day !== lastDay) await s.put(`db/daily/${day}.db.gz`, buf);
    last = n;
    lastDay = day;
    return true;
  };

  // handedOff: baza yangi nusxaga topshirilgan — bu nusxa endi zaxirani ustidan yozmasligi shart
  let handedOff = false;
  const run = (force) => {
    if (handedOff) return Promise.resolve(false);
    if (!running) {
      running = backup(force)
        .catch((e) => console.error('zaxira xatosi:', e.message))
        .finally(() => { running = null; });
    }
    return running;
  };

  let timer = null;
  const startTimer = () => {
    clearInterval(timer);
    timer = setInterval(() => run(false), intervalSec * 1000);
    timer.unref();
  };
  startTimer();
  return {
    flush: async () => {
      if (running) await running;
      return run(false);
    },
    /** Deploy: oxirgi holatni majburan yuklab, keyingi zaxiralarni to'xtatish (xato bo'lsa — tashlanadi) */
    handoff: async () => {
      clearInterval(timer);
      if (running) await running;
      handedOff = true;
      try {
        await backup(true);
      } catch (e) {
        handedOff = false;
        startTimer();
        throw e;
      }
      return true;
    },
    /** Topshirish bekor bo'ldi (yangi nusxa ishga tushmadi) — zaxiralash davom etadi */
    resume: () => {
      handedOff = false;
      last = -1;
      startTimer();
    },
    stop: () => clearInterval(timer),
  };
}

const SAFE_MEDIA = /^[a-z0-9]{16,64}\.[a-z0-9]{2,5}$/;

/** Yangi media faylni bulutga ham yozish (xato bo'lsa — keyinroq qayta urinadi). buf — Buffer yoki diskdagi fayl yo'li */
function uploadMedia(name, buf, s = storage) {
  if (!s.enabled) return Promise.resolve();
  const job = typeof buf === 'string' ? s.putFile(`media/${name}`, buf) : s.put(`media/${name}`, buf);
  return job.catch((e) => {
    console.error('media zaxira xatosi:', e.message);
    setTimeout(() => uploadMedia(name, buf, s), 30000).unref();
  });
}

/** Express middleware: mahalliy diskda bo'lmagan media faylni bulutdan olib keladi */
function mediaFallback(mediaDir, s = storage) {
  // bir faylni bulutdan bir vaqtda faqat bir marta olamiz; shu payt kelgan boshqa so'rovlar o'shani kutadi
  const inflight = new Map();
  const fetchOnce = (name, dest) => {
    let job = inflight.get(name);
    if (!job) {
      job = (fs.existsSync(dest) ? Promise.resolve(true) : s.getToFile(`media/${name}`, dest)).finally(() => inflight.delete(name));
      inflight.set(name, job);
    }
    return job;
  };
  return async (req, res, next) => {
    if (!s.enabled || (req.method !== 'GET' && req.method !== 'HEAD')) return next();
    const name = path.basename(req.path);
    if (!SAFE_MEDIA.test(name)) return next();
    try {
      // diskka oqim bilan yoziladi va qismlab (Range) beriladi — video darhol ijro etiladi
      const dest = path.join(mediaDir, name);
      if (!(await fetchOnce(name, dest))) return next();
      return res.sendFile(dest, { maxAge: '30d', immutable: true });
    } catch (e) {
      console.error('media tiklash xatosi:', e.message);
      return next();
    }
  };
}

module.exports = { signV4, config, Storage, storage, restoreDb, startDbBackup, uploadMedia, mediaFallback, DB_KEY, DB_KEY_OLD };
