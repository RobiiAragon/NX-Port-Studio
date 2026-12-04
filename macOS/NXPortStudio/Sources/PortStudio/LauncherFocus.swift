import AppKit
import SwiftUI

/// The launcher's own focus, for the screens that open from the Library (New port, Saved
/// games, Nextendo, …) and the friends screen's content. macOS lets the keyboard reach
/// buttons only when Keyboard navigation is on in System Settings, and a controller sends
/// no keys at all, so Studio keeps a focus of its own: every launcher button, switch, field
/// and picker reports its frame, the arrow keys or a controller's directional input move to
/// the nearest one in that direction, and Return or the controller's A button activates it.
/// The focused control wears the same amber ring as a focused game tile.
@MainActor @Observable
final class LauncherFocus {
    struct Target: Equatable {
        let id: UUID
        let frame: CGRect
        let enabled: Bool
        let adjustable: Bool
    }

    enum Direction { case left, right, up, down }

    /// The focused control; nil until an arrow key or a controller asks for one.
    private(set) var focusedID: UUID?
    /// The controls on screen, in the launcher's coordinates. Kept out of observation:
    /// the ring reads them while it draws, and they change with every scroll.
    @ObservationIgnored var targets: [Target] = []
    @ObservationIgnored var actions: [UUID: @MainActor () -> Void] = [:]
    @ObservationIgnored var adjusters: [UUID: @MainActor (Int) -> Void] = [:]
    /// Brings a control into view inside the screen's scroll view.
    @ObservationIgnored var scrollTo: (@MainActor (UUID) -> Void)?

    var hasFocus: Bool { focusedID.map { id in targets.contains { $0.id == id } } ?? false }
    var focused: Target? { focusedID.flatMap { id in targets.first { $0.id == id } } }

    func reset() { focusedID = nil }

    func focus(_ id: UUID?) {
        focusedID = id
        if let id { scrollTo?(id) }
    }

    /// Moves to the nearest enabled control in `direction`. A focused picker takes left and
    /// right as a change of value. Returns false when nothing lies that way.
    @discardableResult
    func move(_ direction: Direction) -> Bool {
        if let current = focused, current.adjustable, direction == .left || direction == .right,
           let adjust = adjusters[current.id] {
            adjust(direction == .left ? -1 : 1)
            return true
        }
        guard let next = Self.nearest(from: focused?.frame, direction, in: targets.filter { $0.enabled && $0.id != focusedID }) else {
            return false
        }
        focus(next.id)
        return true
    }

    /// Return or A on the focused control: it presses a button, flips a switch, starts
    /// editing a field or steps a picker on.
    @discardableResult
    func activate() -> Bool {
        guard let current = focused, current.enabled else { return false }
        if let action = actions[current.id] { action(); return true }
        if let adjust = adjusters[current.id] { adjust(1); return true }
        return false
    }

    /// The candidate a direction reaches from `origin`: the one whose near edge is closest
    /// along the direction, with distance across it counting double, so the focus keeps to
    /// its row or column. With nothing focused yet, the first control in reading order.
    nonisolated static func nearest(from origin: CGRect?, _ direction: Direction, in candidates: [Target]) -> Target? {
        guard let origin else {
            return candidates.min { a, b in
                abs(a.frame.minY - b.frame.minY) > 4 ? a.frame.minY < b.frame.minY : a.frame.minX < b.frame.minX
            }
        }
        func gap(_ low: CGFloat, _ high: CGFloat, _ otherLow: CGFloat, _ otherHigh: CGFloat) -> CGFloat {
            max(0, max(otherLow - high, low - otherHigh))
        }
        let scored: [(Target, CGFloat)] = candidates.compactMap { target in
            let frame = target.frame
            let along: CGFloat, across: CGFloat
            switch direction {
            case .down:
                guard frame.midY > origin.midY + 1, frame.minY >= origin.midY else { return nil }
                along = max(0, frame.minY - origin.maxY)
                across = gap(origin.minX, origin.maxX, frame.minX, frame.maxX)
            case .up:
                guard frame.midY < origin.midY - 1, frame.maxY <= origin.midY else { return nil }
                along = max(0, origin.minY - frame.maxY)
                across = gap(origin.minX, origin.maxX, frame.minX, frame.maxX)
            case .right:
                guard frame.midX > origin.midX + 1, frame.minX >= origin.midX else { return nil }
                along = max(0, frame.minX - origin.maxX)
                across = gap(origin.minY, origin.maxY, frame.minY, frame.maxY)
            case .left:
                guard frame.midX < origin.midX - 1, frame.maxX <= origin.midX else { return nil }
                along = max(0, origin.minX - frame.maxX)
                across = gap(origin.minY, origin.maxY, frame.minY, frame.maxY)
            }
            return (target, along + across * 2)
        }
        return scored.min { $0.1 < $1.1 }?.0
    }
}

