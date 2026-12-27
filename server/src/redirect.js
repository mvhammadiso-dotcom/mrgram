'use strict';
// Faqat yo'naltirish rejimi: asosiy server boshqa joyga ko'chgan. Bazaga, zaxiraga tegilmaydi.
// Saytni ochgan brauzer va eski ilovalar (yangilanish tekshiruvi, APK yuklash) yangi manzilga
// o'tkaziladi. Javoblar juda kichik — trafik deyarli sarflanmaydi.
const http = require('node:http');
const primary = require('./primary');

function start({ target, s, env = process.env, port = Number(env.PORT) || 3000, every = 5 * 60 * 1000 } = {}) {
  let to = primary.norm(target);
  const self = primary.selfUrl(env);
  const server = http.createServer((req, res) => {
    const url = String(req.url || '/').startsWith('/') ? req.url : '/';
    if (url === '/health' || url.startsWith('/health?')) {
      res.writeHead(200, { 'content-type': 'application/json', 'cache-control': 'no-store' });
      return res.end(JSON.stringify({ ok: true, name: 'mrgram', redirect: to }));
    }
    const cors = {
      'access-control-allow-origin': '*',
      'access-control-allow-headers': 'Authorization, Content-Type, X-Mrgram-Device',
      'access-control-allow-methods': 'GET, POST, PATCH, PUT, DELETE, OPTIONS',
    };
    if (req.method === 'OPTIONS') {
      res.writeHead(204, cors);
      return res.end();
    }
    // GET — 302 (ilova va brauzer o'zi ergashadi), qolganlari — usulni saqlovchi 307
    const get = req.method === 'GET' || req.method === 'HEAD';
    res.writeHead(get ? 302 : 307, { ...cors, location: to + url, 'cache-control': 'no-store', 'content-length': '0' });
    res.end();
  });
  // real vaqt ulanishlari yo'naltirilmaydi — ilova yangi versiyada to'g'ri manzilga ulanadi
  server.on('upgrade', (_req, socket) => socket.destroy());
  server.listen(port, () => console.log(`mrgram: faqat yo'naltirish rejimi -> ${to}`));

  // asosiy server yana o'zgarsa (yoki bu server qayta asosiy qilinsa) — yangilanadi / qayta ishga tushadi
  const t = setInterval(async () => {
    try {
      const p = await primary.readJson(s, primary.PRIMARY_KEY);
      const u = p ? primary.norm(p.url) : '';
      if (!u || u === self) {
        console.log("asosiy server qulfi o'zgardi — oddiy rejimda qayta ishga tushiriladi");
        server.close();
        setTimeout(() => process.exit(0), 500).unref();
      } else if (u !== to) {
        to = u;
        console.log(`yo'naltirish manzili yangilandi -> ${to}`);
      }
    } catch (e) {
      console.error('yo\'naltirish: qulfni tekshirib bo\'lmadi:', e.message);
    }
  }, every);
  t.unref();
  server.on('close', () => clearInterval(t));
  return server;
}

module.exports = { start };
