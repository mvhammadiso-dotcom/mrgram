'use strict';
/**
 * Ilova yangilanishlari: GitHub'dagi eng so'nggi release (build-N) haqida ma'lumot va APK yuklab berish.
 * Repo yopiq (private) bo'lgani uchun so'rovlar server orqali GITHUB_TOKEN bilan yuboriladi.
 *   GITHUB_TOKEN — GitHub'da "fine-grained token": faqat shu repo, Contents: Read-only
 *   GITHUB_REPO  — ixtiyoriy, standart: mvhammadiso-dotcom/mrgram
 */
const express = require('express');
const { Readable } = require('node:stream');

const r = express.Router();
const CACHE_MS = 10 * 60 * 1000;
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

r.get('/download', async (_req, res, next) => {
  try {
    const d = await latest();
    if (!d) return res.status(404).json({ error: 'not_found' });
    const gh = await fetch(`https://api.github.com/repos/${repo()}/releases/assets/${d.assetId}`, {
      headers: ghHeaders({ accept: 'application/octet-stream' }),
      redirect: 'follow',
    });
    if (!gh.ok || !gh.body) return res.status(502).json({ error: 'download_failed' });
    res.set({
      'content-type': 'application/vnd.android.package-archive',
      'content-disposition': `attachment; filename="mrgram-${d.build}.apk"`,
      'cache-control': 'no-store',
    });
    const len = gh.headers.get('content-length');
    if (len) res.set('content-length', len);
    Readable.fromWeb(gh.body).on('error', next).pipe(res);
  } catch (e) {
    next(e);
  }
});

module.exports = r;
module.exports._reset = () => { cache = { at: 0, data: null }; };
