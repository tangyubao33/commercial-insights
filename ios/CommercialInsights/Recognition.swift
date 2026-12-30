import Foundation
import UIKit
import Vision

struct PriceCandidate: Hashable, Identifiable {
    var price: String
    var currency: String
    var label: String
    var id: String { price + "|" + currency }
}

struct RecognitionResult {
    var product: CaptureProduct
    var market = "待判断"
    var region = ""
    var candidates: [PriceCandidate] = []
}

enum ScreenshotRecognition {
    static func prepare(_ data: Data) throws -> UIImage {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { throw CaptureError.message("无法读取图片") }
        let pixels = max(image.size.width, image.size.height) * image.scale
        let scale = min(1, 2400 / pixels)
        let size = CGSize(width: max(1, image.size.width * image.scale * scale), height: max(1, image.size.height * image.scale * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static func jpeg(_ image: UIImage) throws -> String {
        var image = image
        for _ in 0..<4 {
            for quality in [0.9, 0.78, 0.64, 0.48, 0.35] {
                if let data = image.jpegData(compressionQuality: quality), data.count <= 1_500_000 {
                    return "data:image/jpeg;base64," + data.base64EncodedString()
                }
            }
            let size = CGSize(width: image.size.width * 0.72, height: image.size.height * 0.72)
            let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
            image = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        }
        throw CaptureError.message("图片仍过大，请裁剪后重试")
    }

    static func text(_ image: UIImage) async throws -> String {
        guard let cgImage = image.cgImage else { throw CaptureError.message("无法读取图片") }
        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.usesLanguageCorrection = false // Prices and product codes must not be spell-corrected.
            try VNImageRequestHandler(cgImage: cgImage, orientation: .up).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
    }

    static func extract(_ raw: String) -> RecognitionResult {
        let text = raw.replacingOccurrences(of: "：", with: ":").replacingOccurrences(of: "．", with: ".")
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let platforms: [(String,String)] = [("1688","1688\\.com|阿里巴巴|\\b1688\\b"),("亚马逊","\\bamazon\\b|亚马逊"),("小红书","小红书|xiaohongshu|rednote"),("淘宝","淘宝|taobao"),("天猫","天猫|tmall"),("京东","京东|jd\\.com"),("拼多多","拼多多"),("抖音","抖音")]
        let regions: [(String,String,String)] = [("美国","USD","\\bamazon\\.com(?:[\\s/]|$)"),("日本","JPY","\\bamazon\\.co\\.jp\\b"),("英国","GBP","\\bamazon\\.co\\.uk\\b"),("加拿大","CAD","\\bamazon\\.ca\\b"),("澳大利亚","AUD","\\bamazon\\.com\\.au\\b"),("德国","EUR","\\bamazon\\.de\\b"),("法国","EUR","\\bamazon\\.fr\\b")]
        func has(_ s:String,_ pattern:String)->Bool { s.range(of: pattern, options: [.regularExpression,.caseInsensitive]) != nil }
        let platform = platforms.first { has(text,$0.1) }?.0 ?? "待确认"
        let region = regions.first { has(text,$0.2) }
        let domestic = platform != "待确认" && platform != "亚马逊"
        let market = region != nil ? "国外" : domestic && platform != "1688" ? "国内" : "待判断"
        let excluded = #"^(?:amazon|淘宝|天猫|1688|小红书|京东|搜索|分享|店铺|收藏|立即购买|加入购物车|购物车|客服|首页|返回|全部|详情|评价|推荐|优惠券|领券|已售|销量|包邮|shipping|add to cart|buy now|reviews|ratings|sponsored|prime|delivery|details|product details|price|coupon|free returns|sale price|list price|MOQ|minimum order|起订量|起批量)(?:\b|\s|:|$)"#
        let titles = lines.filter { $0.count >= 3 && $0.count <= 160 && $0.contains(where: { $0.isLetter }) && !has($0,excluded) && !has($0,#"[¥￥$€£]|\d+\s*(?:元|%|人付款|件已售|条评价)"#) && !has($0,#"^https?://|^amazon\."#) }
        var product = CaptureProduct()
        product.platform = platform; product.kind = platform == "1688" ? "进货价" : "终端售价"
        product.ocr = String(raw.prefix(30_000))
        product.name = String((titles.first ?? "").prefix(110))
        product.keywords = titles.prefix(4).map { String($0.prefix(65)) }.joined(separator: "，")
        let number = #"(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]{1,2})?"#
        let span = number + #"(?:\s*[-~～至–—]\s*[¥￥$€£]?\s*"# + number + ")?"
        let prefix = try! NSRegularExpression(pattern: #"(人民币|CNY|RMB|US\$|USD|CA\$|CAD|A\$|AUD|HK\$|HKD|JPY|EUR|GBP|[¥￥$€£])\s*("# + span + ")", options: [.caseInsensitive])
        let suffix = try! NSRegularExpression(pattern: "(" + span + #")\s*(元|人民币|美元|日元|欧元|英镑|港元|加元|澳元)"#, options: [.caseInsensitive])
        let desired = #"到手价|券后价|活动价|现价|销售价|促销价|成交价|当前价|售价|起批价|批发价|deal price|sale price|current price"#
        let unwanted = #"原价|划线价|市场价|建议零售价|节省|优惠券|运费|邮费|shipping|list price|was price|save|coupon|delivery"#
        var candidates: [PriceCandidate] = [], preferred: Set<String> = [], clear: Set<String> = []
        for line in lines {
            let ns = line as NSString
            for (regex, reversed) in [(prefix,false),(suffix,true)] {
                for match in regex.matches(in: line, range: NSRange(location: 0,length: ns.length)) {
                    let symbol = ns.substring(with: match.range(at: reversed ? 2 : 1)).uppercased()
                    let amount = ns.substring(with: match.range(at: reversed ? 1 : 2)).replacingOccurrences(of:",",with:"").replacingOccurrences(of:#"\s*[-~～至–—]\s*[¥￥$€£]?\s*"#,with:"–",options:.regularExpression)
                    let map = ["人民币":"CNY","RMB":"CNY","CNY":"CNY","元":"CNY","USD":"USD","US$":"USD","美元":"USD","JPY":"JPY","日元":"JPY","EUR":"EUR","€":"EUR","欧元":"EUR","GBP":"GBP","£":"GBP","英镑":"GBP","CAD":"CAD","CA$":"CAD","加元":"CAD","AUD":"AUD","A$":"AUD","澳元":"AUD","HKD":"HKD","HK$":"HKD","港元":"HKD"]
                    let currency = map[symbol] ?? (["¥","￥"].contains(symbol) ? (domestic ? "CNY" : region?.1 == "JPY" ? "JPY" : "待确认") : symbol == "$" && ["USD","CAD","AUD"].contains(region?.1 ?? "") ? region!.1 : "待确认")
                    let candidate = PriceCandidate(price:amount,currency:currency,label:ns.substring(with:match.range))
                    if !candidates.contains(where: {$0.id == candidate.id}) { candidates.append(candidate) }
                    if !has(line,unwanted) { clear.insert(candidate.id); if has(line,desired) { preferred.insert(candidate.id) } }
                }
            }
        }
        let chosen = preferred.count == 1 ? candidates.first { preferred.contains($0.id) } : candidates.count == 1 ? candidates.first : clear.count == 1 ? candidates.first { clear.contains($0.id) } : nil
        if let chosen { product.price = chosen.price; product.currency = chosen.currency }
        if let range = text.range(of:#"https?://[^\s、，。<>]+"#,options:.regularExpression) { product.url=String(text[range]) }
        if let range = text.range(of:#"(?:起订量|起批量|MOQ)\s*:?\s*\d+\s*(?:件|套|个|盒|包|箱|pieces?|pcs?)?"#,options:[.regularExpression,.caseInsensitive]) { product.moq=String(text[range]) }
        return RecognitionResult(product:product,market:market,region:region?.0 ?? "",candidates:Array(candidates.prefix(20)))
    }
}
