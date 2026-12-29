import AppKit
import SwiftUI

@main
@MainActor
enum ArachnidEntrypoint {
    static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        app.run()
    }
}

final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var overlayWindow: NSWindow!
    private var hudPanel: HUDPanel!
    private var statusItem: NSStatusItem!

    let spiderEngine = SpiderEngine()
    let crawlerClient = CrawlerClient()
    let backendLauncher = BackendLauncher()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()

        crawlerClient.spiderEngine = spiderEngine

        setupOverlayWindow()
        setupHUDPanel()
        setupMenuBar()

        syncHUDFrameToSpiderEngine()
        hudPanel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        spiderEngine.standBy()

        Task {
            await backendLauncher.ensureRunning()
            crawlerClient.connect()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        crawlerClient.disconnect()
        backendLauncher.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !hudPanel.isVisible {
            hudPanel.makeKeyAndOrderFront(nil)
            syncHUDFrameToSpiderEngine()
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Скрыть Arachnid", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Выход из Arachnid", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit Menu (enables Cmd+C, Cmd+V, Cmd+X, Cmd+A, Cmd+Z inside search fields!)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupOverlayWindow() {
        let screenFrame = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        overlayWindow = NSWindow(
            contentRect: screenFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        overlayWindow.isOpaque = false
        overlayWindow.backgroundColor = .clear
        overlayWindow.hasShadow = false
        overlayWindow.ignoresMouseEvents = true
        overlayWindow.level = .floating
        overlayWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        overlayWindow.contentView = NSHostingView(rootView: SpiderOverlayView(engine: spiderEngine))
        overlayWindow.orderFrontRegardless()
    }

    private func setupHUDPanel() {
        let screenFrame = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let width: CGFloat = 940
        let height: CGFloat = 620
        let origin = CGPoint(
            x: screenFrame.midX - width / 2,
            y: max(screenFrame.minY + 40, screenFrame.maxY - height - 38)
        )

        hudPanel = HUDPanel(
            contentRect: CGRect(origin: origin, size: CGSize(width: width, height: height)),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        hudPanel.isOpaque = false
        hudPanel.backgroundColor = .clear
        hudPanel.hasShadow = false
        hudPanel.level = .floating
        hudPanel.isMovableByWindowBackground = true
        hudPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hudPanel.delegate = self

        let hudView = HUDView(
            client: crawlerClient,
            engine: spiderEngine,
            onSizeChange: { [weak self] size in
                // Resize after the current layout pass
                DispatchQueue.main.async { self?.fitHUDPanel(to: size) }
            },
            onHideHUD: { [weak self] in self?.hudPanel.orderOut(nil) }
        )
        let hosting = NSHostingView(rootView: hudView)
        hosting.sizingOptions = [.intrinsicContentSize]
        hudPanel.contentView = hosting
    }

    /// Match the panel to its content, keeping the top edge and horizontal centre in place.
    private func fitHUDPanel(to size: CGSize) {
        var frame = hudPanel.frame
        guard size.width > 1, size.height > 1, frame.size != size else { return }
        frame = CGRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height)
        if let visible = (hudPanel.screen ?? NSScreen.main)?.visibleFrame {
            frame.origin.x = max(visible.minX, min(frame.origin.x, visible.maxX - size.width))
            frame.origin.y = min(max(visible.minY, frame.origin.y), visible.maxY - size.height)
        }
        hudPanel.setFrame(frame, display: true)
        syncHUDFrameToSpiderEngine()
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "ant.fill", accessibilityDescription: "Arachnid")
        }

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Показать / скрыть Arachnid", action: #selector(toggleHUD), keyEquivalent: "k"))
        menu.addItem(NSMenuItem(title: "Вкл / выкл паука поверх экрана", action: #selector(toggleOverlay), keyEquivalent: "o"))
        menu.addItem(NSMenuItem(title: "Вернуть паука в портал", action: #selector(recallSpider), keyEquivalent: "r"))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Выход из Arachnid", action: #selector(quitApp), keyEquivalent: "q"))

        for item in menu.items where item.action != nil {
            item.target = self
        }
        statusItem.menu = menu
    }

    private func syncHUDFrameToSpiderEngine() {
        guard let screenFrame = NSScreen.main?.frame else { return }
        if overlayWindow.frame != screenFrame {
            overlayWindow.setFrame(screenFrame, display: false)
        }
        spiderEngine.updateHUDFrame(windowFrame: hudPanel.frame, screenFrame: screenFrame)
    }

    func windowDidMove(_ notification: Notification) {
        syncHUDFrameToSpiderEngine()
    }

    func windowDidResize(_ notification: Notification) {
        syncHUDFrameToSpiderEngine()
    }

    @objc private func toggleHUD() {
        if hudPanel.isVisible {
            hudPanel.orderOut(nil)
        } else {
            hudPanel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            syncHUDFrameToSpiderEngine()
        }
    }

    @objc private func toggleOverlay() {
        spiderEngine.overlayEnabled.toggle()
    }

    @objc private func recallSpider() {
        crawlerClient.cancelCrawl()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
