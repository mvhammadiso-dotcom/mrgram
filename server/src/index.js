'use strict';
// mrgram server: REST API + WebSocket (real vaqt) + media fayllar
const http = require('node:http');
const path = require('node:path');
const fs = require('node:fs');
const express = require('express');
const compression = require('compression');
const { WebSocketServer } = require('ws');
const { MEDIA_DIR, q } = require('./db');
const { mediaFallback } = require('./storage');
const { HttpError, userIdByToken, addSocket, removeSocket, push } = require('./core');
const dm = require('./routes/dm');
const handover = require('./handover');

const app = express();
app.disable('x-powered-by');
app.set('trust proxy', true);

app.use((req, res, next) => {
  res.setHeader('Access-Control-Allow-Origin', '*');
  // X-Mrgram-Device — qurilma nomi (kirilgan qurilmalar ro'yxati uchun). Sayt boshqa manzilda (Cloudflare Pages)
  // turganda brauzer avval OPTIONS so'raydi: javob 2 soat eslab qolinadi — har so'rovga qo'shimcha kutish bo'lmaydi.
  res.setHeader('Access-Control-Allow-Headers', 'Authorization, Content-Type, X-Mrgram-Device');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, PATCH, PUT, DELETE, OPTIONS');
  res.setHeader('Access-Control-Max-Age', '7200');
  if (req.method === 'OPTIONS') return res.sendStatus(204);
  next();
});

// Matn javoblari (web ilova fayllari, JSON) siqilib yuboriladi — trafik 3-5 barobar kam.
// Video, rasm va APK allaqachon siqilgan — ularga tegilmaydi (Range so'rovlari ham buzilmaydi).
app.use(compression({ filter: (req, res) => !req.path.startsWith('/media') && req.path !== '/api/app/download' && compression.filter(req, res) }));

app.get('/health', (_req, res) => res.json({ ok: true, name: 'mrgram', instance: handover.INSTANCE }));
// hujjatlar brauzerda ochilmaydi (faqat yuklab olinadi) — boshqa sahifa sifatida ishlatib bo'lmasin
const DOC_EXT = /\.(pdf|zip|rar|7z|docx?|xlsx?|pptx?|txt|csv|apk|bin)$/i;
app.use('/media', (req, res, next) => {
  res.setHeader('X-Content-Type-Options', 'nosniff');
  if (DOC_EXT.test(req.path)) {
    res.setHeader('Content-Disposition', 'attachment');
    res.setHeader('Content-Security-Policy', "default-src 'none'; sandbox");
  }
  next();
});
app.use('/media', express.static(MEDIA_DIR, { maxAge: '30d', immutable: true }), mediaFallback(MEDIA_DIR));

const json = express.json({ limit: '1mb' });
// deploy: yangi nusxa bazani shu yerdan so'rab oladi; topshirilgach yozuvchi so'rovlar to'xtatiladi
app.post('/api/internal/handover', express.json({ limit: '10kb' }), handover.route);
app.use('/api', handover.guard);
app.use('/api/auth', json, require('./routes/auth'));
app.use('/api/users', json, require('./routes/users'));
const posts = require('./routes/posts');
app.use('/api/posts', json, posts);
// rejalashtirilgan postlar vaqti kelganda o'zi joylanadi
const publishDue = () => {
  if (handover.readOnly()) return;
  try { posts.publishDue(); } catch (e) { console.error('publishDue', e); }
};
setInterval(publishDue, 20 * 1000).unref();
setTimeout(publishDue, 3000).unref();
app.use('/api/stories', json, require('./routes/stories'));
app.use('/api/dm', json, dm);
app.use('/api/gifs', json, require('./routes/gifs'));
app.use('/api/admin', json, require('./routes/admin'));
app.use('/api/verify', json, require('./routes/verify'));
app.use('/api/support', json, require('./routes/support'));
app.use('/api/notes', json, require('./routes/notes'));
app.use('/api/app', require('./routes/app'));
app.use('/api', (req, res, next) => (req.path === '/media' ? next() : json(req, res, next)), require('./routes/misc'));

