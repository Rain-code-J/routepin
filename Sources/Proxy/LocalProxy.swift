import Foundation
import Network

struct Activity: Identifiable {
    enum Outcome { case pac, forwarded, failed }
    let id = UUID()
    let date = Date()
    let target: String
    let via: String
    let message: String
    let outcome: Outcome
}

struct ProxyHooks {
    var fallback: (UInt16) throws -> SystemPath = SystemPath.current
    var password: (Endpoint) throws -> String? = Passwords.read
    var log: (Activity) -> Void
    var state: (String?) -> Void
}

func directConnection(_ endpoint: Endpoint) -> NWConnection {
    let parameters = NWParameters.tcp
    parameters.preferNoProxies = true
    return NWConnection(host: .init(endpoint.host), port: .init(rawValue: endpoint.port)!, using: parameters)
}

final class LocalProxy {
    private let queue = DispatchQueue(label: "routepin.listener", qos: .userInitiated)
    private let hooks: ProxyHooks
    private let port: UInt16
    private var listener: NWListener?
    private var routes: [Route]
    private var sessions = [UUID: Session]()

    init(config: Configuration, hooks: ProxyHooks) throws {
        self.hooks = hooks
        self.port = config.port
        self.routes = try config.routes()
    }

    func start() {
        queue.async { [self] in
            do {
                let parameters = NWParameters.tcp
                parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .init(rawValue: port)!)
                let incoming = try NWListener(using: parameters)
                listener = incoming
                incoming.stateUpdateHandler = { [weak self, weak incoming] state in
                    guard let self, let incoming, listener === incoming else { return }
                    switch state {
                    case .ready: hooks.state(nil)
                    case .failed(let error), .waiting(let error):
                        hooks.state("无法监听 127.0.0.1:\(port)，请检查端口是否被占用。\(error.localizedDescription)")
                    default: break
                    }
                }
                incoming.newConnectionHandler = { [weak self, weak incoming] connection in
                    guard let self, let incoming, listener === incoming, sessions.count < 128,
                          case .hostPort(.ipv4(.loopback), _) = connection.endpoint else {
                        connection.cancel()
                        return
                    }
                    let id = UUID()
                    let session = Session(client: connection, queue: queue, port: port,
                                          routes: routes, hooks: hooks) { [weak self] in
                        self?.sessions[id] = nil
                    }
                    sessions[id] = session
                    session.start()
                }
                incoming.start(queue: queue)
            } catch { hooks.state(error.localizedDescription) }
        }
    }

    func update(_ newRoutes: [Route]) {
        queue.async { [self] in
            routes = newRoutes
            // A revoked route must not keep an authenticated tunnel open.
            for session in Array(sessions.values) { session.stop() }
        }
    }

    func stop() {
        queue.async { [self] in
            listener?.cancel()
            listener = nil
            for session in Array(sessions.values) { session.stop() }
        }
    }
}

private final class Session {
    let client: NWConnection
    let queue: DispatchQueue
    let port: UInt16
    let routes: [Route]
    let hooks: ProxyHooks
    let finish: () -> Void
    var upstream: NWConnection?
    var request: ClientRequest?
    var server: Endpoint?
    var stopped = false
    var closing = false
    var replied = false
    var reader = HeaderBuffer()
    var deadline: DispatchSourceTimer?

