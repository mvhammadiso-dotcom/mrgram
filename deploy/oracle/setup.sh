#!/usr/bin/env bash
# mrgram serverini Oracle Cloud (yoki istalgan Ubuntu 22.04 / 24.04 server) da o'rnatish.
#
#   read -rsp "GitHub token: " T; echo
#   curl -fsSL -H "Authorization: Bearer $T" -H "Accept: application/vnd.github.raw" -o setup.sh \
#     https://api.github.com/repos/mvhammadiso-dotcom/mrgram/contents/deploy/oracle/setup.sh
#   sudo GITHUB_TOKEN="$T" bash setup.sh
#
# Nima qiladi: Node.js 22, Caddy (avtomatik HTTPS), kodni GitHub'dan oladi, sozlamalarni so'raydi,
# bazani va rasmlarni bulutdagi zaxiradan (S3) tiklaydi, serverni systemd xizmati qilib ishga tushiradi,
# GitHub'ga yangi kod chiqsa 2 daqiqa ichida o'zi yangilanadi.
# Qayta ishga tushirish xavfsiz (bor sozlamalar saqlanadi). Sozlamalarni qayta kiritish: --reconfigure
set -euo pipefail

REPO="${GITHUB_REPO:-mvhammadiso-dotcom/mrgram}"
APP=/opt/mrgram
DATA=/var/lib/mrgram
ETC=/etc/mrgram
ENVF=$ETC/mrgram.env

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
die() { printf '\n\033[1;31mXATO: %s\033[0m\n' "$*" >&2; exit 1; }
# ask O'ZGARUVCHI "savol" [standart] [s — maxfiy, ekranda ko'rinmaydi]
ask() {
  local __a=""
  if [ "${4:-}" = s ]; then read -rsp "$2: " __a < /dev/tty; echo; else read -rp "$2${3:+ [$3]}: " __a < /dev/tty; fi
  printf -v "$1" '%s' "${__a:-${3:-}}"
}
# qiymatni bitta tirnoq ichiga xavfsiz joylash
sq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

[ "$(id -u)" = 0 ] || die "sudo bilan ishga tushiring: sudo bash setup.sh"
. /etc/os-release
[ "${ID:-}" = ubuntu ] || die "Faqat Ubuntu (22.04 yoki 24.04) uchun"
case "$(uname -m)" in
  aarch64 | arm64) NARCH=arm64 ;;
  x86_64 | amd64) NARCH=x64 ;;
  *) die "Noma'lum protsessor: $(uname -m)" ;;
esac
RECONF=0
[ "${1:-}" = "--reconfigure" ] && RECONF=1

say "1/8 Tizim paketlari"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q git curl ca-certificates xz-utils gnupg nano

say "2/8 Node.js 22"
if ! command -v node > /dev/null || ! node -e 'const [a,b]=process.versions.node.split(".").map(Number);process.exit(a>22||(a===22&&b>=13)?0:1)'; then
  TMP=$(mktemp -d)
  curl -fsSL https://nodejs.org/dist/latest-v22.x/SHASUMS256.txt -o "$TMP/SUMS"
  F=$(grep -oE "node-v22\.[0-9]+\.[0-9]+-linux-$NARCH\.tar\.xz" "$TMP/SUMS" | head -1)
  [ -n "$F" ] || die "Node.js topilmadi"
  curl -fsSL "https://nodejs.org/dist/latest-v22.x/$F" -o "$TMP/$F"
  (cd "$TMP" && grep " $F\$" SUMS | sha256sum -c - > /dev/null) || die "Node.js fayli buzilgan (qayta urinib ko'ring)"
  tar -xJf "$TMP/$F" -C /usr/local --strip-components=1 --exclude='*/CHANGELOG.md' --exclude='*/README.md' --exclude='*/LICENSE'
  rm -rf "$TMP"
fi
echo "node $(node -v)"

say "3/8 Caddy (HTTPS sertifikatini o'zi oladi va yangilaydi)"
if ! command -v caddy > /dev/null; then
  curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/gpg.key | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt -o /etc/apt/sources.list.d/caddy-stable.list
  apt-get update -q
  apt-get install -y -q caddy
fi

say "4/8 Foydalanuvchi va papkalar"
id mrgram > /dev/null 2>&1 || useradd --system --home-dir "$DATA" --shell /usr/sbin/nologin mrgram
install -d -o mrgram -g mrgram -m 750 "$DATA"
install -d -o root -g mrgram -m 750 "$ETC"

