import SwiftUI

struct MainView: View {
    @ObservedObject var model: Model
    @State private var deleting: Editor?

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 18) {
                header
                if let error = model.loadError {
                    warning(error, button: "显示文件", action: model.revealSettings)
                    Button("重新读取", action: model.reload)
                } else {
                    if let error = model.listenerError {
                        warning(error, button: "重试", action: model.restart)
                    }
                    if let error = model.pathError {
                        warning(error, button: "接入设置") { model.page = .setup }
                    } else if model.outdated {
                        warning("规则范围或系统代理有变化。请重新接入浏览器，刷新缓存的 PAC。", button: "如何接入") {
                            model.page = .setup
                        }
                    }
                    switch model.page {
                    case .rules: rules
                    case .servers: servers
                    case .activity: activity
                    case .setup: SetupView(model: model)
                    }
                }
            }
            .padding(.horizontal, 26).padding(.top, 25).padding(.bottom, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .textBackgroundColor))
        }
        .frame(minWidth: 810, minHeight: 540)
        .sheet(item: $model.editor) { editor in
            switch editor {
            case .rule(let rule): RuleEditor(model: model, original: rule)
            case .server(let server): ServerEditor(model: model, original: server)
            }
        }
        .alert(item: $deleting) { item in
            let title: String
            let detail: String
            switch item {
            case .rule(let rule):
                title = "删除规则“\(rule?.target ?? "")”？"
                detail = "删除后请重新加载浏览器的 PAC。"
            case .server(let server):
                title = "删除代理“\(server?.name ?? "")”？"
                detail = "同时移除保存在钥匙串中的密码。"
            }
            return Alert(title: Text(title), message: Text(detail),
                         primaryButton: .destructive(Text("删除")) {
                switch item {
                case .rule(let rule): if let rule { model.removeRule(rule) }
                case .server(let server): if let server { model.removeServer(server) }
                }
            }, secondaryButton: .cancel(Text("取消")))
        }
        .alert("ego lite 正在运行", isPresented: $model.askToWait) {
            Button("等待退出并接入", action: model.waitForEgo)
            Button("取消", role: .cancel) {}
        } message: {
            Text("请先保存工作，然后在 ego lite 中按 ⌘Q 完全退出。RoutePin 可等待 5 分钟，在你退出后用原来的资料重新打开浏览器。")
        }
        .alert("RoutePin", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(model.notice?.text ?? "") }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: Logo.make(size: 36)).accessibilityHidden(true)
                Text("RoutePin").font(.system(size: 21, weight: .bold, design: .rounded))
            }.padding(.leading, 9).padding(.vertical, 25)
            ForEach(Page.allCases) { page in
                Button {
                    model.page = page
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: page.icon).frame(width: 18)
                        Text(page.rawValue).fontWeight(model.page == page ? .semibold : .regular)
                        Spacer()
                        if page == .rules || page == .servers {
                            Text(String(page == .rules ? model.config.rules.count : model.config.endpoints.count))
                                .font(.callout.monospacedDigit()).foregroundStyle(model.page == page ? Color.selectionInk : Color.detail)
                        }
                    }
                    .padding(.horizontal, 12).frame(height: 36).contentShape(Rectangle())
                    .foregroundStyle(model.page == page ? Color.selectionInk : .primary)
                    .background(model.page == page ? Color.accentColor.opacity(0.10) : .clear,
                                in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.page == page ? .isSelected : [])
                .padding(.vertical, 2)
            }
            Spacer()
            Divider().padding(.bottom, 14)
            HStack {
                statusDot
                Text(model.stateText).font(.system(size: 12, weight: .medium))
                Spacer()
                Toggle("本地服务", isOn: Binding(get: { model.config.enabled }, set: model.setEnabled))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .disabled(model.loadError != nil)
            }
            Text("127.0.0.1:\(String(model.config.port))").font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Color.detail).textSelection(.enabled).padding(.top, 5)
        }
        .padding(.horizontal, 14).padding(.bottom, 22).frame(width: 190)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var statusDot: some View {
        Circle().fill(model.running ? Color.green : (model.listenerError == nil ? Color.secondary : Color.orange))
            .frame(width: 8, height: 8).accessibilityHidden(true)
    }

    private var caption: String {
        switch model.page {
        case .rules: return "已启用 \(model.activeRules) 条规则，单个 IP 优先于网段。"
        case .servers: return "HTTP 代理支持 Basic 认证，密码保存在本机钥匙串。"
        case .activity: return "只在内存中保留最近 200 条记录，退出后清空。"
        case .setup: return "为浏览器或其他支持 PAC 的客户端配置分流。"
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Text(model.page.rawValue).font(.system(size: 23, weight: .bold))
                Text(caption).foregroundStyle(Color.detail)
            }
            Spacer()
            if model.loadError == nil {
                switch model.page {
                case .rules:
                    Button { model.editor = model.config.endpoints.isEmpty ? .server(nil) : .rule(nil) } label: {
                        Label(model.config.endpoints.isEmpty ? "添加代理" : "添加规则", systemImage: "plus")
                    }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut("n")
                case .servers:
                    Button { model.editor = .server(nil) } label: {
                        Label("添加代理", systemImage: "plus")
                    }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut("n")
                case .activity:
                    Button("清空记录") { model.activities = [] }.disabled(model.activities.isEmpty)
                case .setup: EmptyView()
                }
            }
        }
    }

    private func warning(_ message: String, button: String, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(button, action: action)
        }.padding(12).background(.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var rules: some View {
        VStack(spacing: 0) {
            if model.config.rules.isEmpty {
                placeholder("arrow.triangle.branch", "为目标地址选择代理",
                            model.config.endpoints.isEmpty ? "先添加一台 HTTP 代理，再用 IP 或 CIDR 网段创建规则。" : "点击“添加规则”，把目标地址分配给一台代理服务器。")
            } else {
                HStack(spacing: 12) {
                    Text("启用").frame(width: 42)
                    Text("目标 IP / 网段").frame(width: 165, alignment: .leading)
                    Spacer().frame(width: 44)
                    Text("使用代理")
                    Spacer()
                }.columnStyle()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.config.rules) { rule in
                            let server = model.config.endpoint(rule.endpointID)
                            HStack(spacing: 12) {
                                Toggle("启用 \(rule.target)", isOn: Binding(get: { rule.enabled }, set: {
                                    model.toggleRule(rule, enabled: $0)
                                })).toggleStyle(.switch).controlSize(.small).labelsHidden().frame(width: 42)
                                Text(rule.target).font(.system(size: 14, weight: .medium, design: .monospaced))
                                    .frame(width: 165, alignment: .leading).textSelection(.enabled)
                                Image(systemName: "arrow.right").foregroundStyle(Color.detail).frame(width: 44).accessibilityHidden(true)
                                EndpointName(model: model, endpoint: server)
                                Spacer()
                                edit(.rule(rule))
                            }
                            .padding(.horizontal, 10).frame(height: 53)
                            .foregroundStyle(rule.enabled ? Color.primary : Color.detail)
                            Divider().padding(.horizontal, 8)
                        }
                    }
                }
                HStack(spacing: 8) {
                    Image(systemName: "network")
                    Text("其他地址")
                    Spacer()
                    Text(model.fallback.map { "沿用系统设置 · \($0.summary)" } ?? "系统代理不可用")
                        .lineLimit(1).truncationMode(.middle)
                }.foregroundStyle(Color.detail).padding(12)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        EgoEntry(model: model)
    }

    private var servers: some View {
        VStack(spacing: 0) {
            if model.config.endpoints.isEmpty {
                placeholder("server.rack", "还没有代理服务器", "添加 HTTP 代理后，可在分流规则中选择它。")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.config.endpoints) { server in
                            let count = model.config.rules.filter { $0.endpointID == server.id }.count
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 7) {
                                    EndpointName(model: model, endpoint: server)
                                    Text("\(server.host):\(String(server.port))")
                                        .font(.system(size: 12.5, design: .monospaced))
                                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 5) {
                                    Text("\(count) 条规则")
                                    Label(server.username.isEmpty ? "未设置认证" : "已设置认证",
                                          systemImage: server.username.isEmpty ? "lock.open" : "lock")
                                        .font(.callout).foregroundStyle(Color.detail)
                                }.fixedSize()
                                VStack(spacing: 5) {
                                    Button(model.probing.contains(server.id) ? "检测中…" : "检测端口") { model.probe(server) }
                                        .disabled(model.probing.contains(server.id))
                                    if let text = model.tests[server.id] {
                                        Text(text).font(.callout).foregroundStyle(Color.detail)
                                    }
                                }.frame(width: 132)
                                edit(.server(server))
                            }.padding(.horizontal, 8).frame(height: 82)
                            Divider()
                        }
                    }
                }
                Text("端口检测只检查 TCP 连接。认证结果可在首次访问后查看连接记录。")
                    .foregroundStyle(Color.detail).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var activity: some View {
        VStack(spacing: 0) {
            if model.activities.isEmpty {
                placeholder("waveform.path.ecg", "等待客户端接入", "接入后可在这里查看 PAC 读取、规则命中和代理错误。")
            } else {
                HStack(spacing: 10) {
                    Text("时间").frame(width: 72, alignment: .leading)
                    Text("目标").frame(width: 168, alignment: .leading)
                    Text("代理").frame(width: 95, alignment: .leading)
                    Text("结果")
                    Spacer()
                }.columnStyle()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.activities) { item in
                            HStack(spacing: 10) {
                                Text(item.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
                                    .monospacedDigit().frame(width: 72, alignment: .leading)
                                Text(item.outcome == .pac ? "PAC" : item.target)
                                    .font(.system(size: 12, design: .monospaced)).frame(width: 168, alignment: .leading)
                                Text(item.via).lineLimit(1).frame(width: 95, alignment: .leading).help(item.via)
                                Text(item.message).foregroundStyle(item.outcome == .failed ? Color.issue : .primary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }.padding(.vertical, 12).padding(.horizontal, 10)
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private func edit(_ item: Editor) -> some View {
        HStack(spacing: 8) {
            Button("编辑") { model.editor = item }.buttonStyle(.borderless)
            Menu {
                Button("删除", role: .destructive) { deleting = item }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 24, height: 26)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("更多操作")
        }.fixedSize()
    }

    private func placeholder(_ symbol: String, _ title: String, _ description: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: { Text(description) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private extension View {
    func columnStyle() -> some View {
        font(.system(size: 12, weight: .medium)).foregroundStyle(Color.detail)
            .padding(.horizontal, 10).frame(height: 34)
            .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct EndpointName: View {
    @ObservedObject var model: Model
    let endpoint: Endpoint?
    var body: some View {
        let index = model.config.endpoints.firstIndex { $0.id == endpoint?.id } ?? 0
        let colors: [Color] = [.blue, .teal, .purple, .orange, .indigo]
        HStack(spacing: 7) {
            Image(systemName: "server.rack").foregroundStyle(colors[index % colors.count]).accessibilityHidden(true)
            Text(endpoint?.name ?? "请选择代理").fontWeight(.medium).lineLimit(1).help(endpoint?.name ?? "")
        }
    }
}

extension Color {
    // Maintain contrast for compact labels on both the sidebar and the content background.
    private static func ink(_ day: UInt32, _ night: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : day
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static let detail = ink(0x575E69, 0xBDC4CD)
    static let selectionInk = ink(0x124EA7, 0x97CCFF)
    static let issue = ink(0xB22622, 0xFF9891)
}
