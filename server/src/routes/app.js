'use strict';
/**
 * Ilova yangilanishlari: GitHub'dagi eng so'nggi release (build-N) haqida ma'lumot va APK yuklab berish.
 * Repo yopiq (private) bo'lgani uchun so'rovlar server orqali GITHUB_TOKEN bilan yuboriladi.
 *   GITHUB_TOKEN — GitHub'da "fine-grained token": faqat shu repo, Contents: Read-only
 *   GITHUB_REPO  — ixtiyoriy, standart: mvhammadiso-dotcom/mrgram
 */
const express = require('express');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const { Readable } = require('node:stream');

const r = express.Router();
// Yangi build chiqqach bir daqiqa ichida yuklab olish va tekshiruv eng so'nggi versiyani beradi
const CACHE_MS = 60 * 1000;
let cache = { at: 0, data: null };

function ghHeaders(extra = {}) {
  const h = { 'user-agent': 'mrgram-server', 'x-github-api-version': '2022-11-28', ...extra };
  if (process.env.GITHUB_TOKEN) h.authorization = `Bearer ${process.env.GITHUB_TOKEN}`;
  return h;
}
const repo = () => process.env.GITHUB_REPO || 'mvhammadiso-dotcom/mrgram';

async function latest(force = false) {
  if (!force && cache.data && Date.now() - cache.at < CACHE_MS) return cache.data;
  const res = await fetch(`https://api.github.com/repos/${repo()}/releases/latest`, { headers: ghHeaders({ accept: 'application/vnd.github+json' }) });
  if (!res.ok) throw new Error(`github ${res.status}`);
  const rel = await res.json();
  const apk = (rel.assets || []).find((a) => /\.apk$/i.test(a.name));
  const build = Number(String(rel.tag_name || '').replace(/\D/g, '')) || 0;
  const data = apk
    ? {
      build,
      // release nomidan ko'rinadigan versiya: "mrgram 8.8.6" -> "8.8.6" (eski "mrgram 7" -> "7")
      version: (String(rel.name || '').match(/\d+(?:\.\d+)+/) || [])[0] || String(build),
      name: rel.name || rel.tag_name,
      notes: String(rel.body || '').slice(0, 2000),
      size: apk.size,
      publishedAt: Date.parse(rel.published_at) || 0,
      assetId: apk.id,
    }
    : null;
  cache = { at: Date.now(), data };
  return data;
}

r.get('/latest', async (_req, res) => {
  try {
    const d = await latest();
    if (!d) return res.json({ build: 0 });
    const { assetId, ...pub } = d;
    void assetId;
    res.set('cache-control', 'no-store').json({ ...pub, url: '/api/app/download' });
  } catch (e) {
    console.error('Yangilanish tekshiruvi:', e.message);
    res.json({ build: 0 });
  }
});

r.get('/download', async (req, res, next) => {
  // brauzer (web'dagi tasma) to'g'ridan-to'g'ri ochadi: xato bo'lsa JSON o'rniga saytga qaytariladi
  const fail = (code, error) => (req.accepts(['json', 'html']) === 'html' ? res.redirect(302, '/') : res.status(code).json({ error }));
  try {
    const d = await latest(Date.now() - cache.at > 30 * 1000);
    if (!d) return fail(404, 'not_found');
    const gh = await fetch(`https://api.github.com/repos/${repo()}/releases/assets/${d.assetId}`, {
      headers: ghHeaders({ accept: 'application/octet-stream' }),
      redirect: 'manual',
    });
    // GitHub bir necha daqiqa amal qiladigan imzoli havola beradi: APK'ni foydalanuvchi to'g'ridan-to'g'ri
    // GitHub'dan yuklaydi, server trafigi sarflanmaydi (havolada kalit yo'q, faqat shu fayl uchun).
    const loc = gh.headers.get('location');
    if (gh.status >= 300 && gh.status < 400 && loc && /^https:\/\//.test(loc) && process.env.APK_PROXY !== '1') {
      res.set('cache-control', 'no-store');
      return res.redirect(302, loc);
    }
    // APK_PROXY=1 bo'lsa yoki havola kelmasa — server orqali uzatiladi
    const body = loc ? await fetch(loc) : gh;
    if (!body.ok || !body.body) return fail(502, 'download_failed');
    res.set({
      'content-type': 'application/vnd.android.package-archive',
      'content-disposition': `attachment; filename="mrgram-${d.build}.apk"`,
      'cache-control': 'no-store',
    });
    const len = body.headers.get('content-length');
    if (len) res.set('content-length', len);
    Readable.fromWeb(body.body).on('error', next).pipe(res);
  } catch (e) {
    if (res.headersSent) return next(e);
    console.error('APK yuklab berish:', e.message);
    fail(502, 'download_failed');
  }
});

