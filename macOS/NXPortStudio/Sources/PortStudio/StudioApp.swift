import SwiftUI
import AppKit

@main
struct StudioApp: App {
    @NSApplicationDelegateAdaptor(StudioAppDelegate.self) private var delegate
    @State private var localization = StudioLocalization.shared

    var body: some Scene {
        let model = delegate.model
        Window("NX Port Studio", id: StudioAppDelegate.windowID) {
            StudioRoot(model: model, delegate: delegate)
                .environment(\.locale, localization.locale)
                .preferredColorScheme(.dark)
                .frame(minWidth: 900, minHeight: 660)
        }
        .defaultSize(width: 1160, height: 810)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) { }
            // Studio keeps running in the menu bar: Quit and ⌘Q close the window. Quitting
            // is in the menu bar icon's menu (StudioMenuBar).
            CommandGroup(replacing: .appTermination) {
                Button(t("Close NX Port Studio")) { delegate.closeMainWindow() }.keyboardShortcut("q")
            }
            CommandMenu(t("Go")) {
                Button(t("Library")) { model.goHome() }.keyboardShortcut("1")
                Button(t("Friends")) { model.goHome(); model.libraryScreen = .friends }.keyboardShortcut("2")
                ForEach(Array(StudioPage.allCases.filter { $0 != .library }.enumerated()), id: \.element) { index, page in
                    // ⌘3 to ⌘9, then ⌘0 for the last screen.
                    Button(t(page.rawValue)) { model.open(page) }.keyboardShortcut(KeyEquivalent(Character(String((index + 3) % 10))))
                }
            }
            CommandMenu(t("Language")) {
                Picker(t("Interface language"), selection: $localization.language) {
                    ForEach(StudioLanguage.allCases) { language in
                        Text(verbatim: language.nativeName).tag(language)
                    }
                }
            }
            CommandGroup(after: .help) {
                Button(t("NX Port Studio documentation")) { model.openURL("https://github.com/RobiiAragon/NX-Port-Studio") }
                Button(t("nxnative documentation")) { model.openURL("https://github.com/seedds/nxnative") }
                Button(t("Mac guide")) { model.openURL("https://www.applegamingwiki.com/wiki/Nxnative_Switch_to_Mac_conversion") }
            }
        }
    }
}

/// The window's content; it hands the delegate a way to open the window again from the
/// menu bar after it was closed.
private struct StudioRoot: View {
    let model: StudioModel
    let delegate: StudioAppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        StudioView(model: model)
            .onAppear {
                delegate.openMainWindow = { openWindow(id: StudioAppDelegate.windowID) }
                delegate.windowDidOpen()
            }
    }
}

