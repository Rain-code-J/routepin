import Foundation
import JavaScriptCore

@main
struct RulesTest {
    static func main() throws {
        let a = Endpoint(name: "Office", host: "proxy.example", port: 9000)
        let b = Endpoint(name: "Lab", host: "192.0.2.50", port: 9001)
        let wide = Rule(target: "10.0.0.0/8", endpointID: a.id)
        let exact = Rule(target: "10.1.2.3", endpointID: b.id)
        let subnet = Rule(target: "198.51.100.128/25", endpointID: b.id)
        var config = Configuration(endpoints: [a, b], rules: [wide, exact, subnet])
        let routes = try config.routes()
        for input in ["", "127.0.0.1", "01.2.3.4", "0.0.0.0/0", "8.8.8.8/33", "127.1",
                      "1.2.3.4/24", "1.2.3.4/", "10.1.2.3:80", "test.example", "1.2.3.4\0evil"] {
            precondition((try? IPv4Range(input)) == nil, input)
        }
        precondition(Route.match("10.1.2.3", in: routes)?.endpoint == b)
        precondition(Route.match("10.1.2.4", in: routes)?.endpoint == a)
        precondition(Route.match("198.51.100.127", in: routes) == nil)
        precondition(Route.match("198.51.100.255", in: routes)?.endpoint == b)
        precondition(Route.match("example.com", in: routes) == nil)
        config.rules[1].enabled = false
        let remaining = try config.routes()
        precondition(Route.match("10.1.2.3", in: remaining)?.endpoint == a)
        config.rules[1].enabled = true
        config.rules.append(Rule(target: "10.1.2.3/32", endpointID: a.id))
        precondition((try? config.routes()) == nil)
        config.rules.removeLast()
        config.endpoints.removeLast()
        precondition((try? config.routes()) == nil)
        config.endpoints.append(b)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = SettingsFile(folder: folder)
        try file.save(config)
        let loaded = try file.load()
        precondition(loaded == config)
        let attrs = try FileManager.default.attributesOfItem(atPath: file.url.path)
        precondition(attrs[.posixPermissions] as? Int == 0o600)
        let values: [String: Any] = [
            "HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": 7890,
            "HTTPSEnable": 1, "HTTPSProxy": "localhost", "HTTPSPort": 7891,
            "ExceptionsList": ["10.*", "*.local", "192.0.2.0/24", "\";throw 'oops';//"],
            "ExcludeSimpleHostnames": 1
        ]
        let path = try SystemPath(values: values, port: config.port)
        let pac = try AutoConfig(routes: routes, port: config.port).script(fallback: path)
        precondition(!pac.contains(a.host) && !pac.contains(b.host))
        let js = JSContext()!
        js.exceptionHandler = { _, error in fatalError("PAC error \(String(describing: error))") }
        js.evaluateScript("""
          function isPlainHostName(s) { return s.indexOf('.') < 0; }
          function dnsDomainIs(s,d) { return s.endsWith(d); }
          function shExpMatch(s,p) {
            var a=p.split('*');
            return a.length===1 ? s===p : s.startsWith(a[0]) && s.endsWith(a[1]);
          }
          \(pac)
        """)
        let find = js.objectForKeyedSubscript("FindProxyForURL")!
        func check(_ host: String, _ expected: String, _ scheme: String = "https") {
            let value = find.call(withArguments: ["\(scheme)://\(host)/", host])?.toString()
            precondition(value == expected, "\(host) \(value ?? "nil")")
        }
        check("10.1.2.3", "PROXY 127.0.0.1:17861")
        check("198.51.100.128", "PROXY 127.0.0.1:17861")
        check("192.0.2.22", "DIRECT")
        check("127.0.0.1", "DIRECT")
        check("printer.local", "DIRECT")
        check("files", "DIRECT")
        check("example.net", "PROXY localhost:7891")
        check("example.net", "PROXY 127.0.0.1:7890", "http")
        precondition((try? SystemPath(values: values, port: 7890)) == nil)
        precondition((try? SystemPath(values: ["ProxyAutoConfigEnable": 1], port: 9999)) == nil)
        print("PASS  IPv4 / CIDR / longest prefix / disabled rules / validation / storage / PAC")
    }
}