say "5/8 Sozlamalar"
if [ ! -s "$ENVF" ] || [ "$RECONF" = 1 ]; then
  echo "Render -> mrgram -> Environment sahifasidagi qiymatlarni bittadan nusxalab joylang."
  echo "Maxfiy qiymatlar yozilayotganda ekranda ko'rinmaydi. Ixtiyoriy bo'lsa — shunchaki Enter."
  ask DOMAIN "Server manzili (domen), masalan mrgram.duckdns.org"
  DOMAIN=${DOMAIN#https://}
  DOMAIN=${DOMAIN#http://}
  DOMAIN=${DOMAIN%%/*}
  [ -n "$DOMAIN" ] || die "Domen kerak"
  [ -n "${GITHUB_TOKEN:-}" ] || ask GITHUB_TOKEN "GITHUB_TOKEN" "" s
  ask S3_ENDPOINT "S3_ENDPOINT"
  ask S3_BUCKET "S3_BUCKET"
  ask S3_REGION "S3_REGION (ixtiyoriy)"
  ask S3_ACCESS_KEY_ID "S3_ACCESS_KEY_ID"
  ask S3_SECRET_ACCESS_KEY "S3_SECRET_ACCESS_KEY" "" s
  ask ADMIN_LOGIN "ADMIN_LOGIN" "o"
  ask ADMIN_PASSWORD "ADMIN_PASSWORD" "" s
  ask BREVO_API_KEY "BREVO_API_KEY (ixtiyoriy)" "" s
  ask RESEND_API_KEY "RESEND_API_KEY (ixtiyoriy)" "" s
  ask MAIL_FROM "MAIL_FROM (ixtiyoriy)"
  ask MAIL_FROM_NAME "MAIL_FROM_NAME (ixtiyoriy)"
  ask GOOGLE_CLIENT_ID "GOOGLE_CLIENT_ID (ixtiyoriy)"
  ask STAFF_USERNAMES "STAFF_USERNAMES (ixtiyoriy)"
  ask MAX_UPLOAD_MB "MAX_UPLOAD_MB (ixtiyoriy)"
  for v in GITHUB_TOKEN S3_ENDPOINT S3_BUCKET S3_ACCESS_KEY_ID S3_SECRET_ACCESS_KEY ADMIN_PASSWORD; do
    [ -n "${!v}" ] || die "$v kerak (Render'dagi qiymatni kiriting)"
  done
  (
    umask 027
    {
      echo "# mrgram server sozlamalari — MAXFIY, hech kimga ko'rsatmang. O'zgartirgach: sudo systemctl restart mrgram"
      echo "PUBLIC_URL=$(sq "https://$DOMAIN")"
      echo "PRIMARY=1"
      echo "PORT=3000"
      echo "DATA_DIR=$DATA"
      echo "BACKUP_INTERVAL_SEC=3600"
      for v in GITHUB_TOKEN S3_ENDPOINT S3_BUCKET S3_REGION S3_ACCESS_KEY_ID S3_SECRET_ACCESS_KEY ADMIN_LOGIN ADMIN_PASSWORD \
        BREVO_API_KEY RESEND_API_KEY MAIL_FROM MAIL_FROM_NAME GOOGLE_CLIENT_ID STAFF_USERNAMES MAX_UPLOAD_MB; do
        if [ -n "${!v}" ]; then echo "$v=$(sq "${!v}")"; fi
      done
    } > "$ENVF.new"
  )
  chown root:mrgram "$ENVF.new"
  chmod 640 "$ENVF.new"
  mv "$ENVF.new" "$ENVF"
  [ -f "$ETC/fcm.json" ] || install -o root -g mrgram -m 640 /dev/null "$ETC/fcm.json"
  echo
  echo "Push bildirishnomalar: keyingi oynaga Render'dagi FCM_SERVICE_ACCOUNT qiymatini (JSON) joylang,"
  echo "saqlang (Ctrl+O, Enter) va chiqing (Ctrl+X). Kerak bo'lmasa — darhol Ctrl+X."
  read -rp "Davom etish uchun Enter..." _ < /dev/tty
  nano "$ETC/fcm.json" < /dev/tty > /dev/tty
fi
set -a
# shellcheck source=/dev/null
. "$ENVF"
set +a
DOMAIN=${PUBLIC_URL#https://}

say "6/8 Kod (GitHub)"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.extraHeader
GIT_CONFIG_VALUE_0="Authorization: Basic $(printf 'x-access-token:%s' "$GITHUB_TOKEN" | base64 -w0)"
export GIT_CONFIG_VALUE_0
if [ ! -d "$APP/.git" ]; then
  git clone -q --depth 1 --branch main "https://github.com/$REPO.git" "$APP" || die "Kodni yuklab bo'lmadi — GITHUB_TOKEN to'g'rimi?"
  git -C "$APP" config core.logAllRefUpdates false
else
  git -C "$APP" fetch -q --depth 1 origin main
  git -C "$APP" reset -q --hard FETCH_HEAD
fi
unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0
(cd "$APP/server" && npm ci --omit=dev --no-audit --no-fund --loglevel=error)
chmod +x "$APP"/deploy/oracle/*.sh

say "7/8 Bulutdagi zaxirani tekshirish"
if [ -s "$DATA/mrgram.db" ]; then
  echo "Mahalliy baza bor — zaxiradan tiklash kerak emas."
else
  CHECK=$(cd "$APP/server" && node -e '
    const { storage, DB_KEY, DB_KEY_OLD } = require("./src/storage");
    (async () => {
      const [a, b] = await Promise.all([storage.head(DB_KEY), storage.head(DB_KEY_OLD)]);
      const ok = (a && a.size > 0) || (b && b.size >= 4096);
      const when = Math.max(a ? a.modified : 0, b && b.size >= 4096 ? b.modified : 0);
      console.log(ok ? "OK " + new Date(when).toISOString() : "EMPTY");
    })().catch((e) => console.log("ERR " + e.message));
  ')
  case "$CHECK" in
    OK*) echo "Zaxira topildi (oxirgi saqlangan: ${CHECK#OK })." ;;
    EMPTY)
      ask GO "Bulutda baza zaxirasi YO'Q. Bo'sh baza bilan boshlansinmi? (ha/yo'q)" "yo'q"
      [ "$GO" = ha ] || die "To'xtatildi. S3_BUCKET va kalitlar Render'dagi bilan bir xilmi — tekshiring."
      ;;
    *) die "Zaxiraga ulanib bo'lmadi: ${CHECK#ERR } — S3 sozlamalarini tekshiring (sudo bash $APP/deploy/oracle/setup.sh --reconfigure)" ;;
  esac
fi

say "8/8 Tarmoq, xizmatlar va HTTPS"
if command -v iptables > /dev/null; then
  for p in 80 443; do
    iptables -C INPUT -p tcp --dport "$p" -j ACCEPT 2> /dev/null || iptables -I INPUT 1 -p tcp --dport "$p" -j ACCEPT
  done
  if command -v netfilter-persistent > /dev/null; then netfilter-persistent save > /dev/null 2>&1 || true; fi
fi
if command -v ufw > /dev/null && grep -q "Status: active" <<< "$(ufw status)"; then
  ufw allow 80/tcp > /dev/null
  ufw allow 443/tcp > /dev/null
fi
# xotira kichik bo'lsa (1 GB li bepul server) — 2 GB swap
if [ "$(awk '/MemTotal/{print $2}' /proc/meminfo)" -lt 2000000 ] && [ -z "$(swapon --show)" ]; then
  fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile > /dev/null && swapon /swapfile
  grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

cat > /etc/systemd/system/mrgram.service << EOF
[Unit]
Description=mrgram server
After=network-online.target
Wants=network-online.target

[Service]
User=mrgram
Group=mrgram
ExecStart=$APP/deploy/oracle/run.sh
Restart=always
RestartSec=3
# to'xtashda oxirgi holat zaxiraga saqlanadi
TimeoutStopSec=90
NoNewPrivileges=true
ProtectSystem=full
ProtectHome=true
PrivateTmp=true
ReadWritePaths=$DATA
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/mrgram-update.service << EOF
[Unit]
Description=mrgram: GitHub'dan yangi versiyani olish
After=network-online.target

[Service]
Type=oneshot
ExecStart=$APP/deploy/oracle/update.sh
EOF

cat > /etc/systemd/system/mrgram-update.timer << EOF
[Unit]
Description=mrgram yangilanishini har 2 daqiqada tekshirish

[Timer]
OnBootSec=3min
OnUnitActiveSec=2min

[Install]
WantedBy=timers.target
EOF

[ -f /etc/caddy/Caddyfile.orig ] || cp /etc/caddy/Caddyfile /etc/caddy/Caddyfile.orig 2> /dev/null || true
cat > /etc/caddy/Caddyfile << EOF
$DOMAIN {
	reverse_proxy 127.0.0.1:3000
}
EOF

systemctl daemon-reload
systemctl enable -q mrgram mrgram-update.timer caddy
systemctl restart mrgram
systemctl start mrgram-update.timer
systemctl reload caddy 2> /dev/null || systemctl restart caddy

echo "Server ishga tushmoqda (birinchi marta 3 daqiqagacha: baza zaxiradan tiklanadi)..."
for _ in $(seq 1 60); do
  curl -fs http://127.0.0.1:3000/health > /dev/null && break
  sleep 5
done
if ! curl -fs http://127.0.0.1:3000/health > /dev/null; then
  journalctl -u mrgram -n 40 --no-pager
  die "Server ishga tushmadi (yuqoridagi xabarlarni yuboring)"
fi
for _ in $(seq 1 24); do
  curl -fs "https://$DOMAIN/health" > /dev/null && break
  sleep 5
done
if curl -fs "https://$DOMAIN/health" > /dev/null; then
  say "Tayyor! mrgram ishlayapti: https://$DOMAIN"
else
  say "Server ishlayapti, lekin https://$DOMAIN hali ochilmadi."
  echo "Tekshiring: 1) DuckDNS'da IP shu serverniki  2) Oracle'da 80 va 443 portlari ochilgan (Security List)."
  echo "Keyin: sudo systemctl restart caddy   (sertifikat o'zi olinadi)"
fi
echo
echo "Foydali buyruqlar:"
echo "  sudo journalctl -u mrgram -f                 — server jurnali"
echo "  sudo systemctl restart mrgram                — qayta ishga tushirish"
echo "  sudo bash $APP/deploy/oracle/setup.sh --reconfigure  — sozlamalarni qayta kiritish"
