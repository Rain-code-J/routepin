import AppKit
import Foundation

@main
@MainActor
struct ModelTests {
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = SettingsFile(folder: folder)
        let model = Model(file: file, preview: Configuration())
        var endpoint = Endpoint(name: "Testing", host: "proxy.example", port: 8080)
        try model.saveServer(endpoint, password: "")
        let rule = Rule(target: "192.0.2.9", endpointID: endpoint.id)
        try model.saveRule(rule)
        var config = try file.load()
        precondition(config.rules == [rule])
        model.removeServer(endpoint)
        precondition(model.notice != nil && model.config.endpoints.count == 1)
        model.toggleRule(rule, enabled: false)
        config = try file.load()
        precondition(!config.rules[0].enabled)
        endpoint.name = "Updated"
        try model.saveServer(endpoint, password: "")
        config = try file.load()
        precondition(config.endpoint(rule.endpointID)?.name == "Updated")
        endpoint.username = "testing"
        precondition((try? model.saveServer(endpoint, password: "")) == nil)
        model.removeRule(rule)
        model.removeServer(endpoint)
        config = try file.load()
        precondition(config.rules.isEmpty && config.endpoints.isEmpty)
        print("PASS  Editing / rule state / deletion guard / authentication validation")

        guard CommandLine.arguments.contains("--keychain") else { return }
        let password = UUID().uuidString
        try model.saveServer(endpoint, password: password)
        let saved = model.config.endpoints[0]
        defer { try? Passwords.delete(saved) }
        let read = try Passwords.read(saved)
        let raw = try String(contentsOf: file.url, encoding: .utf8)
        precondition(read == password && !raw.contains(password))
        var modified = saved
        modified.host = "another.example"
        precondition((try? model.saveServer(modified, password: "")) == nil)
        let next = UUID().uuidString
        try model.saveServer(saved, password: next)
        let changed = model.config.endpoints[0]
        defer { try? Passwords.delete(changed) }
        let newRead = try Passwords.read(changed)
        precondition(newRead == next && (try? Passwords.read(saved)) == nil)
        model.removeServer(changed)
        precondition((try? Passwords.read(changed)) == nil)
        print("PASS  Keychain write / read / rotate / erase / no plaintext in configuration")
    }
}
