'use strict';
// Asosiy server qulfi: bir vaqtda faqat bitta server bazaga yozadi va zaxirani yangilaydi.
//
// Server boshqa joyga ko'chirilganda (masalan, Render -> Oracle) yangi server PRIMARY=1 va
// PUBLIC_URL bilan ishga tushadi va bulutdagi db/primary.json ga o'z manzilini yozadi.
// Eski server (ishlayotgan bo'lsa) buni ko'radi: yozishni to'xtatadi, oxirgi holatni zaxiraga
// saqlaydi, "topshirdim" deb yozadi va qayta ishga tushib, faqat yangi manzilga yo'naltiruvchiga
// aylanadi. Yangi server shundan keyingina bazani zaxiradan tiklaydi — ma'lumot ikkiga bo'linmaydi.
// Eski ilovalar (ichida eski manzil yozilgan) yo'naltirish orqali yangilanishni topib, yangi
// versiyani yuklab oladi.
const fs = require('node:fs');
const path = require('node:path');

const PRIMARY_KEY = 'db/primary.json';
const RELEASED_KEY = 'db/released.json';

const norm = (u) => {
  try {
    const x = new URL(String(u || ''));
    return /^https?:$/.test(x.protocol) ? x.origin : '';
  } catch {
    return '';
  }
};
const selfUrl = (env = process.env) => norm(env.PUBLIC_URL || env.RENDER_EXTERNAL_URL);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function readJson(s, key) {
  const buf = await s.get(key);
  if (!buf) return null;
  try {
    const j = JSON.parse(String(buf));
    return j && typeof j === 'object' ? j : null;
  } catch {
    return null;
  }
}

/**
 * Ishga tushishda (bazaga tegishdan oldin) nima qilishni hal qiladi:
 *   { mode: 'normal' } — oddiy ish
 *   { mode: 'redirect', target } — asosiy server boshqa joyda: faqat yo'naltirish
 */
async function decide({ s, env = process.env, dataDir, wait = 150 * 1000, poll = 5000, log = console.log } = {}) {
  if (!s || !s.enabled) return { mode: 'normal' };
  const self = selfUrl(env);
  const p = await readJson(s, PRIMARY_KEY);
  const current = p ? norm(p.url) : '';
  const marker = path.join(dataDir, 'yielded.json');

  if (env.PRIMARY !== '1') {
    return current && current !== self ? { mode: 'redirect', target: current } : { mode: 'normal' };
  }
  if (!self) throw new Error('PRIMARY=1 uchun PUBLIC_URL kerak (masalan, https://mrgram.duckdns.org)');
  if (current === self) return { mode: 'normal' };
  // bu server ilgari keyinroq egallagan boshqa serverga topshirgan — qayta tortib olmaydi (aks holda ikki server
  // bir-biridan navbat bilan tortib olaverardi). Qayta asosiy qilish uchun DATA_DIR/yielded.json ni o'chiring.
  if (current && fs.existsSync(marker)) {
    try {
      if (norm(JSON.parse(fs.readFileSync(marker, 'utf8')).to) === current) return { mode: 'redirect', target: current };
    } catch {
      /* buzuq belgi — e'tiborsiz */
    }
  }

  const at = Date.now();
  await s.put(PRIMARY_KEY, Buffer.from(JSON.stringify({ url: self, at })));
  fs.rmSync(marker, { force: true });
  log(`asosiy server: ${self} (oldingi: ${current || "noma'lum"}) — oldingi server topshirishi kutilmoqda`);
  // oldingi server ishlayotgan bo'lsa — u oxirgi holatni saqlab, "topshirdim" deb yozguncha kutamiz
  for (const end = Date.now() + wait; Date.now() < end; ) {
    const r = await readJson(s, RELEASED_KEY).catch(() => null);
    if (r && norm(r.primary) === self && Number(r.claim) === at) {
      log(`asosiy server: ${norm(r.url) || 'oldingi server'} bazani topshirdi`);
      return { mode: 'normal', claimed: true, released: true };
    }
    await sleep(poll);
  }
  log("asosiy server: oldingi server javob bermadi (ishlamayapti) — oxirgi zaxiradan davom etiladi");
  return { mode: 'normal', claimed: true, released: false };
}

/** Oddiy ishlayotgan server: asosiy server boshqasiga o'tganini kuzatish */
function watch({ s, env = process.env, every = 60 * 1000, onOther }) {
  if (!s || !s.enabled) return () => {};
  const self = selfUrl(env);
  let busy = false;
  const tick = async () => {
    if (busy) return;
    busy = true;
    try {
      const p = await readJson(s, PRIMARY_KEY);
      const u = p ? norm(p.url) : '';
      if (u && u !== self) await onOther(u, p);
    } catch (e) {
      console.error('asosiy server tekshiruvi:', e.message);
    } finally {
      busy = false;
    }
  };
  const t = setInterval(tick, every);
  t.unref();
  return () => clearInterval(t);
}

/** Topshirildi: yangi asosiy serverga xabar va qayta tortib olmaslik uchun belgi */
async function released({ s, env = process.env, dataDir, claim }) {
  const self = selfUrl(env);
  await s.put(RELEASED_KEY, Buffer.from(JSON.stringify({ url: self, primary: norm(claim.url), claim: claim.at, at: Date.now() })));
  try {
    fs.writeFileSync(path.join(dataDir, 'yielded.json'), JSON.stringify({ to: norm(claim.url), at: Date.now() }));
  } catch {
    /* disk yo'q — muhim emas */
  }
}

module.exports = { decide, watch, released, selfUrl, norm, readJson, PRIMARY_KEY, RELEASED_KEY };
