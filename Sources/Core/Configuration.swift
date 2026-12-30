import Foundation
import Darwin

struct Problem: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct IPv4Range: Equatable {
    let base: UInt32
    let prefix: Int

    static func address(_ text: String) -> UInt32? {
        guard !text.utf8.contains(0), text.utf8.count <= 15 else { return nil }
        var address = in_addr()
        guard inet_pton(AF_INET, text, &address) == 1 else { return nil }
        let value = UInt32(bigEndian: address.s_addr)
        return string(value) == text ? value : nil
    }

    static func string(_ n: UInt32) -> String {
        [24, 16, 8, 0].map { String((n >> $0) & 255) }.joined(separator: ".")
    }

    init(_ text: String) throws {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let ip = Self.address(String(parts[0])) else {
            throw Problem("请填写一个 IPv4 地址或 CIDR 网段。")
        }
        let length = parts.count == 1 ? "32" : String(parts[1])
        guard let bits = Int(length), (1...32).contains(bits), String(bits) == length else {
            throw Problem("网段前缀需要在 1 到 32 之间。")
        }
        prefix = bits
        base = ip & (UInt32.max << (32 - bits))
        guard ip == base else { throw Problem("网段应从 \(Self.string(base))/\(bits) 开始。") }
        guard base != 0, !contains(0x7f000001), base >> 24 != 127, base >> 24 < 224 else {
            throw Problem("请使用单播地址，避开本机回环和保留网段。")
        }
    }

    var mask: UInt32 { UInt32.max << (32 - prefix) }
    var description: String { Self.string(base) + (prefix == 32 ? "" : "/\(prefix)") }
    func contains(_ ip: UInt32) -> Bool { ip & mask == base }
}

struct Endpoint: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var host: String
    var port: UInt16
    var username = ""
    // A fresh handle on each password change lets us commit config atomically.
    var credential: UUID?
    var needsPassword: Bool { !username.isEmpty && credential == nil }

    static func validHost(_ host: String) -> Bool {
        if IPv4Range.address(host) != nil { return true }
        guard !host.isEmpty, host.utf8.count <= 253,
              host.utf8.contains(where: { (65...90).contains($0) || (97...122).contains($0) }) else { return false }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { part in
            (1...63).contains(part.utf8.count) && part.first != "-" && part.last != "-" &&
                part.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) ||
                    (48...57).contains($0) || $0 == 45 }
        }
    }

    func validate() throws {
        guard !name.isEmpty, name.count <= 64, name.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw Problem("请填写 1 到 64 个字符的代理名称。")
        }
        guard Self.validHost(host) else { throw Problem("服务器应为 IPv4 地址或域名，无需填写协议和端口。") }
        guard port > 0 else { throw Problem("请使用 1 到 65535 之间的端口。") }
        guard !username.contains(":"), username.rangeOfCharacter(from: .controlCharacters) == nil,
              username.utf8.count < 512, !username.isEmpty || credential == nil else {
            throw Problem("请检查代理用户名，不能包含冒号或换行。")
        }
    }
}

struct Rule: Codable, Identifiable, Equatable {
    var id = UUID()
    var target: String
    var endpointID: UUID
    var enabled = true
}

struct Configuration: Codable, Equatable {
    var endpoints: [Endpoint] = []
    var rules: [Rule] = []
    var port: UInt16 = 17861
    var enabled = true

    var pacURL: String { "http://127.0.0.1:\(port)/routepin.pac" }

    func endpoint(_ id: UUID) -> Endpoint? { endpoints.first { $0.id == id } }

    func routes() throws -> [Route] {
        guard port >= 1024 else { throw Problem("本地端口需要在 1024 到 65535 之间。") }
        var ids = Set<UUID>(), names = Set<String>(), networks = Set<String>()
        for endpoint in endpoints {
            try endpoint.validate()
            guard ids.insert(endpoint.id).inserted, names.insert(endpoint.name.lowercased()).inserted else {
                throw Problem("请使用不同的代理名称。")
            }
            guard !isLoopback(endpoint.host) || endpoint.port != port else {
                throw Problem("上游代理不能指回 RoutePin 的监听端口。")
            }
        }
        var result = [Route]()
        for rule in rules {
            let range = try IPv4Range(rule.target)
            guard ids.insert(rule.id).inserted, networks.insert(range.description).inserted else {
                throw Problem("\(range.description) 已有规则，请编辑已有规则。")
            }
            guard let server = endpoint(rule.endpointID) else { throw Problem("请先为规则选择代理。") }
            if rule.enabled { result.append(Route(network: range, endpoint: server)) }
        }
        return result.sorted { $0.network.prefix > $1.network.prefix }
    }
}

func isLoopback(_ host: String) -> Bool {
    host.lowercased() == "localhost" || host == "::1" || IPv4Range.address(host).map { $0 >> 24 == 127 } == true
}

struct Route {
    let network: IPv4Range
    let endpoint: Endpoint

    static func match(_ host: String, in routes: [Route]) -> Route? {
        guard let address = IPv4Range.address(host) else { return nil }
        return routes.first { $0.network.contains(address) }
    }
}

struct SettingsFile {
    let url: URL

    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("RoutePin", isDirectory: true)) {
        url = folder.appendingPathComponent("settings.json")
    }

    func load() throws -> Configuration {
        guard FileManager.default.fileExists(atPath: url.path) else { return Configuration() }
        let config = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: url))
        _ = try config.routes()
        return config
    }

    func save(_ config: Configuration) throws {
        _ = try config.routes()
        let directory = url.deletingLastPathComponent()
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(config).write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
