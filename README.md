# mrgram

Mustaqil ijtimoiy tarmoq: **Android ilova** + **web sayt**, ikkalasi bitta serverga ulanadi va internet orqali birga ishlaydi.
Dizayn — "liquid glass" (shishasimon panellar), yorug' va qorong'i rejim, 3 til (o'zbek, rus, ingliz).

```
app/      Flutter ilova (Android + Web)
server/   Node.js server: REST API + WebSocket + media + web versiya (server/web)
```

## Funksiyalar

- Ro'yxatdan o'tish, kirish, profil (rasm, bio, sayt), yopiq akkaunt, obuna so'rovlari
- Post: bir nechta rasm/video (karusel), izoh, joylashuv, odamlarni belgilash, #hashtag, @mention
- Like (ikki marta bosish), izohlar va javoblar, izohga like, saqlash va to'plamlar, arxiv, profilga qadash
- Like sonini yashirish, izohlarni o'chirish, postni tahrirlash/o'chirish
- Stories (24 soat): ko'rganlar ro'yxati, like, emoji reaksiya, javob (DM'ga), yaqin do'stlar, highlights, arxiv
- Reels: vertikal video lentasi
- Explore: ommabop postlar mozaikasi, qidiruv (akkauntlar va teglar), so'nggi qidiruvlar
- Direct: real vaqtda chat, guruh chatlari, rasm/video, post ulashish, javob, reaksiya, "yozmoqda…", "Ko'rildi", xabarni qaytarib olish, ovozsiz qilish
- Bildirishnomalar (real vaqtda), tavsiyalar, bloklash, shikoyat qilish
- Sozlamalar: til, mavzu (tizim/yorug'/qorong'i), parolni o'zgartirish, akkauntni o'chirish
- **Admin rejimi** (ilova ichida): statistika, foydalanuvchilar, ularning postlari, story'lari va chatlari,
  foydalanuvchi ma'lumotlarini to'liq tahrirlash, bloklash, tasdiq belgisi, parolni almashtirish, shikoyatlar, harakatlar jurnali

## Serverni joylash (Render)

1. render.com → **New → Blueprint** → `mrgram` repo'sini tanlang (`render.yaml` avtomatik o'qiladi).
2. **Environment** bo'limida kiriting:

| O'zgaruvchi | Nima uchun |
|---|---|
| `ADMIN_LOGIN`, `ADMIN_PASSWORD` | Admin kirishi (kodda saqlanmaydi) |
| `S3_ENDPOINT`, `S3_BUCKET`, `S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY` (ixtiyoriy `S3_REGION`) | Baza va rasmlarni bepul tashqi saqlash (Cloudflare R2 / Backblaze B2). Shusiz qayta deployda ma'lumotlar o'chadi |
| `BREVO_API_KEY`, `MAIL_FROM` | Ro'yxatdan o'tishda va parolni tiklashda emailga kod yuborish |
| `GITHUB_TOKEN` | Ilova ichidagi "Ilovani yangilash": yopiq repo'dagi so'nggi APK'ni o'qish |

3. Deploy tugagach server manzili: `https://mrgram.onrender.com`. Brauzerda ochilsa — mrgram **web sayti**.

### Ma'lumotlar saqlanishi (S3)

Render bepul rejasida disk vaqtinchalik. Server bazani va yuklangan fayllarni har bir necha daqiqada
S3'ga zaxiralaydi va ishga tushganda qayta tiklaydi, shuning uchun yangilanishlardan keyin eski ma'lumotlar saqlanib qoladi.
Cloudflare R2: **R2 → Create bucket** → **Manage API tokens → Object Read & Write** →
`S3_ENDPOINT=https://<account-id>.r2.cloudflarestorage.com`, bucket nomi va kalitlarni kiriting.

### Email kod (Brevo)

1. brevo.com'da bepul ro'yxatdan o'ting (kuniga 300 ta xat).
2. **Senders & IP → Senders** → o'z emailingizni qo'shib tasdiqlang → shu manzil `MAIL_FROM`.
3. **SMTP & API → API keys** → yangi kalit → `BREVO_API_KEY`.

Render bepul rejasi SMTP portlarini yopadi, shuning uchun xat HTTP API orqali yuboriladi. Email sozlanmagan bo'lsa,
ro'yxatdan o'tish kodsiz ishlaydi va "parolni unutdim" o'chiq turadi.

Foydalanuvchi nomi kamida 6 ta belgi (a-z, 0-9, `.` va `_`). Admin istalgan foydalanuvchi nomini qo'ya oladi.

### Ilova yangilanishi (GitHub)

GitHub → **Settings → Developer settings → Fine-grained tokens** → faqat `mrgram` repo'si, **Contents: Read-only** →
token'ni Render'da `GITHUB_TOKEN` ga qo'ying. Ilova har soatda serverdan yangi versiyani tekshiradi; yangisi chiqsa
bildirishnoma keladi, Sozlamalar va profil menyusida qizil nuqta chiqadi, "Yuklab o'rnatish" APK'ni o'rnatadi.

Admin kirishi: ilovadagi oddiy kirish oynasiga `ADMIN_LOGIN` va `ADMIN_PASSWORD` ni yozing — ilova admin rejimini ochadi.
Noto'g'ri parol 10 marta kiritilsa, o'sha IP 15 daqiqaga bloklanadi.

## Android ilova (APK)

GitHub Actions har safar `app/` o'zgarganda APK'ni yig'adi va **Releases** ga `build-N` nomi bilan qo'yadi.
Ilova server manzili (`https://mrgram.onrender.com`) bilan yig'iladi.

**Imzolash kaliti (majburiy).** Yangi versiya eskisining ustidan o'rnatilishi uchun har bir APK bitta kalit bilan
imzolanishi kerak. Repo → **Settings → Secrets and variables → Actions → Secrets**:

- `ANDROID_KEYSTORE_BASE64` — `.jks` faylning base64 ko'rinishi
- `ANDROID_KEYSTORE_PASSWORD` — keystore paroli
- `ANDROID_KEY_ALIAS` — `mrgram`

Bular berilmasa CI vaqtinchalik debug kalit bilan imzolaydi, va bunday APK'lar bir-birining ustiga o'rnatilmaydi.
Keystore faylini xavfsiz joyda saqlang: u yo'qolsa, foydalanuvchilar ilovani o'chirib qayta o'rnatishiga to'g'ri keladi.

Ilova yopiq bo'lganda ham Android taxminan har 15 daqiqada yangi bildirishnoma va xabarlarni tekshiradi
(Firebase'siz). Ilova ochiq bo'lsa, bildirishnomalar real vaqtda keladi.

Shu workflow web versiyani ham qayta yig'ib, `server/web` ga commit qiladi — Render saytni avtomatik yangilaydi.

## Lokal ishga tushirish

```bash
cd server && npm install
ADMIN_LOGIN=admin ADMIN_PASSWORD=parol npm start      # http://localhost:3000
npm test                                              # API testlari

cd ../app
flutter pub get
flutter run -d chrome                                 # web
flutter run --dart-define=API_URL=http://10.0.2.2:3000   # Android emulyator
```

Server `node:sqlite` dan foydalanadi (Node.js 22.13+), qo'shimcha ma'lumotlar bazasi o'rnatish shart emas.

## Maxfiylik

Admin foydalanuvchilarning chatlarini ko'ra oladi; har bir ko'rish va o'zgartirish admin jurnaliga yoziladi.
Foydalanuvchilarni maxfiylik siyosatida bu haqda ogohlantiring.
