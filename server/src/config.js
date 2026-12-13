'use strict';
// Fayl yo'llari: baza va media shu yerda saqlanadi
const fs = require('node:fs');
const path = require('node:path');

const DATA_DIR = process.env.DATA_DIR || path.join(__dirname, '..', 'data');
const MEDIA_DIR = path.join(DATA_DIR, 'media');
const DB_FILE = process.env.DB_FILE || path.join(DATA_DIR, 'mrgram.db');
// shaxsiy hujjatlar (tasdiqlash arizalari): ommaga /media orqali berilmaydi
const PRIVATE_DIR = path.join(DATA_DIR, 'private');
fs.mkdirSync(MEDIA_DIR, { recursive: true });
fs.mkdirSync(PRIVATE_DIR, { recursive: true });

module.exports = { DATA_DIR, MEDIA_DIR, DB_FILE, PRIVATE_DIR };
