#!/bin/bash
# Run on a Mac with Xcode command line tools, Python and Node. No cloud services.
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export TEST_TMP="$tmp"
python3 - <<'PY'
import os
from pathlib import Path
p=Path("ios/CommercialInsights/Recognition.swift").read_text()
start=p.index("struct PriceCandidate:")
end=p.index("enum ScreenshotRecognition")
extract=p.index("    static func extract")
Path(os.environ["TEST_TMP"],"Extraction.swift").write_text("import Foundation\n"+p[start:end]+"enum ScreenshotRecognition {\n"+p[extract:])
PY
cat > "$tmp/main.swift" <<'SWIFT'
import Foundation
let en=ScreenshotRecognition.extract("Amazon.com\nTravel Mahjong Set\nSale price: $29.99\nList price: $39.99\nMOQ: 2 pieces")
precondition(en.product.name=="Travel Mahjong Set" && en.product.platform=="亚马逊")
precondition(en.product.price=="29.99" && en.product.currency=="USD" && en.market=="国外" && en.region=="美国")
let cn=ScreenshotRecognition.extract("1688.com\n便携式麻将套装\n批发价 ￥12.50-15.00\n起订量: 2件")
precondition(cn.product.price=="12.50–15.00" && cn.product.currency=="CNY" && cn.product.kind=="进货价" && cn.market=="待判断")
let ambiguous=ScreenshotRecognition.extract("Travel Mahjong Set\n$23.99\n$39.99")
precondition(ambiguous.product.price.isEmpty && ambiguous.candidates.count==2)
var p=en.product;p.image="data:image/jpeg;base64,AAAA" // synthetic body for schema-only test
let capture=CaptureRecord.new(title:p.name,market:en.market,raw:"Test only",product:p,region:en.region,captureID:UUID(uuidString:"12345678-abcd-4321-abcd-123456789abc")!,date:Date(timeIntervalSince1970:1798588800))
let directory=URL(fileURLWithPath:ProcessInfo.processInfo.environment["TEST_TMP"]!)
let encoder=JSONEncoder()
try encoder.encode(capture.upload).write(to:directory.appendingPathComponent("upload.json"))
try encoder.encode([capture]).write(to:directory.appendingPathComponent("export.json"))
print("PASS: Swift extraction and native JSON export")
SWIFT
xcrun swiftc -module-cache-path "$tmp/cache" ios/CommercialInsights/Models.swift "$tmp/Extraction.swift" "$tmp/main.swift" -o "$tmp/test"
"$tmp/test"
PYTHONPYCACHEPREFIX="$tmp/pycache" python3 - <<'PY'
import server,json,os
from pathlib import Path
directory=Path(os.environ["TEST_TMP"])
payload=json.loads((directory/"upload.json").read_text())
export=json.loads((directory/"export.json").read_text())[0]
created=server.make_record(payload)
assert created['id']==export['id'] and created['client_capture_id']==export['client_capture_id']
assert created['products'][0]['id']==export['products'][0]['id']
assert created['market']=='国外' and created['products'][0]['price']=='29.99'
server.update(created,dict(revision=1,research=dict(summary="研究测试")))
assert created['revision']==2 and len(created['research'])==1
assert server.make_record(payload)['id']==created['id']
print("PASS: server native record identity, fields and research append")
PY
node - <<'JS'
const fs=require('fs'),vm=require('vm');
const html=fs.readFileSync('index.html','utf8'),js=html.split('<script>')[1].split('</script>')[0].replace(/load\(\)\.then\(.*\);\s*$/,'');
const native=JSON.parse(fs.readFileSync(process.env.TEST_TMP+'/export.json','utf8'));
const ctx={location:{protocol:'file:'},localStorage:{getItem(){return null}},document:{addEventListener(){}},console,native,crypto:require('crypto').webcrypto};vm.createContext(ctx);vm.runInContext(js,ctx);
vm.runInContext(`let rows=[];if(mergeRecords(rows,native,()=>{})!==1)throw Error("import");rows[0].revision=2;rows[0].research.push({summary:"research"});if(mergeRecords(rows,native,()=>{})!==0||rows[0].research.length!==1||rows[0].products[0].price!=="29.99")throw Error("merge duplicate");console.log("PASS: native export enters Web research library; duplicate does not overwrite research")`,ctx);
JS
