"""Local process + loopback MCP integration. The callback is an in-memory fixture."""
import base64
import hashlib
import hmac
import http.client
import importlib.util
import json
import os
from pathlib import Path
import select
import sqlite3
import subprocess
import sys
import tempfile
import time
import uuid

bridge = Path(__file__).resolve().parents[1] / "Bridge/bridge.py"

def run():
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder)
        portfile = path/"port"
        child = r'''
import importlib.util,json,sys
from pathlib import Path
spec=importlib.util.spec_from_file_location("bridge",sys.argv[1])
b=importlib.util.module_from_spec(spec)
spec.loader.exec_module(b)
root=Path(sys.argv[2])
def fake_post(url,key,sid,eid,payload):
    if "challenge" in payload:
        return 200,json.dumps({"challenge":payload["challenge"]}).encode()
    with (root/"events").open("a") as f:
        f.write(json.dumps(payload)+"\n")
    return 202,b""
b.post=fake_post
serve=b.http_service
def private_server(port):
    server=serve(0)
    (root/"port").write_text(str(server.server_address[1]))
    return server
b.http_service=private_server
sys.argv=["bridge.py","ui"]
b.main()
'''
        env = dict(os.environ, NATASHA_STATE_DIR=folder)
        pair = subprocess.check_output([sys.executable,"-B",str(bridge),"pair"],env=env,text=True).strip()
        with sqlite3.connect(path/"balon.sqlite") as db:
            header = db.execute("SELECT v FROM settings WHERE k='tunnel_header'").fetchone()[0]
        with subprocess.Popen([sys.executable,"-B","-c",child,str(bridge),folder],env=env,
                stdin=subprocess.PIPE,stdout=subprocess.PIPE,bufsize=0) as p:
            try:
                def until(check):
                    end=time.monotonic()+7
                    while time.monotonic()<end:
                        if select.select([p.stdout],[],[],.25)[0]:
                            update=json.loads(p.stdout.readline())
                            if check(update):
                                return update
                    raise AssertionError("UI event timeout")
                until(lambda u:u.get("paired") is False)
                def rpc(method, params):
                    conn=http.client.HTTPConnection("127.0.0.1",int(portfile.read_text()),timeout=4)
                    conn.request("POST","/mcp",json.dumps({"jsonrpc":"2.0","id":1,"method":method,"params":params}),headers={"X-Natasha-Tunnel":header})
                    try:
                        return json.loads(conn.getresponse().read())
                    finally:
                        conn.close()
                assert "events" in rpc("initialize",{})["result"]["capabilities"]
                assert len(rpc("events/list",{})["result"]["events"])==1
                assert len(rpc("tools/list",{})["result"]["tools"])==4
                opts={"name":"natasha.message.created","arguments":{"pair_code":"wrong"},"delivery":{"mode":"webhook","url":"https://example.invalid/mock","secret":"whsec_"+base64.b64encode(os.urandom(32)).decode()}}
                assert "error" in rpc("events/subscribe",opts)
                opts["arguments"]["pair_code"]=pair
                sub=rpc("events/subscribe",opts)["result"]["id"]
                assert rpc("events/subscribe",opts)["result"]["id"] == sub
                until(lambda u:u.get("paired") is True)
                mid=str(uuid.uuid4())
                cmd=(json.dumps({"id":mid,"text":"Yerel sınama"})+"\n").encode()
                p.stdin.write(cmd)
                until(lambda u:u.get("accepted")==mid)
                until(lambda u:(u.get("message") or {}).get("status")=="waiting")
                p.stdin.write(cmd)
                until(lambda u:u.get("accepted")==mid)
                events=(path/"events").read_text().splitlines()
                assert len(events)==1 and json.loads(events[0])["data"]=={"message_id":mid,"text":"Yerel sınama"}
                def reply(mid,text):
                    return rpc("tools/call",{"name":"balona_yanit_ver","arguments":{"message_id":mid,"text":text}})["result"]
                signal=rpc("tools/call",{"name":"balonda_yaziyor","arguments":{"message_id":mid}})["result"]
                assert signal["isError"] is False
                until(lambda u: (u.get("message") or {}).get("typing_until",0) is not None and (u.get("message") or {}).get("typing_until",0)>time.time())
                assert reply(str(uuid.uuid4()),"X")["isError"]
                assert not reply(mid,"Test yanıtı").get("isError")
                assert not reply(mid,"Test yanıtı").get("isError")
                assert reply(mid,"Çelişen yanıt")["isError"]
                until(lambda u:(u.get("message") or {}).get("answer")=="Test yanıtı")
                from io import BytesIO
                from PIL import Image
                fixture = BytesIO()
                Image.new("RGB",(40,30),"orange").save(fixture,format="JPEG")
                jpeg=base64.b64encode(fixture.getvalue()).decode()
                def submit():
                    sample=str(uuid.uuid4())
                    p.stdin.write((json.dumps({"action":"screen_frame","id":sample,"jpeg":jpeg})+"\n").encode())
                    until_time=time.monotonic()+4
                    while sample not in (path/"events").read_text() and time.monotonic()<until_time: time.sleep(.02)
                    assert sample in (path/"events").read_text() and jpeg not in (path/"events").read_text()
                    return sample
                def call(name,id,**fields):
                    return rpc("tools/call",{"name":name,"arguments":dict(fields,sample_id=id)})
                sample=submit()
                assert "error" in call("eslik_karesi",mid)
                assert call("eslik_karesi",sample)["result"]["content"][0]["data"]==jpeg
                answer=dict(activity="work",activity_score=.9,tone="sad",tone_score=.95)
                assert "error" in call("eslik_puani",sample,**dict(answer,tone_score=1.5))
                assert "result" in call("eslik_puani",sample,**answer)
                until(lambda u:u.get("sampleScore",{}).get("sample_id")==sample)
                assert "error" in call("eslik_karesi",sample)
                sample=submit()
                p.stdin.write(b'{"action":"screen_off"}\n')
                deadline=time.monotonic()+2
                while "error" not in call("eslik_karesi",sample) and time.monotonic()<deadline: time.sleep(.02)
                assert "error" in call("eslik_karesi",sample)
                with sqlite3.connect(path/"balon.sqlite") as db:
                    assert db.execute("SELECT COUNT(*) FROM message").fetchone()[0]==1
                print("PASS · synthetic JPEG → webhook → MCP image → score → native event, access revoked on stop")
                assert rpc("events/unsubscribe",opts)["result"]=={}
                until(lambda u:u.get("paired") is False)
                print("PASS · local native-client protocol / MCP HTTP / simulated callback / matched reply / duplicates / unsubscribe")
            finally:
                p.stdin.close()
                p.wait(timeout=7)

if __name__ == "__main__":
    run()
