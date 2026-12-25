// SPDX-License-Identifier: GPL-3.0-only
import Testing
@testable import RateCuePlatform

/// `Scripts/check.sh` starts both programs of a built app through a link. Here is what decides it.
struct LinkedStartTests {
    private let real = "/Applications/RateCue.app/Contents/MacOS/RateCue"

    @Test func aProgramStartedThroughALinkIsStartedAgainByItsRealPath() {
        #expect(LinkedStart.ownPath(
            started: "/Users/someone/streamwatch/ratecue", real: real, bundle: "/Users/someone/streamwatch"
        ) == real)
        // A link that lies in another app: macOS takes that app for the program's.
        #expect(LinkedStart.ownPath(
            started: "/Applications/Other.app/Contents/MacOS/ratecue", real: real, bundle: "/Applications/Other.app"
        ) == real)
    }

    @Test func aProgramWhoseAppWasFoundGoesOn() {
        #expect(LinkedStart.ownPath(started: real, real: real, bundle: "/Applications/RateCue.app") == nil)
        // The link is a folder on the way to the app, as /tmp is.
        #expect(LinkedStart.ownPath(
            started: "/tmp/RateCue.app/Contents/MacOS/RateCue",
            real: "/private/tmp/RateCue.app/Contents/MacOS/RateCue", bundle: "/private/tmp/RateCue.app"
        ) == nil)
    }

    @Test func aProgramThatLiesInNoAppGoesOn() {
        // As `swift build` leaves it: `debug` is a link to a folder.
        #expect(LinkedStart.ownPath(
            started: "/source/.build/debug/RateCue",
            real: "/source/.build/arm64-apple-macosx/debug/RateCue", bundle: "/source/.build/arm64-apple-macosx/debug"
        ) == nil)
    }

    @Test func aProgramStartedByItsRealPathIsNeverStartedAgain() {
        #expect(LinkedStart.ownPath(started: real, real: real, bundle: "/elsewhere") == nil)
    }
}
