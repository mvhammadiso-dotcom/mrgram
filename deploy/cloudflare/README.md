# Saytni Cloudflare Pages'ga chiqarish (bepul, trafik cheklanmagan, tezroq)

Sayt fayllari (birinchi ochilishda ~3,7 MB) Render'dan emas, Cloudflare'ning dunyo bo'ylab tarqalgan
serverlaridan beriladi. Bu bilan:
- Render'ning oylik 5 GB trafigi sayt fayllariga sarflanmaydi.
- Sayt foydalanuvchiga eng yaqin serverdan, tezroq ochiladi.
- Sayt uxlamaydi: Render uyg'onguncha ham sahifa darhol ko'rinadi.

Ma'lumotlar (lenta, xabarlar, rasm va videolar) avvalgidek serverdan keladi. Karta kerak emas.

## 1. Cloudflare hisobi

**dash.cloudflare.com** → **Sign up** (email va parol).

## 2. Saytni GitHub'dan ulash

1. Chap menyu: **Workers & Pages** → **Create** → **Pages** → **Connect to Git** (Import an existing Git repository).
2. **GitHub** → ruxsat bering → **Only select repositories** → `mvhammadiso-dotcom/mrgram` → **Install**.
3. Repo'ni tanlang → **Begin setup**:

| Maydon | Qiymat |
|---|---|
| Project name | `mrgram` (manzil `mrgram.pages.dev` bo'ladi; band bo'lsa boshqa nom) |
| Production branch | `main` |
| Framework preset | **None** |
| Build command | `exit 0` |
| Build output directory | `server/web` |

4. **Save and Deploy**. 1–2 daqiqada tayyor bo'ladi.
5. Loyiha → **Settings** → **Build** → **Build watch paths** → Include paths: `server/web/*` → **Save**.
   Shunda faqat sayt yangilanganda qayta joylanadi (bepul rejada oyiga 500 marta).

`https://mrgram.pages.dev` ni oching — mrgram ochilishi kerak (Render ishlayotgan bo'lsa, ma'lumotlar bilan).
Ilova `*.pages.dev` manzilini o'zi taniydi, nom boshqacha bo'lsa ham kodni o'zgartirish shart emas.

## 3. Render'dagi saytni shu yerga yo'naltirish

Render → mrgram → **Environment** → **Add Environment Variable**:

- Key: `WEB_URL`
- Value: `https://mrgram.pages.dev`

**Save**. Endi `mrgram.onrender.com` ni ochgan odam avtomatik Cloudflare'dagi saytga o'tadi.
API, rasm va videolar serverda qoladi, eski havolalar (`/@nom`, `/p/123`) ham ishlaydi.

Google orqali kirish ishlatilsa: Google Cloud → OAuth client → **Authorized JavaScript origins**'ga
`https://mrgram.pages.dev` ni qo'shing.

## 4. (Ixtiyoriy) Serverni uxlatmaslik

Render'ning bepul serveri 15 daqiqa hech kim kirmasa uxlaydi, keyingi ochilish ~1 daqiqa kutadi.

1. **Workers & Pages** → **Create** → **Worker** → nom: `mrgram-keepalive` → **Deploy**.
2. **Edit code** → hammasini o'chirib, shu repo'dagi `deploy/cloudflare/keepalive.js` matnini joylang → **Deploy**.
3. Worker → **Settings** → **Triggers** → **Cron Triggers** → **Add** → `*/10 * * * *` → **Add**.

Eslatma: Render bepul rejasi bitta hisobdagi barcha bepul xizmatlarga oyiga jami 750 soat beradi.
Uyg'oq turgan bitta server oyiga ~744 soat ishlatadi. Shuning uchun bu faqat hisobda boshqa bepul xizmat bo'lmasa ma'qul.
