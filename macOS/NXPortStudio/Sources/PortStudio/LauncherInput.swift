import AppKit
import GameController
import SwiftUI

/// Where a key or a controller button goes: the Library's home and friends screens keep
/// their own rows and sections (`handleLibraryKey`); every other screen moves the launcher
/// focus (`LauncherFocus`). The keyboard and a controller send the same `LibraryKey`s.
extension StudioModel {
    /// One key or button press. Returns false for one this screen does not use, so the key
    /// goes on to the control that has the keyboard.
    @discardableResult
    func handleLauncherKey(_ key: LibraryKey) -> Bool {
        if page != .library {
            switch key {
            case .back: goHome()
            case .fullScreen: setLibraryFullScreen(!libraryFullScreen)
            case .left: return launcherFocus.move(.left)
            case .right: return launcherFocus.move(.right)
            case .up: return launcherFocus.move(.up)
            case .down: return launcherFocus.move(.down)
            case .activate: return launcherFocus.activate()
            case .alternate, .friends: return false
            }
            return true
        }
        if libraryScreen == .friends {
            // The sections take ↑ and ↓; → walks into the section's buttons and fields.
            switch key {
            case .right where launcherFocus.hasFocus || !launcherFocus.targets.isEmpty:
                return launcherFocus.move(.right)
            case .left where launcherFocus.hasFocus:
                if !launcherFocus.move(.left) { launcherFocus.reset() }
                return true
            case .up where launcherFocus.hasFocus, .down where launcherFocus.hasFocus:
                return launcherFocus.move(key == .up ? .up : .down)
            case .activate where launcherFocus.hasFocus:
                return launcherFocus.activate()
            case .back where launcherFocus.hasFocus:
                launcherFocus.reset()
                return true
            default: break
            }
        }
        return handleLibraryKey(key)
    }

    /// Back to the Library's home screen from any screen.
    func goHome() {
        launcherFocus.reset()
        libraryScreen = .home
        page = .library
    }

    /// Opens a Studio screen over the Library. The launcher stays in full screen.
    func open(_ page: StudioPage) {
        launcherFocus.reset()
        libraryScreen = .home
        self.page = page
    }
}

/// Reads the keyboard and game controllers for the launcher while Studio is in front.
/// Keys come through a local event monitor, so they work whatever control has the
/// keyboard; while a text field is editing, only Escape is taken. Controllers come through
/// the GameController framework, which delivers nothing while another app (a port) is in
/// front, so a game's controller never moves Studio's focus behind it.
@MainActor
final class LauncherInput {
    private weak var model: StudioModel?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var repeatTask: Task<Void, Never>?
    private var heldDirection: LibraryKey?

