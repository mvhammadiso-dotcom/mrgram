'use strict';
// mrgram ma'lumotlar bazasi: Node.js ichidagi SQLite (qo'shimcha native kutubxona kerak emas)
const { DatabaseSync } = require('node:sqlite');
const { DATA_DIR, MEDIA_DIR, DB_FILE } = require('./config');

const db = new DatabaseSync(DB_FILE);
db.exec('PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;');

db.exec(`
CREATE TABLE IF NOT EXISTS users (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  username TEXT NOT NULL UNIQUE COLLATE NOCASE,
  email TEXT UNIQUE COLLATE NOCASE,
  pass_hash TEXT NOT NULL,
  name TEXT NOT NULL DEFAULT '',
  bio TEXT NOT NULL DEFAULT '',
  website TEXT NOT NULL DEFAULT '',
  avatar TEXT NOT NULL DEFAULT '',
  is_private INTEGER NOT NULL DEFAULT 0,
  verified INTEGER NOT NULL DEFAULT 0,
  lang TEXT NOT NULL DEFAULT 'uz',
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS sessions (
  token TEXT PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS follows (
  follower_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  followee_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  status TEXT NOT NULL DEFAULT 'accepted',
  created_at INTEGER NOT NULL,
  PRIMARY KEY (follower_id, followee_id)
);
CREATE INDEX IF NOT EXISTS follows_followee ON follows(followee_id, status);
CREATE TABLE IF NOT EXISTS posts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  type TEXT NOT NULL DEFAULT 'post',
  caption TEXT NOT NULL DEFAULT '',
  location TEXT NOT NULL DEFAULT '',
  comments_off INTEGER NOT NULL DEFAULT 0,
  likes_hidden INTEGER NOT NULL DEFAULT 0,
  archived INTEGER NOT NULL DEFAULT 0,
  pinned INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS posts_user ON posts(user_id, id);
CREATE TABLE IF NOT EXISTS post_media (
  post_id INTEGER NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  idx INTEGER NOT NULL,
  url TEXT NOT NULL,
  kind TEXT NOT NULL DEFAULT 'image',
  w INTEGER NOT NULL DEFAULT 0,
  h INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (post_id, idx)
);
CREATE TABLE IF NOT EXISTS post_tags (
  post_id INTEGER NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  tag TEXT NOT NULL COLLATE NOCASE,
  PRIMARY KEY (post_id, tag)
);
CREATE INDEX IF NOT EXISTS post_tags_tag ON post_tags(tag);
CREATE TABLE IF NOT EXISTS post_user_tags (
  post_id INTEGER NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  PRIMARY KEY (post_id, user_id)
);
CREATE TABLE IF NOT EXISTS likes (
  post_id INTEGER NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (post_id, user_id)
);
CREATE TABLE IF NOT EXISTS comments (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  post_id INTEGER NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  parent_id INTEGER REFERENCES comments(id) ON DELETE CASCADE,
  text TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS comments_post ON comments(post_id, id);
CREATE TABLE IF NOT EXISTS comment_likes (
  comment_id INTEGER NOT NULL REFERENCES comments(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  PRIMARY KEY (comment_id, user_id)
);
CREATE TABLE IF NOT EXISTS saves (
  post_id INTEGER NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  collection TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL,
  PRIMARY KEY (post_id, user_id)
);
CREATE TABLE IF NOT EXISTS stories (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  url TEXT NOT NULL,
  kind TEXT NOT NULL DEFAULT 'image',
  caption TEXT NOT NULL DEFAULT '',
  close_friends INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS stories_user ON stories(user_id, expires_at);
CREATE TABLE IF NOT EXISTS story_views (
  story_id INTEGER NOT NULL REFERENCES stories(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  reaction TEXT NOT NULL DEFAULT '',
  liked INTEGER NOT NULL DEFAULT 0,
  at INTEGER NOT NULL,
  PRIMARY KEY (story_id, user_id)
);
CREATE TABLE IF NOT EXISTS highlights (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  cover TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS highlight_items (
  highlight_id INTEGER NOT NULL REFERENCES highlights(id) ON DELETE CASCADE,
  story_id INTEGER NOT NULL REFERENCES stories(id) ON DELETE CASCADE,
  PRIMARY KEY (highlight_id, story_id)
);
CREATE TABLE IF NOT EXISTS close_friends (
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  friend_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  PRIMARY KEY (user_id, friend_id)
);
CREATE TABLE IF NOT EXISTS blocks (
  blocker_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  blocked_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  PRIMARY KEY (blocker_id, blocked_id)
);
CREATE TABLE IF NOT EXISTS reports (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL,
  target_type TEXT NOT NULL,
  target_id INTEGER NOT NULL,
  reason TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS notifications (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  actor_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  type TEXT NOT NULL,
  post_id INTEGER,
  comment_id INTEGER,
  text TEXT NOT NULL DEFAULT '',
  read INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS notifications_user ON notifications(user_id, id);
CREATE TABLE IF NOT EXISTS conversations (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  is_group INTEGER NOT NULL DEFAULT 0,
  title TEXT NOT NULL DEFAULT '',
  created_by INTEGER,
  updated_at INTEGER NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS conv_members (
  conv_id INTEGER NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  last_read INTEGER NOT NULL DEFAULT 0,
  muted INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (conv_id, user_id)
);
CREATE INDEX IF NOT EXISTS conv_members_user ON conv_members(user_id);
CREATE TABLE IF NOT EXISTS messages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  conv_id INTEGER NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL DEFAULT 'text',
  text TEXT NOT NULL DEFAULT '',
  media_url TEXT NOT NULL DEFAULT '',
  post_id INTEGER,
  story_id INTEGER,
  reply_to INTEGER,
  deleted INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS messages_conv ON messages(conv_id, id);
CREATE TABLE IF NOT EXISTS message_reactions (
  message_id INTEGER NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  emoji TEXT NOT NULL,
  PRIMARY KEY (message_id, user_id)
);
`);

