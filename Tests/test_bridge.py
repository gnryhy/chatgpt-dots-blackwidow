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
b.SCREEN_TIMEOUT=3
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
                trace_points=[]
                def until(check):
                    end=time.monotonic()+7
                    while time.monotonic()<end:
                        if select.select([p.stdout],[],[],.25)[0]:
                            update=json.loads(p.stdout.readline())
                            if "screenTrace" in update:trace_points.append(update["screenTrace"])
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
                assert len(rpc("tools/list",{})["result"]["tools"])==6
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
                for fetch,stage in [(False,"not_read"),(True,"no_score")]:
                    sample=submit()
                    until(lambda u:u.get("sampleProgress")==sample and u.get("sampleStage")=="accepted")
                    if fetch:
                        assert "result" in call("eslik_karesi",sample)
                        until(lambda u:u.get("sampleProgress")==sample and u.get("sampleStage")=="read")
                    until(lambda u:u.get("sampleFailure")==sample and u.get("sampleStage")==stage)
                sample=submit()
                assert "error" in call("eslik_karesi",mid)
                updated_fixture=BytesIO()
                Image.new("RGB",(40,30),"blue").save(updated_fixture,format="JPEG")
                latest=base64.b64encode(updated_fixture.getvalue()).decode()
                def refresh(data):
                    p.stdin.write((json.dumps({"action":"screen_refresh","id":sample,"jpeg":data})+"\n").encode())
                refresh(latest)
                until(lambda u:u.get("sampleProgress")==sample and u.get("sampleStage")=="refreshed")
                assert call("eslik_karesi",sample)["result"]["content"][0]["data"]==latest
                refresh(jpeg)
                p.stdin.write(b'{"action":"history","before":0,"side":0,"request":"barrier"}\n')
                until(lambda u:u.get("request")=="barrier")
                assert call("eslik_karesi",sample)["result"]["content"][0]["data"]==latest
                assert sum(json.loads(line)["eventId"]==sample for line in (path/"events").read_text().splitlines())==1
                answer=dict(activity="work",activity_score=.9,tone="sad",tone_score=.95)
                assert "error" in call("eslik_puani",sample,**dict(answer,tone_score=1.5))
                assert "result" in call("eslik_puani",sample,**answer)
                until(lambda u:u.get("sampleScore",{}).get("sample_id")==sample)
                points=[e for e in trace_points if e["id"]==sample]
                stages=["Köprü komutu aldı","Webhook gönderimi başladı","Webhook HTTP yanıtı","Görüntü aracı isteği","Görüntü yanıtı yerel","Skor aracı isteği","Skor doğrulandı"]
                times=[next(e["time"] for e in points if e["event"].startswith(prefix)) for prefix in stages]
                # The actual app and its two Python processes must all share an epoch.
                binary=bridge.parents[1]/"MacOS/NatashaCanli"
                if binary.is_file():
                    native=float(subprocess.check_output([binary,"--test-trace-clock"]))
                    assert times[-1]<=native<=time.clock_gettime(time.CLOCK_UPTIME_RAW)
                assert 0<=time.clock_gettime(time.CLOCK_UPTIME_RAW)-times[-1]<7
                assert times==sorted(times) and all(set(e)=={"event","id","time"} for e in points)
                print("PASS · simulated paired timing, ms:",[round(1000*(b-a),1) for a,b in zip(times,times[1:])])
                assert "error" in call("eslik_karesi",sample)
                sample=submit()
                p.stdin.write(b'{"action":"screen_off"}\n')
                deadline=time.monotonic()+2
                while "error" not in call("eslik_karesi",sample) and time.monotonic()<deadline: time.sleep(.02)
                assert "error" in call("eslik_karesi",sample)
                with sqlite3.connect(path/"balon.sqlite") as db:
                    assert db.execute("SELECT COUNT(*) FROM message").fetchone()[0]==1
                print("PASS · synthetic JPEG → webhook → MCP image → score → native event, access revoked on stop")
                def command(**fields):
                    p.stdin.write((json.dumps(fields)+"\n").encode())
                import wave
                sound=BytesIO()
                with wave.open(sound,"wb") as w:
                    w.setparams((1,1,8000,0,"NONE","")); w.writeframes(bytes([128])*40)
                multi=str(uuid.uuid4())
                parts=[{"mime":"image/jpeg","data":jpeg},{"mime":"audio/wav","data":base64.b64encode(sound.getvalue()).decode()}]
                for _ in range(2):
                    command(id=multi,text="two",files=parts)
                    until(lambda u:u.get("accepted")==multi)
                get=rpc("tools/call",{"name":"balon_ekini_al","arguments":{"message_id":multi}})["result"]
                assert [v["data"] for v in get["content"]]==[v["data"] for v in parts]
                assert "result" in rpc("tools/call",{"name":"balona_medya_yanit_ver","arguments":{"message_id":multi,"mime":"image/jpeg","data":"original","text":"both"}})
                until(lambda u:any(r.get("id")==multi and r.get("side")==1 and r.get("extraMedia")=="audio/wav" for r in u.get("history",[])))
                for side in (0,1):
                    for pos,part in enumerate(parts):
                        req=str(uuid.uuid4())
                        command(action="export",request=req,id=multi,side=str(side),pos=str(pos))
                        assert until(lambda u:u.get("exportID")==req)["fileData"]==part["data"]
                print("PASS · two ordered attachments in one message, retry, MCP read and reply, individual export")
                for mime,raw in [("image/jpeg",fixture.getvalue()),("audio/wav",sound.getvalue()),("video/mp4",bytes.fromhex("000000186674797069736f6d0000020069736f6d69736f32"))]:
                    key=str(uuid.uuid4());encoded=base64.b64encode(raw).decode()
                    command(id=key,text="",mime=mime,data=encoded)
                    until(lambda u:u.get("accepted")==key)
                    def tool(name,**args):
                        return rpc("tools/call",{"name":name,"arguments":dict(message_id=key,**args)})
                    result=tool("balon_ekini_al")["result"]["content"][0]
                    assert (result.get("data") or result["resource"]["blob"])==encoded
                    for payload in (encoded,"original"):
                        assert tool("balona_medya_yanit_ver",mime=mime,data=payload,text="")["result"]["content"]
                    until(lambda u:any(r.get("id")==key and r.get("side")==1 and r.get("media")==mime for r in u.get("history",[])))
                    command(action="export",request=key,id=key,side="1")
                    assert until(lambda u:u.get("exportID")==key)["fileData"]==encoded
                with sqlite3.connect(path/"balon.sqlite") as db:
                    now=time.time()-1
                    db.executemany("INSERT INTO message(id,created,body,status,answer,answered_at) VALUES(?,?,'test','answered','ok',?)",[(str(uuid.uuid4()),now,now) for _ in range(5000)])
                    old=str(uuid.uuid4())
                    db.execute("INSERT INTO message(id,created,body,status) VALUES(?,0,'old','failed')",(old,))
                    db.execute("INSERT INTO attachment VALUES(?,0,?,?)",(old,"image/jpeg",fixture.getvalue()))
                snap=until(lambda u:len(u.get("history",[]))==50 and u.get("hasMore"))
                first=snap["history"][0]
                command(action="history",request="p",before=first["id"],side=str(first["side"]))
                page=until(lambda u:u.get("request")=="p")["page"]
                assert len(page)==50 and len({(r["id"],r["side"]) for r in snap["history"]+page})==100
                command(action="previewRetention",days="365")
                assert until(lambda u:"preview" in u)["preview"]==1
                command(action="setRetention",days="365")
                until(lambda u:u.get("resetHistory"))
                with sqlite3.connect(path/"balon.sqlite") as db:
                    assert not db.execute("SELECT 1 FROM attachment WHERE mid=?",(old,)).fetchone()
                    assert db.execute("SELECT count(*) FROM message").fetchone()[0]>5000
                print("PASS · 10,000 bubbles, equal timestamps, keyset pagination, retention preview and attachment expiry; JPEG / WAV / MP4 payload round trips")
                assert rpc("events/unsubscribe",opts)["result"]=={}
                until(lambda u:u.get("paired") is False)
                print("PASS · local native-client protocol / MCP HTTP / simulated callback / matched reply / duplicates / unsubscribe")
            finally:
                p.stdin.close()
                p.wait(timeout=7)

if __name__ == "__main__":
    run()
