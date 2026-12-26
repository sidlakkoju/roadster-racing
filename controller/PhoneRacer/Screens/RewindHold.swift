/// A finger on Rewind, and the screen it went down on.
///
/// While the game rewinds it shows no panel, whether it was driving or paused before.
/// Changing screens takes the Rewind button out of the window, which ends the hold, so
/// the screen it started on has to stay until the finger lifts.
struct RewindHold: Equatable {
    private(set) var held = false
    private var panel = ""

    /// `navigation` is the panel the game shows now: "" for the driving controls.
    mutating func set(_ on: Bool, navigation: String?) {
        if on && !held { panel = navigation ?? "" }
        held = on
    }

    /// The panel to show: "" for the driving controls, nil for games that never send one.
    func panel(navigation: String?, rewinding: Bool) -> String? {
        guard held, rewinding, navigation == "" else { return navigation }
        return panel
    }
}
