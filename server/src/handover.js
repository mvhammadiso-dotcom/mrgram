'use strict';
// Yangilanish (deploy) paytida bazani eski nusxadan yangisiga xavfsiz topshirish.
//
// Render yangi nusxani ishga tushirayotganda eskisi hali so'rovlarga javob beradi. Yangi nusxa
// bazani bulutdagi zaxiradan oladi — shu orada eskisiga yozilgan narsalar (kirish sessiyalari,
// xabarlar, postlar) yo'qolib ketardi. Endi yangi nusxa avval eskisidan "topshir" deb so'raydi:
// eski nusxa yozishni to'xtatadi, oxirgi holatni zaxiraga saqlaydi, shundan keyingina yangisi tiklanadi.
const crypto = require('node:crypto');

const INSTANCE = crypto.randomUUID();
// Topshirilgandan keyin ham so'rovlar kelaversa — demak yangi nusxa ishga tushmadi, ishni davom ettiramiz
const RESUME_AFTER_MS = 2 * 60 * 1000;

let drainedAt = 0;
let lastWrite = 0;
let hooks = { drain: async () => {}, resume: () => {} };
let resumeTimer = null;

function secret(env = process.env) {
  const base = env.S3_SECRET_ACCESS_KEY || env.ADMIN_PASSWORD || '';
  return base ? crypto.createHash('sha256').update(`mrgram-handover:${base}`).digest('hex') : '';
}

function keyOk(given) {
  const want = secret();
  if (!want || typeof given !== 'string' || given.length !== want.length) return false;
  return crypto.timingSafeEqual(Buffer.from(given), Buffer.from(want));
}

const readOnly = () => drainedAt > 0;

/** start.js zaxira bilan bog'laydi: drain — oxirgi zaxirani yuklab, keyingilarini to'xtatish */
function setHooks(h) {
  hooks = { ...hooks, ...h };
}

/** Eski nusxa: yozishni to'xtatib, bazani topshirish */
async function drain() {
  if (!drainedAt) {
    drainedAt = Date.now();
    console.log('handover: yangi nusxa so\'radi — yozish to\'xtatildi, baza topshirilmoqda');
    clearTimeout(resumeTimer);
    resumeTimer = setTimeout(() => {
      // oxirgi daqiqada ham yozish so'rovlari kelgan bo'lsa — trafik hali bizda, yangi nusxa ishga tushmagan
      if (lastWrite > Date.now() - 60 * 1000) {
        console.warn('handover: yangi nusxa ishga tushmadi — ish davom etadi');
        drainedAt = 0;
        hooks.resume();
      }
    }, RESUME_AFTER_MS);
    resumeTimer.unref();
  }
  try {
    await hooks.drain();
  } catch (e) {
    // zaxira yuklanmadi — topshirmaymiz, ish davom etadi
    drainedAt = 0;
    clearTimeout(resumeTimer);
    throw e;
  }
}

/** Asosiy server boshqa joyga ko'chdi: yozish butunlay to'xtatiladi (qayta davom etmaydi) */
function freeze() {
  if (!drainedAt) drainedAt = Date.now();
  clearTimeout(resumeTimer);
}

/** Express: topshirilgandan keyin yozuvchi so'rovlarga 503 */
function guard(req, res, next) {
  if (req.method === 'GET' || req.method === 'HEAD' || req.method === 'OPTIONS') return next();
  if (!readOnly()) return next();
  lastWrite = Date.now();
  res.setHeader('Retry-After', '15');
  res.status(503).json({ error: 'maintenance' });
}

/** Express: POST /api/internal/handover */
async function route(req, res) {
  if (!keyOk(req.get('x-handover-key'))) return res.status(403).json({ error: 'forbidden' });
  if (req.body && req.body.from === INSTANCE) return res.status(409).json({ error: 'self' });
  try {
    await drain();
    res.json({ ok: true, instance: INSTANCE });
  } catch (e) {
    console.error('handover xatosi:', e.message);
    res.status(500).json({ error: 'handover_failed' });
  }
}

/**
 * Yangi nusxa: bazani tiklashdan oldin eski nusxadan topshirishni so'rash.
 * Eski nusxa yo'q bo'lsa (birinchi ishga tushish, uyqudan uyg'onish) — tezda davom etadi.
 */
async function takeOver({ url = process.env.RENDER_EXTERNAL_URL || process.env.PUBLIC_URL, fetchImpl = fetch, retryMs = 5000 } = {}) {
  const key = secret();
  if (!url || !key) return 'skipped';
  const base = url.replace(/\/+$/, '');
  try {
    const h = await (await fetchImpl(`${base}/health`, { signal: AbortSignal.timeout(6000) })).json();
    if (!h || !h.instance || h.instance === INSTANCE) return 'no_peer';
  } catch {
    return 'no_peer';
  }
  let result = 'failed';
  for (let i = 0; i < 3; i++) {
    try {
      const r = await fetchImpl(`${base}/api/internal/handover`, {
        method: 'POST',
        headers: { 'content-type': 'application/json', 'x-handover-key': key },
        body: JSON.stringify({ from: INSTANCE }),
        signal: AbortSignal.timeout(120 * 1000),
      });
      if (r.ok) return 'done';
      result = `http_${r.status}`;
      // 403/404/409: eski nusxa bu imkoniyatni bilmaydi yoki kalit boshqa — qayta urinish foydasiz
      if (r.status < 500) return result;
    } catch (e) {
      result = `failed: ${e.message}`;
    }
    await new Promise((res) => setTimeout(res, retryMs));
  }
  return result;
}

/** Faqat testlar uchun */
function _reset() {
  drainedAt = 0;
  lastWrite = 0;
  clearTimeout(resumeTimer);
}

module.exports = { INSTANCE, readOnly, setHooks, drain, freeze, guard, route, takeOver, keyOk, secret, _reset };
