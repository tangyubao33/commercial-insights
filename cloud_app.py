"""Single-owner Railway/Postgres deployment for Commercial Insights."""
import os, hmac, re, uuid, json
from pathlib import Path
from datetime import datetime, timezone
from urllib.parse import urlsplit
from flask import Flask, request, jsonify, Response, send_file
from psycopg import connect
from psycopg.types.json import Jsonb
from server import FIELDS, STAGES, DECISIONS, string, now, update, valid_image, product_entry, shortcut_capture, make_record, capture_identity

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = 50_000_000
DATABASE_URL = os.environ.get("DATABASE_URL", "")
PASSWORD = os.environ.get("APP_PASSWORD", "")
USERNAME = os.environ.get("APP_USERNAME", "insights")
ROOT = Path(__file__).resolve().parent

if not DATABASE_URL or len(PASSWORD) < 16:
    raise RuntimeError("Configure DATABASE_URL and an APP_PASSWORD of at least 16 characters.")

def db():
    return connect(DATABASE_URL, connect_timeout=10)

# The table is isolated from other Railway applications. No existing data is touched.
with db() as conn:
    conn.execute("""
       CREATE TABLE IF NOT EXISTS commercial_insights_records (
           id TEXT PRIMARY KEY,
           record JSONB NOT NULL,
           revision INTEGER NOT NULL CHECK (revision > 0),
           updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
       )
    """)

@app.before_request
def authenticate():
    if request.path == "/health":
        return None
    auth = request.authorization
    if not auth or auth.type != "basic" or not hmac.compare_digest((auth.username or "").encode(), USERNAME.encode()) or not hmac.compare_digest((auth.password or "").encode(), PASSWORD.encode()):
        return Response("Authentication required.", 401, {"WWW-Authenticate": 'Basic realm="Commercial Insights", charset="UTF-8"'})
    if request.method not in ("GET", "HEAD", "OPTIONS"):
        if not request.is_json:
            return jsonify(error="必须是 JSON 请求"), 415
        origin = request.headers.get("Origin")
        if origin and urlsplit(origin).netloc != request.host:
            return jsonify(error="无效请求来源"), 403
        if request.headers.get("Sec-Fetch-Site") == "cross-site":
            return jsonify(error="无效请求来源"), 403

@app.after_request
def security_headers(response):
    response.headers["Cache-Control"] = "no-store"
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["X-Frame-Options"] = "DENY"
    response.headers["Referrer-Policy"] = "no-referrer"
    response.headers["Content-Security-Policy"] = "default-src 'self'; script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval' https://cdn.jsdelivr.net https://unpkg.com; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self' https://cdn.jsdelivr.net https://tessdata.projectnaptha.com https://unpkg.com; worker-src 'self' blob: https://cdn.jsdelivr.net https://unpkg.com; frame-ancestors 'none'; base-uri 'none'; form-action 'self'"
    return response

@app.get("/health")
def health():
    return jsonify(status="ok")

@app.get("/")
def index():
    return send_file(ROOT / "index.html")

def payload():
    p = request.get_json()
    if not isinstance(p, dict): raise ValueError("请求格式无效")
    return p

def normalize_market(r):
    r["market"] = r.get("market") if r.get("market") in ("国内", "国外") else "待判断"
    return r

def write(conn,r):
    conn.execute("""INSERT INTO commercial_insights_records(id,record,revision,updated_at)
        VALUES (%s,%s,%s,%s)
        ON CONFLICT(id) DO UPDATE SET record=EXCLUDED.record, revision=EXCLUDED.revision, updated_at=EXCLUDED.updated_at
        WHERE commercial_insights_records.revision < EXCLUDED.revision""",
        (r["id"],Jsonb(r),r["revision"],r["updated_at"]))

def fetch(conn,ident,lock=False):
    sql="SELECT record FROM commercial_insights_records WHERE id=%s" + (" FOR UPDATE" if lock else "")
    row=conn.execute(sql,(ident,)).fetchone()
    return row[0] if row else None

@app.get("/api/session")
def session_info():
    return jsonify(service="commercial-insights",native_capture=1)

@app.get("/api/records")
def all_records():
    with db() as conn:
        return jsonify([normalize_market(r[0]) for r in conn.execute("SELECT record FROM commercial_insights_records ORDER BY updated_at DESC")])

@app.get("/api/records/<ident>")
def get_record(ident):
    with db() as conn:
        r=fetch(conn,ident)
        if not r: return jsonify(error="记录不存在"),404
        return jsonify(normalize_market(r))

