#!/usr/bin/env bash
# systemd (mrgram.service) shu orqali ishga tushiradi: sozlamalarni o'qib, serverni ochadi.
set -euo pipefail
set -a
. /etc/mrgram/mrgram.env
if [ -s /etc/mrgram/fcm.json ]; then FCM_SERVICE_ACCOUNT="$(cat /etc/mrgram/fcm.json)"; fi
set +a
cd "$(dirname "$(readlink -f "$0")")/../../server"
exec /usr/local/bin/node --no-warnings=ExperimentalWarning src/start.js
