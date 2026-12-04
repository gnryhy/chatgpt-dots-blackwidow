#!/usr/bin/python3
import getpass
import http.client
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import tempfile
import time
import urllib.request
import urllib.parse

ROOT = Path(__file__).resolve().parent
CLIENT = ROOT / "tools/tunnel-client"
APP = ROOT / "NatashaCanli.app"
ADDR = "http://127.0.0.1:38641/mcp"
SETTINGS = Path.home() / "Library/Application Support/NatashaBalonCanli/balon.sqlite"

def private_value(name):
    with sqlite3.connect(SETTINGS.as_uri()+"?mode=ro",uri=True) as db:
        return db.execute("SELECT v FROM settings WHERE k=?",(name,)).fetchone()[0]

def local_check():
    header = private_value("tunnel_header")
    data = json.dumps({"jsonrpc":"2.0","id":1,"method":"events/list","params":{}}).encode()
    req = urllib.request.Request(ADDR, data=data, headers={"Content-Type":"application/json","X-Natasha-Tunnel":header})
    with urllib.request.urlopen(req,timeout=2) as f:
        names = [e["name"] for e in json.load(f)["result"]["events"]]
    return header if names == ["natasha.message.created"] else None

def ask(prompt, secret=False):
    option = " with hidden answer" if secret else ""
    script = 'text returned of (display dialog "'+prompt+'" with title "Natasha · Bağlantı" default answer ""'+option+' buttons {"Vazgeç","Devam"} default button "Devam" cancel button "Vazgeç")'
    return subprocess.check_output(["/usr/bin/osascript","-e",script],text=True,stderr=subprocess.DEVNULL).strip()

def start(end):
    os.umask(0o077)
    vault = ROOT/"tools/NatashaKasa"
    saved = subprocess.run([vault,"read"], stdout=subprocess.PIPE)
    if saved.returncode not in (0,44):
        raise SystemExit("Anahtar Zinciri okunamadı. macOS erişim istemini kontrol edin.")
    record = json.loads(saved.stdout) if saved.returncode == 0 else {}
    tunnel_id = record.get("id") or ask("OpenAI tünel kimliği")
    if not re.fullmatch(r"tunnel_[a-zA-Z0-9_-]+",tunnel_id):
        raise SystemExit("Tünel kimliği geçersiz.")

    header = None
    for attempt in range(30):
        try:
            header = local_check()
        except (OSError,sqlite3.Error,TypeError,KeyError,http.client.HTTPException):
            pass
        if header:
            break
        time.sleep(.35)
    if not header:
        raise SystemExit("Yerel balona ulaşılamadı. Canlı sürümü açıp tekrar deneyin.")
    key = record.get("key") or ask("Tünel çalışma anahtarı",True)
    if not key or key.startswith("sk-admin-"):
        raise SystemExit("Tünel çalışma anahtarı gerekiyor.")
    with tempfile.TemporaryDirectory(prefix="natasha-tunnel-") as work:
        env = dict(os.environ,CONTROL_PLANE_API_KEY=key,NATASHA_TUNNEL_HEADER=header)
        base = ["--profile","natasha","--profile-dir",work]
        # This loopback-only bridge uses its private tunnel header, not OAuth.
        headers = ["--mcp.oauth-discovery","disabled",
                   "--mcp.extra-headers","X-Natasha-Tunnel: env:NATASHA_TUNNEL_HEADER",
                   "--mcp.discovery-extra-headers","X-Natasha-Tunnel: env:NATASHA_TUNNEL_HEADER"]
        subprocess.run([CLIENT,"init",*base,"--sample","sample_mcp_remote_no_auth","--tunnel-id",tunnel_id,
                        "--mcp-server-url",ADDR,"--health-listen-addr","127.0.0.1:0"],stdout=subprocess.DEVNULL,check=True)
        subprocess.run([CLIENT,"doctor",*base,*headers,"--explain"],env=env,stdout=subprocess.DEVNULL,check=True)
        # The window stays open while the private tunnel is in use.
        ready_file = Path(work)/"health.url"
        with subprocess.Popen([CLIENT,"run",*base,*headers,"--health.url-file",str(ready_file)],env=env,stdout=subprocess.DEVNULL) as proc:
            try:
                for _ in range(90):
                    if end.is_set(): return
                    if proc.poll() is not None:
                        raise SystemExit("Tünel çalışma aşamasında kapandı.")
                    try:
                        base_url = ready_file.read_text().strip()
                        if re.fullmatch(r"http://127\.0\.0\.1:[0-9]+/?",base_url):
                            with urllib.request.urlopen(base_url.rstrip("/")+"/readyz",timeout=1) as f:
                                if f.status == 200:
                                    (SETTINGS.parent/"ready-port").write_text(str(urllib.parse.urlsplit(base_url).port))
                                    if not record:
                                        subprocess.run([vault,"store"],input=json.dumps({"id":tunnel_id,"key":key}).encode(),check=True)
                                    break
                    except (OSError,http.client.HTTPException):
                        pass
                    time.sleep(1)
                else:
                    raise SystemExit("Tünel hazır duruma gelmedi. Tünel ve çalışma alanı izinlerini kontrol edin.")
                while not end.wait(.5):
                    if proc.poll() is not None: raise RuntimeError("Tünel kapandı.")
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    proc.wait(timeout=7)
