import SwiftUI
import AppKit

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = AgentStore()
    private var mainWindow: NSWindow!
    private var bubbles: BubblesController?
    private var hotKeys: HotKeyManager?
    private var occlusionObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        installMainMenu()
        CommsNodeModel.shared.start()

        makeMainWindow()
        // The overlay is an independent panel: it shows and hides without
        // touching the regular main window, so the two coexist.
        bubbles = BubblesController(store: store, mainWindow: mainWindow)
        hotKeys = HotKeyManager(store: store)

        // If native notifications were left enabled, re-confirm authorization
        // (didSet doesn't run for the value restored in LocalNotifier.init).
        if store.localNotifier.enabled {
            store.localNotifier.requestAuthorization()
        }
    }

    // The app is launched without a nib, so there is no menu bar unless we
    // build one. Without it ⌘Q, ⌘W, ⌘H and the text-editing shortcuts have no
    // menu item to bind to and do nothing.
    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Agent Monitor",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Agent Monitor",
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others",
                                         action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All",
                        action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Agent Monitor",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize",
                           action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Close",
                           action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = main
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Stop only the viewer's observational helper. The launchd node and
        // harness-owned delivery receivers continue running.
        CommsNodeModel.shared.stopObserving()
    }

    // Regular, normal-level window — behaves like any app window (not pinned
    // on top, lives in its own Space).
    private func makeMainWindow() {
        // The roster's size: list and card side by side, three tiles across.
        // Smaller only if the screen is.
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: min(1280, screen.width), height: min(860, screen.height))
        let frame = NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                           width: size.width, height: size.height)
        mainWindow = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        mainWindow.title = "Agent Monitor"
        mainWindow.titleVisibility = .hidden
        mainWindow.titlebarAppearsTransparent = true
        // Dark only, on the theme's ground.
        mainWindow.appearance = NSAppearance(named: .darkAqua)
        mainWindow.backgroundColor = NSColor(srgbRed: 0x12 / 255, green: 0x12 / 255, blue: 0x14 / 255, alpha: 1)
        // Drag the window by its title bar, not its background.
        mainWindow.isMovableByWindowBackground = false
        mainWindow.isReleasedWhenClosed = false
        // Allow native fullscreen so the window can fill a second display.
        mainWindow.collectionBehavior.insert(.fullScreenPrimary)
        mainWindow.contentView = NSHostingView(
            rootView: ContentView().environmentObject(store)
        )
        mainWindow.setFrame(frame, display: true)
        // Clock ticks and file watchers stop while the window cannot be seen:
        // closed, minimised or fully covered. Closing is taken at once; coming
        // back is also read when the window becomes key, in case no occlusion
        // change is reported for it.
        let center = NotificationCenter.default
        occlusionObservers = [
            (NSWindow.didChangeOcclusionStateNotification, false),
            (NSWindow.didBecomeKeyNotification, false),
            (NSWindow.willCloseNotification, true),
        ].map { name, closing in
            center.addObserver(forName: name, object: mainWindow, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.mainWindowVisibilityChanged(closing: closing) }
            }
        }
        mainWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func mainWindowVisibilityChanged(closing: Bool) {
        let visible = !closing && mainWindow.isVisible && mainWindow.occlusionState.contains(.visible)
        if store.mainWindowVisible != visible { store.mainWindowVisible = visible }
        // Not left to the next redraw of a window nobody sees.
        if !visible { DurationClock.shared.want(0, for: "main") }
    }

    // Re-show the main window when the dock icon is clicked after it was closed.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindow.makeKeyAndOrderFront(nil)
        return true
    }
}

#if !AGENT_MONITOR_TESTS
@main
struct Main {
    @MainActor
    static func main() {
        // Snapshot mode (and `--render-icon`) is decided before anything else
        // exists: no store, no comms model, no hotkeys, no app delegate.
        let snapshots = SnapshotMode.request(in: CommandLine.arguments)
        if snapshots.requested {
            exit(SnapshotMode.run(directory: snapshots.directory))
        }
        let icon = IconRender.request(in: CommandLine.arguments)
        if icon.requested {
            exit(IconRender.run(path: icon.path))
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
#endif
