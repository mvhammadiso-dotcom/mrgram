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
   - `ADMIN_LOGIN` — admin login
   - `ADMIN_PASSWORD` — admin paroli
3. Deploy tugagach server manzili chiqadi, masalan `https://mrgram.onrender.com`.
   Shu manzil brauzerda ochilsa — mrgram **web sayti** ochiladi.

> **Muhim — ma'lumotlar saqlanishi.** Render bepul rejasida disk vaqtinchalik: qayta deploy yoki restartda baza va yuklangan rasmlar o'chadi.
> Haqiqiy foydalanish uchun pullik rejada **Disk** qo'shing (mount path: `/var/data`) va `DATA_DIR=/var/data` qiling.

Admin kirishi: ilovadagi oddiy kirish oynasiga `ADMIN_LOGIN` va `ADMIN_PASSWORD` ni yozing — ilova admin rejimini ochadi.
Login/parol kodda saqlanmaydi, faqat serverning env'ida turadi. Noto'g'ri parol 10 marta kiritilsa, o'sha IP 15 daqiqaga bloklanadi.

## Android ilova (APK)

GitHub Actions har safar `app/` o'zgarganda APK'ni avtomatik yig'adi va **Releases** bo'limiga qo'yadi.

1. Repo → **Settings → Secrets and variables → Actions → Variables** → `API_URL` = server manzili
   (masalan `https://mrgram.onrender.com`). Shunda ilova shu serverga ulanadi.
2. **Actions → build → Run workflow** (yoki `app/` ga o'zgartirish push qiling).
3. **Releases** → eng so'nggi `mrgram.apk` ni telefonga yuklab o'rnating.

`API_URL` berilmagan bo'lsa ham, kirish oynasidagi 🖧 tugmasi orqali server manzilini ilovaning o'zida kiritsa bo'ladi.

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
