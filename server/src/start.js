'use strict';
// Ishga tushirish: avval (sozlangan bo'lsa) bazani bulutdagi zaxiradan tiklaydi, keyin serverni ochadi.
const fs = require('node:fs');
const { DB_FILE } = require('./config');
const storage = require('./storage');
const handover = require('./handover');

(async () => {
  // Bazani zaxiradan olishdan oldin eski nusxa (deploy paytida hali ishlayotgan bo'lsa) oxirgi holatni saqlab topshiradi
  if (storage.storage.enabled && !(fs.existsSync(DB_FILE) && fs.statSync(DB_FILE).size > 0)) {
    console.log(`handover: ${await handover.takeOver()}`);
  }
  try {
    const r = await storage.restoreDb(DB_FILE);
    if (r !== 'disabled') console.log(`zaxira: ${r === 'restored' ? 'baza tiklandi' : r === 'local' ? 'mahalliy baza bor' : 'zaxira hali bo\'sh'}`);
  } catch (e) {
    // Zaxiradan o'qib bo'lmasa bo'sh baza bilan ishga tushmaymiz — aks holda keyingi zaxira eski ma'lumotni ustidan yozib yuboradi
    console.error('Zaxiradan tiklab bo\'lmadi:', e.message);
    process.exit(1);
  }

  const { db } = require('./db');
  const { server } = require('./index');
  const backup = storage.startDbBackup(db);
  handover.setHooks({ drain: () => backup.handoff(), resume: () => backup.resume() });
  if (storage.storage.enabled) console.log('zaxira: yoqilgan');
  const mail = require('./mail');
  if (mail.mailEnabled()) console.log(`email: ${mail.provider()} orqali kod yuboriladi`);
  else console.warn("email: sozlanmagan (BREVO_API_KEY + MAIL_FROM) — ro'yxatdan o'tish kodsiz ishlaydi");

  const PORT = Number(process.env.PORT) || 3000;
  server.listen(PORT, () => console.log(`mrgram server: http://localhost:${PORT}`));

  let closing = false;
  const shutdown = async (sig) => {
    if (closing) return;
    closing = true;
    console.log(`${sig}: zaxira saqlanmoqda...`);
    server.close();
    try {
      await backup.flush();
    } catch (e) {
      console.error(e);
    }
    process.exit(0);
  };
  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT', () => shutdown('SIGINT'));
})();