// Admin: sessiyalar va harakatlar jurnali
db.exec(`
CREATE TABLE IF NOT EXISTS admin_sessions (
  token TEXT PRIMARY KEY,
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS admin_audit (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  action TEXT NOT NULL,
  target_type TEXT NOT NULL DEFAULT '',
  target_id INTEGER,
  details TEXT NOT NULL DEFAULT '',
  ip TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS report_status (
  report_id INTEGER PRIMARY KEY REFERENCES reports(id) ON DELETE CASCADE,
  resolved INTEGER NOT NULL DEFAULT 0
);
-- emailga yuborilgan tasdiqlash kodlari (ro'yxatdan o'tish / parolni tiklash)
CREATE TABLE IF NOT EXISTS email_codes (
  email TEXT NOT NULL,
  purpose TEXT NOT NULL,
  code_hash TEXT NOT NULL,
  data TEXT NOT NULL DEFAULT '{}',
  attempts INTEGER NOT NULL DEFAULT 0,
  sent_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  PRIMARY KEY (email, purpose)
);
-- kim qaysi postni qancha ko'rgani (reels tavsiyalari uchun)
CREATE TABLE IF NOT EXISTS post_views (
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  post_id INTEGER NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  watched_ms INTEGER NOT NULL DEFAULT 0,
  count INTEGER NOT NULL DEFAULT 0,
  interest INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, post_id)
);
CREATE INDEX IF NOT EXISTS idx_post_views_post ON post_views(post_id);
-- telefonlarning push (FCM) tokenlari; sessiya tugasa (chiqish) — push ham to'xtaydi
-- bitta telefonda bir nechta akkaunt bo'lishi mumkin: token + akkaunt juftligi
CREATE TABLE IF NOT EXISTS push_tokens (
  token TEXT NOT NULL,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  session TEXT NOT NULL,
  lang TEXT NOT NULL DEFAULT 'uz',
  updated_at INTEGER NOT NULL,
  native INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (token, user_id)
);
CREATE INDEX IF NOT EXISTS idx_push_tokens_user ON push_tokens(user_id);
`);

