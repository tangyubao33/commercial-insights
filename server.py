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
def capture_identity(p):
    """Stable IDs shared by the native outbox, JSON export and API retries."""
    value=p.get("client_capture_id")
    if value is None: return None
    try:
        capture=str(uuid.UUID(str(value))).lower()
        created=datetime.fromisoformat(str(p.get("captured_at","")).replace("Z","+00:00"))
        if created.tzinfo is None: raise ValueError()
        created=created.astimezone(timezone.utc)
    except (ValueError,TypeError):
        raise ValueError("采集编号或时间无效")
    ident="O-"+created.strftime("%Y%m%d")+"-"+capture.replace("-","")[:6].upper()
    return capture,ident,created.isoformat()

def make_record(p):
    if not isinstance(p,dict) or not string(p.get("title")): raise ValueError("请填写需求名称")
    identity=capture_identity(p)
    stamp=now()
    r={"id":identity[1] if identity else "O-"+datetime.now(timezone.utc).strftime("%Y%m%d")+"-"+uuid.uuid4().hex[:6].upper(),
       "created_at":identity[2] if identity else stamp,"updated_at":stamp,"revision":1,"stage":"discovered",
       **{k:string(p.get(k)) for k in FIELDS},"research":[],"validation":[],"decisions":[],"products":[]}
    r["market"]=r["market"] if r["market"] in ("国内","国外") else "待判断"
    if identity:r["client_capture_id"]=identity[0]
    if p.get("product"):
        item=product_entry(p["product"])
        if identity:item.update(id=identity[0].replace("-","")[:10],created_at=identity[2])
        r["products"].append(item)
    return r

def shortcut_capture(p):
    """Normalize text extracted on an iPhone; ambiguous prices remain undecided."""
    text=string(p.get("ocr"))[:30000]
    image=string(p.get("image_base64"))
    image="data:image/jpeg;base64,"+re.sub(r"\s+","",image)
    if not valid_image(image):raise ValueError("请传输不超过约 1.9 MB 的 JPEG 图片")
    platforms=("亚马逊","小红书","淘宝","1688","天猫","京东","拼多多","抖音")
    platform=string(p.get("platform")) or "待确认"
    if platform=="待确认":
        markers=(("1688",r"1688\.com|阿里巴巴"),("亚马逊",r"\bamazon\b|亚马逊"),("小红书",r"小红书"),("淘宝",r"淘宝|taobao"),("天猫",r"天猫|tmall"),("京东",r"京东|jd\.com"),("拼多多",r"拼多多"),("抖音",r"抖音"))
        platform=next((name for name,pattern in markers if re.search(pattern,text,re.I)),"待确认")
    if platform not in (*platforms,"待确认","其他"):platform="其他"
    market=string(p.get("market"))
    if market not in ("国内","国外"):market="待判断"
    kind=string(p.get("kind")) or ("进货价" if platform=="1688" else "终端售价")
    amount=r"(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]{1,2})?"
    span=amount+r"(?:\s*[-~～至–—]\s*[¥￥$€£]?\s*"+amount+r")?"
    prefix=re.compile(r"(人民币|CNY|RMB|US\$|USD|JPY|EUR|GBP|[¥￥$€£])\s*("+span+r")",re.I)
    suffix=re.compile(r"("+span+r")\s*(元|人民币|美元|日元|欧元|英镑)",re.I)
    candidates={}
    currency_map={"人民币":"CNY","RMB":"CNY","CNY":"CNY","元":"CNY","USD":"USD","US$":"USD","美元":"USD","JPY":"JPY","日元":"JPY","EUR":"EUR","€":"EUR","欧元":"EUR","GBP":"GBP","£":"GBP","英镑":"GBP"}
    for regex,reverse in ((prefix,False),(suffix,True)):
        for m in regex.finditer(text):
            raw,price=(m[2],m[1]) if reverse else (m[1],m[2])
            currency=currency_map.get(raw.upper(),"CNY" if raw in "¥￥" and platform in platforms[1:] else "待确认")
            price=re.sub(r"\s*[-~～至–—]\s*[¥￥$€£]?\s*","–",price.replace(",",""))
            candidates[(currency,price)]=m[0]
    currency,price=next(iter(candidates)) if len(candidates)==1 else ("待确认","")
    ignored=r"^(?:amazon|淘宝|天猫|1688|小红书|京东|搜索|分享|店铺|收藏|立即购买|加入购物车|购物车|客服|首页|返回|全部|详情|评价|推荐|优惠券|领券|已售|销量|包邮|shipping|add to cart|buy now|reviews|ratings|sponsored|prime|delivery|details|product details|price|coupon|free returns)(?:\s|$)"
    lines=[]
    for line in text.splitlines():
        line=" ".join(line.split())
        if 4<=len(line)<=160 and any(c.isalpha() for c in line) and not re.search(ignored,line,re.I) and not re.search(r"[¥￥$€£]|\d+\s*(?:元|%|人付款|件已售|条评价)",line) and line not in lines:lines.append(line)
        if len(lines)==4:break
    name=string(p.get("title")) or (lines[0][:110] if lines else "")
    note="iPhone 分享采集 · 请核对识别结果。"
    if len(candidates)>1:note+=" 多个候选价格："+ "、".join(list(candidates.values())[:15])
    product={"image":image,"kind":kind,"platform":platform,"name":name,"keywords":"，".join(x[:65] for x in lines),"price":price,"currency":currency,"ocr":text,"note":note,"filename":"iPhone 截图.jpg"}
    return {"title":name or "商品截图 · "+datetime.now(timezone.utc).strftime("%Y-%m-%d"),"market":market,"source":platform,"product":product}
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
    if "product_edit" in p:
        patch=p["product_edit"]
        if not isinstance(patch,dict):raise ValueError("商品证据格式无效")
        existing=next((x for x in r.get("products",[]) if x["id"]==patch.get("id")),None)
        if not existing:raise ValueError("商品证据不存在")
        replacement=product_entry({**existing,**patch})
        replacement.update(id=existing["id"],created_at=existing["created_at"])
        r["products"][r["products"].index(existing)]=replacement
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
                    r=make_record(p)
                    duplicate=next((x for x in records if x["id"]==r["id"] or r.get("client_capture_id") and x.get("client_capture_id")==r["client_capture_id"]),None)
                    if duplicate:
                        if r.get("client_capture_id") and duplicate.get("client_capture_id")==r["client_capture_id"]:return self.reply(200,duplicate)
                        raise RuntimeError("需求编号冲突，请重新采集。")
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
