#!/usr/bin/env python3
"""Sign in to FreshRSS from the computer and leave the session on a KOReader device.

Usage: python3 connect.py [path to the koreader folder]
"""
import getpass
import json
import os
import subprocess
import sys
import time
from urllib.parse import quote


def request(url, form=None, token=None):
    """Return (HTTP status, body). Secrets go through stdin, so they never show up in the process list."""
    scheme = url.partition(":")[0]
    config = [f'url = "{url}"', 'user-agent = "KOFreshRSS/1.0 KOReader"', "silent", "show-error",
              "max-time = 30", f'proto = "={scheme}"', r'write-out = "\n%{http_code}"']
    if form is not None:
        config.append(f'data = "{form}"')
    if token:
        config.append(f'header = "Authorization: GoogleLogin auth={token}"')
    result = subprocess.run(["curl", "-q", "--config", "-"], input="\n".join(config), text=True, capture_output=True)
    if result.returncode:
        sys.exit("No s’ha pogut connectar: " + result.stderr.strip())
    body, _, status = result.stdout.rpartition("\n")
    return int(status), body


def main():
    folder = sys.argv[1] if len(sys.argv) > 1 else "/Volumes/Kindle/koreader"
    endpoint = input("Adreça de FreshRSS: ").strip().rstrip("/")
    if not endpoint.startswith(("https://", "http://")) or any(c in endpoint for c in '"\\?# '):
        sys.exit("Cal una adreça que comenci per https:// o http://, sense paràmetres.")
    if endpoint.startswith("http://"):
        print("Sense HTTPS, qualsevol persona de la xarxa podria llegir la contrasenya i entrar al compte.")
        if input("Vols continuar? [s/N] ").strip().lower() != "s":
            sys.exit("No s’ha enviat res.")
    if not endpoint.endswith("/api/greader.php"):
        endpoint += "/api/greader.php"
    user = input("Usuari: ").strip()
    password = getpass.getpass("Contrasenya de l’API (no es veu): ")

    status, body = request(endpoint + "/accounts/ClientLogin",
                           f"Email={quote(user, safe='')}&Passwd={quote(password, safe='')}")
    token = next((line[5:].strip() for line in body.splitlines() if line.startswith("Auth=")), "")
    if status != 200 or not token:
        sys.exit(f"FreshRSS ha rebutjat l’inici de sessió (HTTP {status}).")
    if any(c in token for c in '"\\'):
        sys.exit("FreshRSS ha retornat un token inesperat.")
    status, _ = request(endpoint + "/reader/api/0/subscription/list?output=json", token=token)
    if status != 200:
        sys.exit(f"La contrasenya és bona, però FreshRSS ha rebutjat la sessió (HTTP {status}).")
    print("Les credencials són correctes i la sessió funciona.")

    if not os.path.isdir(folder):
        print(f"No hi ha cap dispositiu a {folder}, així que no s’hi ha desat res.")
        return
    path = os.path.join(folder, "settings", "kofreshrss.json")
    # The plugin moves the file of its earlier name when it starts.
    old = os.path.join(folder, "settings", "andnewswire.json")
    if os.path.exists(old) and not os.path.exists(path):
        path = old
    data = {"items": {}, "feeds": {}, "scroll": True}
    if os.path.exists(path):
        with open(path, encoding="utf-8") as file:
            data = json.load(file)
        if data.get("endpoint") and (data["endpoint"], data.get("user")) != (endpoint, user):
            sys.exit("El dispositiu té un altre compte. Desconnecta’l primer des del plugin.")
    data.update(endpoint=endpoint, user=user, token=token, remember=True)
    data.setdefault("folder", str(int(time.time())))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".tmp", "w", encoding="utf-8") as file:
        json.dump(data, file, ensure_ascii=False)
    os.replace(path + ".tmp", path)
    print("Sessió desada al dispositiu, sense xifrar. Expulsa’l, obre KOReader i sincronitza.")


if __name__ == "__main__":
    main()
