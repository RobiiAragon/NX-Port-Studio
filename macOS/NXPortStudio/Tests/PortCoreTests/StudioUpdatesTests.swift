import Foundation
import XCTest
@testable import PortCore

/// Studio's own updates, on synthetic release payloads; nothing is downloaded or installed.
final class StudioUpdatesTests: XCTestCase {
    func testVersionsCompareNumericallyAndPreReleasesAreSkipped() {
        XCTAssertEqual(StudioUpdates.version("v1.7.1"), [1, 7, 1])
        XCTAssertNil(StudioUpdates.version("v1.8.0-rc.1"))
        XCTAssertNil(StudioUpdates.version("latest"))
        XCTAssertTrue(StudioUpdates.isNewer([1, 10, 0], than: [1, 9, 9]))
        XCTAssertTrue(StudioUpdates.isNewer([1, 7, 1, 1], than: [1, 7, 1]))
        XCTAssertFalse(StudioUpdates.isNewer([1, 7], than: [1, 7, 0]))
        XCTAssertFalse(StudioUpdates.isNewer([1, 6, 9], than: [1, 7, 0]))
    }

    private func payload(tag: String = "v1.8.0", prerelease: Bool = false, assets: [String]) -> Data {
        let list = assets.map { #"{"name":"\#($0)","browser_download_url":"https://example.invalid/\#($0)"}"# }.joined(separator: ",")
        return Data(#"{"tag_name":"\#(tag)","draft":false,"prerelease":\#(prerelease),"assets":[\#(list)]}"#.utf8)
    }

    func testLatestReleasePicksStudiosAppAndItsChecksums() throws {
        let release = try XCTUnwrap(StudioUpdates.release(fromLatest: payload(assets: [
            "nxnative-tools.zip", "NX-Port-Studio-1.8.0-macOS-arm64.zip", "SHA256SUMS"])))
        XCTAssertEqual(release.version, [1, 8, 0])
        XCTAssertEqual(release.versionString, "1.8.0")
        XCTAssertEqual(release.assetName, "NX-Port-Studio-1.8.0-macOS-arm64.zip")
        XCTAssertEqual(release.checksumsURL?.lastPathComponent, "SHA256SUMS")
        XCTAssertNil(try StudioUpdates.release(fromLatest: payload(prerelease: true, assets: ["NX-Port-Studio-1.8.0-macOS-arm64.zip"])))
        XCTAssertThrowsError(try StudioUpdates.release(fromLatest: payload(assets: ["Studio.dmg"]))) { error in
            XCTAssertEqual(error as? StudioUpdates.Failure, .noAsset)
        }
    }

    func testChecksumsReadTheShasumFormat() {
        let digest = String(repeating: "ab", count: 32)
        let sums = "\(String(repeating: "0", count: 64))  other.zip\n\(digest.uppercased()) *NX-Port-Studio-1.8.0-macOS-arm64.zip\n"
        XCTAssertEqual(StudioUpdates.checksum(for: "NX-Port-Studio-1.8.0-macOS-arm64.zip", in: sums), digest)
        XCTAssertNil(StudioUpdates.checksum(for: "missing.zip", in: sums))
        XCTAssertNil(StudioUpdates.checksum(for: "short.zip", in: "abc  short.zip"))
    }

    func testAppsOfAnotherSignerAreRefused() {
        // An Apple app is validly signed, but not by this team and not as Studio.
        let calculator = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        XCTAssertThrowsError(try StudioUpdates.verify(calculator, team: "ABCDE12345"))
        XCTAssertThrowsError(try StudioUpdates.verify(calculator, team: "not a team"))
        XCTAssertThrowsError(try StudioUpdates.verify(URL(fileURLWithPath: "/nonexistent/NX Port Studio.app"), team: "ABCDE12345"))
    }
}

final class StudioUpdatesInfoTests: XCTestCase {
    /// A second download unpacked where the first one was must report its own version.
    func testVersionIsReadFromTheDiskEveryTime() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("StudioUpdatesInfo-\(UUID().uuidString)/NX Port Studio.app")
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        func write(_ version: String) throws {
            let plist: [String: Any] = ["CFBundleIdentifier": StudioUpdates.bundleIdentifier, "CFBundleShortVersionString": version]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        }
        try write("1.7.3")
        _ = Bundle(url: app)?.infoDictionary                 // what a cached Bundle would keep
        XCTAssertEqual(StudioUpdates.shortVersion(of: app), [1, 7, 3])
        try write("1.7.2")
        XCTAssertEqual(StudioUpdates.shortVersion(of: app), [1, 7, 2])
    }
}
