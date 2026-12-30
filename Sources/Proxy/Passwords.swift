import Foundation
import Security

enum Passwords {
    private static let service = "com.raincodej.routepin.proxy"

    private static func query(for server: Endpoint) throws -> [String: Any] {
        guard let handle = server.credential else { throw Problem("请先填写代理密码") }
        let account = "\(handle.uuidString)@\(server.host):\(server.port)/\(server.username)"
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                kSecAttrAccount as String: account]
    }

    static func create(_ password: String, for server: Endpoint) throws {
        var item = try query(for: server)
        item[kSecAttrLabel as String] = "RoutePin · \(server.name)"
        item[kSecValueData as String] = Data(password.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let result = SecItemAdd(item as CFDictionary, nil)
        guard result == errSecSuccess else { throw Problem("无法写入钥匙串（\(result)），请检查访问权限。") }
    }

    static func read(_ server: Endpoint) throws -> String? {
        guard !server.username.isEmpty else { return nil }
        var item = try query(for: server)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var raw: CFTypeRef?
        let result = SecItemCopyMatching(item as CFDictionary, &raw)
        guard result == errSecSuccess, let data = raw as? Data, let value = String(data: data, encoding: .utf8) else {
            throw Problem("钥匙串读取失败（\(result)），请重新保存密码")
        }
        return value
    }

    static func delete(_ server: Endpoint) throws {
        guard server.credential != nil else { return }
        let result = SecItemDelete(try query(for: server) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw Problem("原密码未从钥匙串删除（\(result)），请在钥匙串访问中检查。")
        }
    }
}
