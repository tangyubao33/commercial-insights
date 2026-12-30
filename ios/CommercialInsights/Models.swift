import Foundation

struct CaptureProduct: Codable, Equatable {
    var id = ""
    var created_at = ""
    var kind = "终端售价"
    var platform = "待确认"
    var name = ""
    var keywords = ""
    var price = ""
    var currency = "待确认"
    var unit = ""
    var moq = ""
    var url = ""
    var ocr = ""
    var note = ""
    var filename = "iPhone 截图.jpg"
    var image = ""
}

struct CaptureRecord: Codable, Identifiable, Equatable {
    var id: String
    var client_capture_id: String
    var created_at: String
    var updated_at: String
    var revision = 1
    var stage = "discovered"
    var title: String
    var market: String
    var source: String
    var raw: String
    var url = ""
    var category = ""
    var market_region = ""
    var audience = ""
    var scenario = ""
    var problem = ""
    var workaround = ""
    var cost = ""
    var frequency = ""
    var hypothesis = ""
    var next_action = ""
    var research: [[String: String]] = []
    var validation: [[String: String]] = []
    var decisions: [[String: String]] = []
    var products: [CaptureProduct] = []

    static func new(title: String, market: String, raw: String, product: CaptureProduct?, region: String = "", captureID: UUID = UUID(), date: Date = Date()) -> Self {
        let stamp = ISO8601DateFormatter().string(from: date)
        let token = captureID.uuidString.lowercased()
        let hex = token.replacingOccurrences(of: "-", with: "")
        let day = String(stamp.prefix(10)).replacingOccurrences(of: "-", with: "")
        var record = Self(id: "O-\(day)-\(hex.prefix(6).uppercased())", client_capture_id: token, created_at: stamp, updated_at: stamp, title: title, market: market, source: product?.platform ?? "", raw: raw, url: product?.url ?? "", market_region: region)
        if var product { product.id = String(hex.prefix(10)); product.created_at = stamp; record.products = [product] }
        return record
    }
    var upload: CaptureUpload { CaptureUpload(client_capture_id: client_capture_id, captured_at: created_at, title: title, market: market, source: source, raw: raw, url: url, market_region: market_region, product: products.first) }
}

struct CaptureUpload: Codable {
    var client_capture_id: String
    var captured_at: String
    var title: String
    var market: String
    var source: String
    var raw: String
    var url: String
    var market_region: String
    var product: CaptureProduct?
}

struct LocalCapture: Codable, Identifiable, Equatable {
    var record: CaptureRecord
    var syncedEndpoint: String?
    var id: String { record.id }
}
