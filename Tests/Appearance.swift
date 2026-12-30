import AppKit
import SwiftUI

@main
@MainActor
struct Appearance {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let office = Endpoint(name: "Office", host: "192.0.2.81", port: 8080)
        let lab = Endpoint(name: "Lab", host: "198.51.100.88", port: 3128)
        let config = Configuration(endpoints: [office, lab], rules: [
            Rule(target: "192.0.2.44", endpointID: office.id),
            Rule(target: "192.0.2.48", endpointID: office.id),
            Rule(target: "198.51.100.0/24", endpointID: lab.id),
            Rule(target: "203.0.113.11", endpointID: lab.id),
            Rule(target: "203.0.113.88", endpointID: lab.id, enabled: false)
        ])
        let model = Model(preview: config)
        model.activities = [
            Activity(target: "192.0.2.44:443", via: "Office", message: "隧道已建立", outcome: .forwarded),
            Activity(target: "198.51.100.8:80", via: "Lab", message: "代理认证失败，请检查账号和密码", outcome: .failed),
            Activity(target: "", via: "—", message: "已读取自动代理配置", outcome: .pac)
        ]
        for (idx, page) in Page.allCases.enumerated() {
            model.page = page
            try snapshot(MainView(model: model), width: 900, height: 562, file: "page\(idx)")
            try snapshot(MainView(model: model), width: 810, height: 540, file: "dark\(idx)", dark: true)
        }
        try snapshot(MainView(model: Model(preview: Configuration())), width: 810, height: 540, file: "empty")
        try snapshot(RuleEditor(model: model, original: nil), width: 460, height: 260, file: "rule")
        var authServer = office
        authServer.username = "test"
        try snapshot(ServerEditor(model: model, original: authServer), width: 460, height: 370, file: "server")
        print("PASS  Native light and dark window snapshots in .build/")
    }

    private static func snapshot<Content: View>(_ view: Content, width: Int, height: Int,
                                               file: String, dark: Bool = false) throws {
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        let host = NSHostingView(rootView: view.frame(width: frame.width, height: frame.height)
            .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = frame
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.appearance = host.appearance
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: frame)!
        host.cacheDisplay(in: frame, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/\(file).png"))
        window.close()
    }
}
