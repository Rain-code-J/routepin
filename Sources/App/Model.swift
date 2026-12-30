import AppKit
import Combine
import ServiceManagement

enum Page: String, CaseIterable, Identifiable {
    case rules = "分流规则", servers = "代理服务器", activity = "连接记录", setup = "接入设置"
    var id: Self { self }
    var icon: String {
        switch self {
        case .rules: "arrow.triangle.branch"
        case .servers: "server.rack"
        case .activity: "waveform.path.ecg"
        case .setup: "slider.horizontal.3"
        }
    }
}

enum Editor: Identifiable {
    case server(Endpoint?)
    case rule(Rule?)
    var id: String {
        switch self {
        case .server(let endpoint): return endpoint?.id.uuidString ?? "add-server"
        case .rule(let rule): return rule?.id.uuidString ?? "add-rule"
        }
    }
}

struct Notice: Identifiable {
    let id = UUID()
    let text: String
}

@MainActor
final class Model: ObservableObject {
    static let egoID = "com.citrolabs.ego.lite"
    @Published private(set) var config = Configuration()
    @Published var page: Page = .rules
    @Published var editor: Editor?
    @Published var notice: Notice?
    @Published var running = false
    @Published var listenerError: String?
    @Published var loadError: String?
    @Published var fallback: SystemPath?
    @Published var pathError: String?
    @Published var activities: [Activity] = []
    @Published var lastPAC: Date?
    @Published var lastScript: String?
    @Published var waitingForEgo = false
    @Published var askToWait = false
    @Published var loginStatus = SMAppService.mainApp.status
    @Published var tests: [UUID: String] = [:]
    @Published var probing = Set<UUID>()

    private let file: SettingsFile
    private var proxy: LocalProxy?
    private var generation = UUID()
    private var timer: AnyCancellable?
    private var pendingUntil = Date.distantPast
    var activeRules: Int { config.rules.filter(\.enabled).count }
    var ready: Bool { running && fallback != nil && activeRules > 0 }
    var stateText: String {
        if loadError != nil { return "配置异常" }
        if listenerError != nil { return "监听失败" }
        if running { return "本地服务运行中" }
        return config.enabled ? "正在启动" : "已暂停"
    }
    var outdated: Bool { lastScript != nil && lastScript != currentScript }
    private var currentScript: String? {
        guard let fallback else { return nil }
        return try? AutoConfig(routes: config.routes(), port: config.port).script(fallback: fallback)
    }

