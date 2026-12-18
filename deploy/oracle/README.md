# mrgram'ni Oracle Cloud bepul serveriga ko'chirish

Oracle Always Free: 4 protsessor, 24 GB xotira, 200 GB disk, oyiga 10 TB trafik — bepul.
Hammasini brauzerdan (telefondan ham) qilsa bo'ladi: Oracle konsolidagi **Cloud Shell** terminali yetarli.

Baza va rasmlar yo'qolmaydi: yangi server ularni bulutdagi zaxiradan (Supabase S3) o'zi tiklaydi.
Eski server (Render) qayta yoqilganda o'zi faqat yangi manzilga yo'naltiruvchiga aylanadi —
eski ilovalar shu orqali yangilanishni topib, yangi versiyani yuklab oladi.

---

## 1. Kalit yaratish (Cloud Shell)

1. cloud.oracle.com ga kiring.
2. Yuqori o'ng burchakdagi **`>_`** belgisi → **Cloud Shell** ochiladi (pastda qora terminal).
3. Quyidagini joylab, Enter bosing:

   ```
   ssh-keygen -t ed25519 -N "" -f ~/.ssh/mrgram && cat ~/.ssh/mrgram.pub
   ```

4. Chiqqan `ssh-ed25519 AAAA...` qatorini to'liq nusxalab oling (2-qadamda kerak).

## 2. Server yaratish

**☰ Menyu → Compute → Instances → Create instance**

| Maydon | Qiymat |
|---|---|
| Name | `mrgram` |
| Image | **Change image → Ubuntu → Canonical Ubuntu 24.04** |
| Shape | **Change shape → Ampere → VM.Standard.A1.Flex**, OCPU: **4**, Memory: **24 GB** |
| Networking | "Create new virtual cloud network", "Create new public subnet", **Assign a public IPv4 address: ✓** |
| Add SSH keys | **Paste public keys** → 1-qadamdagi qatorni joylang |
| Boot volume | **Specify a custom boot volume size: 100 GB** |

**Create** bosing. Bir-ikki daqiqada holati **Running** bo'ladi. **Public IP address**'ni yozib oling.

> **"Out of capacity" chiqsa:** OCPU 2 / 24 GB yoki 1 / 6 GB qilib ko'ring yoki boshqa
> "Availability domain"ni tanlang. Bo'lmasa bir necha soatdan keyin qayta urinib ko'ring.
> Hisobni "Pay As You Go"ga o'tkazish (6-qadam) odatda bu muammoni yo'qotadi.
> Oxirgi chora: **Specialty and previous generation → VM.Standard.E2.1.Micro** (u ham bepul, kichikroq).

## 3. 80 va 443 portlarini ochish

Instance sahifasi → **Primary VNIC → Subnet** havolasi → **Security** (yoki Security Lists) →
**Default Security List** → **Add Ingress Rules**:

- Source CIDR: `0.0.0.0/0`, IP Protocol: **TCP**, Destination Port Range: `80` → **Add**
- Yana bir marta xuddi shunday, faqat port `443`

## 4. Bepul manzil (DuckDNS)

1. **duckdns.org** → GitHub yoki Google bilan kiring.
2. "sub domain" ga `mrgram` yozing (band bo'lsa — boshqa nom) → **add domain**.
3. "current ip" ga 2-qadamdagi **Public IP**'ni yozing → **update ip**.

Manzilingiz: `mrgram.duckdns.org`. Server keyinchalik almashsa ham, shu yerda IP'ni o'zgartirasiz —
ilovani yangilash shart bo'lmaydi.

## 5. O'rnatish (bitta buyruq)

Render'dagi **Environment** sahifasini yonida ochib qo'ying: qiymatlarni o'sha yerdan nusxalaysiz.

Cloud Shell'da serverga ulaning (IP o'rniga o'zingiznikini yozing):

```
ssh -i ~/.ssh/mrgram ubuntu@IP
```

("Are you sure you want to continue connecting" deb so'rasa — `yes`.)

Keyin quyidagini joylang. Birinchi qator Render'dagi `GITHUB_TOKEN`ni so'raydi:

```
read -rsp "GitHub token: " T; echo
curl -fsSL -H "Authorization: Bearer $T" -H "Accept: application/vnd.github.raw" -o setup.sh https://api.github.com/repos/mvhammadiso-dotcom/mrgram/contents/deploy/oracle/setup.sh && sudo GITHUB_TOKEN="$T" bash setup.sh
```

Skript domenni va Render'dagi qiymatlarni bittadan so'raydi (maxfiylari ekranda ko'rinmaydi).
Taxminan 5 daqiqada **"Tayyor! mrgram ishlayapti: https://mrgram.duckdns.org"** degan yozuv chiqadi.

Shundan keyin:
- GitHub'ga yangi kod chiqsa, server 2 daqiqa ichida o'zi yangilanadi.
- Baza har soatda bulutga zaxiralanadi. Disk doimiy bo'lgani uchun buning o'zi yetarli.

## 6. Oracle hisobini "Pay As You Go"ga o'tkazish (tavsiya)

Bepul hisobda uzoq vaqt kam ishlatilgan serverni Oracle qaytarib olishi mumkin.
Pay As You Go'da bu bo'lmaydi va bepul limit ichida baribir to'lov olinmaydi.

1. **☰ → Billing & Cost Management → Upgrade and Manage Payment → Pay As You Go**.
2. Ehtiyot uchun: **Billing → Budgets → Create Budget** → summa **$1**, ogohlantirish emailingizga.
   Shunda biror narsa pullik bo'lib qolsa, darhol bilasiz.

## Foydali buyruqlar (serverda)

| Nima | Buyruq |
|---|---|
| Server jurnali | `sudo journalctl -u mrgram -f` |
| Qayta ishga tushirish | `sudo systemctl restart mrgram` |
| Sozlamalarni qayta kiritish | `sudo bash /opt/mrgram/deploy/oracle/setup.sh --reconfigure` |
| Yangilanish jurnali | `sudo journalctl -u mrgram-update -n 20` |

## Render nima bo'ladi

Hech narsa qilish shart emas. Render qayta yoqilganda (keyingi oy yoki karta qo'shilsa) bulutdagi
belgidan yangi asosiy serverni ko'radi va faqat yo'naltiruvchi bo'lib ishlaydi: bazaga tegmaydi,
trafik deyarli sarflamaydi. Agar Render'da xato chiqsa: **Manual Deploy → Deploy latest commit**.

Google orqali kirish ishlatilsa: Google Cloud → OAuth client → **Authorized JavaScript origins**'ga
`https://mrgram.duckdns.org` ni qo'shing.