// Sayt alohida joylangan bo'lsa (WEB_URL, masalan Cloudflare Pages: bepul, cheksiz trafik, CDN) — sahifa
// so'rovlari o'sha yerga yo'naltiriladi: serverdan web fayllari (birinchi ochilishda ~4 MB) ketmaydi.
// Eski havolalar (https://mrgram.onrender.com/@nom) ham ishlayveradi.
const webUrl = () => {
  try {
    const u = new URL(process.env.WEB_URL || '');
    return /^https?:$/.test(u.protocol) ? u.origin : '';
  } catch {
    return '';
  }
};
app.get(/^\/(?!api|media|ws|health).*/, (req, res, next) => {
  const w = webUrl();
  if (!w) return next();
  res.set('cache-control', 'no-store');
  res.redirect(302, w + req.originalUrl);
});

// Flutter web versiyasi (agar yig'ilgan bo'lsa) — brauzerda ham ishlaydi
const WEB_DIR = process.env.WEB_DIR || path.join(__dirname, '..', 'web');
if (fs.existsSync(path.join(WEB_DIR, 'index.html'))) {
  app.use(express.static(WEB_DIR));
  app.get(/^\/(?!api|media|ws).*/, (_req, res) => res.sendFile(path.join(WEB_DIR, 'index.html')));
} else {
  app.get('/', (_req, res) => res.type('text').send('mrgram server ishlayapti'));
}

app.use('/api', (_req, _res, next) => next(new HttpError(404, 'not_found')));
// eslint-disable-next-line no-unused-vars
app.use((err, _req, res, _next) => {
  const status = err.status || err.statusCode || 500;
  if (status >= 500) console.error(err);
  res.status(status).json({ error: err.code || (status === 413 ? 'too_large' : 'server_error') });
});

const server = http.createServer(app);
const wss = new WebSocketServer({ noServer: true });

server.on('upgrade', (req, socket, head) => {
  const url = new URL(req.url, 'http://x');
  if (url.pathname !== '/ws') return socket.destroy();
  const uid = userIdByToken(url.searchParams.get('token'));
  if (!uid) return socket.destroy();
  wss.handleUpgrade(req, socket, head, (ws) => {
    ws.uid = uid;
    ws.isAlive = true;
    addSocket(uid, ws);
    ws.on('pong', () => { ws.isAlive = true; });
    ws.on('message', (raw) => {
      let m;
      try { m = JSON.parse(String(raw)); } catch { return; }
      if (m.event === 'typing') dm.typing(uid, m.conversationId);
      else if (m.event === 'ping') push(uid, 'pong', {});
    });
    ws.on('close', () => removeSocket(uid, ws));
    ws.send(JSON.stringify({ event: 'hello', data: { userId: uid } }));
  });
});

// yo'qoladigan xabarlar: muddati o'tganlari bazadan o'chiriladi (ro'yxatlarda ular baribir ko'rinmaydi)
setInterval(() => {
  try {
    q.run('DELETE FROM messages WHERE expires_at IS NOT NULL AND expires_at <= ?', Date.now());
  } catch (e) {
    console.error('expire', e.message);
  }
}, 5 * 60 * 1000).unref();

// uzilgan ulanishlarni tozalash
setInterval(() => {
  for (const ws of wss.clients) {
    if (!ws.isAlive) { ws.terminate(); continue; }
    ws.isAlive = false;
    ws.ping();
  }
}, 30000).unref();

// Render bepul rejasida uxlab qolmaslik uchun o'ziga ping
const SELF = process.env.RENDER_EXTERNAL_URL || process.env.PUBLIC_URL;
if (SELF) setInterval(() => fetch(`${SELF}/health`).catch(() => {}), 9 * 60 * 1000).unref();

// To'g'ridan-to'g'ri ishga tushirilsa (zaxirasiz). Odatda src/start.js orqali ishga tushiriladi.
if (require.main === module) {
  const PORT = Number(process.env.PORT) || 3000;
  server.listen(PORT, () => console.log(`mrgram server: http://localhost:${PORT}`));
}

module.exports = { app, server };
