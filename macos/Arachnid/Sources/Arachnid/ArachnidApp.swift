import AppKit
import SwiftUI

@main
struct ArachnidApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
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
        NSApp.setActivationPolicy(.regular)

        crawlerClient.spiderEngine = spiderEngine

        setupOverlayWindow()
        setupHUDPanel()
        setupMenuBar()

        syncHUDFrameToSpiderEngine()
        hudPanel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        Task {
            await backendLauncher.ensureRunning()
            crawlerClient.connect()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        crawlerClient.disconnect()
        backendLauncher.stop()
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

        let hudView = HUDView(client: crawlerClient, engine: spiderEngine) { [weak self] in
            self?.hudPanel.orderOut(nil)
        }
        let hosting = NSHostingView(rootView: hudView)
        hosting.sizingOptions = [.intrinsicContentSize]
        hudPanel.contentView = hosting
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
