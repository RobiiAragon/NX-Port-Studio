import AppKit
import Foundation
import PortCore

/// Where Studio's own update stands, for the Environment screen.
enum StudioUpdateState: Equatable {
    case idle
    case checking
    case upToDate
    case downloading(String)
    case installing(String)
    /// The newer release waits for the build or preparation that is running.
    case waiting(String)
    /// This copy cannot update itself: it is not signed by a team, or not in Applications.
    case unavailable(String)
    case failed(String)
}

/// Studio's updates from GitHub Releases (docs/frontends.md, Updates). Studio checks at
/// launch and every six hours, downloads a newer release's app, verifies it
/// (StudioUpdates.prepare) and replaces itself, then opens the new app. It never installs
/// during a build, and never a build that another team signed.
extension StudioModel {
    static let updateInterval: Duration = .seconds(6 * 3600)
    /// For testing a release by hand: a URL (file:// works) answering as `releases/latest`.
    /// The signature checks still apply to whatever it points at.
    static let updateFeedKey = "StudioUpdateFeedURL"

    func checkForUpdatesPeriodically() async {
        do { try await Task.sleep(for: .seconds(20)) } catch { return }   // let launch settle
        while !Task.isCancelled {
            await checkForUpdates()
            do { try await Task.sleep(for: Self.updateInterval) } catch { return }
        }
    }

    func checkForUpdates() async {
        guard !isCheckingForUpdates else { return }
        isCheckingForUpdates = true; defer { isCheckingForUpdates = false }
        let app = Bundle.main.bundleURL
        guard let team = StudioUpdates.runningTeamIdentifier() else {
            updateState = .unavailable(t("This copy of Studio is not signed by a developer team, so it cannot verify and install updates by itself."))
            return
        }
        guard Self.installsUpdates(at: app) else {
            updateState = .unavailable(t("Studio updates itself only when it runs from Applications."))
            return
        }
        guard let current = StudioUpdates.shortVersion(of: app) else { return }
        updateState = .checking
        do {
            let feed = UserDefaults.standard.string(forKey: Self.updateFeedKey).flatMap(URL.init(string:)) ?? StudioUpdates.latestReleaseURL
            var request = URLRequest(url: feed, timeoutInterval: 30)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("NX-Port-Studio-Updater", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 404 { updateState = .upToDate; lastUpdateCheck = .now; return }
            lastUpdateCheck = .now
            guard let release = try StudioUpdates.release(fromLatest: data), StudioUpdates.isNewer(release.version, than: current) else {
                updateState = .upToDate
                return
            }
            while isBusy || isPreparing {
                updateState = .waiting(release.versionString)
                try await Task.sleep(for: .seconds(30))
            }
            updateState = .downloading(release.versionString)
            let staging = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("org.nxnative.portstudio/Update", isDirectory: true)
            let verified = try await StudioUpdates.prepare(release, team: team, current: current, staging: staging)
            guard !isBusy, !isPreparing else { updateState = .waiting(release.versionString); return }
            updateState = .installing(release.versionString)
            try StudioUpdates.install(verified, replacing: app)
            try? FileManager.default.removeItem(at: staging)
            relaunch(app)
        } catch is CancellationError {
            updateState = .idle
        } catch let failure as StudioUpdates.Failure {
            updateState = .failed(Self.updateMessage(failure))
        } catch {
            updateState = .failed(String(format: t("Checking for updates failed: %@"), error.localizedDescription))
        }
    }

    static func installsUpdates(at app: URL) -> Bool {
        let parent = app.deletingLastPathComponent().standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
        return (parent == "/Applications" || parent == home) && FileManager.default.isWritableFile(atPath: parent)
    }

    static func updateMessage(_ failure: StudioUpdates.Failure) -> String {
        switch failure {
        case .noAsset: t("The latest release has no Studio app to install yet.")
        case .checksumMissing, .checksumMismatch: t("The downloaded update did not match the release's checksum, so it was not installed.")
        case .unpackFailed, .notAnApp, .wrongVersion: t("The downloaded update is not a Studio app of the release's version, so it was not installed.")
        case .unsigned, .foreignSigner: t("The update is not signed by the same developer team as this Studio, so it was not installed.")
        case .signatureInvalid: t("The update's signature is not valid, so it was not installed.")
        }
    }

    /// Opens the new app once this one has quit, then quits.
    private func relaunch(_ app: URL) {
        let script = Process()
        script.executableURL = URL(fileURLWithPath: "/bin/sh")
        script.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$2\"", "sh",
                            String(ProcessInfo.processInfo.processIdentifier), app.path]
        do { try script.run() } catch { updateState = .failed(t("The update is installed. Quit and open NX Port Studio to use it.")); return }
        StudioAppDelegate.shared?.quit()
    }

    var updateDescription: String {
        switch updateState {
        case .idle: t("Studio checks GitHub for a newer release at launch and every six hours.")
        case .checking: t("Checking for updates…")
        case .upToDate: t("Studio is up to date.")
        case .downloading(let version): String(format: t("Downloading Studio %@…"), version)
        case .installing(let version): String(format: t("Installing Studio %@…"), version)
        case .waiting(let version): String(format: t("Studio %@ installs when the current build finishes."), version)
        case .unavailable(let message), .failed(let message): message
        }
    }
}
