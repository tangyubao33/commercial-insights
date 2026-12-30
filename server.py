#!/usr/bin/env python3
"""Local-only Commercial Insights workspace. Python 3.9+, no packages."""
import os, json, uuid, threading, tempfile, re
from pathlib import Path
from datetime import datetime, timezone
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlsplit
ROOT = Path(__file__).resolve().parent
DATA = Path(os.environ.get("INSIGHTS_DATA", str(ROOT / "data" / "records.json")))
PORT = int(os.environ.get("INSIGHTS_PORT", "8765"))
LOCK = threading.RLock()
STAGES = {"discovered", "research", "validation", "decision", "archived"}
DECISIONS = {"", "继续投入", "暂缓观察", "调整方向", "放弃"}
FIELDS = ("title","market","market_region","category","source","url","raw","audience","scenario","problem","workaround","cost","frequency","hypothesis","next_action")
def now(): return datetime.now(timezone.utc).isoformat()
def read():
    if not DATA.exists(): return []
    return json.loads(DATA.read_text(encoding="utf-8"))
def save(records):
    DATA.parent.mkdir(parents=True,exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=DATA.parent,suffix=".tmp")
    with os.fdopen(fd,"w",encoding="utf-8") as f:
        json.dump(records,f,ensure_ascii=False,indent=2)
        f.flush(); os.fsync(f.fileno())
    os.replace(tmp, DATA)
def string(value): return str(value or "").strip()
def entry(payload,kind):
    fields = {"research": ("type","question","summary","evidence","counter","unknown","next_action"),"validation": ("hypothesis","method","criteria","budget","result","conclusion"),"decision": ("outcome","reason","review_date")}[kind]
    return {"id":uuid.uuid4().hex[:10], "created_at":now(), **{k:string(payload.get(k)) for k in fields}}
PRODUCT_FIELDS=("kind","platform","name","keywords","price","currency","unit","moq","url","ocr","note","filename")
def valid_image(v):
    return isinstance(v,str) and len(v)<=2600000 and bool(re.fullmatch(r"data:image/(webp|jpeg|png);base64,[A-Za-z0-9+/=]+",v))
def product_entry(p):
    if not isinstance(p,dict) or not valid_image(p.get("image")):
        raise ValueError("请上传有效商品截图")
    out={"id":uuid.uuid4().hex[:10],"created_at":now(),"image":p["image"]}
    out.update({k:string(p.get(k))[:30000 if k=="ocr" else 2000] for k in PRODUCT_FIELDS})
    if out["kind"] not in ("终端售价","进货价") or not out["platform"]:
        raise ValueError("请选择价格类型和平台")
    return out
def update(r,p):
    expected=p.get("revision")
    if expected!=r["revision"]: raise RuntimeError("记录已发生变化，请刷新后重试。")
    for k in FIELDS:
        if k in p:r[k]=string(p[k])
    if not r["title"]:raise ValueError("请填写需求名称。")
    if "stage" in p:
        if p["stage"] not in STAGES:raise ValueError("阶段无效。")
        r["stage"]=p["stage"]
    if "research" in p:
        item=entry(p["research"],"research")
        if not item["summary"]:raise ValueError("请填写本轮研究结论。")
        r["research"].append(item)
    if "validation" in p:
        item=entry(p["validation"],"validation")
        if not item["hypothesis"] or not item["criteria"]:raise ValueError("请填写验证假设与成功标准。")
        r["validation"].append(item)
    if "decision" in p:
        item=entry(p["decision"],"decision")
        if item["outcome"] not in DECISIONS or not item["outcome"] or not item["reason"]:raise ValueError("请填写决策及理由。")
        r["decisions"].append(item)
        r["stage"]="archived" if item["outcome"]=="放弃" else "decision"
    if "product" in p:
        r.setdefault("products",[]).append(product_entry(p["product"]))
    r["updated_at"]=now();r["revision"]+=1
    return r
class Handler(BaseHTTPRequestHandler):
    def reply(self,code,payload,ctype="application/json; charset=utf-8"):
        raw=json.dumps(payload,ensure_ascii=False).encode() if ctype.startswith("application/json") else payload
        self.send_response(code);self.send_header("Content-Type",ctype);self.send_header("Content-Length",str(len(raw)));self.send_header("Cache-Control","no-store");self.send_header("X-Content-Type-Options","nosniff");self.end_headers();self.wfile.write(raw)
    def do_GET(self):
        path=urlsplit(self.path).path
        if path=="/":
            return self.reply(200,(ROOT/"index.html").read_bytes(),"text/html; charset=utf-8")
        if path=="/api/records":
            with LOCK:return self.reply(200,read())
        if path.startswith("/api/records/"):
            with LOCK:
                r=next((r for r in read() if r["id"]==path.split("/")[-1]),None)
                return self.reply(200,r) if r else self.reply(404,{"error":"记录不存在"})
        self.reply(404,{"error":"未找到"})
    def mutate(self):
        origin=self.headers.get("Origin")
        if origin and origin not in (f"http://127.0.0.1:{PORT}",f"http://localhost:{PORT}"):
            return self.reply(403,{"error":"仅接受本地页面请求"})
        if not self.headers.get("Content-Type","").startswith("application/json"):return self.reply(415,{"error":"需要 JSON"})
        length=int(self.headers.get("Content-Length","0"))
        if length>3_000_000:return self.reply(413,{"error":"内容过大"})
        try:
            p=json.loads(self.rfile.read(length))
            if not isinstance(p,dict):raise ValueError("请求无效")
            path=urlsplit(self.path).path
            with LOCK:
                records=read()
                if self.command=="POST" and path=="/api/records":
                    title=string(p.get("title"))
                    if not title:raise ValueError("请填写需求名称。")
                    r={"id":"O-"+datetime.now().strftime("%Y%m%d")+"-"+uuid.uuid4().hex[:6].upper(),"created_at":now(),"updated_at":now(),"revision":1,"stage":"discovered",**{k:string(p.get(k)) for k in FIELDS},"research":[],"validation":[],"decisions":[],"products":[]}
                    records.insert(0,r);save(records);return self.reply(201,r)
                if self.command=="PATCH" and path.startswith("/api/records/"):
                    r=next((r for r in records if r["id"]==path.split("/")[-1]),None)
                    if not r:return self.reply(404,{"error":"记录不存在"})
                    update(r,p);save(records);return self.reply(200,r)
            self.reply(404,{"error":"未找到"})
        except RuntimeError as e:self.reply(409,{"error":str(e)})
        except (ValueError,TypeError,KeyError,AttributeError) as e:self.reply(400,{"error":str(e)})
    do_POST=mutate
    do_PATCH=mutate
if __name__=="__main__":
    print(f"商业洞察: http://127.0.0.1:{PORT} | 数据: {DATA}",flush=True)
    ThreadingHTTPServer(("127.0.0.1",PORT),Handler).serve_forever()
