import Foundation

@main
struct Fixture {
    static func main() throws {
        let ports = CommandLine.arguments.dropFirst().compactMap(UInt16.init)
        guard ports.count == 3 else { throw Problem("Expected three ports") }
        let first = Endpoint(name: "Test A", host: "127.0.0.1", port: ports[1], username: "test", credential: UUID())
        let second = Endpoint(name: "Test B", host: "127.0.0.1", port: ports[2])
        let config = Configuration(endpoints: [first, second], rules: [
            Rule(target: "192.0.2.0/24", endpointID: first.id),
            Rule(target: "192.0.2.42", endpointID: second.id)
        ], port: ports[0])
        let proxy = try LocalProxy(config: config, hooks: ProxyHooks(fallback: { port in
            // Other requests in an isolated browser test must not reach public servers.
            try SystemPath(values: ["HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": 1,
                                    "HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": 1], port: port)
        }, password: { _ in "fixture" }, log: { event in
            print(event.target, event.via, event.message)
            fflush(stdout)
        }, state: { issue in
            if let issue { print(issue); exit(1) }
            print("ready")
            fflush(stdout)
        }))
        proxy.start()
        withExtendedLifetime(proxy) { dispatchMain() }
    }
}
