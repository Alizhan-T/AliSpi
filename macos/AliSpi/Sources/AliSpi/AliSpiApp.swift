import AppKit
import SwiftUI

@main
@MainActor
enum AliSpiEntrypoint {
    static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var overlayWindow: NSWindow!
    private var mainWindow: NSWindow!
    private var isCompact = false
    private var compactAfterFullScreen = false
    private var frameBeforeFullScreen: CGRect?
    private var compactHeight: CGFloat = 0
    private var regularFrame: CGRect = .zero
    private static let regularMinSize = CGSize(width: 900, height: 580)
    private static let frameName = "AliSpiMainWindow"
    private var statusItem: NSStatusItem!

    let spiderEngine = SpiderEngine()
    let crawlerClient = CrawlerClient()
    let backendLauncher = BackendLauncher()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()

        crawlerClient.spiderEngine = spiderEngine

        setupOverlayWindow()
        setupMainWindow()
        setupMenuBar()
        NotificationCenter.default.addObserver(forName: TargetLang.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.setupMainMenu()
                self?.fillStatusMenu()
            }
        }

        showMainWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.spiderEngine.appearAfterIntro()
        }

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
        showMainWindow()
        return false
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: say("О программе AliSpi", "About AliSpi"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: say("Скрыть AliSpi", "Hide AliSpi"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: say("Выход из AliSpi", "Quit AliSpi"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit Menu (enables Cmd+C, Cmd+V, Cmd+X, Cmd+A, Cmd+Z inside search fields!)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: say("Правка", "Edit"))
        editMenu.addItem(NSMenuItem(title: say("Отменить", "Undo"), action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: say("Повторить", "Redo"), action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: say("Вырезать", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: say("Скопировать", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: say("Вставить", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: say("Выбрать все", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Spider Menu: the menu bar icon has the same items, but its shortcuts work only while that menu is open
        let spiderMenuItem = NSMenuItem()
        let spiderMenu = NSMenu(title: say("Паук", "Spider"))
        spiderItems().forEach(spiderMenu.addItem)
        spiderMenuItem.submenu = spiderMenu
        mainMenu.addItem(spiderMenuItem)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: say("Окно", "Window"))
        windowMenu.addItem(NSMenuItem(title: say("Свернуть", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenu.addItem(NSMenuItem(title: say("Изменить масштаб", "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: ""))
        let fullScreen = NSMenuItem(title: say("Во весь экран", "Enter Full Screen"), action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        windowMenu.addItem(fullScreen)
        windowMenu.addItem(NSMenuItem(title: say("Закрыть", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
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

    private func setupMainWindow() {
        mainWindow = NSWindow(
            contentRect: CGRect(origin: .zero, size: CGSize(width: 1040, height: 700)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        mainWindow.title = "AliSpi"
        mainWindow.titlebarAppearsTransparent = true
        mainWindow.appearance = NSAppearance(named: .darkAqua)
        mainWindow.isOpaque = false
        mainWindow.backgroundColor = .clear
        mainWindow.isMovableByWindowBackground = true
        mainWindow.isReleasedWhenClosed = false  // the Dock icon opens it again
        mainWindow.minSize = Self.regularMinSize
        mainWindow.collectionBehavior = [.fullScreenPrimary]

        let hosting = NSHostingView(rootView: HUDView(
            client: crawlerClient,
            engine: spiderEngine,
            onCompactChange: { [weak self] compact in
                // Resize after the current layout pass
                DispatchQueue.main.async { self?.setCompact(compact) }
            },
            onCompactHeight: { [weak self] height in
                DispatchQueue.main.async {
                    self?.compactHeight = height
                    self?.fitCompactWindow()
                }
            }
        ))
        hosting.sizingOptions = []  // the window decides its size, not the content
        mainWindow.contentView = hosting

        mainWindow.center()
        mainWindow.setFrameUsingName(Self.frameName)
        mainWindow.delegate = self  // last: centring must not overwrite the remembered frame
    }

    private func showMainWindow() {
        if mainWindow.isMiniaturized { mainWindow.deminiaturize(nil) }
        mainWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        syncWindowFrameToSpiderEngine()
    }

    /// Mini mode floats above other apps; the regular window behaves like any other macOS window.
    private func setCompact(_ compact: Bool) {
        guard compact != isCompact else { return }
        if compact && mainWindow.styleMask.contains(.fullScreen) {
            compactAfterFullScreen = true
            mainWindow.toggleFullScreen(nil)
            return
        }
        compactAfterFullScreen = false
        if compact { regularFrame = mainWindow.frame }
        isCompact = compact
        mainWindow.level = compact ? .floating : .normal
        mainWindow.collectionBehavior = compact ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.fullScreenPrimary]
        if compact {
            mainWindow.styleMask.remove(.resizable)
            mainWindow.minSize = CGSize(width: HUDView.compactWidth, height: 100)
            fitCompactWindow()
        } else {
            mainWindow.styleMask.insert(.resizable)
            mainWindow.minSize = Self.regularMinSize
            mainWindow.setFrame(regularFrame, display: true, animate: false)
            if mainWindow.isVisible { mainWindow.orderFrontRegardless() }  // show the results over the browsers
        }
        syncWindowFrameToSpiderEngine()
    }

    /// Match the Mini window to its content, keeping the top edge and horizontal centre in place.
    private func fitCompactWindow() {
        guard isCompact, compactHeight > 1 else { return }
        let old = mainWindow.frame
        let titleBar = old.height - mainWindow.contentLayoutRect.height
        let size = CGSize(width: HUDView.compactWidth, height: compactHeight + titleBar)
        guard old.size != size else { return }
        var frame = CGRect(x: old.midX - size.width / 2, y: old.maxY - size.height, width: size.width, height: size.height)
        if let visible = (mainWindow.screen ?? NSScreen.main)?.visibleFrame {
            frame.origin.x = max(visible.minX, min(frame.origin.x, visible.maxX - size.width))
            frame.origin.y = min(max(visible.minY, frame.origin.y), visible.maxY - size.height)
        }
        mainWindow.setFrame(frame, display: true)
        syncWindowFrameToSpiderEngine()
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        frameBeforeFullScreen = mainWindow.frame
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        // AppKit may bring back the initial size instead of the last one
        if let frame = frameBeforeFullScreen { mainWindow.setFrame(frame, display: true) }
        frameBeforeFullScreen = nil
        if compactAfterFullScreen { setCompact(true) }
        syncWindowFrameToSpiderEngine()
    }

    private func rememberFrame() {
        if !isCompact && frameBeforeFullScreen == nil { mainWindow.saveFrame(usingName: Self.frameName) }
    }

    private func say(_ ru: String, _ en: String) -> String { TargetLang.saved == .ru ? ru : en }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "ant.fill", accessibilityDescription: "AliSpi")
        }
        fillStatusMenu()
    }

    private func fillStatusMenu() {
        let menu = NSMenu()
        spiderItems().forEach(menu.addItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: say("Выход из AliSpi", "Quit AliSpi"), action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
    }

    private func spiderItems() -> [NSMenuItem] {
        let items = [
            NSMenuItem(title: say("Показать / скрыть AliSpi", "Show / Hide AliSpi"), action: #selector(toggleHUD), keyEquivalent: "k"),
            NSMenuItem(title: say("Вкл / выкл паука поверх экрана", "Turn the Desktop Spider On / Off"), action: #selector(toggleOverlay), keyEquivalent: "o"),
            NSMenuItem(title: say("Остановить поиск и вернуть паука", "Stop the Search and Recall the Spider"), action: #selector(recallSpider), keyEquivalent: "r"),
        ]
        items.forEach { $0.target = self }
        return items
    }

    private func syncWindowFrameToSpiderEngine() {
        guard let screenFrame = NSScreen.main?.frame else { return }
        if overlayWindow.frame != screenFrame {
            overlayWindow.setFrame(screenFrame, display: false)
        }
        spiderEngine.updateHUDFrame(windowFrame: mainWindow.frame, screenFrame: screenFrame)
    }

    func windowDidMove(_ notification: Notification) {
        rememberFrame()
        syncWindowFrameToSpiderEngine()
    }

    func windowDidResize(_ notification: Notification) {
        rememberFrame()
        syncWindowFrameToSpiderEngine()
    }

    @objc private func toggleHUD() {
        if mainWindow.isVisible && NSApp.isActive {
            mainWindow.orderOut(nil)
        } else {
            showMainWindow()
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