    init(model: StudioModel) { self.model = model }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            let isClick = event.type == .leftMouseDown
            nonisolated(unsafe) let pressed = event
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return false }
                if isClick {
                    // A click puts the keyboard and mouse in charge again: the ring goes.
                    self.model?.launcherFocus.reset()
                    return false
                }
                return self.handle(pressed)
            }
            return handled ? nil : event
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            nonisolated(unsafe) let controller = note.object as? GCController
            MainActor.assumeIsolated {
                if let controller { self?.attach(controller) }
                self?.refreshControllers()
            }
        })
        observers.append(center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshControllers() }
        })
        GCController.controllers().forEach(attach)
        refreshControllers()
        GCController.startWirelessControllerDiscovery {}
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        GCController.stopWirelessControllerDiscovery()
    }

    // MARK: Keyboard

    private func handle(_ event: NSEvent) -> Bool {
        guard let model, let window = event.window, window.isMainWindow || window.isKeyWindow,
              window.attachedSheet == nil, window.sheetParent == nil, !(window is NSPanel) else { return false }
        let commandKeys = event.modifierFlags.intersection([.command, .control])
        guard commandKeys.isEmpty else { return false }
        let editing = (window.firstResponder as? NSTextView) != nil
        let key: LibraryKey?
        switch event.keyCode {
        case 123: key = .left
        case 124: key = .right
        case 125: key = .down
        case 126: key = .up
        case 36, 76: key = event.modifierFlags.contains(.option) ? .alternate : .activate
        case 53: key = .back
        default:
            let letter = event.charactersIgnoringModifiers?.lowercased()
            key = letter == "f" && event.modifierFlags.intersection([.option, .shift]).isEmpty
                && model.page == .library && model.libraryScreen == .home ? .fullScreen : nil
        }
        guard let key else { return false }
        if editing {
            // Escape ends the editing first; a second one goes back.
            guard key == .back else { return false }
            window.makeFirstResponder(nil)
            return true
        }
        // Return goes to the launcher only when it has a focus, so a screen's own
        // default button or a field's submit still answer it.
        if model.page != .library, key == .activate || key == .alternate, !model.launcherFocus.hasFocus { return false }
        model.usingController = false
        return model.handleLauncherKey(key)
    }

    // MARK: Controllers

    private func refreshControllers() {
        let pads = GCController.controllers().compactMap(\.extendedGamepad)
        model?.controllerConnected = !pads.isEmpty
        if let pad = pads.first {
            model?.controllerGlyphs = ControllerGlyphs(
                activate: pad.buttonA.sfSymbolsName ?? "a.circle", back: pad.buttonB.sfSymbolsName ?? "b.circle",
                alternate: pad.buttonX.sfSymbolsName ?? "x.circle", friends: pad.buttonY.sfSymbolsName ?? "y.circle",
                menu: pad.buttonMenu.sfSymbolsName ?? "line.3.horizontal.circle")
        }
    }

    private func attach(_ controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        func press(_ key: LibraryKey) -> GCControllerButtonValueChangedHandler {
            { [weak self] _, _, pressed in
                guard pressed else { return }
                MainActor.assumeIsolated { self?.send(key) }
            }
        }
        pad.buttonA.pressedChangedHandler = press(.activate)
        pad.buttonB.pressedChangedHandler = press(.back)
        pad.buttonX.pressedChangedHandler = press(.alternate)
        pad.buttonY.pressedChangedHandler = press(.friends)
        pad.buttonMenu.pressedChangedHandler = press(.fullScreen)
        let direction: GCControllerDirectionPadValueChangedHandler = { [weak self] _, x, y in
            MainActor.assumeIsolated { self?.steer(x: x, y: y) }
        }
        pad.dpad.valueChangedHandler = direction
        pad.leftThumbstick.valueChangedHandler = direction
    }

    private func send(_ key: LibraryKey) {
        guard let model, NSApp.isActive, NSApp.modalWindow == nil,
              (NSApp.keyWindow ?? NSApp.mainWindow)?.attachedSheet == nil else { return }
        model.usingController = true
        if key == .back, let window = NSApp.keyWindow, window.firstResponder is NSTextView {
            window.makeFirstResponder(nil)
            return
        }
        model.handleLauncherKey(key)
    }

    /// A held direction moves once, then repeats after a pause, as on a console menu.
    private func steer(x: Float, y: Float) {
        let threshold: Float = 0.5
        let key: LibraryKey? = abs(x) > abs(y)
            ? (x > threshold ? .right : x < -threshold ? .left : nil)
            : (y > threshold ? .up : y < -threshold ? .down : nil)
        guard key != heldDirection else { return }
        heldDirection = key
        repeatTask?.cancel()
        guard let key else { return }
        send(key)
        repeatTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(420))
            while !Task.isCancelled {
                self?.send(key)
                try? await Task.sleep(for: .milliseconds(130))
            }
        }
    }
}

/// The face buttons' symbols for the hint bar, as the connected controller names them.
struct ControllerGlyphs: Equatable {
    var activate = "a.circle"
    var back = "b.circle"
    var alternate = "x.circle"
    var friends = "y.circle"
    var menu = "line.3.horizontal.circle"
}
