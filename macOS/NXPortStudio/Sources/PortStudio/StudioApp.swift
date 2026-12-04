import SwiftUI
import AppKit

@main
struct StudioApp: App {
    @State private var model = StudioModel()
    @State private var localization = StudioLocalization.shared
    var body: some Scene {
        Window("NX Port Studio", id: "main") {
            StudioView(model: model)
                .environment(\.locale, localization.locale)
                .preferredColorScheme(.dark)
                .frame(minWidth: 900, minHeight: 660)
                .task {
                    async let account: Void = model.reloadNextendoAccount()
                    async let agent: Void = model.renewNextendoAgentIfUpdated()
                    await model.initialize()
                    await account
                    await agent
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.runner.cancelImmediately()
                    model.miiRunner.cancelImmediately()
                    model.nextendoRenewalTask?.cancel()
                }
        }
        .defaultSize(width: 1160, height: 810)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) { }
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
