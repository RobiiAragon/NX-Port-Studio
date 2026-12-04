import CryptoKit
import Foundation
import Security

/// Studio's own updates, from the GitHub Releases of RobiiAragon/NX-Port-Studio
/// (docs/frontends.md, Updates). A release is installed only when its app is signed, its
/// signature is valid all the way down, and it carries the running app's bundle identifier
/// and Team ID: a build signed by anyone else, or not signed by a team at all, is refused.
public enum StudioUpdates {
    public static let bundleIdentifier = "org.nxnative.portstudio"
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/RobiiAragon/NX-Port-Studio/releases/latest")!
    /// The release asset with Studio's app: `NX-Port-Studio-<version>-macOS-arm64.zip`.
    public static let assetPattern = #"^NX-Port-Studio-[0-9][0-9A-Za-z.]*-macOS-arm64\.zip$"#

    public struct Release: Equatable, Sendable {
        public let tag: String
        public let version: [Int]
        public let assetName: String
        public let assetURL: URL
        public let checksumsURL: URL?

        public var versionString: String { version.map(String.init).joined(separator: ".") }
    }

    public enum Failure: Error, Equatable, Sendable {
        case noAsset
        case checksumMissing
        case checksumMismatch
        case unpackFailed
        case notAnApp
        case wrongVersion
        case unsigned
        case signatureInvalid(Int32)
        case foreignSigner
    }

    /// `1.7.1` or `v1.7.1` as numbers; nil for a pre-release (`1.8.0-rc.1`) or anything else.
    public static func version(_ text: String) -> [Int]? {
        var text = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if text.first == "v" || text.first == "V" { text = text.dropFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 4 else { return nil }
        let numbers = parts.map { Int($0) }
        guard numbers.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        return numbers.map { $0! }
    }

    public static func isNewer(_ candidate: [Int], than current: [Int]) -> Bool {
        for index in 0..<max(candidate.count, current.count) {
            let a = index < candidate.count ? candidate[index] : 0
            let b = index < current.count ? current[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    /// The release `releases/latest` answers, when it is a final release with Studio's app.
    public static func release(fromLatest data: Data) throws -> Release? {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        struct Payload: Decodable { let tag_name: String; let draft: Bool?; let prerelease: Bool?; let assets: [Asset] }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard payload.draft != true, payload.prerelease != true, let version = version(payload.tag_name) else { return nil }
        guard let asset = payload.assets.first(where: { $0.name.range(of: assetPattern, options: .regularExpression) != nil }) else {
            throw Failure.noAsset
        }
        let sums = payload.assets.first { $0.name == "SHA256SUMS" }?.browser_download_url
        return Release(tag: payload.tag_name, version: version, assetName: asset.name, assetURL: asset.browser_download_url, checksumsURL: sums)
    }

    /// The digest `SHA256SUMS` (the `shasum -a 256` format) lists for `name`.
    public static func checksum(for name: String, in sums: String) -> String? {
        for line in sums.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard fields.count == 2 else { continue }
            var file = fields[1].trimmingCharacters(in: .whitespaces)
            if file.hasPrefix("*") { file.removeFirst() }
            let digest = fields[0].lowercased()
            if file == name, digest.count == 64, digest.allSatisfy(\.isHexDigit) { return digest }
        }
        return nil
    }

    public static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Signatures

    /// The Team ID that signed the running app; nil for an ad-hoc or unsigned build, which
    /// therefore never updates itself.
    public static func runningTeamIdentifier() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        return teamIdentifier(staticCode)
    }

    public static func teamIdentifier(of bundle: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        return teamIdentifier(code)
    }

    private static func teamIdentifier(_ code: SecStaticCode) -> String? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [String: Any] else { return nil }
        return info[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Checks the app at `bundle` before it may replace Studio: a valid, strict signature over
    /// the whole bundle and everything nested in it, from an Apple-issued certificate of
    /// `team`, for Studio's bundle identifier.
    public static func verify(_ bundle: URL, team: String) throws {
        guard team.count == 10, team.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else { throw Failure.foreignSigner }
        var code: SecStaticCode?
        let created = SecStaticCodeCreateWithPath(bundle as CFURL, [], &code)
        guard created == errSecSuccess, let code else { throw Failure.signatureInvalid(created) }
        guard let signer = teamIdentifier(code) else { throw Failure.unsigned }
        guard signer == team else { throw Failure.foreignSigner }
        let text = "anchor apple generic and identifier \"\(bundleIdentifier)\" and certificate leaf[subject.OU] = \"\(team)\""
        var requirement: SecRequirement?
        let parsed = SecRequirementCreateWithString(text as CFString, [], &requirement)
        guard parsed == errSecSuccess, let requirement else { throw Failure.signatureInvalid(parsed) }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        let status = SecStaticCodeCheckValidity(code, flags, requirement)
        if status == errSecCSReqFailed { throw Failure.foreignSigner }
        guard status == errSecSuccess else { throw Failure.signatureInvalid(status) }
    }

    /// The app's `Info.plist`, read from the disk each time. `Bundle(url:)` keeps the first
    /// bundle it made for a path, so a second download unpacked at the same path would
    /// still answer with the first one's version.
    public static func info(of bundle: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    public static func shortVersion(of bundle: URL) -> [Int]? {
        (info(of: bundle)?["CFBundleShortVersionString"] as? String).flatMap(version)
    }

    // MARK: Download and install

    /// Downloads `release`, checks its digest against `SHA256SUMS`, unpacks it in `staging`
    /// and verifies the app. Returns the verified app, ready for `install`.
    public static func prepare(_ release: Release, team: String, current: [Int], staging: URL,
                               session: URLSession = .shared) async throws -> URL {
        let fm = FileManager.default
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        // A fresh folder for every attempt, so nothing of an earlier download is reused.
        let attempt = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: attempt, withIntermediateDirectories: true)
        guard let sumsURL = release.checksumsURL else { throw Failure.checksumMissing }
        let (sumsData, _) = try await session.data(from: sumsURL)
        guard let expected = checksum(for: release.assetName, in: String(decoding: sumsData, as: UTF8.self)) else {
            throw Failure.checksumMissing
        }
        let (downloaded, _) = try await session.download(from: release.assetURL)
        let archive = attempt.appendingPathComponent(release.assetName)
        try fm.moveItem(at: downloaded, to: archive)
        guard try sha256(of: archive) == expected else { throw Failure.checksumMismatch }
        let unpacked = attempt.appendingPathComponent("app", isDirectory: true)
        try fm.createDirectory(at: unpacked, withIntermediateDirectories: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, unpacked.path]
        try ditto.run()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { ditto.waitUntilExit(); done.resume() }
        }
        guard ditto.terminationStatus == 0 else { throw Failure.unpackFailed }
        try? fm.removeItem(at: archive)
        let apps = try fm.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil).filter { $0.pathExtension == "app" }
        guard apps.count == 1, let app = apps.first,
              info(of: app)?["CFBundleIdentifier"] as? String == bundleIdentifier else { throw Failure.notAnApp }
        guard let version = shortVersion(of: app), version == release.version, isNewer(version, than: current) else {
            throw Failure.wrongVersion
        }
        try verify(app, team: team)
        return app
    }

    /// Puts the verified app in place of `target` in one step; the old app goes away.
    public static func install(_ app: URL, replacing target: URL) throws {
        _ = try FileManager.default.replaceItemAt(target, withItemAt: app, backupItemName: nil, options: [])
    }
}