    init(file: SettingsFile = SettingsFile(), preview: Configuration? = nil) {
        self.file = file
        if let preview {
            config = preview
            fallback = try? SystemPath(values: [:], port: config.port)
            running = true
            return
        }
        do {
            config = try file.load()
            restart()
        } catch {
            loadError = "配置文件读取失败，已保留原文件。\(error.localizedDescription)"
        }
        timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.tick()
        }
    }

    func reload() {
        do {
            config = try file.load()
            loadError = nil
            restart()
        } catch { notify(error) }
    }

    private func tick() {
        refreshPath()
        if SMAppService.mainApp.status != loginStatus { loginStatus = SMAppService.mainApp.status }
        guard waitingForEgo else { return }
        if !ready || pendingUntil < Date() { waitingForEgo = false; return }
        if !egoRunning {
            waitingForEgo = false
            launchEgo()
        }
    }

    private func refreshPath() {
        do {
            let newValue = try SystemPath.current(port: config.port)
            if newValue != fallback { fallback = newValue }
            if pathError != nil { pathError = nil }
        } catch {
            if fallback != nil { fallback = nil }
            if pathError != error.localizedDescription { pathError = error.localizedDescription }
        }
    }

    func restart() {
        proxy?.stop()
        proxy = nil
        running = false
        waitingForEgo = false
        listenerError = nil
        let sequence = UUID()
        generation = sequence
        refreshPath()
        guard config.enabled && loadError == nil else { return }
        do {
            proxy = try LocalProxy(config: config, hooks: ProxyHooks(log: { [weak self] event in
                DispatchQueue.main.async {
                    guard let self, self.generation == sequence else { return }
                    if event.outcome == .pac {
                        self.refreshPath()
                        self.lastPAC = event.date
                        self.lastScript = self.currentScript
                    }
                    self.activities.insert(event, at: 0)
                    if self.activities.count > 200 { self.activities.removeLast() }
                }
            }, state: { [weak self] issue in
                DispatchQueue.main.async {
                    guard let self, self.generation == sequence else { return }
                    self.running = issue == nil
                    self.listenerError = issue
                }
            }))
            proxy?.start()
        } catch { listenerError = error.localizedDescription }
    }

    func stop() { proxy?.stop() }

    private func save(_ new: Configuration) throws {
        if let loadError { throw Problem(loadError) }
        let routes = try new.routes()
        let old = config
        try file.save(new)
        config = new
        if new.port != old.port || new.enabled != old.enabled {
            restart()
        } else {
            proxy?.update(routes)
        }
    }

    func setEnabled(_ enabled: Bool) {
        var new = config
        new.enabled = enabled
        do { try save(new) } catch { notify(error) }
    }

    func setPort(_ port: UInt16) throws {
        var new = config
        new.port = port
        try save(new)
    }

    func saveServer(_ draft: Endpoint, password: String) throws {
        var server = draft
        var new = config
        let previous = config.endpoint(server.id)
        if server.username.isEmpty {
            server.credential = nil
        } else if !password.isEmpty {
            guard password.utf8.count <= 4096 else { throw Problem("密码过长。") }
            server.credential = UUID()
        } else {
            guard let previous, previous.host == server.host, previous.port == server.port,
                  previous.username == server.username, previous.credential != nil else {
                throw Problem("新建代理或更改地址、端口、账号后，请重新输入密码。")
            }
            server.credential = previous.credential
        }
        if let index = new.endpoints.firstIndex(where: { $0.id == server.id }) {
            new.endpoints[index] = server
        } else { new.endpoints.append(server) }
        _ = try new.routes()
        let creating = server.credential != nil && server.credential != previous?.credential
        if creating { try Passwords.create(password, for: server) }
        do { try save(new) }
        catch {
            if creating { try? Passwords.delete(server) }
            throw error
        }
        tests[server.id] = nil
        if let previous, previous.credential != server.credential {
            do { try Passwords.delete(previous) } catch { notify(error) }
        }
    }

    func removeServer(_ server: Endpoint) {
        var new = config
        guard !new.rules.contains(where: { $0.endpointID == server.id }) else {
            notice = Notice(text: "这台服务器仍有关联规则，请先修改或删除对应规则。")
            return
        }
        new.endpoints.removeAll { $0.id == server.id }
        do {
            try save(new)
            try Passwords.delete(server)
        } catch { notify(error) }
    }

    func saveRule(_ rule: Rule) throws {
        var new = config
        if let index = new.rules.firstIndex(where: { $0.id == rule.id }) {
            new.rules[index] = rule
        } else { new.rules.append(rule) }
        try save(new)
    }

    func toggleRule(_ rule: Rule, enabled: Bool) {
        var updated = rule
        updated.enabled = enabled
        do { try saveRule(updated) } catch { notify(error) }
    }

    func removeRule(_ rule: Rule) {
        var new = config
        new.rules.removeAll { $0.id == rule.id }
        do { try save(new) } catch { notify(error) }
    }

    func probe(_ endpoint: Endpoint) {
        guard probing.insert(endpoint.id).inserted else { return }
        Probe(endpoint: endpoint) { [weak self] latency in
            DispatchQueue.main.async {
                guard let self else { return }
                self.probing.remove(endpoint.id)
                guard self.config.endpoint(endpoint.id) == endpoint else { return }
                self.tests[endpoint.id] = latency.map { "端口可达 · \($0) ms" } ?? "端口不可达"
            }
        }.run()
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { notify(error) }
        loginStatus = SMAppService.mainApp.status
    }

    var egoRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.egoID).isEmpty
    }

    func waitForEgo() {
        pendingUntil = Date().addingTimeInterval(300)
        waitingForEgo = true
    }

    func launchEgo() {
        refreshPath()
        guard ready else { notice = Notice(text: "请先启动服务、检查系统代理并启用至少一条规则。"); return }
        guard !egoRunning else { askToWait = true; return }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.egoID) else {
            notice = Notice(text: "没有找到 ego lite。请确认已安装，或在接入设置中复制 PAC 地址。")
            return
        }
        let launch = NSWorkspace.OpenConfiguration()
        launch.arguments = ["--proxy-pac-url=\(config.pacURL)"]
        NSWorkspace.shared.openApplication(at: url, configuration: launch) { [weak self] _, error in
            if let error { DispatchQueue.main.async { self?.notify(error) } }
        }
    }

    func revealSettings() {
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }

    func notify(_ error: Error) { notice = Notice(text: error.localizedDescription) }
}