// Eski bazalar uchun yangi ustunlar (migratsiya)
function addColumn(table, col, def) {
  const cols = db.prepare(`PRAGMA table_info(${table})`).all().map((c) => c.name);
  if (cols.includes(col)) return false;
  db.exec(`ALTER TABLE ${table} ADD COLUMN ${col} ${def}`);
  return true;
}
addColumn('users', 'banned', 'INTEGER NOT NULL DEFAULT 0');
addColumn('users', 'phone', "TEXT NOT NULL DEFAULT ''");
// telefon raqami bilan kirish va kontaktlardan topish uchun
db.exec('CREATE INDEX IF NOT EXISTS idx_users_phone ON users(phone)');
addColumn('post_media', 'thumb', "TEXT NOT NULL DEFAULT ''");
addColumn('stories', 'thumb', "TEXT NOT NULL DEFAULT ''");
// story'ga ulashilgan post/reel (bosilsa — o'sha reel ochiladi)
addColumn('stories', 'post_id', 'INTEGER');
// faollik holati: oxirgi marta qachon onlayn bo'lgan va uni ko'rsatish/yashirish
addColumn('users', 'last_seen', 'INTEGER NOT NULL DEFAULT 0');
addColumn('users', 'show_activity', 'INTEGER NOT NULL DEFAULT 1');
// kirilgan qurilmalar ro'yxati uchun
addColumn('sessions', 'device', "TEXT NOT NULL DEFAULT ''");
addColumn('sessions', 'last_active', 'INTEGER NOT NULL DEFAULT 0');
// "chatni o'chirish" (faqat o'zi uchun): shu id'gacha bo'lgan xabarlar unga ko'rinmaydi
addColumn('conv_members', 'hidden_before', 'INTEGER NOT NULL DEFAULT 0');
// chat: tahrirlangan va uzatilgan xabarlar
addColumn('messages', 'edited_at', 'INTEGER');
addColumn('messages', 'forwarded', 'INTEGER NOT NULL DEFAULT 0');
// fayl (nomi, hajmi) va joylashuv (lat, lng) ma'lumotlari — JSON
addColumn('messages', 'meta', "TEXT NOT NULL DEFAULT ''");
// yangi ilova push'ni o'zi ko'rsatadi (faqat data xabari)
addColumn('push_tokens', 'native', 'INTEGER NOT NULL DEFAULT 0');
// tasdiqlash nishoni arizalari va Support (shikoyatlarga javob)
db.exec(`
CREATE TABLE IF NOT EXISTS private_files (
  name TEXT PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS verify_requests (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  doc_type TEXT NOT NULL,
  first_name TEXT NOT NULL,
  last_name TEXT NOT NULL,
  patronymic TEXT NOT NULL DEFAULT '',
  birth_date TEXT NOT NULL,
  front TEXT NOT NULL,
  back TEXT NOT NULL DEFAULT '',
  video TEXT NOT NULL,
  doc_check TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT 'pending',
  note TEXT NOT NULL DEFAULT '',
  reviewer TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL,
  reviewed_at INTEGER
);
CREATE INDEX IF NOT EXISTS idx_verify_status ON verify_requests(status, id);
CREATE TABLE IF NOT EXISTS support_replies (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  report_id INTEGER NOT NULL REFERENCES reports(id) ON DELETE CASCADE,
  staff_id INTEGER NOT NULL DEFAULT 0,
  text TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_support_replies ON support_replies(report_id, id);
`);
addColumn('reports', 'last_reply_at', 'INTEGER NOT NULL DEFAULT 0');
addColumn('reports', 'user_read_at', 'INTEGER NOT NULL DEFAULT 0');
addColumn('users', 'is_staff', 'INTEGER NOT NULL DEFAULT 0');
// ro'yxatdan o'tish: tug'ilgan kun (YYYY-MM-DD), davlat (ISO kod) va Google akkaunti bilan bog'lash
addColumn('users', 'birthday', "TEXT NOT NULL DEFAULT ''");
addColumn('users', 'country', "TEXT NOT NULL DEFAULT ''");
addColumn('users', 'google_sub', "TEXT NOT NULL DEFAULT ''");
// chatlar: "General" papkasi va xabar so'rovlari (tasdiqlanmaguncha javob yozib bo'lmaydi)
addColumn('conv_members', 'folder', "TEXT NOT NULL DEFAULT 'primary'");
addColumn('conv_members', 'status', "TEXT NOT NULL DEFAULT 'accepted'");
// maxfiylik: kim yoza oladi / guruhga qo'sha oladi / story'da belgilay oladi (everyone, followers, following)
{
  let added = false;
  for (const col of ['dm_policy', 'group_policy', 'mention_policy']) added = addColumn('users', col, "TEXT NOT NULL DEFAULT 'everyone'") || added;
  // mavjud yopiq akkauntlar — "men obuna bo'lganlar"
  if (added) db.exec("UPDATE users SET dm_policy='following', group_policy='following', mention_policy='following' WHERE is_private=1");
}
// eski jadval: bir qurilma tokeni faqat bitta akkauntga tegishli edi (boshqa akkauntlarga push kelmasdi)
if (db.prepare('PRAGMA table_info(push_tokens)').all().filter((c) => c.pk > 0).length < 2) {
  db.exec(`BEGIN;
    CREATE TABLE push_tokens_new (
      token TEXT NOT NULL,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      session TEXT NOT NULL,
      lang TEXT NOT NULL DEFAULT 'uz',
      updated_at INTEGER NOT NULL,
      native INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY (token, user_id)
    );
    INSERT OR IGNORE INTO push_tokens_new(token,user_id,session,lang,updated_at,native)
      SELECT token,user_id,session,lang,updated_at,native FROM push_tokens;
    DROP TABLE push_tokens;
    ALTER TABLE push_tokens_new RENAME TO push_tokens;
    CREATE INDEX IF NOT EXISTS idx_push_tokens_user ON push_tokens(user_id);
    COMMIT;`);
}
// ulashishlar soni tez hisoblanishi uchun
db.exec('CREATE INDEX IF NOT EXISTS idx_messages_post ON messages(post_id)');
db.exec('CREATE INDEX IF NOT EXISTS idx_stories_post ON stories(post_id)');
// ovozsiz qilingan akkauntlar: postlari va/yoki story'lari lentada ko'rinmaydi (obuna saqlanadi)
db.exec(`CREATE TABLE IF NOT EXISTS mutes (
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  muted_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  posts INTEGER NOT NULL DEFAULT 0,
  stories INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, muted_id)
)`);
// qoralamalar va rejalashtirilgan postlar (publish_at bo'lsa — o'sha vaqtda o'zi joylanadi)
db.exec(`CREATE TABLE IF NOT EXISTS drafts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  body TEXT NOT NULL,
  publish_at INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
)`);
db.exec('CREATE INDEX IF NOT EXISTS idx_drafts_user ON drafts(user_id, id)');
db.exec('CREATE INDEX IF NOT EXISTS idx_drafts_due ON drafts(publish_at)');
// izohlardagi yashirin so'zlar: mos kelgan izohlar faqat yozganning o'ziga ko'rinadi
addColumn('users', 'hidden_words', "TEXT NOT NULL DEFAULT ''");
addColumn('comments', 'hidden', 'INTEGER NOT NULL DEFAULT 0');
// story muharriri: matn, chizma, @mention, havola, so'rovnoma, savol qatlamlari (JSON)
addColumn('stories', 'layers', "TEXT NOT NULL DEFAULT ''");
db.exec(`CREATE TABLE IF NOT EXISTS story_votes (
  story_id INTEGER NOT NULL REFERENCES stories(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  opt INTEGER NOT NULL,
  at INTEGER NOT NULL,
  PRIMARY KEY (story_id, user_id)
)`);
db.exec(`CREATE TABLE IF NOT EXISTS story_answers (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  story_id INTEGER NOT NULL REFERENCES stories(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  text TEXT NOT NULL,
  at INTEGER NOT NULL
)`);
db.exec('CREATE INDEX IF NOT EXISTS idx_story_answers ON story_answers(story_id, id)');
// GIF kutubxonasi: foydalanuvchilar o'zi qo'shgan GIF'lar (tashqi xizmatga bog'liq emas)
db.exec(`CREATE TABLE IF NOT EXISTS gifs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  url TEXT NOT NULL UNIQUE,
  w INTEGER NOT NULL DEFAULT 0,
  h INTEGER NOT NULL DEFAULT 0,
  user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
  tags TEXT NOT NULL DEFAULT '',
  public INTEGER NOT NULL DEFAULT 0,
  uses INTEGER NOT NULL DEFAULT 0,
  removed INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
)`);
db.exec('CREATE INDEX IF NOT EXISTS idx_gifs_popular ON gifs(public, removed, uses DESC)');
db.exec(`CREATE TABLE IF NOT EXISTS gif_recent (
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  gif_id INTEGER NOT NULL REFERENCES gifs(id) ON DELETE CASCADE,
  at INTEGER NOT NULL,
  PRIMARY KEY (user_id, gif_id)
)`);
db.exec('CREATE INDEX IF NOT EXISTS idx_gif_recent ON gif_recent(user_id, at DESC)');

