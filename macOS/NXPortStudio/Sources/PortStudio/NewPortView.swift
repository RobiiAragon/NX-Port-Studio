import SwiftUI
import PortCore

/// New port: game files, keys and destination on the left, the port's summary on the right.
struct NewPortView: View {
    @Bindable var model: StudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !model.missingRequirements.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "wrench.and.screwdriver").foregroundStyle(StudioStyle.signal)
                    Text(t("Some build tools need preparation.")).font(.system(size: 13))
                    Spacer()
                    Button(t("Review environment")) { model.open(.environment) }.buttonStyle(QuietButtonStyle())
                }.padding(14).background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 12))
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 18) { inputs; summary.frame(width: 240) }
                VStack(alignment: .leading, spacing: 18) { inputs; summary }
            }
            HStack(alignment: .center, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(t(model.destination == .macOS ? "A Mac app, installed in Applications." : "A signed IPA, ready for your selected device."))
                        .fontWeight(.medium)
                    Text(t(model.destination == .macOS ? "Self-contained .app with audio and controller support." : "iOS / iPadOS 26 · A17 Pro or M-series hardware.")).font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                }
                Spacer()
                Button { model.build() } label: {
                    Label(t(model.destination == .iOS ? "Create signed port" : "Create port"), systemImage: "arrow.right")
                        .fontWeight(.semibold).padding(.horizontal, 18).frame(height: 38)
                }.buttonStyle(PrimaryButtonStyle()).disabled(!model.canBuild).keyboardShortcut(.return, modifiers: .command)
                    .help(t("Choose game files and prod.keys first. Command-Return starts the build."))
            }.padding(.top, 3)
        }
    }

    private var inputs: some View {
        VStack(alignment: .leading, spacing: 18) {
            StudioPanel {
                VStack(alignment: .leading, spacing: 16) {
                    sectionTitle("Game files", icon: "folder")
                    Button { model.chooseGame() } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(t(model.gamePath.isEmpty ? "Choose a game folder" : "Change game folder")).fontWeight(.medium)
                                Spacer(); Image(systemName: "folder.badge.plus")
                            }
                            Text(model.gamePath.isEmpty ? t("NSP, XCI, NSZ, XCZ or ZIP/7z · Base game, updates and DLC together") : (model.gamePath as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 12)).foregroundStyle(StudioStyle.muted).lineLimit(2).truncationMode(.middle)
                        }.padding(16).frame(maxWidth: .infinity, minHeight: 85, alignment: .leading)
                            .background(StudioStyle.raised, in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.launcherPlain).disabled(model.isBusy)
                        .dropDestination(for: URL.self) { urls, _ in
                            guard !model.isBusy, let first = urls.first else { return false }
                            model.setGame(first); return true
                        }
                    if !model.gameFiles.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(model.gameFiles.prefix(3), id: \.path) { file in
                                HStack(spacing: 8) {
                                    Image(systemName: "doc.zipper").foregroundStyle(StudioStyle.muted)
                                    Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                }.font(.system(size: 12))
                            }
                            if model.gameFiles.count > 3 { Text("+ \(model.gameFiles.count - 3) " + t("more files")).font(.system(size: 12)).foregroundStyle(StudioStyle.muted) }
                        }
                    }
                    Divider().overlay(.white.opacity(0.02))
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("prod.keys").fontWeight(.medium)
                            Text(t(model.keysPath.isEmpty ? "Import the keys from your console." : "Keys selected · kept on this Mac")).font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                        }
                        Spacer()
                        Button(t("Paste")) { model.showingKeysSheet = true }.buttonStyle(QuietButtonStyle())
                        Button(t(model.keysPath.isEmpty ? "Import" : "Change")) { model.chooseKeys() }.buttonStyle(QuietButtonStyle())
                    }.disabled(model.isBusy)
                }
            }
            StudioPanel {
                VStack(alignment: .leading, spacing: 16) {
                    sectionTitle("Destination", icon: "arrow.up.forward.app")
                    HStack(spacing: 10) {
                        destinationButton(.macOS, title: "Mac", icon: "desktopcomputer", detail: ".app")
                        destinationButton(.iOS, title: "iPhone / iPad", icon: "ipad.and.iphone", detail: ".ipa")
                    }.disabled(model.isBusy)
                    if model.destination == .iOS {
                        iosSigningOptions
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text(t("Port name")).font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                        TextField(t("Use the game folder name"), text: $model.appName).textFieldStyle(.plain).padding(10).background(StudioStyle.raised, in: RoundedRectangle(cornerRadius: 7)).disabled(model.isBusy)
                            .launcherField()
                    }
                    HStack {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(t("Game language")).font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                            Picker(t("Game language"), selection: $model.language) {
                                Text("Español").tag("es"); Text("Español latinoamericano").tag("es-419")
                                Text("English").tag("en-US"); Text("日本語").tag("ja")
                                Text("Français").tag("fr"); Text("Deutsch").tag("de")
                                Text("Italiano").tag("it"); Text("Português").tag("pt")
                            }.labelsHidden().frame(maxWidth: 220).disabled(model.isBusy)
                                .launcherPicker($model.language, ["es", "es-419", "en-US", "ja", "fr", "de", "it", "pt"])
                        }
                        Spacer()
                        Toggle(t("Show FPS"), isOn: $model.showFPS).toggleStyle(.launcherCheckbox).disabled(model.isBusy)
                    }
                }
            }
        }.frame(minWidth: 370, maxWidth: .infinity)
    }

    private var iosSigningOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(t("Every iOS port is signed with Xcode."), systemImage: "checkmark.seal")
                .font(.system(size: 12, weight: .medium))
            TextField(t("Apple Developer Team ID"), text: $model.teamID)
                .textFieldStyle(.plain).font(.system(size: 12, design: .monospaced))
                .padding(10).background(StudioStyle.raised, in: RoundedRectangle(cornerRadius: 7))
                .disabled(model.isBusy)
                .launcherField()
            HStack {
                Picker(t("Signing device"), selection: $model.selectedDeviceID) {
                    Text(t("Select a paired device")).tag("")
                    ForEach(model.devices) { device in
                        Text(device.name + (device.canInstall ? "" : " · " + t("Not ready"))).tag(device.id)
                    }
                }.disabled(model.isBusy)
                    .launcherPicker($model.selectedDeviceID, [""] + model.devices.map(\.id))
                Button(t("Refresh")) { Task { await model.refreshDevices() } }
                    .disabled(model.isBusy || model.isDiscoveringDevices)
            }
            Toggle(t("Install when finished"), isOn: $model.installMode)
                .toggleStyle(.launcherSwitch).disabled(model.isBusy)
            Text(t("The IPA includes its signature and provisioning profile. Your Apple account's expiration and device limits still apply."))
                .font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
            if !model.signingReady {
                Text(t("Enter your Team ID and connect a paired device with Developer Mode before building."))
                    .font(.system(size: 12)).foregroundStyle(StudioStyle.signal)
                Button(t("Signing settings")) { model.open(.devices) }
                    .buttonStyle(.launcherPlain).font(.system(size: 12, weight: .medium))
            }
        }
    }

    private var summary: some View {
        StudioPanel {
            VStack(alignment: .leading, spacing: 20) {
                Text(t("Your port")).font(.system(size: 16, weight: .semibold))
                PortRoute(destination: model.destination)
                VStack(alignment: .leading, spacing: 7) {
                    Text(model.gamePath.isEmpty ? t("No game selected") : model.appName.isEmpty ? URL(fileURLWithPath: model.gamePath).lastPathComponent : model.appName).font(.system(size: 17, weight: .medium)).lineLimit(3)
                    Text(model.destination == .macOS ? "macOS · Apple silicon" : "iOS / iPadOS · ARM64").font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                }
                VStack(spacing: 12) {
                    if let firmware = model.selectedFirmware {
                        summaryRow("Firmware", value: firmware.catalog.firmwareVersion)
                    }
                    summaryRow("Files", value: "\(model.gameFiles.count)")
                    summaryRow("Source size", value: ByteCountFormatter.string(fromByteCount: model.inputBytes, countStyle: .file))
                    summaryRow("Free space estimate", value: model.gameFiles.isEmpty ? "—" : model.approximateSpace)
                }
                if model.containsGameArchives {
                    Text(t("Archive size is compressed. Expanded space is checked during import."))
                        .font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(t(model.destination == .macOS ? "Install in" : "Save to")).font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
                    Text(((model.destination == .macOS ? model.applicationsURL.path : model.outputFolder) as NSString).abbreviatingWithTildeInPath).font(.system(size: 12)).lineLimit(3).truncationMode(.middle).textSelection(.enabled)
                    if model.destination == .macOS {
                        Text(t("The port is installed in Applications. Temporary build files are removed automatically."))
                            .font(.system(size: 12)).foregroundStyle(StudioStyle.muted).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Button(t("Change folder")) { model.chooseOutput() }.buttonStyle(.launcherPlain).font(.system(size: 12, weight: .medium)).disabled(model.isBusy)
                    }
                }
                Text(t("Compatibility depends on the game and its version. The first build can take 30–60 minutes.")).font(.system(size: 12)).foregroundStyle(StudioStyle.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func destinationButton(_ destination: BuildDestination, title: String, icon: String, detail: String) -> some View {
        Button { model.destination = destination; model.completedURL = nil } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 22))
                VStack(alignment: .leading, spacing: 3) { Text(title).fontWeight(.medium); Text(detail).font(.system(size: 11)).foregroundStyle(StudioStyle.muted) }
                Spacer(minLength: 0)
                Image(systemName: model.destination == destination ? "checkmark.circle.fill" : "circle").font(.system(size: 15))
            }.padding(12).background(model.destination == destination ? Color(white: 0.19) : StudioStyle.raised, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.launcherPlain).accessibilityLabel(title).accessibilityAddTraits(model.destination == destination ? .isSelected : [])
    }
    private func summaryRow(_ key: String, value: String) -> some View { HStack { Text(t(key)).foregroundStyle(StudioStyle.muted); Spacer(); Text(value).monospacedDigit() }.font(.system(size: 12)) }
    private func sectionTitle(_ title: String, icon: String) -> some View { Label(t(title), systemImage: icon).font(.system(size: 16, weight: .medium)) }
}

/// prod.keys pasted as text, kept on this Mac.
struct PasteKeysSheet: View {
    @Bindable var model: StudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(t("Paste prod.keys")).font(.system(size: 22, weight: .semibold))
            Text(t("Stored privately on this Mac. Key contents are never included in logs or sent to GitHub.")).foregroundStyle(StudioStyle.muted)
            TextEditor(text: $model.pastedKeys).font(.system(size: 12, design: .monospaced)).privacySensitive().frame(height: 220).scrollContentBackground(.hidden).padding(10).background(StudioStyle.raised, in: RoundedRectangle(cornerRadius: 8))
            HStack { Spacer(); Button(t("Cancel")) { model.pastedKeys = ""; model.showingKeysSheet = false }; Button(t("Save keys")) { model.savePastedKeys() }.disabled(model.pastedKeys.isEmpty) }
        }.padding(28).frame(width: 520).background(StudioStyle.surface)
    }
}
