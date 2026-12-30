import SwiftUI
import ServiceManagement

struct EgoEntry: View {
    @ObservedObject var model: Model

    private var detail: String {
        if model.waitingForEgo { return "请在 5 分钟内按 ⌘Q 退出 ego lite，随后将自动重新打开。" }
        if !model.running { return "请先开启左下角的本地服务。" }
        if model.activeRules == 0 { return "启用至少一条分流规则后即可接入。" }
        if let date = model.lastPAC {
            return "客户端最近读取 PAC 的时间为 " + date.formatted(date: .omitted, time: .standard)
        }
        return "使用原有浏览器资料，本次启动加载分流规则。"
    }

    var body: some View {
        HStack(spacing: 12) {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Model.egoID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 40, height: 40)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(model.waitingForEgo ? "等待浏览器退出" : "ego lite").font(.headline)
                Text(detail).font(.callout).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if model.waitingForEgo {
                Button("取消等待") { model.waitingForEgo = false }
            } else {
                Button { model.launchEgo() } label: { Label("接入并启动", systemImage: "arrow.up.right") }
                    .controlSize(.large).disabled(!model.ready)
            }
        }
    }
}

struct SetupView: View {
    @ObservedObject var model: Model
    @State private var copied = false
    @State private var port = ""
    @State private var problem: String?
    @State private var query = ""

    private var match: String {
        let ip = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard IPv4Range.address(ip) != nil else { return "请填写完整 IPv4 地址" }
        if let routes = try? model.config.routes(), let route = Route.match(ip, in: routes) {
            return "\(route.network.description) → \(route.endpoint.name)"
        }
        return "未命中，沿用系统设置"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                EgoEntry(model: model)
                Text("第一次接入、改变规则范围或切换系统代理后，请完全退出 ego lite，再从这里启动。若已安装代理插件，请停用其代理控制。")
                    .foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
                Divider()
                Text("自动代理配置（PAC）").font(.headline)
                HStack {
                    Text(model.config.pacURL).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                    Spacer()
                    Button(copied ? "已复制" : "复制地址") {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(model.config.pacURL, forType: .string)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                    }.disabled(!model.running || model.fallback == nil)
                }
                Text("可粘贴到支持 PAC 的应用中。未命中规则时，按读取 PAC 时的系统代理与绕过列表处理。RoutePin 不会修改系统网络设置。")
                    .foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
                Divider()
                Text("检查规则").font(.headline)
                HStack(spacing: 12) {
                    TextField("目标 IPv4", text: $query, prompt: Text("例如 192.0.2.8")).frame(width: 164)
                        .textFieldStyle(.roundedBorder)
                    Text(query.isEmpty ? "仅在本机匹配，不发送请求。" : match)
                        .foregroundStyle(query.isEmpty ? Color.detail : Color.primary)
                        .textSelection(.enabled)
                }
                Divider()
                HStack {
                    Text("本地监听端口")
                    TextField("端口", text: $port).frame(width: 90).textFieldStyle(.roundedBorder)
                    Button("应用") {
                        do {
                            guard let number = UInt16(port) else { throw Problem("端口需要在 1024 到 65535 之间。") }
                            try model.setPort(number)
                            port = String(number)
                            problem = nil
                        } catch { problem = error.localizedDescription }
                    }.disabled(port == String(model.config.port))
                    Spacer()
                    Toggle("登录时启动", isOn: Binding(get: {
                        model.loginStatus == .enabled || model.loginStatus == .requiresApproval
                    }, set: model.setLogin)).toggleStyle(.switch).controlSize(.small)
                }
                if let problem { Text(problem).foregroundStyle(Color.issue) }
                if model.loginStatus == .requiresApproval {
                    Button("前往系统设置允许登录时启动") { SMAppService.openSystemSettingsLoginItems() }
                }
                Text("更换端口后请更新 PAC 地址。暂停服务或退出前，建议先让浏览器恢复常规启动方式。")
                    .foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
            }.padding(.vertical, 3).padding(.trailing, 4)
        }.onAppear { port = String(model.config.port) }
    }
}