// Web versiyaning joriy nusxasi (main.dart.js mazmunidan). Ochiq sahifa buni solishtirib,
// yangi web joylangan bo'lsa o'zini yangilaydi.
const WEB_DIR = process.env.WEB_DIR || path.join(__dirname, '..', '..', 'web');
let webVer = { mtime: -1, v: '' };
r.get('/web', (_req, res) => {
  try {
    const f = path.join(WEB_DIR, 'main.dart.js');
    const st = fs.statSync(f);
    if (st.mtimeMs !== webVer.mtime) {
      webVer = { mtime: st.mtimeMs, v: crypto.createHash('sha1').update(fs.readFileSync(f)).digest('hex').slice(0, 16) };
    }
    res.set('cache-control', 'no-store').json({ v: webVer.v });
  } catch {
    res.set('cache-control', 'no-store').json({ v: '' });
  }
});

/**
 * Media holati — faqat sonlar (nomlar, foydalanuvchilar ko'rsatilmaydi): profil rasmlari va oxirgi postlar
 * fayllari serverda (diskda yoki bulutda) bormi, qaysi formatda. Webda rasm ko'rinmasa sababini topish uchun.
 */
let health = { at: 0, data: null, busy: null };
function sniff(file) {
  try {
    const fd = fs.openSync(file, 'r');
    const b = Buffer.alloc(16);
    fs.readSync(fd, b, 0, 16, 0);
    fs.closeSync(fd);
    if (b[0] === 0xff && b[1] === 0xd8) return 'jpeg';
    if (b.slice(0, 4).toString('hex') === '89504e47') return 'png';
    if (b.slice(0, 4).toString() === 'RIFF' && b.slice(8, 12).toString() === 'WEBP') return 'webp';
    if (b.slice(0, 3).toString() === 'GIF') return 'gif';
    if (b.slice(4, 8).toString() === 'ftyp') return b.slice(8, 12).toString().trim() || 'ftyp';
    return 'other';
  } catch {
    return 'unreadable';
  }
}
async function mediaHealth() {
  const { q } = require('../db');
  const { MEDIA_DIR } = require('../config');
  const { storage } = require('../storage');
  const check = async (urls) => {
    const out = { total: urls.length, disk: 0, cloud: 0, missing: 0, external: 0, cloudError: 0, ext: {}, bytes: {} };
    for (const u of urls) {
      if (!u.startsWith('/media/')) {
        out.external++;
        continue;
      }
      const name = path.basename(u);
      const ext = path.extname(name).slice(1) || '-';
      out.ext[ext] = (out.ext[ext] || 0) + 1;
      const file = path.join(MEDIA_DIR, name);
      if (fs.existsSync(file)) {
        out.disk++;
        const k = sniff(file);
        out.bytes[k] = (out.bytes[k] || 0) + 1;
        continue;
      }
      if (!storage.enabled) {
        out.missing++;
        continue;
      }
      try {
        if (await storage.exists(`media/${name}`)) out.cloud++;
        else out.missing++;
      } catch {
        out.cloudError++;
      }
    }
    return out;
  };
  const avatars = q.all("SELECT avatar FROM users WHERE avatar<>'' ORDER BY id DESC LIMIT 300").map((x) => x.avatar);
  const media = q.all('SELECT url FROM post_media ORDER BY post_id DESC LIMIT 200').map((x) => x.url);
  return { at: Date.now(), storage: storage.enabled, avatars: await check(avatars), posts: await check(media) };
}
r.get('/media-health', async (_req, res) => {
  if (health.data && Date.now() - health.at < 2 * 60 * 1000) return res.json(health.data);
  try {
    health.busy = health.busy || mediaHealth();
    health.data = await health.busy;
    health.at = Date.now();
    res.json(health.data);
  } catch (e) {
    res.status(500).json({ error: String(e.message || e).slice(0, 200) });
  } finally {
    health.busy = null;
  }
});

module.exports = r;
module.exports._reset = () => { cache = { at: 0, data: null }; };
