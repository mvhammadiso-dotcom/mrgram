// Cloudflare Worker: Render'dagi bepul server 15 daqiqa jim tursa uxlab qoladi va keyingi ochilish
// ~1 daqiqa kutadi. Bu kichik dastur har 10 daqiqada /health ga murojaat qilib, uni uyg'oq ushlaydi.
// Sozlash: Worker -> Settings -> Triggers -> Cron Triggers: */10 * * * *
// Trafik: oyiga ~2 MB. Render bepul rejasi: bitta xizmat uchun 750 soat (oyiga ~744 soat yetadi).
const SERVER = 'https://mrgram.onrender.com';

export default {
  async scheduled(_event, _env, ctx) {
    ctx.waitUntil(fetch(`${SERVER}/health`, { headers: { 'user-agent': 'mrgram-keepalive' } }));
  },
  async fetch() {
    return new Response('mrgram keep-alive', { headers: { 'content-type': 'text/plain; charset=utf-8' } });
  },
};