@app.post("/api/records")
def create():
    r=make_record(payload())
    with db() as conn:
        # Use both stable ID and capture UUID; retries never replace research/validation history.
        conn.execute("SELECT pg_advisory_xact_lock(hashtext(%s))",(r["id"],))
        existing=fetch(conn,r["id"],True)
        if existing:
            if r.get("client_capture_id") and existing.get("client_capture_id")==r["client_capture_id"]:
                return jsonify(normalize_market(existing)),200
            return jsonify(error="需求编号冲突，请重新采集。"),409
        write(conn,r)
    return jsonify(r),201

@app.post("/api/capture")
def capture_from_iphone():
    # The share-sheet shortcut sends JPEG base64 and on-device OCR as JSON.
    # The normal private-app authentication applies; no public upload endpoint.
    r=make_record(shortcut_capture(payload()))
    with db() as conn: write(conn,r)
    return jsonify(status="saved", id=r["id"], title=r["title"], product=r["products"][0]["name"]),201

@app.patch("/api/records/<ident>")
def patch_record(ident):
    p=payload()
    with db() as conn:
        r=fetch(conn,ident,True)
        if not r:return jsonify(error="记录不存在"),404
        update(r,p)
        normalize_market(r)
        write(conn,r)
    return jsonify(r)

def validate_record(r):
    if not isinstance(r,dict) or not isinstance(r.get("id"),str) or not re.fullmatch(r"O-[0-9]{8}-[A-Z0-9]{6}",r["id"]):
        raise ValueError("需求编号无效")
    if not isinstance(r.get("title"),str) or not r["title"].strip() or r.get("stage") not in STAGES:
        raise ValueError("需求标题或状态无效")
    if type(r.get("revision")) is not int or r["revision"] < 1:
        raise ValueError("记录版本无效")
    for k in ("created_at","updated_at"):
        if not isinstance(r.get(k),str): raise ValueError("日期无效")
        t=datetime.fromisoformat(r[k].replace("Z","+00:00"))
        if t.tzinfo is None: raise ValueError("时间须含时区")
    for key in ("research","validation","decisions"):
        if not isinstance(r.get(key),list) or any(not isinstance(e,dict) for e in r[key]):
            raise ValueError("研究历史无效")
    if "products" in r and (not isinstance(r["products"],list) or any(not isinstance(x,dict) or not isinstance(x.get("id"),str) or (x.get("image") and not valid_image(x["image"])) for x in r["products"])):
        raise ValueError("商品截图数据无效")
    if r.get("client_capture_id"):
        identity=capture_identity({"client_capture_id":r["client_capture_id"],"captured_at":r["created_at"]})
        if identity[1]!=r["id"]:raise ValueError("原生采集编号不匹配")
        r["client_capture_id"]=identity[0]
    return normalize_market(r)

@app.post("/api/import")
def import_records():
    incoming=payload().get("records")
    if not isinstance(incoming,list) or not incoming or len(incoming)>5000:
        raise ValueError("请选择有效的记录库 JSON")
    incoming=[validate_record(r) for r in incoming]
    count=0
    with db() as conn:
        for r in incoming:
            conn.execute("SELECT pg_advisory_xact_lock(hashtext(%s))",(r["id"],))
            old=fetch(conn,r["id"],True)
            if not old or r["revision"]>old["revision"]:
                if old:
                    if old.get("client_capture_id") and r.get("client_capture_id") not in (None,old["client_capture_id"]):raise ValueError("原生采集编号冲突")
                    if old.get("client_capture_id"):r["client_capture_id"]=old["client_capture_id"]
                    if "products" not in r:r["products"]=old.get("products",[])
                    for item in r["products"]:
                        if not valid_image(item.get("image")):
                            previous=next((x for x in old.get("products",[]) if x.get("id")==item.get("id")),None)
                            if previous and valid_image(previous.get("image")):item["image"]=previous["image"]
                write(conn,r)
                count+=1
    return jsonify(imported=count)

@app.errorhandler(ValueError)
@app.errorhandler(TypeError)
def bad_request(e): return jsonify(error=str(e)),400

@app.errorhandler(RuntimeError)
def conflict(e): return jsonify(error=str(e)),409

@app.errorhandler(413)
def too_large(e): return jsonify(error="上传文件太大，请分批导入"),413

if __name__ == "__main__":
    app.run(host="127.0.0.1",port=8765)
