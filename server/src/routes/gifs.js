'use strict';
// GIF kutubxonasi: tashqi xizmatlarsiz (Giphy/Tenor kerak emas). GIF'larni foydalanuvchilar o'zi qo'shadi,
// "umumiy" deb belgilanganlari hammaga qidiruvda va "Mashhur"da chiqadi, qolganlari faqat egasiga.
const express = require('express');
const { q } = require('../db');
const { now, fail, auth, int, str } = require('../core');

const r = express.Router();

/** GIF sifatida qabul qilinadigan media: animatsiyali rasm yoki ovozsiz qisqa video */
const GIF_MEDIA = /^\/media\/[a-z0-9]{16,64}\.(gif|webp|mp4|webm)$/;
/** Shuncha turli foydalanuvchi shikoyat qilsa — GIF umumiy kutubxonadan avtomatik olinadi */
const AUTO_HIDE_REPORTS = 3;

function cleanTags(v) {
  return str(v, 200)
    .toLowerCase()
    .split(/[,#\n]+/)
    .map((t) => t.replace(/\s+/g, ' ').trim())
    .filter(Boolean)
    .slice(0, 10)
    .join(', ');
}
const dim = (v) => Math.min(8192, Math.max(0, int(v, 0)));

function serializeGif(viewer, g) {
  return { id: g.id, url: g.url, w: g.w, h: g.h, tags: g.tags, public: !!g.public, mine: g.user_id === viewer };
}

/**
 * GIF yuborilganda (yoki saqlanganda): kutubxonada bo'lmasa — egasining shaxsiy GIF'i sifatida qo'shiladi,
 * foydalanish soni oshadi va "So'nggi"ga tushadi.
 */
function useGif(uid, url, w, h, count = true) {
  if (!GIF_MEDIA.test(url)) fail(400, 'bad_media');
  let g = q.get('SELECT * FROM gifs WHERE url=?', url);
  if (!g) {
    const info = q.run('INSERT INTO gifs(url,w,h,user_id,created_at) VALUES(?,?,?,?,?)', url, dim(w), dim(h), uid, now());
    g = q.get('SELECT * FROM gifs WHERE id=?', info.lastInsertRowid);
  } else if ((!g.w || !g.h) && dim(w) && dim(h)) {
    q.run('UPDATE gifs SET w=?, h=? WHERE id=?', dim(w), dim(h), g.id);
  }
  if (count) q.run('UPDATE gifs SET uses=uses+1 WHERE id=?', g.id);
  q.run(`INSERT INTO gif_recent(user_id,gif_id,at) VALUES(?,?,?)
         ON CONFLICT(user_id,gif_id) DO UPDATE SET at=excluded.at`, uid, g.id, now());
  // so'nggilar ro'yxati cheksiz o'smasin
  q.run(`DELETE FROM gif_recent WHERE user_id=? AND gif_id NOT IN
         (SELECT gif_id FROM gif_recent WHERE user_id=? ORDER BY at DESC LIMIT 200)`, uid, uid);
  return q.get('SELECT * FROM gifs WHERE id=?', g.id);
}

/** Shikoyat: yetarlicha turli odam shikoyat qilsa — umumiy kutubxonadan olinadi (egasida qoladi) */
function reported(gifId) {
  const n = q.get("SELECT COUNT(DISTINCT user_id) AS c FROM reports WHERE target_type='gif' AND target_id=?", gifId).c;
  if (n >= AUTO_HIDE_REPORTS) q.run('UPDATE gifs SET public=0 WHERE id=?', gifId);
}

r.use(auth);

// Ro'yxat: tab=recent (men yuborgan/saqlaganlarim), tab=popular (hammaning eng ko'p yuborgani), q=teg bo'yicha qidiruv
r.get('/', (req, res) => {
  const uid = req.uid;
  const term = str(req.query.q, 60).trim().toLowerCase().replace(/^#/, '');
  const offset = Math.max(0, int(req.query.offset, 0));
  const limit = 60;
  let rows;
  if (term) {
    const like = `%${term.replace(/[\\%_]/g, (c) => `\\${c}`)}%`;
    rows = q.all(
      `SELECT g.* FROM gifs g LEFT JOIN users u ON u.id=g.user_id
       WHERE g.removed=0 AND g.tags LIKE ? ESCAPE '\\'
         AND (g.user_id=? OR (g.public=1 AND IFNULL(u.banned,0)=0))
       ORDER BY g.uses DESC, g.id DESC LIMIT ? OFFSET ?`,
      like, uid, limit, offset,
    );
  } else if (req.query.tab === 'popular') {
    rows = q.all(
      `SELECT g.* FROM gifs g LEFT JOIN users u ON u.id=g.user_id
       WHERE g.removed=0 AND g.public=1 AND IFNULL(u.banned,0)=0
       ORDER BY g.uses DESC, g.id DESC LIMIT ? OFFSET ?`,
      limit, offset,
    );
  } else {
    rows = q.all(
      `SELECT g.* FROM gif_recent x JOIN gifs g ON g.id=x.gif_id
       WHERE x.user_id=? AND g.removed=0 ORDER BY x.at DESC LIMIT ? OFFSET ?`,
      uid, limit, offset,
    );
  }
  res.json({ gifs: rows.map((g) => serializeGif(uid, g)), hasMore: rows.length === limit });
});

// Qurilmadan GIF qo'shish (fayl avval /api/media orqali yuklanadi) yoki chatdagi GIF'ni o'zimga saqlash
r.post('/', (req, res) => {
  const b = req.body;
  const url = str(b.url, 300);
  const before = q.get('SELECT * FROM gifs WHERE url=?', url);
  let g = useGif(req.uid, url, b.w, b.h, false);
  // teg va "umumiy" belgisini faqat GIF egasi o'zgartira oladi (boshqaning GIF'ini saqlash — faqat o'zim uchun)
  if (!before || g.user_id === req.uid) {
    const tags = b.tags === undefined ? g.tags : cleanTags(b.tags);
    const pub = b.public === undefined ? g.public : b.public === true ? 1 : 0;
    q.run('UPDATE gifs SET tags=?, public=?, removed=0 WHERE id=?', tags, pub, g.id);
    g = q.get('SELECT * FROM gifs WHERE id=?', g.id);
  }
  res.json({ gif: serializeGif(req.uid, g) });
});

// "So'nggi"dan olib tashlash
r.delete('/:id/recent', (req, res) => {
  q.run('DELETE FROM gif_recent WHERE user_id=? AND gif_id=?', req.uid, int(req.params.id));
  res.json({ ok: true });
});

// O'zim qo'shgan GIF'ni kutubxonadan o'chirish (yuborilgan xabarlarda qoladi)
r.delete('/:id', (req, res) => {
  const g = q.get('SELECT * FROM gifs WHERE id=?', int(req.params.id));
  if (!g || g.user_id !== req.uid) fail(404, 'not_found');
  q.run('UPDATE gifs SET removed=1, public=0 WHERE id=?', g.id);
  q.run('DELETE FROM gif_recent WHERE gif_id=?', g.id);
  res.json({ ok: true });
});

module.exports = r;
module.exports.useGif = useGif;
module.exports.reported = reported;
module.exports.GIF_MEDIA = GIF_MEDIA;
