import SwiftUI

@MainActor
final class ShelfMenu: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem?
    private weak var store: Store?
    private var openMain: (() -> Void)?
    static let mouseEvents: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]

    func install(store: Store, openMain: @escaping () -> Void) {
        self.store = store
        self.openMain = openMain
        guard item == nil else { return }
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item = status
        guard let button = status.button else { return }
        button.image = Self.icon
        button.toolTip = "AgentShelf"
        button.target = self
        button.action = #selector(showMenu(_:))
        button.sendAction(on: Self.mouseEvents)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc private func showMenu(_ button: NSStatusBarButton) {
        guard let store else { return }
        button.highlight(true)
        defer { button.highlight(false) }
        makeMenu(canRestart: store.canRestartNow).popUp(positioning: nil,
            at: NSPoint(x: 0, y: button.isFlipped ? button.bounds.maxY : button.bounds.minY), in: button)
    }

    func makeMenu(canRestart: Bool) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector?, enabled: Bool = true) {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = enabled
        }
        add("打开 AgentShelf", #selector(showMain))
        add(AppVersion.current.detail, nil, enabled: false)
        menu.addItem(.separator())
        add("重新启动 AgentShelf", #selector(restart), enabled: canRestart)
        add("退出 AgentShelf", #selector(quit), enabled: canRestart)
        return menu
    }

    @objc private func showMain() {
        openMain?()
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func restart() { store?.restartApp() }
    @objc private func quit() {
        if store?.canRestartNow == true { NSApp.terminate(nil) }
    }

    // Simplify the app's layered terminal mark for both light and dark menu bars.
    static let icon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            NSColor.black.setStroke()
            let top = NSBezierPath(roundedRect: NSRect(x: 0.5, y: 6, width: 17, height: 11),
                                   xRadius: 2.5, yRadius: 2.5)
            top.fill()
            for y in [3.5, 1.0] {
                NSBezierPath(roundedRect: NSRect(x: 1 + (6-y)*0.6, y: y, width: 16 - (6-y)*1.2, height: 1.5),
                             xRadius: 0.75, yRadius: 0.75).fill()
            }
            let prompt = NSBezierPath()
            prompt.move(to: NSPoint(x: 5, y: 14))
            prompt.line(to: NSPoint(x: 7.5, y: 11.5))
            prompt.line(to: NSPoint(x: 5, y: 9))
            prompt.move(to: NSPoint(x: 10, y: 9))
            prompt.line(to: NSPoint(x: 13, y: 9))
            prompt.lineWidth = 1.6
            prompt.lineJoinStyle = .round
            prompt.lineCapStyle = .round
            NSGraphicsContext.current?.cgContext.setBlendMode(.clear)
            prompt.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "AgentShelf"
        return image
    }()
}

extension Store {
    var canRestart: Bool { busy.isEmpty && panel == nil && warning == nil }
    var canRestartNow: Bool {
        canRestart && NSApp.modalWindow == nil && !NSApp.windows.contains { $0.attachedSheet != nil }
    }

    func restartApp() {
        guard canRestartNow else { return }
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app", Bundle.main.bundleIdentifier == "local.AgentShelf",
              let executable = Bundle.main.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            warning = "未找到可重新启动的 AgentShelf.app。"
            return
        }
        // Wait for normal termination before asking Launch Services to open this
        // exact copy. Never kill a process or open another copy on timeout.
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", """
            for i in 1 2 3 4 5 6 7 8 9 10; do
                kill -0 "$1" 2>/dev/null || exec /usr/bin/open "$2"
                /bin/sleep 0.25
            done
            """, "AgentShelf-restart", String(ProcessInfo.processInfo.processIdentifier), bundle.path]
        do {
            try helper.run()
            NSApp.terminate(nil)
        } catch { warning = "无法重新启动 AgentShelf。\(error.localizedDescription)" }
    }
}

/// Only the running development copy can accept a request from package.sh.
/// A previous build without this handler, or a busy app, simply stays running.
@MainActor
final class PackageRestart: NSObject {
    private weak var store: Store?
    private let executable = Bundle.main.executableURL
    private let originalID: AnyHashable?

    init(store: Store) {
        self.store = store
        originalID = Self.fileID(Bundle.main.executableURL)
        super.init()
        guard let executable, originalID != nil else { return }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(requestExit), name: .init("local.AgentShelf.packageReady"),
            object: executable.path, suspensionBehavior: .deliverImmediately)
    }

    private static func fileID(_ url: URL?) -> AnyHashable? {
        guard let url else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? NSNumber
    }

    @objc private func requestExit(_ note: Notification) {
        guard note.userInfo?["pid"] as? Int32 == ProcessInfo.processInfo.processIdentifier,
              let deadline = note.userInfo?["deadline"] as? Double, Date().timeIntervalSince1970 < deadline,
              let currentID = Self.fileID(executable), currentID != originalID,
              store?.canRestartNow == true else { return }
        NSApp.terminate(nil)
    }

    deinit { DistributedNotificationCenter.default().removeObserver(self) }
}
