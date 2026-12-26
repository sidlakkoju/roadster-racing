import XCTest
@testable import Screens

final class RewindHoldTests: XCTestCase {
    /// The game and the app with a finger on Rewind, as TimeControl, ContentView and HoldPad
    /// behave: the game rewinds while the button is held and shows no panel meanwhile, and
    /// the button lets go when its screen is replaced.
    private struct Session {
        var hold = RewindHold()
        var navigation: String?
        var rewinding = false
        var steps = 0

        init(navigation: String?) { self.navigation = navigation }

        var panel: String? { hold.panel(navigation: navigation, rewinding: rewinding) }

        mutating func finger(down: Bool) { hold.set(down, navigation: navigation) }

        mutating func update() {
            let before = panel
            if hold.held {
                rewinding = true
                steps += 1
                if navigation != nil { navigation = "" }
            } else {
                rewinding = false
            }
            if panel != before { finger(down: false) }
        }
    }

    func testHoldFromTheDrivingControlsKeepsRewinding() {
        var s = Session(navigation: "")
        s.finger(down: true)
        for _ in 0 ..< 30 { s.update() }
        XCTAssertEqual(s.steps, 30, "a held rewind stopped after \(s.steps) step(s)")
        XCTAssertEqual(s.panel, "", "the driving controls stay up")
        s.finger(down: false)
        s.update()
        XCTAssertFalse(s.rewinding)
        XCTAssertEqual(s.steps, 30)
    }

    func testHoldFromThePausePadKeepsRewinding() {
        var s = Session(navigation: "pause")
        s.finger(down: true)
        for _ in 0 ..< 30 { s.update() }
        XCTAssertEqual(s.steps, 30, "a held rewind stopped after \(s.steps) step(s)")
        XCTAssertEqual(s.panel, "pause", "the pad with the button stays up")
        s.finger(down: false)
        XCTAssertEqual(s.panel, "", "the driving controls come back on release")
    }

    func testHoldWithAGameThatSendsNoPanel() {
        var s = Session(navigation: nil)
        s.finger(down: true)
        for _ in 0 ..< 30 { s.update() }
        XCTAssertEqual(s.steps, 30)
        XCTAssertNil(s.panel)
    }

    func testEachHoldRemembersItsOwnScreen() {
        var hold = RewindHold()
        hold.set(true, navigation: "pause")
        hold.set(false, navigation: "")
        hold.set(true, navigation: "")
        XCTAssertEqual(hold.panel(navigation: "", rewinding: true), "")
    }

    func testAPanelTheGameOpensStillShows() {
        var hold = RewindHold()
        hold.set(true, navigation: "")
        XCTAssertEqual(hold.panel(navigation: "settings", rewinding: true), "settings")
        XCTAssertEqual(hold.panel(navigation: "", rewinding: false), "")
    }
}