// MARK: Registering controls

struct LauncherTargetAnchor {
    let id: UUID
    let anchor: Anchor<CGRect>
    let enabled: Bool
    let adjustable: Bool
    let action: (@MainActor () -> Void)?
    let adjust: (@MainActor (Int) -> Void)?
}

struct LauncherTargetsKey: PreferenceKey {
    static let defaultValue: [LauncherTargetAnchor] = []
    static func reduce(value: inout [LauncherTargetAnchor], nextValue: () -> [LauncherTargetAnchor]) {
        value.append(contentsOf: nextValue())
    }
}

private struct LauncherTargetModifier: ViewModifier {
    let action: (@MainActor () -> Void)?
    let adjust: (@MainActor (Int) -> Void)?
    @State private var id = UUID()
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .id(id)
            .anchorPreference(key: LauncherTargetsKey.self, value: .bounds) { anchor in
                [LauncherTargetAnchor(id: id, anchor: anchor, enabled: isEnabled, adjustable: adjust != nil, action: action, adjust: adjust)]
            }
    }
}

/// A text field the launcher focus can reach: activating it starts editing, and moving the
/// focus elsewhere ends it.
private struct LauncherFieldModifier: ViewModifier {
    @FocusState private var editing: Bool
    @State private var id = UUID()
    @Environment(\.isEnabled) private var isEnabled
    @Environment(LauncherFocus.self) private var launcher: LauncherFocus?

    func body(content: Content) -> some View {
        content
            .focused($editing)
            .id(id)
            .anchorPreference(key: LauncherTargetsKey.self, value: .bounds) { anchor in
                [LauncherTargetAnchor(id: id, anchor: anchor, enabled: isEnabled, adjustable: false, action: { editing = true }, adjust: nil)]
            }
            .onChange(of: launcher?.focusedID) { _, focused in
                if focused != id && editing { editing = false }
            }
            .onChange(of: editing) { _, now in
                if now, launcher?.focusedID != nil, launcher?.focusedID != id { launcher?.focus(id) }
            }
    }
}

extension View {
    /// Reports this view to the launcher focus; `action` runs when it is activated.
    func launcherTarget(_ action: @escaping @MainActor () -> Void) -> some View {
        modifier(LauncherTargetModifier(action: action, adjust: nil))
    }

    /// A text field the launcher focus can reach.
    func launcherField() -> some View { modifier(LauncherFieldModifier()) }

    /// A picker the launcher focus can reach: left and right (or activation) step through
    /// `values`, as a console's settings rows do.
    func launcherPicker<Value: Hashable>(_ selection: Binding<Value>, _ values: [Value]) -> some View {
        modifier(LauncherTargetModifier(action: nil, adjust: { step in
            guard !values.isEmpty else { return }
            let index = values.firstIndex(of: selection.wrappedValue) ?? 0
            selection.wrappedValue = values[(index + step + values.count) % values.count]
        }))
    }
}

