// SPDX-License-Identifier: GPL-3.0-only
import Foundation
@testable import RateCuePlatform
import RateCuePolicy
import Testing

/// What a reader of `menu-status` is told where there is no format. A remote shows these words as they come.
struct NoFormatReasonTests {
    private let playing = Playback(state: .playing, trackID: "track", position: 10, file: nil, reportedRate: 96_000)

    @Test func theReasonIsGivenWhereRateCueFollowsNothing() {
        let none = FormatDisplay(verified: Format(), playback: nil)
        #expect(none.certaintyForOthers(monitoring: false, refused: false) == "Monitor Apple Music is off in RateCue")
        // With monitoring off nothing is asked, so what a look found before that is not the reason.
        #expect(none.certaintyForOthers(monitoring: false, refused: true) == "Monitor Apple Music is off in RateCue")
        #expect(none.certaintyForOthers(monitoring: true, refused: true) == "macOS does not let RateCue ask Music what plays")
        #expect(none.certaintyForOthers(monitoring: true, refused: false) == "Unknown source format")
        // The level stays what a program goes by.
        #expect(none.certainty.level == "unknown")
    }

    @Test func aFormatKeepsItsOwnWords() {
        let shown = FormatDisplay(verified: Format(), playback: playing)
        #expect(shown.certainty == .estimated)
        for monitoring in [true, false] {
            #expect(shown.certaintyForOthers(monitoring: monitoring, refused: false) == "Music-reported rate, unverified")
        }
    }

    @Test func onlyMacOSsRefusalCountsAsOne() {
        #expect(PlaybackSample.isRefusal(MusicObservationError.rejected(-1743)))
        #expect(PlaybackSample.isRefusal(NSError(domain: NSOSStatusErrorDomain, code: -1743)))
        // A Music that does not answer in time, or answers otherwise than expected, refuses nothing.
        #expect(!PlaybackSample.isRefusal(MusicObservationError.rejected(-1712)))
        #expect(!PlaybackSample.isRefusal(MusicObservationError.unexpectedResponse))
        #expect(!PlaybackSample.isRefusal(NSError(domain: NSOSStatusErrorDomain, code: -1712)))
        #expect(!PlaybackSample.isRefusal(NSError(domain: "another", code: -1743)))
    }
}
