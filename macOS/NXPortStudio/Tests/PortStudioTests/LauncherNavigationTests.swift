import CoreGraphics
import Foundation
import XCTest
@testable import PortCore
@testable import PortStudio

/// The launcher's screens and focus, on a model with no ports and synthetic control frames;
/// nothing is opened and the window is never made full screen.
@MainActor
final class LauncherNavigationTests: XCTestCase {
    private func model() -> StudioModel {
        let preferences = UserDefaults(suiteName: "org.nxnative.tests.launcher." + UUID().uuidString)!
        return StudioModel(nextendoPreferences: preferences)
    }

    private func target(_ x: CGFloat, _ y: CGFloat, width: CGFloat = 100, enabled: Bool = true) -> LauncherFocus.Target {
        LauncherFocus.Target(id: UUID(), frame: CGRect(x: x, y: y, width: width, height: 30), enabled: enabled, adjustable: false)
    }

    func testStudioStartsOnTheLibraryAndEveryScreenIsAShortcut() {
        let model = model()
        XCTAssertEqual(model.page, .library)
        let reachable = Set(LibraryShortcut.allCases.compactMap(\.page))
        XCTAssertEqual(reachable, Set(StudioPage.allCases.filter { $0 != .library }))
        for shortcut in LibraryShortcut.allCases {
            guard let page = shortcut.page else { continue }
            model.runLibraryShortcut(shortcut)
            XCTAssertEqual(model.page, page)
            XCTAssertTrue(model.handleLauncherKey(.back))
            XCTAssertEqual(model.page, .library)
            XCTAssertEqual(model.libraryScreen, .home)
        }
    }

    func testScreensMoveTheLauncherFocusAndActivateIt() {
        let model = model()
        model.open(.saves)
        var pressed: [String] = []
        let back = target(0, 0), refresh = target(400, 0), picker = target(0, 80, width: 300), open = target(0, 140)
        let off = target(200, 140, enabled: false)
        model.launcherFocus.targets = [back, refresh, picker, open, off]
        model.launcherFocus.actions = [back.id: { pressed.append("back") }, open.id: { pressed.append("open") }]
        XCTAssertFalse(model.launcherFocus.hasFocus)
        XCTAssertFalse(model.handleLauncherKey(.activate))      // nothing focused: Return goes on
        XCTAssertTrue(model.handleLauncherKey(.down))           // the first control in reading order
        XCTAssertEqual(model.launcherFocus.focusedID, back.id)
        XCTAssertTrue(model.handleLauncherKey(.right))
        XCTAssertEqual(model.launcherFocus.focusedID, refresh.id)
        XCTAssertFalse(model.handleLauncherKey(.right))         // nothing further right
        XCTAssertTrue(model.handleLauncherKey(.down))
        XCTAssertEqual(model.launcherFocus.focusedID, picker.id)
        XCTAssertTrue(model.handleLauncherKey(.down))
        XCTAssertEqual(model.launcherFocus.focusedID, open.id)
        XCTAssertTrue(model.handleLauncherKey(.activate))
        XCTAssertEqual(pressed, ["open"])
        XCTAssertTrue(model.handleLauncherKey(.right))          // the disabled control is skipped
        XCTAssertEqual(model.launcherFocus.focusedID, refresh.id)
        XCTAssertFalse(model.handleLauncherKey(.alternate))
        model.handleLauncherKey(.back)
        XCTAssertEqual(model.page, .library)
        XCTAssertNil(model.launcherFocus.focusedID)
    }

    func testAPickerTakesLeftAndRightAsItsValue() {
        let focus = LauncherFocus()
        var value = 0
        let picker = LauncherFocus.Target(id: UUID(), frame: CGRect(x: 0, y: 0, width: 200, height: 30), enabled: true, adjustable: true)
        let other = target(300, 0)
        focus.targets = [picker, other]
        focus.adjusters = [picker.id: { value += $0 }]
        focus.focus(picker.id)
        XCTAssertTrue(focus.move(.right)); XCTAssertTrue(focus.move(.right)); XCTAssertTrue(focus.move(.left))
        XCTAssertEqual(value, 1)
        XCTAssertEqual(focus.focusedID, picker.id)
        XCTAssertTrue(focus.activate())
        XCTAssertEqual(value, 2)
    }

    func testNearestKeepsToTheRowBeforeJumpingAcross() {
        let origin = CGRect(x: 0, y: 0, width: 100, height: 30)
        let sameRowFar = target(400, 0), diagonalNear = target(130, 200)
        XCTAssertEqual(LauncherFocus.nearest(from: origin, .right, in: [sameRowFar, diagonalNear])?.id, sameRowFar.id)
        let below = target(0, 60), belowRight = target(150, 50)
        XCTAssertEqual(LauncherFocus.nearest(from: origin, .down, in: [belowRight, below])?.id, below.id)
        XCTAssertNil(LauncherFocus.nearest(from: origin, .up, in: [below, belowRight]))
    }

    func testControllerYOpensFriendsAndTheFriendsScreenWalksIntoItsButtons() {
        let model = model()
        XCTAssertTrue(model.handleLauncherKey(.friends))
        XCTAssertEqual(model.libraryScreen, .friends)
        model.handleLauncherKey(.down)
        XCTAssertEqual(model.libraryFriendsSection, .received)   // ↓ still chooses the section
        let refresh = target(300, 0)
        var refreshed = false
        model.launcherFocus.targets = [refresh]
        model.launcherFocus.actions = [refresh.id: { refreshed = true }]
        XCTAssertTrue(model.handleLauncherKey(.right))
        XCTAssertTrue(model.handleLauncherKey(.activate))
        XCTAssertTrue(refreshed)
        XCTAssertTrue(model.handleLauncherKey(.back))            // B leaves the buttons first…
        XCTAssertEqual(model.libraryScreen, .friends)
        XCTAssertTrue(model.handleLauncherKey(.back))            // …then the screen
        XCTAssertEqual(model.libraryScreen, .home)
    }
}