    init(client: NWConnection, queue: DispatchQueue, port: UInt16,
         routes: [Route], hooks: ProxyHooks, finish: @escaping () -> Void) {
        self.client = client
        self.queue = queue
        self.port = port
        self.routes = routes
        self.hooks = hooks
        self.finish = finish
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        deadline = timer
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if replied || closing { stop() } else { fail("连接超时", code: 504) }
        }
        timer.schedule(deadline: .now() + 15)
        timer.resume()
        client.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.stop() }
        }
        client.start(queue: queue)
        readHeader(client)
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        deadline?.cancel()
        client.cancel()
        upstream?.cancel()
        finish()
    }

    private func event(_ message: String, _ outcome: Activity.Outcome) {
        hooks.log(Activity(target: request?.destination ?? "本地请求", via: server?.name ?? "—",
                           message: message, outcome: outcome))
    }

    private func fail(_ reason: String, code: Int = 502) {
        guard !stopped, !closing else { return }
        if replied { stop(); return }
        event(reason, .failed)
        upstream?.cancel()
        respond(code: code, text: "RoutePin · " + reason)
    }

    private func respond(code: Int, text: String, type: String = "text/plain") {
        closing = true
        deadline?.schedule(deadline: .now() + 5)
        let status = code == 200 ? "OK" : "Proxy Error"
        let body = Data(text.utf8)
        let head = "HTTP/1.1 \(code) \(status)\r\nContent-Type: \(type); charset=utf-8\r\n" +
            "Content-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n" +
            "X-Content-Type-Options: nosniff\r\n\r\n"
        client.send(content: Data(head.utf8) + body, contentContext: .finalMessage,
                    isComplete: true, completion: .contentProcessed { [weak self] _ in self?.stop() })
    }

    private func readHeader(_ source: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self, weak source] data, _, ended, error in
            guard let self, let source, !stopped, !closing else { return }
            let fromClient = source === client
            guard let data, !data.isEmpty, error == nil else {
                if fromClient { stop() } else { fail("上游代理未返回完整响应") }
                return
            }
            do {
                guard let (header, extra) = try reader.append(data) else {
                    if ended { fail("收到不完整的请求或响应") } else { readHeader(source) }
                    return
                }
                reader = HeaderBuffer()
                if fromClient {
                    try route(header: header, extra: extra)
                } else {
                    try response(header: header, extra: extra)
                }
            } catch { fail(error.localizedDescription, code: fromClient ? 400 : 502) }
        }
    }

    private func route(header: Data, extra: Data) throws {
        let req = try ClientRequest(header: header, localPort: port)
        request = req
        if req.isPAC {
            let path = try hooks.fallback(port)
            let script = try AutoConfig(routes: routes, port: port).script(fallback: path)
            event("已读取自动代理配置", .pac)
            respond(code: 200, text: script, type: "application/x-ns-proxy-autoconfig")
            return
        }
        guard let match = Route.match(req.host, in: routes) else {
            fail("没有匹配的启用规则", code: 403)
            return
        }
        server = match.endpoint
        let endpoint = match.endpoint
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let header = Result { try req.upstreamHeader(server: endpoint, password: self.hooks.password(endpoint)) }
            queue.async { [weak self] in
                guard let self, !stopped, !closing else { return }
                do { connect(endpoint, req, try header.get(), extra) }
                catch { fail(error.localizedDescription) }
            }
        }
    }

    private var pendingTunnel = Data()

    private func connect(_ endpoint: Endpoint, _ req: ClientRequest, _ header: Data, _ extra: Data) {
        let remote = directConnection(endpoint)
        upstream = remote
        remote.stateUpdateHandler = { [weak self] state in
            guard let self, !stopped, !closing else { return }
            if case .failed = state { fail("上游代理连接失败") }
        }
        remote.start(queue: queue)
        if req.connect { pendingTunnel = extra }
        let body = req.connect ? Data() : Data(extra.prefix(req.length))
        remote.send(content: header + body, completion: .contentProcessed { [weak self, weak remote] error in
            guard let self, let remote, !stopped, !closing else { return }
            guard error == nil else { fail("无法发送代理请求"); return }
            readHeader(remote)
            if !req.connect && body.count < req.length {
                pump(client, to: remote, remaining: req.length - body.count)
            }
        })
    }

    private func response(header: Data, extra: Data) throws {
        let first = header.firstIndex(of: 13) ?? header.endIndex
        guard let req = request, let remote = upstream,
              let line = String(data: header[..<first], encoding: .ascii) else { throw Problem("上游响应无效") }
        let fields = line.split(separator: " ")
        guard fields.count >= 2, fields[0] == "HTTP/1.1" || fields[0] == "HTTP/1.0",
              let status = Int(fields[1]), (200...599).contains(status) else { throw Problem("上游响应无效") }
        if status == 407 { fail("代理认证失败，请检查账号和密码"); return }
        if req.connect && status >= 300 { fail("代理拒绝隧道（HTTP \(status)）"); return }
        replied = true
        deadline?.schedule(deadline: .now() + 300)
        event(req.connect ? "隧道已建立" : "HTTP \(status)", status >= 400 ? .failed : .forwarded)
        var reply = Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8)
        if !req.connect {
            guard let raw = String(data: header, encoding: .utf8) else { stop(); return }
            let lines = raw.components(separatedBy: "\r\n").filter {
                !$0.lowercased().hasPrefix("connection:") && !$0.lowercased().hasPrefix("proxy-connection:")
            }
            reply = Data((lines.joined(separator: "\r\n") + "\r\nConnection: close\r\n\r\n").utf8)
        }
        client.send(content: reply + extra, completion: .contentProcessed { [weak self, weak remote] error in
            guard let self, let remote, !stopped else { return }
            guard error == nil else { stop(); return }
            pump(remote, to: client)
            if req.connect {
                if pendingTunnel.isEmpty { pump(client, to: remote) }
                else {
                    remote.send(content: pendingTunnel, completion: .contentProcessed { [weak self, weak remote] error in
                        guard let self, let remote, !stopped else { return }
                        if error == nil { pump(client, to: remote) } else { stop() }
                    })
                    pendingTunnel = Data()
                }
            }
        })
    }

    /// One outstanding write in each direction. Never buffer an entire upload or response.
    private func pump(_ source: NWConnection, to destination: NWConnection, remaining: Int? = nil) {
        guard remaining != 0, !stopped, !closing else { return }
        let bound = min(65536, remaining ?? 65536)
        source.receive(minimumIncompleteLength: 1, maximumLength: bound) { [weak self, weak source, weak destination] data, _, ended, error in
            guard let self, let source, let destination, !stopped, !closing else { return }
            guard error == nil else { stop(); return }
            deadline?.schedule(deadline: .now() + 300)
            let next = remaining.map { $0 - (data?.count ?? 0) }
            destination.send(content: data, completion: .contentProcessed { [weak self, weak source, weak destination] error in
                guard let self, let source, let destination, !stopped else { return }
                if ended && source === client && error == nil && request?.connect == true {
                    destination.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
                } else if error != nil || (ended && next != 0) {
                    stop()
                } else if next != 0 {
                    pump(source, to: destination, remaining: next)
                }
            })
        }
    }
}
