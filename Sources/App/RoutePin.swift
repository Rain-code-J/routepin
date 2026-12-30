import AppKit
import Combine
import SwiftUI

@main
@MainActor
final class RoutePin: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var model: Model!
    private var window: NSWindow!
    private var item: NSStatusItem!
    private var status: AnyCancellable?

    static func main() {
        let application = NSApplication.shared
        let delegate = RoutePin()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { application.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = Model()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        status = model.$running.sink { [weak self] running in
            let name = running ? "arrow.triangle.branch" : "pause.circle"
            self?.item.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "RoutePin")
            self?.item.button?.toolTip = running ? "RoutePin · 本地服务运行中" : "RoutePin · 未运行"
        }
        configureMenu()
        let controller = NSHostingController(rootView: MainView(model: model))
        controller.sizingOptions = [.minSize]
        window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.title = "RoutePin"
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 900, height: 562))
        window.center()
        window.setFrameAutosaveName("RoutePinMain")
        let event = NSAppleEventManager.shared().currentAppleEvent
        let viaLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !viaLogin || model.loadError != nil { showWindow() }
    }

    private func configureMenu() {
        let main = NSMenu()
        let app = NSMenu()
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = app
        app.addItem(withTitle: "退出 RoutePin", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "编辑")
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        for (name, action, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"),
                                    ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(withTitle: name, action: Selector(action), keyEquivalent: key)
        }
        let windowMenu = NSMenu(title: "窗口")
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = windowMenu
        windowMenu.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        menu.addItem(withTitle: "RoutePin · \(model.stateText)", action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(.separator())
        func add(_ title: String, _ action: Selector, _ key: String = "", enabled: Bool = true) {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            entry.target = self
            entry.isEnabled = enabled
        }
        add("打开 RoutePin", #selector(showWindow), ",")
        add(model.waitingForEgo ? "取消等待" : "接入并启动 ego lite", #selector(browser), enabled: model.ready)
        add("查看连接记录", #selector(showActivity))
        add(model.config.enabled ? "暂停本地服务" : "开启本地服务", #selector(toggle), enabled: model.loadError == nil)
        menu.addItem(.separator())
        add("退出 RoutePin", #selector(quit), "q")
    }

    @objc private func showWindow() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func browser() {
        if model.waitingForEgo { model.waitingForEgo = false; return }
        showWindow()
        model.launchEgo()
    }

    @objc private func showActivity() { model.page = .activity; showWindow() }
    @objc private func toggle() { model.setEnabled(!model.config.enabled) }
    @objc private func quit() { NSApp.terminate(nil) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) { model.stop() }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}
