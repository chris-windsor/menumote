import AppKit
import SwiftUI

@main
struct MenuMoteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static private(set) var shared: AppDelegate?

    let model = RemoteModel()
    private lazy var panel: PopoverPanel = {
        let panel = PopoverPanel(rootView: RemoteView().environmentObject(model))
        panel.optionsMenu = NSHostingMenu(rootView: OptionsMenu().environmentObject(model))
        panel.onClose = { [weak self] in
            guard let self else { return }
            model.remoteDidClose()
            guard isMouseInMenuBar else { return }
            lastMenuBarClose = Date()
        }
        return panel
    }()
    private var lastMenuBarClose = Date.distantPast

    private var mouseScreen: NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }
    private var isMouseInMenuBar: Bool { NSEvent.mouseLocation.y >= mouseScreen.visibleFrame.maxY - 2 }

    private var setupWindow: NSWindow?
    private var launchedAsLoginItem = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAsLoginItem = event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        model.start()
        DistributedNotificationCenter.default().addObserver(
            forName: showRemoteNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { AppDelegate.shared?.showRemote() }
        }
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["MENUMOTE_SNAPSHOTS"] {
            Snapshots.render(to: dir)
            NSApp.terminate(nil)
            return
        }
        #endif

        if model.needsSetup {
            showSetup()
        } else if !launchedAsLoginItem {
            showRemote()  // no-op if the control's intent already showed it
        }
    }

    // MARK: Setup window

    /// Opens the setup window; with `device`, it skips straight to pairing that Apple TV.
    func showSetup(pairing device: AppleTV? = nil) {
        panel.dismiss()
        setupWindow?.close()

        let view = SetupView(step: device == nil ? .chooseTV : .enterCode, device: device) { [weak self] in
            self?.setupWindow?.close()
            self?.showRemote()
        }
        .environmentObject(model)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: SetupView.size),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.delegate = self
        window.center()
        setupWindow = window

        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        if let device { model.beginPairing(with: device) }
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === setupWindow else { return }
        model.cancelPairing()
        setupWindow = nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showRemote()
        return true
    }

    func showRemote() {
        // Clicking the menu bar icon while the remote is open first closes it (click outside);
        // treat that same click as a toggle instead of immediately re-opening.
        if panel.isShown || Date().timeIntervalSince(lastMenuBarClose) < 0.6 { return }

        let visible = mouseScreen.visibleFrame
        panel.show(below: NSPoint(x: isMouseInMenuBar ? NSEvent.mouseLocation.x : visible.maxX - 60, y: visible.maxY))
        model.remoteDidOpen()
    }
}
