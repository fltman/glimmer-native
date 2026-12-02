import GlimmerCore
import Testing

/// COMFORT 83: what a text field's binding takes from a text set through accessibility (the app's AXValueFollower).
@Suite struct TextFieldFollowTests {
    @Test func aTextTheFieldGotByItselfIsTaken() {
        var follow = TextFieldFollow("1080")
        #expect(follow.adopt(shown: "777", bound: "1080") == "777", "an AX set: the field shows 777, the binding still 1080")
        #expect(follow.adopt(shown: "777", bound: "777") == nil, "taken once")
    }

    @Test func aClearedFieldClearsTheBinding() {
        var follow = TextFieldFollow("sunset")
        #expect(follow.adopt(shown: "", bound: "sunset") == "")
    }

    @Test func theAppsOwnTextIsNotUndone() {
        // The app put 400 into the binding (Keep proportions); the field still shows the old text until SwiftUI updates it.
        var follow = TextFieldFollow("800")
        #expect(follow.adopt(shown: "800", bound: "400") == nil)
        #expect(follow.adopt(shown: "400", bound: "400") == nil, "and once the field shows it, nothing to hand on")
    }

    @Test func nothingWhenTheFieldAndTheBindingAgree() {
        var follow = TextFieldFollow("a")
        #expect(follow.adopt(shown: "b", bound: "b") == nil, "typed: the field editor told the binding already")
        #expect(follow.lastSeen == "b")
    }
}
