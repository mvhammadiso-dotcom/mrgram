#!/usr/bin/env python3
"""google-services.json dan Android resurs faylini (values/firebase.xml) yasaydi.

Firebase gradle plagini o'rniga: CI'da GOOGLE_SERVICES_JSON secret'i bo'lsa shu fayl yoziladi,
bo'lmasa ilova Firebase'siz (push'siz) yig'iladi. Foydalanish:
    python3 firebase_values.py google-services.json uz.mrgram.mrgram > values/firebase.xml
"""
import base64
import json
import sys
from xml.sax.saxutils import escape


def main() -> None:
    raw = open(sys.argv[1], encoding="utf-8").read().strip()
    if not raw.startswith("{"):
        raw = base64.b64decode(raw).decode("utf-8")
    data = json.loads(raw)
    package = sys.argv[2]
    info = data["project_info"]
    clients = data.get("client", [])
    client = next((c for c in clients if c["client_info"]["android_client_info"]["package_name"] == package), None)
    if client is None:
        names = [c["client_info"]["android_client_info"]["package_name"] for c in clients]
        sys.exit(f"google-services.json ichida '{package}' paketi yo'q (bor: {names}). Firebase'da Android ilovani shu nom bilan qo'shing.")
    values = {
        "google_app_id": client["client_info"]["mobilesdk_app_id"],
        "gcm_defaultSenderId": info["project_number"],
        "google_api_key": client["api_key"][0]["current_key"],
        "google_crash_reporting_api_key": client["api_key"][0]["current_key"],
        "project_id": info["project_id"],
        "google_storage_bucket": info.get("storage_bucket", ""),
    }
    print('<?xml version="1.0" encoding="utf-8"?>')
    print("<resources>")
    for k, v in values.items():
        if v:
            print(f'    <string name="{k}" translatable="false">{escape(str(v))}</string>')
    print("</resources>")


if __name__ == "__main__":
    main()
