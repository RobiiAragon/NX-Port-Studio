import SwiftUI
import UniformTypeIdentifiers
import PortCore

enum StudioStyle {
    static let ground = Color(white: 0.045)
    static let surface = Color(white: 0.085)
    static let raised = Color(white: 0.14)
    static let muted = Color(white: 0.70)
    static let signal = Color(red: 0.94, green: 0.69, blue: 0.39)
}

/// Studio as a launcher. The Library is the home screen; every other part of Studio (New
/// port, Saved games, Devices, Firmware, Local play, Nextendo, Environment and Activity)
/// opens from its shortcuts as a screen over it, with the same top bar and key hints, and
/// Escape (or a controller's B button) goes back home. The keyboard and a controller drive
/// all of it (LauncherInput.swift, LauncherFocus.swift), in a window or full screen.
struct StudioView: View {
    @Bindable var model: StudioModel
    @State private var input: LauncherInput?
    private let workspace = NSWorkspace.shared.notificationCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LibraryTopBar(model: model)
            Group {
                if model.page == .library {
                    LibraryView(model: model)
                } else {
                    LauncherScreen(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            LibraryHintBar(model: model)
        }
        .padding(.horizontal, model.libraryFullScreen ? 64 : 40)
        .padding(.top, model.libraryFullScreen ? 40 : 30)
        .overlayPreferenceValue(LauncherTargetsKey.self) { anchors in
            LauncherFocusRing(anchors: anchors, focus: model.launcherFocus)
        }
        .background(LauncherBackdrop())
        .foregroundStyle(.white)
        .font(.system(size: 14))
        .buttonStyle(LauncherDefaultButtonStyle())
        .toggleStyle(.launcherCheckbox)
        .environment(model.launcherFocus)
        .animation(.easeOut(duration: 0.18), value: model.page)
        .onAppear {
            if input == nil { input = LauncherInput(model: model) }
            input?.start()
        }
        .onDisappear { input?.stop() }
        .onChange(of: model.page) { model.launcherFocus.reset() }
        .onChange(of: model.libraryScreen) { model.launcherFocus.reset() }
        .onChange(of: model.libraryFriendsSection) { model.launcherFocus.reset() }
        .onChange(of: model.destination) {
            Task {
                await model.checkEnvironment()
                if model.destination == .iOS { await model.refreshDevices() }
            }
        }
        .task { await model.reloadLibrary() }
        // The account and the friends arrive after the first friends refresh at launch; their
        // pictures load as soon as they do, not at the next minute's refresh.
        .onChange(of: model.nextendoAvatarPIDs) { Task { await model.loadNextendoAvatars() } }
        .task {
            while !Task.isCancelled {
                await model.refreshLibraryFriends()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .onReceive(workspace.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in model.refreshRunningLibraryPorts() }
        // A port that quits has just been played: the row puts it first.
        .onReceive(workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in Task { await model.reloadLibrary() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in model.windowFullScreenChanged(true) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in model.windowFullScreenChanged(false) }
        .onChange(of: model.repositoryPath) { Task { await model.reloadLibrary() } }
        .sheet(isPresented: $model.showingKeysSheet, onDismiss: { model.pastedKeys = "" }) { PasteKeysSheet(model: model) }
    }
}

/// Studio's own backdrop: the ground colour with a faint amber glow, drawn, not an image.
struct LauncherBackdrop: View {
    var body: some View {
        ZStack {
            StudioStyle.ground
            RadialGradient(colors: [StudioStyle.signal.opacity(0.10), .clear], center: .topTrailing, startRadius: 0, endRadius: 700)
            RadialGradient(colors: [Color(red: 0.35, green: 0.45, blue: 0.75).opacity(0.08), .clear], center: .bottomLeading, startRadius: 0, endRadius: 650)
        }
        .ignoresSafeArea()
    }
}

/// A Studio screen over the Library: a back button, the screen's name and what it is for,
/// its content, and a build's progress when one runs.
struct LauncherScreen: View {
    @Bindable var model: StudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if let failure = model.failure { errorNotice(failure) }
                        content
                    }
                    .padding(.vertical, 8).padding(.horizontal, 6)
                    .frame(maxWidth: 1180, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .onAppear {
                    model.launcherFocus.scrollTo = { id in
                        withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(id) }
                    }
                }
            }
            if model.isBusy || model.completedURL != nil { progressFooter.padding(.top, 12) }
        }
        .padding(.top, 22)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var content: some View {
        switch model.page {
        case .library: EmptyView()
        case .create: NewPortView(model: model)
        case .saves: SavedGamesView(model: model)
        case .devices: DevicesView(model: model)
        case .firmware: FirmwareView(model: model)
        case .nextendo: NextendoView(model: model)
        case .environment:
            EnvironmentView(model: model)
            LocalBridgePanel(model: model)
            StudioAboutPanel(model: model)
        case .log: ActivityView(model: model)
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Button { model.goHome() } label: {
                Label(t("Library"), systemImage: "chevron.left").font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(QuietButtonStyle())
            .help(t("Back to the Library"))
            Image(systemName: model.page.icon).font(.system(size: 22, weight: .light)).frame(width: 30)
                .foregroundStyle(StudioStyle.signal)
            VStack(alignment: .leading, spacing: 4) {
                Text(t(model.page.rawValue)).font(.system(size: model.libraryFullScreen ? 26 : 22, weight: .semibold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
            }
            Spacer()
            if model.isPreparing { ProgressView().controlSize(.small) }
            Label(t(model.status), systemImage: model.isBusy ? "circle.dotted" : "circle.fill")
                .font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                .labelStyle(.titleAndIcon)
        }
        .padding(.bottom, 20)
    }

    private var subtitle: String {
        switch model.page {
        case .library: t("Your installed Mac ports, ready to play.")
        case .create: t("From your game files to an Apple app.")
        case .saves: t("Import and export JKSV backups for your native ports.")
        case .devices: t("Sign and install on your paired iPhone or iPad.")
        case .firmware: t("System data and fonts from your own console.")
        case .nextendo: t("Your account and signed online service requirements.")
        case .environment: t("Everything the native build pipeline needs.")
        case .log: t("Live output from nxnative and Xcode.")
        }
    }

    private var progressFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.isBusy ? (model.stageName.isEmpty ? t(model.status) : model.stageName) : t(model.status)).fontWeight(.medium)
                    Text(model.isBusy ? model.stepName : model.completedURL?.lastPathComponent ?? "").font(.system(size: 12)).foregroundStyle(StudioStyle.muted).lineLimit(1)
                }
                Spacer()
                if model.stageTotal > 0 { Text("\(model.stageIndex) / \(model.stageTotal)").monospacedDigit().foregroundStyle(StudioStyle.muted) }
                if model.isBusy { Button(t("Cancel")) { model.cancel() }.buttonStyle(QuietButtonStyle()) }
                else {
                    if model.projectURL != nil { Button(t("Install on device")) { model.open(.devices); Task { await model.refreshDevices() } }.buttonStyle(PrimaryButtonStyle()) }
                    Button(t("Show in Finder")) { model.revealOutput() }.buttonStyle(QuietButtonStyle())
                }
            }
            if let progress = model.progress { ProgressView(value: progress).tint(StudioStyle.signal) }
            else if model.isBusy { ProgressView().progressViewStyle(.linear).tint(StudioStyle.signal) }
        }.padding(20).background(StudioStyle.surface)
    }
    private func errorNotice(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(StudioStyle.signal)
            Text(message).font(.system(size: 13)).textSelection(.enabled)
            Spacer()
            Button { model.failure = nil } label: { Image(systemName: "xmark") }.buttonStyle(.launcherPlain).accessibilityLabel(t("Dismiss error"))
        }.padding(14).background(StudioStyle.raised, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// The local discovery bridge, which runs whenever Studio does (no switch): a line with its
/// state, and the error while it cannot start.
struct LocalBridgePanel: View {
    @Bindable var model: StudioModel

    var body: some View {
        StudioPanel {
            VStack(alignment: .leading, spacing: 8) {
                Label(t(state), systemImage: model.localRelaySnapshot.isRunning ? "antenna.radiowaves.left.and.right" : "exclamationmark.triangle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(model.localRelayError == nil ? Color.white : StudioStyle.signal)
                if let error = model.localRelayError {
                    Text(error).font(.system(size: 12)).foregroundStyle(StudioStyle.signal).fixedSize(horizontal: false, vertical: true)
                }
                Text(t("While Studio runs, a Switch on this network finds rooms hosted by an iPhone or iPad (LAN discovery on UDP 30000, LDN on UDP 11452). Only discovery is relayed; gameplay connects the devices directly."))
                    .font(.system(size: 12)).foregroundStyle(StudioStyle.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var state: String {
        if model.localRelaySnapshot.isRunning {
            return model.localRelaySnapshot.queriesReceived == 0 ? "Local discovery bridge active · waiting for searches" : "Local discovery bridge active · discovery traffic received"
        }
        return model.localRelayError == nil ? "Starting the local discovery bridge…" : "The local discovery bridge is not running"
    }
}

/// Studio itself, at the end of Environment: updates, the interface language, where the
/// source is, and how the Library opens ports.
struct StudioAboutPanel: View {
    @Bindable var model: StudioModel
    @Bindable private var localization = StudioLocalization.shared

    var body: some View {
        StudioPanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    PortMark().frame(width: 30, height: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "NX Port Studio").font(.system(size: 16, weight: .semibold))
                        Text(t("Your games. Apple hardware.")).font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                    }
                    Spacer()
                    Picker(t("Interface language"), selection: $localization.language) {
                        ForEach(StudioLanguage.allCases) { language in
                            Text(verbatim: language.nativeName).tag(language)
                        }
                    }
                    .frame(maxWidth: 220)
                    .accessibilityLabel(t("Interface language"))
                    .launcherPicker($localization.language, StudioLanguage.allCases)
                }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Label(model.updateDescription, systemImage: updateIcon).font(.system(size: 12))
                        .foregroundStyle(updateFailed ? StudioStyle.signal : StudioStyle.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(t("Check for updates")) { Task { await model.checkForUpdates() } }
                        .buttonStyle(QuietButtonStyle())
                        .disabled(!canCheck)
                }
                Text(t("Each port runs by itself, with its own Nextendo sign-in and online routes. Studio only opens it, as Finder or the Dock would. Hold Option while you click Play to open the settings window of a port built before Studio could ask for it."))
                    .font(.system(size: 12)).foregroundStyle(StudioStyle.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    Button { model.openURL("https://github.com/RobiiAragon/NX-Port-Studio") } label: {
                        Label(t("Source on GitHub"), systemImage: "arrow.up.right").font(.system(size: 12))
                    }.buttonStyle(.launcherPlain).foregroundStyle(StudioStyle.muted)
                    Button(t("Based on nxnative")) { model.openURL("https://github.com/seedds/nxnative") }
                        .font(.system(size: 12)).buttonStyle(.launcherPlain).foregroundStyle(StudioStyle.muted)
                }
            }
        }
    }

    private var updateFailed: Bool { if case .failed = model.updateState { true } else { false } }
    private var canCheck: Bool {
        switch model.updateState {
        case .checking, .downloading, .installing, .unavailable: false
        default: true
        }
    }
    private var updateIcon: String {
        switch model.updateState {
        case .upToDate: "checkmark.circle"
        case .failed, .unavailable: "exclamationmark.circle"
        default: "arrow.down.circle"
        }
    }
}

struct StudioPanel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { content.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 16)) }
}
struct PortMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).stroke(.white, lineWidth: 2).frame(width: 21, height: 27).offset(x: -3)
            Image(systemName: "arrow.right").font(.system(size: 20, weight: .bold)).padding(3).background(StudioStyle.ground).offset(x: 7, y: 2)
        }.accessibilityHidden(true)
    }
}
struct PortRoute: View {
    let destination: BuildDestination
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "sdcard").font(.system(size: 30, weight: .light))
            Rectangle().fill(StudioStyle.signal).frame(height: 1)
            Image(systemName: "arrow.right").foregroundStyle(StudioStyle.signal)
            Image(systemName: destination == .macOS ? "desktopcomputer" : "ipad.and.iphone").font(.system(size: 30, weight: .light))
        }.frame(height: 60).foregroundStyle(.white.opacity(0.8)).accessibilityLabel(t("Game files to Apple app"))
    }
}
