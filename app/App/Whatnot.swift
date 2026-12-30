import Foundation
import Security

struct WhatnotError: LocalizedError {
    var text: String
    var rejected = false
    var retryAfter: Double?
    var code: Int?
    var errorDescription: String? { text }
}

/// Same Keychain entry as version 2, so an existing token keeps working.
enum TokenStore {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "LotTicket.Whatnot", kSecAttrAccount as String: "seller-token"]
    }
    static func load() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func save(_ token: String) throws {
        let data = Data(token.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard status == errSecItemNotFound, SecItemAdd(q as CFDictionary, nil) == errSecSuccess else {
            throw WhatnotError(text: "This device wouldn't save the token. Check how the app was signed.")
        }
    }
    static func delete() { SecItemDelete(query as CFDictionary) }
}

struct WhatnotAPI: SaleSource {
    let token: String
    private static let base = "https://api.whatnot.com/seller-api/rest/v2"
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.timeoutIntervalForResource = 20
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()
    private func get(_ path: [String], _ query: [URLQueryItem] = []) async throws -> (Data, HTTPURLResponse) {
        var parts = URLComponents(url: path.reduce(URL(string: Self.base)!) { $0.appendingPathComponent($1) }, resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query }
        var request = URLRequest(url: parts.url!)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await Self.session.data(for: request) }
        catch { throw WhatnotError(text: (error as? URLError)?.code == .notConnectedToInternet ? "No internet connection." : "Whatnot didn't answer.") }
        guard let http = response as? HTTPURLResponse else { throw WhatnotError(text: "Whatnot sent an odd reply.") }
        switch http.statusCode {
        case 200: return (data, http)
        case 401: throw WhatnotError(text: "The token is wrong or has expired. Replace it in Settings.", rejected: true, code: 401)
        case 403: throw WhatnotError(text: "The token isn't allowed to read this. Check its permissions on Whatnot.", rejected: true, code: 403)
        case 429: throw WhatnotError(text: "Whatnot asked us to slow down.", retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init), code: 429)
        default: throw WhatnotError(text: "Whatnot had a problem (\(http.statusCode)).", code: http.statusCode)
        }
    }
    private func read<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw WhatnotError(text: "Whatnot's reply has changed and can't be read.") }
    }
    private static func paging(_ cursor: String?, limit: Int = 50) -> [URLQueryItem] {
        [URLQueryItem(name: "limit", value: String(limit)), URLQueryItem(name: "reverse", value: "true")] + (cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? [])
    }
    /// Whatnot's own clock, so a wrong clock on this device can't hide sales.
    func now() async throws -> Date {
        let (_, http) = try await get(["orders"], Self.paging(nil, limit: 1))
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return http.value(forHTTPHeaderField: "Date").flatMap(f.date(from:)) ?? Date()
    }
    func orders(cursor: String?) async throws -> OrderPage { try read(OrderPage.self, try await get(["orders"], Self.paging(cursor)).0) }
    func order(_ id: String) async throws -> SaleOrder {
        struct Wrapped: Decodable { let data: SaleOrder }
        let data = try await get(["orders", id]).0
        if let wrapped = try? JSONDecoder().decode(Wrapped.self, from: data) { return wrapped.data }
        return try read(SaleOrder.self, data)
    }
    func items(_ orderID: String) async throws -> [OrderItem] {
        try read(LossyPage<OrderItem>.self, try await get(["orders", orderID, "items"], Self.paging(nil)).0).data
    }
    func shows(_ status: String) async throws -> [Show] { try await showPage(status, cursor: nil).data }
    func showPage(_ status: String, cursor: String?) async throws -> LossyPage<Show> {
        let query = [URLQueryItem(name: "status", value: status), URLQueryItem(name: "limit", value: "20"), URLQueryItem(name: "reverse", value: status == "scheduled" ? "false" : "true")]
            + (cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? [])
        return try read(LossyPage<Show>.self, try await get(["shows"], query).0)
    }
}
