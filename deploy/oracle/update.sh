#!/usr/bin/env bash
# mrgram-update.timer har 2 daqiqada ishga tushiradi: GitHub'dagi main'da yangi commit bo'lsa kodni yangilaydi,
# server kodi o'zgargan bo'lsa serverni qayta ishga tushiradi (faqat web fayllari o'zgarsa — shart emas).
set -euo pipefail
APP=${MRGRAM_APP:-/opt/mrgram}
TOKEN=$(
  set -a
  # shellcheck source=/dev/null
  . "${MRGRAM_ENV:-/etc/mrgram/mrgram.env}"
  printf '%s' "$GITHUB_TOKEN"
)
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.extraHeader
GIT_CONFIG_VALUE_0="Authorization: Basic $(printf 'x-access-token:%s' "$TOKEN" | base64 -w0)"
export GIT_CONFIG_VALUE_0
cd "$APP"
git fetch -q --depth 1 origin main
OLD=$(git rev-parse HEAD)
NEW=$(git rev-parse FETCH_HEAD)
[ "$OLD" = "$NEW" ] && exit 0
CHANGED=$(git diff --name-only "$OLD" "$NEW" 2> /dev/null || echo ALL)
git reset -q --hard "$NEW"
if grep -qE '^(server/package(-lock)?\.json|ALL)$' <<< "$CHANGED"; then
  (cd server && npm ci --omit=dev --no-audit --no-fund --loglevel=error)
fi
chmod +x deploy/oracle/*.sh
SERVER_CHANGED=$(grep -vE '^server/web/' <<< "$CHANGED" || true)
if grep -qE '^(server/|deploy/oracle/run\.sh$|ALL$)' <<< "$SERVER_CHANGED"; then
  echo "server kodi yangilandi (${NEW:0:7}) — qayta ishga tushirilmoqda"
  systemctl restart mrgram
else
  echo "yangilandi (${NEW:0:7}) — qayta ishga tushirish shart emas"
fi
# eski versiyalar diskda to'planib qolmasin
git gc -q --prune=now 2> /dev/null || true
