import Foundation
import XCTest
@testable import PortCore

private actor AvatarHTTP: NextendoHTTPClient {
    var replies: [UInt64: NextendoHTTPResponse] = [:]
    var failing = false
    private(set) var requests: [URLRequest] = []
    func set(_ pid: UInt64, _ reply: NextendoHTTPResponse) { replies[pid] = reply }
    func fail(_ value: Bool) { failing = value }
    func send(_ request: URLRequest) async throws -> NextendoHTTPResponse {
        requests.append(request)
        if failing { throw NextendoError.requestFailed }
        let pid = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "pid" }?.value.flatMap { UInt64($0) } ?? 0
        return replies[pid] ?? NextendoHTTPResponse(data: Data("Not found".utf8), statusCode: 404)
    }
}

private final class Clock: @unchecked Sendable {
    private let lock = NSLock(); private var value = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { value } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value += seconds } }
}

final class NextendoAvatarsTests: XCTestCase {
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46])

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("avatars-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testFetchesWithClientIDAndNoToken() async throws {
        let http = AvatarHTTP(); await http.set(7, NextendoHTTPResponse(data: jpeg, statusCode: 200))
        let avatars = NextendoAvatars(http: http, directory: nil)
        let picture = await avatars.picture(for: 7, clientID: " client ")
        XCTAssertEqual(picture, jpeg)
        let sent = await http.requests
        let request = try XCTUnwrap(sent.first)
        XCTAssertEqual(request.url?.absoluteString, "https://nextendo.network/api/avatar?pid=7")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Nextendo-Client-Id"), "client")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testNoPictureForMissingEmptyOrForeignBodies() async {
        let http = AvatarHTTP()
        await http.set(2, NextendoHTTPResponse(data: Data(), statusCode: 200))
        await http.set(3, NextendoHTTPResponse(data: Data("<html>".utf8), statusCode: 200))
        await http.set(4, NextendoHTTPResponse(data: jpeg + Data(count: NextendoAvatars.sizeLimit), statusCode: 200))
        let avatars = NextendoAvatars(http: http, directory: nil)
        for pid: UInt64 in [1, 2, 3, 4] {
            let picture = await avatars.picture(for: pid, clientID: "client")
            XCTAssertNil(picture, "pid \(pid)")
        }
    }

    func testKeepsPicturesFreshThenAsksAgain() async {
        let http = AvatarHTTP(), clock = Clock()
        await http.set(7, NextendoHTTPResponse(data: jpeg, statusCode: 200))
        let avatars = NextendoAvatars(http: http, directory: nil, now: { clock.now })
        _ = await avatars.picture(for: 7, clientID: "client")
        _ = await avatars.picture(for: 1, clientID: "client")
        _ = await avatars.picture(for: 7, clientID: "client")
        _ = await avatars.picture(for: 1, clientID: "client")
        var count = await http.requests.count
        XCTAssertEqual(count, 2)
        clock.advance(NextendoAvatars.freshness + 1)
        await http.fail(true)
        let kept = await avatars.picture(for: 7, clientID: "client")
        XCTAssertEqual(kept, jpeg, "a failed request keeps the last picture")
        count = await http.requests.count
        XCTAssertEqual(count, 3)
    }

    func testDiskCacheSurvivesANewService() async throws {
        let directory = try temporaryDirectory(), http = AvatarHTTP()
        await http.set(7, NextendoHTTPResponse(data: jpeg, statusCode: 200))
        let first = NextendoAvatars(http: http, directory: directory)
        _ = await first.picture(for: 7, clientID: "client")
        _ = await first.picture(for: 8, clientID: "client")
        let second = NextendoAvatars(http: http, directory: directory)
        let cached = await second.cached(7)
        XCTAssertEqual(cached, jpeg)
        let picture = await second.picture(for: 7, clientID: "client")
        let none = await second.picture(for: 8, clientID: "client")
        XCTAssertEqual(picture, jpeg); XCTAssertNil(none)
        let count = await http.requests.count
        XCTAssertEqual(count, 2, "fresh files on disk are not fetched again")
    }

    func testNothingFetchedWithoutClientID() async {
        let http = AvatarHTTP()
        let avatars = NextendoAvatars(http: http, directory: nil)
        let picture = await avatars.picture(for: 7, clientID: "  ")
        XCTAssertNil(picture)
        let count = await http.requests.count
        XCTAssertEqual(count, 0)
    }
}
