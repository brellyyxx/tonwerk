import CryptoKit
import Foundation
import Security

func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
    digest.map { String(format: "%02x", $0) }.joined()
}

/// Sicherer Dateiname für beliebige IDs vom Server.
func fileKey(_ s: String) -> String { hex(SHA256.hash(data: Data(s.utf8))) }

enum Folder {
    static func make(_ base: FileManager.SearchPathDirectory, _ name: String) -> URL {
        var url = URL.applicationSupportDirectory
        if base == .cachesDirectory { url = .cachesDirectory }
        url.append(path: name)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }
    static let data = make(.applicationSupportDirectory, "data")
    static let responses = make(.applicationSupportDirectory, "responses")
    static let music = make(.applicationSupportDirectory, "music")
    static let covers = make(.cachesDirectory, "covers")

    static func files(_ folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
    }
    static func empty(_ folder: URL) { files(folder).forEach { try? FileManager.default.removeItem(at: $0) } }
    @Sendable static func size(_ folder: URL) -> Int64 {
        files(folder).reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    static func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        (try? Data(contentsOf: data.appending(path: name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
    static func save(_ value: some Encodable, _ name: String) {
        try? JSONEncoder().encode(value).write(to: data.appending(path: name), options: .atomic)
    }
}

enum APIError: LocalizedError {
    case server(Int, String), http(Int), offline, badAddress, notSubsonic
    var errorDescription: String? {
        switch self {
        case .server(40, _): "Benutzername oder Passwort ist falsch."
        case .server(_, let message): message
        case .http(let code): "Der Server antwortet mit HTTP \(code)."
        case .offline: "Offline: Dieser Inhalt wurde noch nicht geladen."
        case .badAddress: "Die Serveradresse ist ungültig."
        case .notSubsonic: "Unter dieser Adresse antwortet kein Navidrome- oder Subsonic-Server."
        }
    }
}

struct API: Codable, Equatable {
    var url: URL
    var user, salt, token: String

    static func address(_ address: String) throws -> URL {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil
        else { throw APIError.badAddress }
        return url
    }

    init(address: String, user: String, password: String) throws {
        url = try Self.address(address)
        self.user = user.trimmingCharacters(in: .whitespaces)
        salt = UUID().uuidString
        token = hex(Insecure.MD5.hash(data: Data((password + salt).utf8)))
    }

    private func query(_ params: [(String, String)]) -> String {
        var c = URLComponents()
        c.queryItems = ([("u", user), ("t", token), ("s", salt), ("v", "1.16.1"), ("c", "Tonwerk"), ("f", "json")] + params)
            .map { URLQueryItem(name: $0.0, value: $0.1) }
        // URLComponents lässt "+" stehen, Server lesen es als Leerzeichen.
        return (c.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
    }

    func link(_ endpoint: String, _ params: [(String, String)] = []) -> URL {
        var c = URLComponents(url: url.appending(path: "rest/\(endpoint).view"), resolvingAgainstBaseURL: false)!
        c.percentEncodedQuery = query(params)
        return c.url!
    }

    func cover(_ id: String, size: Int) -> URL { link("getCoverArt", [("id", id), ("size", "\(size)")]) }

    func stream(_ id: String, rate: Int?, offset: Int = 0) -> URL {
        guard let rate else { return link("stream", [("id", id), ("format", "raw")]) }
        return link("stream", [("id", id), ("format", "mp3"), ("maxBitRate", "\(rate)")]
            + (offset > 0 ? [("timeOffset", "\(offset)")] : []))
    }

    /// Lesende Antworten werden gespeichert und dienen offline als Ersatz.
    @discardableResult
    func call(_ endpoint: String, _ params: [(String, String)] = [], post: Bool = false, offline: Bool = false) async throws -> Payload {
        let cacheable = (endpoint.hasPrefix("get") && endpoint != "getRandomSongs")
            || (endpoint == "search3" && params.contains { $0 == ("query", "") })
        let key = ([url.absoluteString, user, endpoint] + params.map { "\($0.0)=\($0.1)" }).joined(separator: "\n")
        let file = Folder.responses.appending(path: fileKey(key))
        func cached() -> Payload? {
            guard cacheable, let data = try? Data(contentsOf: file) else { return nil }
            return try? Self.decode(data)
        }
        if offline {
            if let hit = cached() { return hit }
            throw APIError.offline
        }
        var request = URLRequest(url: post ? url.appending(path: "rest/\(endpoint).view") : link(endpoint, params), timeoutInterval: 20)
        if post {
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(query(params).utf8)
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let code = (response as? HTTPURLResponse)?.statusCode, code != 200 { throw APIError.http(code) }
            let payload = try Self.decode(data)
            if cacheable { try? data.write(to: file, options: .atomic) }
            return payload
        } catch let error as APIError {
            if case .http(let code) = error, code >= 500, let hit = cached() { return hit }
            throw error
        } catch {
            if (error as? URLError)?.code != .cancelled, !(error is CancellationError), let hit = cached() { return hit }
            throw error
        }
    }

    static func decode(_ data: Data) throws -> Payload {
        struct Envelope: Decodable {
            var response: Payload
            enum CodingKeys: String, CodingKey { case response = "subsonic-response" }
        }
        guard let payload = try? JSONDecoder().decode(Envelope.self, from: data).response else { throw APIError.notSubsonic }
        if let e = payload.error { throw APIError.server(e.code, e.message ?? "Fehler \(e.code)") }
        return payload
    }
}

enum Keychain {
    static func save(_ data: Data?, _ service: String = "tonwerk.server") -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        SecItemDelete(base as CFDictionary)
        guard let data else { return true }
        var item = base
        item[kSecValueData as String] = data
        // Downloads und Wiedergabe brauchen den Zugang auch bei gesperrtem Gerät.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
    static func load(_ service: String = "tonwerk.server") -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecReturnData as String: true]
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
}