// chat: bir/ikki/besh marta ko'riladigan rasm va video (0 — doimiy)
addColumn('messages', 'view_limit', 'INTEGER NOT NULL DEFAULT 0');
db.exec(`CREATE TABLE IF NOT EXISTS message_views (
  message_id INTEGER NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  count INTEGER NOT NULL DEFAULT 0,
  at INTEGER NOT NULL,
  PRIMARY KEY (message_id, user_id)
)`);
// repostlar: boshqa odamning posti/reeli o'z profilining "Repostlar" bo'limiga
db.exec(`CREATE TABLE IF NOT EXISTS reposts (
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  post_id INTEGER NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, post_id)
)`);
db.exec('CREATE INDEX IF NOT EXISTS idx_reposts_post ON reposts(post_id, created_at DESC)');
db.exec('CREATE INDEX IF NOT EXISTS idx_reposts_user ON reposts(user_id, created_at DESC)');
// hamkorlikdagi post: muallif belgilaydi, taklif qilingan tasdiqlasa — post uning profilida ham chiqadi
db.exec(`CREATE TABLE IF NOT EXISTS post_collabs (
  post_id INTEGER NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  status TEXT NOT NULL DEFAULT 'pending',
  created_at INTEGER NOT NULL,
  PRIMARY KEY (post_id, user_id)
)`);
db.exec('CREATE INDEX IF NOT EXISTS idx_post_collabs_user ON post_collabs(user_id, status)');
// hamkorlikdagi story va eslatilgan story'ni o'z story'siga qo'shish: asl story — origin_id
addColumn('stories', 'origin_id', 'INTEGER');
addColumn('stories', 'origin_kind', "TEXT NOT NULL DEFAULT ''");
db.exec(`CREATE TABLE IF NOT EXISTS story_collabs (
  story_id INTEGER NOT NULL REFERENCES stories(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  status TEXT NOT NULL DEFAULT 'pending',
  created_at INTEGER NOT NULL,
  PRIMARY KEY (story_id, user_id)
)`);
// 24 soatlik zametkalar (inbox tepasida va profil rasmi ustida pufakcha)
db.exec(`CREATE TABLE IF NOT EXISTS notes (
  user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  text TEXT NOT NULL DEFAULT '',
  color TEXT NOT NULL DEFAULT '',
  emoji TEXT NOT NULL DEFAULT '',
  gif_url TEXT NOT NULL DEFAULT '',
  gif_w INTEGER NOT NULL DEFAULT 0,
  gif_h INTEGER NOT NULL DEFAULT 0,
  location TEXT NOT NULL DEFAULT '',
  audience TEXT NOT NULL DEFAULT 'mutual',
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL
)`);
db.exec(`CREATE TABLE IF NOT EXISTS note_likes (
  owner_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (owner_id, user_id)
)`);

