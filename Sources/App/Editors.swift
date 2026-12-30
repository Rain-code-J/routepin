import SwiftUI

private struct EditorLayout<Content: View>: View {
    let title: String
    let save: () throws -> Void
    @ViewBuilder let content: Content
    @State private var problem: String?
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(title).font(.title2.bold())
            content
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Color.issue).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    do { try save(); dismiss() }
                    catch { problem = error.localizedDescription }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.textFieldStyle(.roundedBorder).padding(24).frame(width: 460)
    }
}

private extension String {
    var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct RuleEditor: View {
    @ObservedObject var model: Model
    let original: Rule?
    @State private var rule: Rule

    init(model: Model, original: Rule?) {
        self.model = model
        self.original = original
        _rule = State(initialValue: original ?? Rule(target: "", endpointID: model.config.endpoints.first?.id ?? UUID()))
    }

    var body: some View {
        EditorLayout(title: original == nil ? "添加规则" : "编辑规则") {
            var updated = rule
            updated.target = try IPv4Range(rule.target.clean).description
            try model.saveRule(updated)
        } content: {
            Form {
                TextField("目标地址", text: $rule.target, prompt: Text("192.0.2.8 或 192.0.2.0/24"))
                Picker("使用代理", selection: $rule.endpointID) {
                    ForEach(model.config.endpoints) { server in
                        Text(server.name).tag(server.id)
                    }
                }
                Toggle("启用这条规则", isOn: $rule.enabled)
            }.formStyle(.columns)
            Text("同一地址匹配多条规则时，单个 IP 优先，其次选择覆盖范围最小的网段。")
                .foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ServerEditor: View {
    @ObservedObject var model: Model
    let original: Endpoint?
    @State private var server: Endpoint
    @State private var port: String
    @State private var authenticate: Bool
    @State private var password = ""
    @State private var showPassword = false

    init(model: Model, original: Endpoint?) {
        self.model = model
        self.original = original
        let endpoint = original ?? Endpoint(name: "", host: "", port: 8080)
        _server = State(initialValue: endpoint)
        _port = State(initialValue: String(endpoint.port))
        _authenticate = State(initialValue: !endpoint.username.isEmpty)
    }

    var body: some View {
        EditorLayout(title: original == nil ? "添加 HTTP 代理" : "编辑 HTTP 代理") {
            var updated = server
            updated.name = server.name.clean
            updated.host = server.host.clean
            guard let number = UInt16(port.clean), number > 0 else { throw Problem("请填写有效的端口。") }
            updated.port = number
            updated.username = authenticate ? server.username.clean : ""
            guard !authenticate || !updated.username.isEmpty else { throw Problem("请填写用户名。") }
            try model.saveServer(updated, password: authenticate ? password : "")
        } content: {
            Form {
                TextField("代理名称", text: $server.name, prompt: Text("例如 办公网"))
                TextField("服务器", text: $server.host, prompt: Text("IPv4 地址或域名"))
                TextField("端口", text: $port)
                Toggle("需要账号密码", isOn: $authenticate)
                if authenticate {
                    TextField("用户名", text: $server.username)
                    LabeledContent("密码") {
                        HStack {
                            let hint = original?.credential == nil ? "请输入密码" : "留空保留已存密码"
                            if showPassword {
                                TextField("密码", text: $password, prompt: Text(hint)).labelsHidden()
                            } else {
                                SecureField("密码", text: $password, prompt: Text(hint)).labelsHidden()
                            }
                            Button {
                                showPassword.toggle()
                            } label: {
                                Image(systemName: showPassword ? "eye.slash" : "eye")
                            }.buttonStyle(.borderless).accessibilityLabel(showPassword ? "隐藏密码" : "显示密码")
                        }
                    }
                }
            }.formStyle(.columns)
            if authenticate {
                Text("密码保存在系统钥匙串。HTTP Basic 认证在连接代理时未经加密，请只使用可信网络。")
                    .foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