/// Draws the ring around the focused control and hands the controls' frames to the focus.
struct LauncherFocusRing: View {
    let anchors: [LauncherTargetAnchor]
    let focus: LauncherFocus

    var body: some View {
        GeometryReader { proxy in
            let resolved = anchors.map { ($0, proxy[$0.anchor]) }
            let _ = publish(resolved)
            if let id = focus.focusedID, let frame = resolved.first(where: { $0.0.id == id })?.1 {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(StudioStyle.signal, lineWidth: 3)
                    .frame(width: frame.width + 10, height: frame.height + 10)
                    .position(x: frame.midX, y: frame.midY)
                    .shadow(color: StudioStyle.signal.opacity(0.35), radius: 8)
                    .animation(.easeOut(duration: 0.12), value: frame)
                    .allowsHitTesting(false)
            }
        }
        .allowsHitTesting(false)
    }

    private func publish(_ resolved: [(LauncherTargetAnchor, CGRect)]) {
        focus.targets = resolved.map { LauncherFocus.Target(id: $0.0.id, frame: $0.1, enabled: $0.0.enabled, adjustable: $0.0.adjust != nil) }
        focus.actions = Dictionary(resolved.compactMap { item in item.0.action.map { (item.0.id, $0) } }, uniquingKeysWith: { a, _ in a })
        focus.adjusters = Dictionary(resolved.compactMap { item in item.0.adjust.map { (item.0.id, $0) } }, uniquingKeysWith: { a, _ in a })
    }
}

// MARK: Launcher controls

/// Studio's buttons. Each is a real button (click, keyboard shortcut, accessibility) that
/// the launcher focus can also reach.
struct PrimaryButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(Look()).launcherTarget { configuration.trigger() }
    }

    private struct Look: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.padding(.horizontal, 14).frame(minHeight: 36).foregroundStyle(isEnabled ? .black : .white.opacity(0.6))
                .background(isEnabled ? Color(white: configuration.isPressed ? 0.75 : 0.95) : Color(white: 0.22), in: Capsule())
                .contentShape(Capsule())
        }
    }
}

struct QuietButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(Look()).launcherTarget { configuration.trigger() }
    }

    struct Look: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.padding(.horizontal, 12).frame(minHeight: 32)
                .foregroundStyle(!isEnabled ? StudioStyle.muted : configuration.role == .destructive ? Color(red: 1, green: 0.45, blue: 0.4) : .white)
                .background(Color(white: configuration.isPressed ? 0.23 : 0.17), in: Capsule())
                .contentShape(Capsule())
        }
    }
}

/// A button drawn by its own label (rows, links, cards), reachable by the launcher focus.
struct LauncherPlainButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(.plain).launcherTarget { configuration.trigger() }
    }
}

extension PrimitiveButtonStyle where Self == LauncherPlainButtonStyle {
    static var launcherPlain: LauncherPlainButtonStyle { LauncherPlainButtonStyle() }
}

/// Buttons that name no style of their own look like Studio's quiet buttons on a screen.
struct LauncherDefaultButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(QuietButtonStyle.Look()).launcherTarget { configuration.trigger() }
    }
}

/// Switches and check boxes the launcher focus can reach; activating one flips it.
struct LauncherToggleStyle: ToggleStyle {
    enum Kind { case switchKind, checkbox }
    let kind: Kind

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        switch kind {
        case .switchKind: Toggle(configuration).toggleStyle(.switch).launcherTarget { configuration.isOn.toggle() }
        case .checkbox: Toggle(configuration).toggleStyle(.checkbox).launcherTarget { configuration.isOn.toggle() }
        }
    }
}

extension ToggleStyle where Self == LauncherToggleStyle {
    static var launcherSwitch: LauncherToggleStyle { LauncherToggleStyle(kind: .switchKind) }
    static var launcherCheckbox: LauncherToggleStyle { LauncherToggleStyle(kind: .checkbox) }
}