/// Studio's life outside its window. It owns the model, so the work that runs for as long
/// as Studio runs (the local discovery bridge, the Nextendo renewal, update checks, a
/// build) carries on with the window closed. Closing the window moves Studio from the Dock
/// to its menu bar icon; the icon's menu is the only way to quit, besides logging out or
/// shutting down.
@MainActor
final class StudioAppDelegate: NSObject, NSApplicationDelegate {
    static let windowID = "main"
    /// The delegate itself. `NSApp.delegate` is SwiftUI's adaptor, not this class.
    private(set) static weak var shared: StudioAppDelegate?
    let model = StudioModel()
    var openMainWindow: (() -> Void)?
    private var menuBar: StudioMenuBar?
    private var quitting = false
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        menuBar = StudioMenuBar(delegate: self)
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            nonisolated(unsafe) let window = note.object as? NSWindow
            MainActor.assumeIsolated { if let window { self?.windowWillClose(window) } }
        })
        let model = model
        Task {
            async let account: Void = model.reloadNextendoAccount()
            async let agent: Void = model.renewNextendoAgentIfUpdated()
            async let catalog: Void = model.loadNextendoCatalog()
            await model.initialize()
            await account
            await agent
            await catalog
        }
        model.localRelaySupervisor = Task { await model.keepLocalDiscoveryRelayRunning() }
        model.updateTask = Task { await model.checkForUpdatesPeriodically() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening Studio again (Finder, Launchpad, Spotlight) brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMainWindow() }
        return true
    }

    /// Only the menu bar's Quit, an update's relaunch, or the Mac logging out, restarting or
    /// shutting down end Studio. Any other request to quit (the Dock's Quit, an Apple
    /// event) closes the window instead.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if quitting || Self.systemIsEndingSession() { return .terminateNow }
        closeMainWindow()
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.runner.cancelImmediately()
        model.miiRunner.cancelImmediately()
        model.nextendoRenewalTask?.cancel()
        model.localRelaySupervisor?.cancel()
        model.updateTask?.cancel()
    }

    func quit() {
        quitting = true
        NSApp.terminate(nil)
    }

    // MARK: The window

    var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(Self.windowID) == true && $0.canBecomeMain }
    }

    func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        if let window = mainWindow {
            window.makeKeyAndOrderFront(nil)
        } else {
            openMainWindow?()
        }
        // The menu bar click lets Studio take the focus; a regular app takes it once the
        // policy change has gone through, on the next turn of the run loop.
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            self.mainWindow?.makeKeyAndOrderFront(nil)
        }
    }

    func closeMainWindow() {
        if let window = mainWindow { window.performClose(nil) } else { NSApp.setActivationPolicy(.accessory) }
    }

    func windowDidOpen() { NSApp.setActivationPolicy(.regular) }

    private func windowWillClose(_ window: NSWindow) {
        guard window.identifier?.rawValue.hasPrefix(Self.windowID) == true else { return }
        // Full screen ends with the window; the launcher follows.
        model.windowFullScreenChanged(false)
        NSApp.setActivationPolicy(.accessory)
    }

    /// A quit sent by loginwindow while the Mac logs out, restarts or shuts down.
    private static func systemIsEndingSession() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              let reason = event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue else { return false }
        return [kAELogOut, kAEReallyLogOut, kAEShowRestartDialog, kAEShowShutdownDialog, kAERestart, kAEShutDown]
            .map { OSType($0) }.contains(reason)
    }
}

/// Studio's icon in the menu bar: a click brings the window back, a right-click (or a
/// Control-click) shows its menu with Quit.
@MainActor
final class StudioMenuBar: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private weak var delegate: StudioAppDelegate?

    init(delegate: StudioAppDelegate) {
        self.delegate = delegate
        super.init()
        if let button = item.button {
            button.image = Self.glyph()
            button.setAccessibilityLabel("NX Port Studio")
            button.toolTip = "NX Port Studio"
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            let menu = NSMenu()
            let open = NSMenuItem(title: t("Open NX Port Studio"), action: #selector(openWindow), keyEquivalent: "")
            open.target = self
            menu.addItem(open)
            menu.addItem(.separator())
            let quit = NSMenuItem(title: t("Quit NX Port Studio"), action: #selector(quit), keyEquivalent: "")
            quit.target = self
            menu.addItem(quit)
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else {
            delegate?.showMainWindow()
        }
    }

    @objc private func openWindow() { delegate?.showMainWindow() }
    @objc private func quit() { delegate?.quit() }

    /// Studio's own mark, drawn as a template image so it follows the menu bar's colours: a
    /// cartridge outline with an arrow leaving it, as in the app's PortMark.
    static func glyph() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.set()
            let card = NSBezierPath(roundedRect: NSRect(x: 2.5, y: 2.5, width: 9, height: 13), xRadius: 2.2, yRadius: 2.2)
            card.lineWidth = 1.6
            card.stroke()
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(rect: NSRect(x: 8.5, y: 6.5, width: 9, height: 6)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            let arrow = NSBezierPath()
            arrow.move(to: NSPoint(x: 7, y: 9.5)); arrow.line(to: NSPoint(x: 16, y: 9.5))
            arrow.move(to: NSPoint(x: 12.8, y: 6.3)); arrow.line(to: NSPoint(x: 16, y: 9.5)); arrow.line(to: NSPoint(x: 12.8, y: 12.7))
            arrow.lineWidth = 1.8
            arrow.lineCapStyle = .round
            arrow.lineJoinStyle = .round
            arrow.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
