import Foundation
import SwiftUI
import Security
import UniformTypeIdentifiers

enum CaptureError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let value) = self { return value }; return nil }
}

struct CloudConfiguration: Codable, Equatable {
    var endpoint = ""
    var username = "insights"
    var key: String { endpoint + "|" + username }
    func validatedURL() throws -> URL {
        guard let components = URLComponents(string: endpoint), components.scheme?.lowercased() == "https", let host = components.host, !host.isEmpty, components.user == nil, components.password == nil, components.query == nil, components.fragment == nil, components.path.isEmpty || components.path == "/", let url = components.url else { throw CaptureError.message("请输入私有 HTTPS 服务根地址，例如 https://...up.railway.app") }
        return url
    }
}

enum PasswordStore {
    static let service = "CommercialInsights.sync"
    static func query(_ config: CloudConfiguration) -> [String: Any] { [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:config.key] }
    static func read(_ config: CloudConfiguration) -> String? {
        var q = query(config)
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data:data,encoding:.utf8)
    }
    static func save(_ password: String, _ config: CloudConfiguration) throws {
        let q = query(config), data = Data(password.utf8)
        let status = SecItemUpdate(q as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        if status == errSecItemNotFound {
            var new = q; new[kSecValueData as String] = data; new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(new as CFDictionary,nil) == errSecSuccess else { throw CaptureError.message("无法保存云账户凭据") }
        } else if status != errSecSuccess { throw CaptureError.message("无法更新云账户凭据") }
    }
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

struct SyncReceipt: Decodable { let id: String; let client_capture_id: String? }
struct APIError: Decodable { let error: String? }

enum CaptureAPI {
    static func request(_ config: CloudConfiguration, password: String, path: String, method: String, body: Data? = nil) async throws -> Data {
        let base = try config.validatedURL()
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 25
        request.httpBody = body
        request.setValue("Basic " + Data("\(config.username):\(password)".utf8).base64EncodedString(),forHTTPHeaderField:"Authorization")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        let session = URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
        defer { session.finishTasksAndInvalidate() }
        let (data,response) = try await session.data(for:request)
        guard let http = response as? HTTPURLResponse else { throw CaptureError.message("服务响应无效") }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 { throw CaptureError.message("账号或密码不正确") }
            if http.statusCode == 403 { throw CaptureError.message("服务拒绝访问") }
            throw CaptureError.message((try? JSONDecoder().decode(APIError.self,from:data).error) ?? "服务器错误（\(http.statusCode)）")
        }
        return data
    }
    static func upload(_ record: CaptureRecord, config: CloudConfiguration, password: String) async throws {
        let result = try await request(config,password:password,path:"api/records",method:"POST",body:JSONEncoder().encode(record.upload))
        let receipt = try JSONDecoder().decode(SyncReceipt.self,from:result)
        guard receipt.id == record.id, receipt.client_capture_id == record.client_capture_id else { throw CaptureError.message("服务版本不匹配，记录保留在本机") }
    }
    static func verify(_ config: CloudConfiguration, password: String) async throws {
        let data = try await request(config,password:password,path:"api/session",method:"GET")
        guard let body = try JSONSerialization.jsonObject(with:data) as? [String:Any], body["service"] as? String == "commercial-insights", body["native_capture"] as? Int == 1 else { throw CaptureError.message("不是支持原生采集的商业洞察服务") }
    }
}

struct RecordExport: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(records: [CaptureRecord]) { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]; data = (try? encoder.encode(records)) ?? Data("[]".utf8) }
    init(configuration: ReadConfiguration) throws { data=configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:data) }
}

@MainActor final class CaptureStore: ObservableObject {
    @Published private(set) var records: [LocalCapture] = []
    @Published private(set) var config = CloudConfiguration()
    @Published private(set) var syncing = false
    @Published var message: String?
    private let directory: URL

    init() {
        directory = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Captures",isDirectory:true)
        if let data = UserDefaults.standard.data(forKey:"cloudConfiguration"), let value = try? JSONDecoder().decode(CloudConfiguration.self,from:data) { config=value }
        do {
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            for url in try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil) where url.pathExtension == "json" {
                do { records.append(try JSONDecoder().decode(LocalCapture.self,from:Data(contentsOf:url))) }
                catch { message="有记录暂时无法读取，原文件已保留。" }
            }
            records.sort {$0.record.created_at > $1.record.created_at}
        } catch { message="无法打开本机记录库：\(error.localizedDescription)" }
    }
    var configured: Bool { !config.endpoint.isEmpty && PasswordStore.read(config) != nil }
    var pending: Int { records.filter { $0.syncedEndpoint != config.key }.count }
    func save(_ record: CaptureRecord) throws {
        let item = LocalCapture(record:record,syncedEndpoint:nil)
        guard !records.contains(where: {$0.id == record.id}) else { throw CaptureError.message("记录编号重复，请重新保存") }
        try persist(item)
        records.insert(item,at:0)
        if configured { Task { await sync() } }
    }
    private func persist(_ item: LocalCapture) throws {
        let url=directory.appendingPathComponent(item.record.client_capture_id).appendingPathExtension("json")
        try JSONEncoder().encode(item).write(to:url,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
    func connect(_ newConfig: CloudConfiguration, password: String) async throws {
        let url=try newConfig.validatedURL()
        var normalized=newConfig
        normalized.endpoint=url.absoluteString.trimmingCharacters(in:CharacterSet(charactersIn:"/"))
        guard !normalized.username.isEmpty,!normalized.username.contains(":"),!password.isEmpty else { throw CaptureError.message("请输入账号和密码") }
        try await CaptureAPI.verify(normalized,password:password)
        try PasswordStore.save(password,normalized)
        UserDefaults.standard.set(try JSONEncoder().encode(normalized),forKey:"cloudConfiguration")
        config=normalized
    }
    func sync() async {
        guard !syncing else {return}
        guard configured,let password=PasswordStore.read(config) else {message="尚未连接私有云。记录已安全保存在本机，可导出 JSON。";return}
        let target=config
        syncing=true;defer {syncing=false}
        do {
            // New captures written during an in-flight request are included in the next loop.
            while config == target, let pendingRecord=records.first(where:{$0.syncedEndpoint != target.key}) {
                try await CaptureAPI.upload(pendingRecord.record,config:target,password:password)
                guard let i=records.firstIndex(where:{$0.id == pendingRecord.id}) else { continue }
                var item=records[i];item.syncedEndpoint=target.key;try persist(item);records[i]=item
            }
        } catch { message="同步未完成 · 记录保留在本机。\(error.localizedDescription)" }
    }
}