// chat sozlamalari: mavzu (ikkala tomonga bir xil) va yo'qoladigan xabarlar (soniya; 0 — o'chiq);
// a'zoning shu chatdagi taxallusi; xabarning o'chish vaqti
addColumn('conversations', 'theme', "TEXT NOT NULL DEFAULT ''");
addColumn('conversations', 'disappear', 'INTEGER NOT NULL DEFAULT 0');
addColumn('conv_members', 'nickname', "TEXT NOT NULL DEFAULT ''");
addColumn('messages', 'expires_at', 'INTEGER');
db.exec('CREATE INDEX IF NOT EXISTS idx_messages_expires ON messages(expires_at) WHERE expires_at IS NOT NULL');
// izohdagi rasm yoki GIF: {"url","kind":"image"|"gif","w","h"}
addColumn('comments', 'media', "TEXT NOT NULL DEFAULT ''");

// story'ni ayrim odamlardan yashirish (ko'rganlar ro'yxatidagi "Storyni yashirish")
db.exec(`CREATE TABLE IF NOT EXISTS story_hidden (
  owner_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (owner_id, user_id)
)`);

/** Bitta tranzaksiya ichida bajarish */
function tx(fn) {
  db.exec('BEGIN');
  try {
    const r = fn();
    db.exec('COMMIT');
    return r;
  } catch (e) {
    db.exec('ROLLBACK');
    throw e;
  }
}

const q = {
  get: (sql, ...a) => db.prepare(sql).get(...a),
  all: (sql, ...a) => db.prepare(sql).all(...a),
  run: (sql, ...a) => db.prepare(sql).run(...a),
};

module.exports = { db, q, tx, DATA_DIR, MEDIA_DIR };
