// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Foundation
import RateCueMCPCore
import Testing

/// Switch for the Stream Music Steps Up To: the record Music logs when it chooses a stream, what the
/// tracker keeps of it, and the wait for Music to take up the stream it set aside.
struct StreamStepUpTests {
    private static let base = Date(timeIntervalSince1970: 1_797_614_799)
    private static let item = "<0x7619992000|I/VZU.01>"

    private static func at(_ offset: TimeInterval) -> Date { base.addingTimeInterval(offset) }

    /// Feeds a record's pieces in order and returns what each gave.
    private static func assemble(_ pieces: [String], at date: Date = base) -> [MusicDecoderEvent?] {
        var assembler = StreamChoiceAssembler()
        return pieces.map { assembler.take(message: $0, at: date) }
    }

    private static func chosen(
        _ offset: TimeInterval, _ rate: Int?, _ depth: Int?, setAside: (rate: Int, depth: Int)? = nil,
        item: String = "I/VZU.01"
    ) -> MusicDecoderEvent {
        MusicDecoderEvent(
            kind: .streamChosen, lifecycle: item, at: at(offset), rate: rate, depth: depth,
            setAsideRate: setAside?.rate, setAsideDepth: setAside?.depth
        )
    }

    private static func queued(_ offset: TimeInterval, _ rate: Int, _ depth: Int) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .queued, lifecycle: item, at: at(offset), rate: rate, depth: depth)
    }

    @Test func readsTheStreamMusicSetAsideFromTheRecordItLoggedWhenItPreparedTheItem() throws {
        let results = Self.assemble(StreamChoiceFixtures.chosenAtPreparation)
        // Only the piece that completes the record gives anything.
        #expect(results.dropLast().allSatisfy { $0 == nil })
        let event = try #require(results.last ?? nil)
        #expect(event.kind == .streamChosen)
        // The record names the item by its tag alone.
        #expect(event.lifecycle == "I/VZU.01")
        #expect(event.rate == 48_000)
        #expect(event.depth == 24)
        #expect(event.setAsideRate == 96_000)
        #expect(event.setAsideDepth == 24)
    }

    @Test func theRecordMusicLogsWhenItStepsUpSetsNothingAside() throws {
        let event = try #require(Self.assemble(StreamChoiceFixtures.chosenAtStepUp).last ?? nil)
        #expect(event.kind == .streamChosen)
        #expect(event.rate == 96_000)
        #expect(event.depth == 24)
        #expect(event.setAsideRate == nil)
        #expect(event.setAsideDepth == nil)
    }

    @Test func aStartupFilterThatRemovedNothingSetsNothingAside() throws {
        // The same record as Music logs it when its estimate of the connection is good: every filter
        // before the last lets all five streams through, and the last keeps the best.
        let pieces = StreamChoiceFixtures.chosenAtPreparation.map {
            $0.replacingOccurrences(of: "HQ==      5 ->  4", with: "Hw==      5 ->  5")
                .replacingOccurrences(of: "HQ==      4 ->  4", with: "Hw==      5 ->  5")
                .replacingOccurrences(of: "BA==      4 ->  1", with: "Ag==      5 ->  1")
                .replacingOccurrences(
                    of: "  {\n    <FigAlternate( 2):[0x761ba7af80] [Peak/Avg 1892549/1793886] [AudioOnly] "
                        + "[AudioGroup audio-alac-stereo-48000-24] [alac] [StableID z1n2tq8f3]>\n  }\nLOG COMPLETE",
                    with: "  {\n    <FigAlternate( 1):[0x761ba7ad00] [Peak/Avg 3343118/3236423] [AudioOnly] "
                        + "[AudioGroup audio-alac-stereo-96000-24] [alac] [StableID 88s6xnk2h]>\n  }\nLOG COMPLETE"
                )
        }
        #expect(pieces != StreamChoiceFixtures.chosenAtPreparation)
        let event = try #require(Self.assemble(pieces).last ?? nil)
        #expect(event.rate == 96_000)
        #expect(event.depth == 24)
        #expect(event.setAsideRate == nil)
    }

    @Test func aStreamIsSetAsideOnlyWhenTheRecordShowsIt() throws {
        func altered(_ change: (String) -> String) -> MusicDecoderEvent? {
            Self.assemble(StreamChoiceFixtures.chosenAtPreparation.map(change)).last ?? nil
        }
        // The count beside a filter's streams does not agree with them: the line is not relied on.
        let miscounted = try #require(altered { $0.replacingOccurrences(of: "HQ==      5 ->  4", with: "Hw==      5 ->  4") })
        #expect(miscounted.rate == 48_000)
        #expect(miscounted.setAsideRate == nil)
        // The best stream on offer is missing from the list: nothing says what was removed.
        let unlisted = try #require(altered { piece in
            piece.split(separator: "\n", omittingEmptySubsequences: false)
                .filter { !($0.contains("<FigAlternate( 1):") && $0.contains("96000-24")) }
                .joined(separator: "\n")
        })
        #expect(unlisted.rate == 48_000)
        #expect(unlisted.setAsideRate == nil)
        // A stereo stream that is not lossless was chosen: its label gives no rate, and the better
        // stream is set aside all the same.
        let lossy = try #require(altered {
            $0.replacingOccurrences(of: "BA==      4 ->  1", with: "AQ==      4 ->  1")
                .replacingOccurrences(
                    of: "  {\n    <FigAlternate( 2):[0x761ba7af80] [Peak/Avg 1892549/1793886] [AudioOnly] "
                        + "[AudioGroup audio-alac-stereo-48000-24] [alac] [StableID z1n2tq8f3]>\n  }\nLOG COMPLETE",
                    with: "  {\n    <FigAlternate( 0):[0x761ba7aa80] [Peak/Avg 267508/264428] [AudioOnly] "
                        + "[AudioGroup audio-stereo-256] [mp4a.40.2] [StableID ehge70qt9]>\n  }\nLOG COMPLETE"
                )
        })
        #expect(lossy.kind == .streamChosen)
        #expect(lossy.rate == nil)
        #expect(lossy.setAsideRate == 96_000)
        #expect(lossy.setAsideDepth == 24)
    }

    @Test func readsTheStreamSetAsideForAnItemMusicStartsInAStreamThatIsNotLossless() throws {
        // The record of December 23, 2026: thirteen streams, five of them given to the startup filter,
        // which left the 256 kbit/s one.
        let results = Self.assemble(StreamChoiceFixtures.chosenAtALossyStart)
        #expect(results.dropLast().allSatisfy { $0 == nil })
        let event = try #require(results.last ?? nil)
        #expect(event.kind == .streamChosen)
        #expect(event.lifecycle == "I/XON.01")
        #expect(event.rate == nil)
        #expect(event.depth == nil)
        #expect(event.setAsideRate == 192_000)
        #expect(event.setAsideDepth == 24)
        // The selection logged with it makes the item, as one Music starts in a stream that is not lossless.
        let selection = try #require(
            MusicDecoderEventParser.event(message: StreamChoiceFixtures.selectionAtALossyStart, at: Self.base)
        )
        #expect(selection.kind == .queuedLossy)
        #expect(selection.lifecycle == "<0x7a89034000|I/XON.01>")

        // A Dolby Atmos stream is not one Music steps up from: nothing is set aside for it.
        let atmos = try #require(Self.assemble(StreamChoiceFixtures.chosenAtALossyStart.map {
            $0.replacingOccurrences(
                of: "[AudioGroup audio-stereo-256] [mp4a.40.2] [StableID 2ro0xkgyy]",
                with: "[AudioGroup audio-atmos-2768] [ec-3] [StableID 2ro0xkgyy]"
            )
        }).last ?? nil)
        #expect(atmos.rate == nil)
        #expect(atmos.setAsideRate == nil)

        // Nor are the streams made from the Atmos mix, which carry a name after the bit rate.
        for label in [
            "audio-stereo-256-binaural", "audio-stereo-256-downmix", "audio-stereo-128-binaural",
            "audio-stereo-128-downmix", "audio-HE-stereo-64-binaural", "audio-HE-stereo-64-downmix",
        ] {
            let made = try #require(Self.assemble(StreamChoiceFixtures.chosenAtALossyStart.map {
                $0.replacingOccurrences(
                    of: "[AudioGroup audio-stereo-256] [mp4a.40.2] [StableID 2ro0xkgyy]",
                    with: "[AudioGroup \(label)] [mp4a.40.2] [StableID 2ro0xkgyy]"
                )
            }).last ?? nil)
            #expect(made.rate == nil, "\(label)")
            #expect(made.setAsideRate == nil, "\(label)")
            #expect(made.setAsideDepth == nil, "\(label)")
        }

        // The other plain stereo streams are ones Music steps up from, as the 256 kbit/s one is.
        for label in ["audio-stereo-128", "audio-HE-stereo-64"] {
            let plain = try #require(Self.assemble(StreamChoiceFixtures.chosenAtALossyStart.map {
                $0.replacingOccurrences(
                    of: "[AudioGroup audio-stereo-256] [mp4a.40.2] [StableID 2ro0xkgyy]",
                    with: "[AudioGroup \(label)] [mp4a.40.2] [StableID 2ro0xkgyy]"
                )
            }).last ?? nil)
            #expect(plain.setAsideRate == 192_000, "\(label)")
            #expect(plain.setAsideDepth == 24, "\(label)")
        }
    }

    @Test func theStreamSetAsideStandsWhileMusicTakesTheItemUpToIt() throws {
        // December 23, 2026, as offsets from the record of 16:40:40.108.
        let tag = "<0x7a89034000|I/XON.01>"
        var assembler = StreamChoiceAssembler()
        let choice = try #require(
            StreamChoiceFixtures.chosenAtALossyStart.compactMap { assembler.take(message: $0, at: Self.base) }.first
        )
        var tracker = DecoderLifecycleTracker()
        tracker.ingest(choice)
        tracker.ingest(MusicDecoderEvent(kind: .queuedLossy, lifecycle: tag, at: Self.at(0.001)))
        tracker.ingest(MusicDecoderEvent(kind: .reported, lifecycle: tag, at: Self.at(0.996), rate: 48_000))
        let atStart = try #require(tracker.stepUpTarget(for: tag))
        #expect(atStart.rate == 192_000)
        #expect(atStart.depth == 24)
        #expect(atStart.chosenRate == nil)
        #expect(atStart.chosenDepth == nil)
        #expect(tracker.setAside(for: tag) == atStart)
        // The item's first report, of a stream that is not lossless, leads to it.
        #expect(atStart.leads(fromRate: 48_000, depth: nil))

        // 1.1 seconds later Music chooses the 48 kHz stream: a step on the way, and the record of it
        // sets nothing aside. What was set aside stands, whether the first report is weighed before
        // that record or after it.
        let step = tracker.ingest(Self.chosen(1.148, 48_000, 24, item: "I/XON.01"))
        #expect(step)
        #expect(tracker.setAside(for: tag) == atStart)
        #expect(tracker.stepUpTarget(for: tag)?.leads(fromRate: 48_000, depth: nil) == true)
        #expect(tracker.stepUpTarget(for: tag)?.leads(fromRate: 48_000, depth: 24) == true)
        // A copy of that record from a read of the log changes nothing.
        let copy = tracker.ingest(Self.chosen(1.148, 48_000, 24, item: "I/XON.01"))
        #expect(!copy)

        // Then it chooses the stream it set aside. Nothing is set aside any more, and the item is
        // still on its way there until its decoder says so.
        tracker.ingest(Self.chosen(2.242, 192_000, 24, item: "I/XON.01"))
        #expect(tracker.setAside(for: tag) == nil)
        #expect(tracker.stepUpTarget(for: tag) == atStart)
        #expect(tracker.stepUpTarget(for: tag)?.leads(fromRate: 192_000, depth: 24) == false)

        // A choice that is no step on the way ends it: a better stream, or one that is not lossless.
        var other = tracker
        other.ingest(Self.chosen(3, 384_000, 24, item: "I/XON.01"))
        #expect(other.stepUpTarget(for: tag) == nil)
        other = tracker
        other.ingest(Self.chosen(3, nil, nil, item: "I/XON.01"))
        #expect(other.stepUpTarget(for: tag) == nil)
    }

    @Test func anItemLeadsToTheStreamSetAsideFromTheStreamChosenOrOneBetween() {
        let fromLossless = DecoderLifecycleTracker.SetAside(
            rate: 96_000, depth: 24, chosenRate: 48_000, chosenDepth: 24, at: Self.base
        )
        #expect(fromLossless.leads(fromRate: 48_000, depth: 24))
        #expect(fromLossless.leads(fromRate: 88_200, depth: 24))
        // Not from a lesser stream than the one chosen, from the stream set aside, or from one that is
        // not lossless.
        #expect(!fromLossless.leads(fromRate: 48_000, depth: 16))
        #expect(!fromLossless.leads(fromRate: 44_100, depth: 24))
        #expect(!fromLossless.leads(fromRate: 96_000, depth: 24))
        #expect(!fromLossless.leads(fromRate: 192_000, depth: 24))
        #expect(!fromLossless.leads(fromRate: 48_000, depth: nil))

        let fromLossy = DecoderLifecycleTracker.SetAside(
            rate: 192_000, depth: 24, chosenRate: nil, chosenDepth: nil, at: Self.base
        )
        #expect(fromLossy.leads(fromRate: 48_000, depth: nil))
        #expect(fromLossy.leads(fromRate: 44_100, depth: nil))
        #expect(fromLossy.leads(fromRate: 48_000, depth: 24))
        #expect(fromLossy.leads(fromRate: 192_000, depth: 16))
        #expect(!fromLossy.leads(fromRate: 192_000, depth: 24))
        #expect(!fromLossy.leads(fromRate: 384_000, depth: 24))
    }

    @Test func theWaitGoesOnThroughAStreamBetweenTheOneTheItemBeganInAndTheOneSetAside() {
        // The item of December 23, 2026: it began in a 48 kHz stream that is not lossless.
        let wait = StepUpWait(
            lifecycle: "<0x7a89034000|I/XON.01>", rate: 192_000, depth: 24, startedRate: 48_000, startedDepth: nil,
            since: 100
        )
        #expect(wait.began(rate: 48_000, depth: nil))
        #expect(!wait.began(rate: 48_000, depth: 24))
        #expect(wait.state(reportedRate: 48_000, reportedDepth: nil, now: 101) == .waiting)
        // A lossless stream below the one set aside is a step on the way.
        #expect(wait.isOnTheWay(rate: 48_000, depth: 24))
        #expect(wait.isOnTheWay(rate: 192_000, depth: 16))
        #expect(wait.state(reportedRate: 48_000, reportedDepth: 24, now: 102) == .waiting)
        #expect(wait.state(reportedRate: 192_000, reportedDepth: 24, now: 108.5) == .arrived)
        // Another stream that is not lossless, or a better one than was set aside, is neither.
        #expect(!wait.isOnTheWay(rate: 44_100, depth: nil))
        #expect(wait.state(reportedRate: 44_100, reportedDepth: nil, now: 102) == .overtaken)
        #expect(wait.state(reportedRate: 384_000, reportedDepth: 24, now: 102) == .overtaken)
        #expect(wait.state(reportedRate: 48_000, reportedDepth: nil, now: 100.1 + StepUpWait.maximumWait) == .expired)
        #expect(wait.state(reportedRate: 48_000, reportedDepth: 24, now: 100.1 + StepUpWait.maximumWait) == .expired)

        // From a lossless start, only a stream better than that one is on the way.
        let lossless = StepUpWait(
            lifecycle: Self.item, rate: 192_000, depth: 24, startedRate: 48_000, startedDepth: 24, since: 100
        )
        #expect(lossless.isOnTheWay(rate: 96_000, depth: 24))
        #expect(!lossless.isOnTheWay(rate: 48_000, depth: 24))
        #expect(!lossless.isOnTheWay(rate: 44_100, depth: 16))
        #expect(lossless.state(reportedRate: 96_000, reportedDepth: 24, now: 105) == .waiting)
        #expect(lossless.state(reportedRate: 44_100, reportedDepth: 16, now: 105) == .overtaken)
    }

    @Test func otherRecordsAndBrokenOnesGiveNothing() {
        let pieces = StreamChoiceFixtures.chosenAtPreparation
        // A record whose beginning was not seen.
        #expect(Self.assemble(Array(pieces.dropFirst())).allSatisfy { $0 == nil })
        // A record that never completes.
        #expect(Self.assemble(Array(pieces.dropLast())).allSatisfy { $0 == nil })
        // A video item, as Music logs one for animated artwork: its streams are not audio only.
        let video = pieces.map { $0.replacingOccurrences(of: " [AudioOnly]", with: "") }
        #expect(Self.assemble(video).allSatisfy { $0 == nil })
        // Pieces of two records about different items do not mix.
        var assembler = StreamChoiceAssembler()
        var results: [MusicDecoderEvent?] = []
        for (ours, theirs) in zip(pieces, pieces.map { $0.replacingOccurrences(of: "I/VZU.01]", with: "I/QRS.02]") }) {
            results.append(assembler.take(message: ours, at: Self.base))
            results.append(assembler.take(message: theirs, at: Self.base))
        }
        #expect(results.compactMap { $0 }.map(\.lifecycle) == ["I/VZU.01", "I/QRS.02"])
        #expect(results.compactMap { $0 }.allSatisfy { $0.setAsideRate == 96_000 })
        // A piece that arrives long after the record began is not added to it.
        var late = StreamChoiceAssembler()
        let last = pieces.count - 1
        var lateResults = pieces[..<last].map { late.take(message: $0, at: Self.base) }
        lateResults.append(late.take(message: pieces[last], at: Self.at(60)))
        #expect(lateResults.allSatisfy { $0 == nil })
        // Any other message, and one too long to be a piece.
        #expect(Self.assemble(["play> cmd> skipNext command"]) == [nil])
        #expect(Self.assemble([pieces[0] + String(repeating: " ", count: 8_192)] + pieces.dropFirst()).allSatisfy { $0 == nil })
    }

    @Test func decodesTheStreamsAFilterLetThrough() {
        // Music's own recipe: bit n of the number stands for stream n, least significant byte first.
        #expect(StreamChoiceAssembler.streams("Hw==") == [0, 1, 2, 3, 4])
        #expect(StreamChoiceAssembler.streams("HQ==") == [0, 2, 3, 4])
        #expect(StreamChoiceAssembler.streams("BA==") == [2])
        #expect(StreamChoiceAssembler.streams("Ag==") == [1])
        #expect(StreamChoiceAssembler.streams("AA==") == [])
        // Thirty-seven streams, as for a video item.
        #expect(StreamChoiceAssembler.streams("/////x8=") == Set(0..<37))
        #expect(StreamChoiceAssembler.streams("not base64!") == nil)
    }

    @Test func theLiveStreamAndAReadOfTheLogBothDeliverTheRecord() throws {
        // The stream asks for the pieces, and no log-privacy profile is needed for them.
        #expect(MusicDecoderEventParser.predicate.contains(#"eventMessage CONTAINS "fasb_log: [""#))
        #expect(MusicDecoderEventParser.version >= 11)
        func record(_ message: String, _ microseconds: Int) -> [String: Any] {
            ["timestamp": "2026-12-18 10:26:39.\(String(format: "%06d", microseconds))-0700", "eventMessage": message]
        }
        var records = StreamChoiceFixtures.chosenAtPreparation.enumerated().map { record($1, 342_508 + $0 * 8) }
        records.append(record(StreamChoiceFixtures.selectionAtPreparation, 343_027))

        let parser = MusicDecoderEventParser.LineParser()
        let live = try records.compactMap { parser.event(line: try JSONSerialization.data(withJSONObject: $0)) }
        #expect(live.map(\.kind) == [.streamChosen, .queued])
        #expect(live[0].setAsideRate == 96_000)
        // The selection that follows names the item in full, and the stream Music chose.
        #expect(live[1].lifecycle == Self.item)
        #expect(live[1].rate == 48_000)

        let read = try MusicDecoderEventParser.events(jsonArray: JSONSerialization.data(withJSONObject: records))
        #expect(read == live)
    }

    @Test func theTrackerKeepsTheStreamSetAsideForTheItemUntilMusicChoosesAgain() throws {
        var tracker = DecoderLifecycleTracker()
        // Nothing is known of an item before Music has made it.
        let kept = tracker.ingest(Self.chosen(0, 48_000, 24, setAside: (96_000, 24)))
        #expect(kept)
        #expect(tracker.setAside(for: Self.item) == nil)
        tracker.ingest(Self.queued(0.001, 48_000, 24))
        let aside = try #require(tracker.setAside(for: Self.item))
        #expect(aside.rate == 96_000)
        #expect(aside.depth == 24)
        #expect(aside.chosenRate == 48_000)
        #expect(aside.chosenDepth == 24)
        // The record is kept beside the items: it makes none, and what plays next is as before.
        #expect(tracker.lifecycles.map(\.tag) == [Self.item])
        let upcoming = try #require(tracker.upcoming(now: Self.at(1)))
        #expect(upcoming.stage == .queued)
        #expect(upcoming.rate == 48_000)
        // Another item with a different tag has nothing set aside.
        #expect(tracker.setAside(for: "<0x7619992000|I/QRS.01>") == nil)
        #expect(tracker.setAside(for: "I/VZU.01") == nil)

        // A copy of the same record from a read of the log changes nothing.
        let copy = tracker.ingest(Self.chosen(0, 48_000, 24, setAside: (96_000, 24)))
        #expect(!copy)
        // Music steps up: its record of that choice sets nothing aside.
        tracker.ingest(MusicDecoderEvent(kind: .reported, lifecycle: Self.item, at: Self.at(237), rate: 48_000, depth: 24))
        #expect(tracker.setAside(for: Self.item) != nil)
        let steppedUp = tracker.ingest(Self.chosen(242, 96_000, 24))
        #expect(steppedUp)
        #expect(tracker.setAside(for: Self.item) == nil)
        // An older record that arrives afterwards does not bring it back.
        let older = tracker.ingest(Self.chosen(0, 48_000, 24, setAside: (96_000, 24)))
        #expect(!older)
        #expect(tracker.setAside(for: Self.item) == nil)
    }

    @Test func aChoiceLoggedForAnEarlierItemWithTheSameTagIsNotTheItems() {
        var tracker = DecoderLifecycleTracker()
        // Music uses a tag again over time. This choice was logged ten minutes before the item was made.
        tracker.ingest(Self.chosen(-600, 48_000, 24, setAside: (96_000, 24)))
        tracker.ingest(Self.queued(0, 48_000, 24))
        #expect(tracker.setAside(for: Self.item) == nil)
        // A choice of a stream that is not lossless sets nothing aside either.
        tracker.ingest(Self.chosen(0.5, nil, nil))
        #expect(tracker.setAside(for: Self.item) == nil)
    }

    @Test func theTrackerKeepsABoundedNumberOfChoices() {
        var tracker = DecoderLifecycleTracker()
        for index in 0..<(DecoderLifecycleTracker.capacity + 20) {
            tracker.ingest(Self.chosen(Double(index), 48_000, 24, setAside: (96_000, 24), item: "I/A\(index).01"))
        }
        // The oldest are dropped: the first item's choice is gone, the last one's is held.
        let first = "<0x1|I/A0.01>", last = "<0x1|I/A\(DecoderLifecycleTracker.capacity + 19).01>"
        tracker.ingest(MusicDecoderEvent(kind: .queued, lifecycle: first, at: Self.at(0), rate: 48_000, depth: 24))
        tracker.ingest(MusicDecoderEvent(
            kind: .queued, lifecycle: last, at: Self.at(Double(DecoderLifecycleTracker.capacity + 19)), rate: 48_000,
            depth: 24
        ))
        #expect(tracker.setAside(for: first) == nil)
        #expect(tracker.setAside(for: last) != nil)
    }

    @Test func theOtherTrackersSetTheRecordAside() {
        var files = FilePlayerTracker()
        let taken = files.ingest(Self.chosen(0, 48_000, 24, setAside: (96_000, 24)))
        #expect(!taken)
        // A step back is followed through the selection that comes after the record, as before.
        var watch = StepBackWatch()
        let now = 1_000.0
        _ = watch.note(
            MusicDecoderEvent(kind: .backRequested, lifecycle: "", at: Self.base, fromPlayer: true),
            taken: false, age: 0, now: now
        )
        let atChoice = watch.note(Self.chosen(0.4, 48_000, 24), taken: true, age: 0, now: now + 0.4)
        let atSelection = watch.note(Self.queued(0.401, 48_000, 24), taken: true, age: 0, now: now + 0.401)
        #expect(atChoice == nil)
        #expect(atSelection == now)
    }

    @Test func theWaitEndsWhenMusicStepsUpGoesElsewhereOrRunsOutOfTime() {
        let wait = StepUpWait(
            lifecycle: Self.item, rate: 96_000, depth: 24, startedRate: 48_000, startedDepth: 24, since: 100
        )
        #expect(wait.began(rate: 48_000, depth: 24))
        #expect(!wait.began(rate: 48_000, depth: 16))
        #expect(!wait.began(rate: 96_000, depth: 24))
        // Before the item reports, and while it plays in the stream it began in.
        #expect(wait.state(reportedRate: nil, reportedDepth: nil, now: 99) == .waiting)
        #expect(wait.state(reportedRate: 48_000, reportedDepth: 24, now: 113) == .waiting)
        #expect(wait.state(reportedRate: 48_000, reportedDepth: 24, now: 100 + StepUpWait.maximumWait) == .waiting)
        // Music's decoder reports the stream set aside, however late.
        #expect(wait.state(reportedRate: 96_000, reportedDepth: 24, now: 113.4) == .arrived)
        #expect(wait.state(reportedRate: 96_000, reportedDepth: 24, now: 500) == .arrived)
        // It went to a stream that is neither: one that is not lossless, or another rate.
        #expect(wait.state(reportedRate: 44_100, reportedDepth: nil, now: 113) == .overtaken)
        #expect(wait.state(reportedRate: 192_000, reportedDepth: 24, now: 113) == .overtaken)
        // Still in the stream it began in when the time is up: the device follows the decoder.
        #expect(wait.state(reportedRate: 48_000, reportedDepth: 24, now: 100.1 + StepUpWait.maximumWait) == .expired)
        #expect(wait.state(reportedRate: nil, reportedDepth: nil, now: 200) == .expired)
        // The wait covers every arrival counted: the latest was 35.4 seconds into its track.
        #expect(StepUpWait.maximumWait > 35.4)
    }

    @Test func switchForStepUpIsOptInAndPersists() throws {
        let domain = "RateCue.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = SettingsStore(domain: domain)
        #expect(try !store.read().midiSetupSwitchForStepUp)
        try store.apply([.midiSetupSwitchForStepUp(true)])
        #expect(try store.read().midiSetupSwitchForStepUp)
        // It is its own option: the others are as they were.
        #expect(try !store.read().midiSetupPauseDuringSwitch)
        #expect(try store.read().midiSetupPredictiveLeadMilliseconds == nil)
        try store.apply([.midiSetupSwitchForStepUp(false)])
        #expect(try !store.read().midiSetupSwitchForStepUp)
    }

    @Test func theTimingRecordSaysWhenAWriteWasForAStreamMusicSetAside() throws {
        var timing = MenuDiagnosticsSnapshot.PredictedSwitch(
            decidedAt: Self.base, leadMilliseconds: 150, predictedRateHz: 96_000, predictedBitDepth: 24,
            deviceRateHzBefore: 44_100, deviceBitDepthBefore: 16, sampleAgeMilliseconds: 30,
            predictedBoundaryMilliseconds: 150
        )
        // Any other write reads as it did.
        #expect(timing.timingText.hasPrefix("lead setting 150 ms; decided 150 ms before the predicted boundary "))
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(timing)) as? [String: Any]
        #expect(plain?["startsAtRateHz"] == nil)

        timing.startsAtRateHz = 48_000
        timing.startsAtBitDepth = 24
        #expect(timing.timingText.hasPrefix(
            "for the stream Music set aside, the track beginning at 48 kHz / 24-bit; lead setting 150 ms; "
        ))
        let decoded = try JSONDecoder().decode(
            MenuDiagnosticsSnapshot.PredictedSwitch.self, from: JSONEncoder().encode(timing)
        )
        #expect(decoded == timing)
        #expect(decoded.startsAtRateHz == 48_000)
    }

    // MARK: - menu-status and the MCP helper

    @Test func whatIsNextNamesTheStreamSetAsideOnlyWhenItIsTheLesserStreamThatIsNext() throws {
        var tracker = DecoderLifecycleTracker()
        tracker.ingest(Self.chosen(0, 48_000, 24, setAside: (96_000, 24)))
        tracker.ingest(Self.queued(0.001, 48_000, 24))
        func next(
            _ stage: DecoderLifecycleTracker.Upcoming.Stage, _ rate: Int = 48_000, _ depth: Int = 24,
            changesCurrentItem: Bool = false, item: String = Self.item
        ) -> DecoderLifecycleTracker.Upcoming {
            .init(
                stage: stage, lifecycle: item, rate: rate, depth: depth, since: Self.at(1),
                changesCurrentItem: changesCurrentItem
            )
        }
        // As the tracker gives it, and for the item once Music buffers it: the Up Next line names it.
        let queued = try #require(tracker.upcoming(now: Self.at(1)))
        #expect(tracker.setAside(forUpcoming: queued)?.rate == 96_000)
        #expect(tracker.setAside(forUpcoming: next(.prebuffered))?.depth == 24)
        #expect(tracker.setAside(forUpcoming: next(.queued, changesCurrentItem: true)) != nil)
        // Not when what is next is another stream than the one Music chose in its place, such as the
        // stream set aside itself, nor for another item.
        #expect(tracker.setAside(forUpcoming: next(.prebuffered, 96_000, 24)) == nil)
        #expect(tracker.setAside(forUpcoming: next(.prebuffered, 48_000, 16)) == nil)
        #expect(tracker.setAside(forUpcoming: next(.queued, item: "<0x7619992000|I/QRS.01>")) == nil)
        // Not for a change of rendition the item now playing is buffering: that is the step up.
        #expect(tracker.setAside(forUpcoming: next(.prebuffered, changesCurrentItem: true)) == nil)
    }

    private func snapshot(
        upcoming: MenuDiagnosticsSnapshot.Upcoming? = nil, stepUpWait: MenuDiagnosticsSnapshot.StepUp? = nil,
        rate: Int = 48_000, deviceRate: Int = 96_000
    ) -> MenuDiagnosticsSnapshot {
        MenuDiagnosticsSnapshot(
            snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
            menuTitle: "48 kHz / 24-bit", certainty: "Decoder confirmed", correlationScore: 0,
            correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
            correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil,
            upcoming: upcoming, deviceRateHz: deviceRate, deviceBitDepth: 24,
            displayRateHz: rate, displayBitDepth: 24, displayLossy: false, certaintyLevel: "decoderConfirmed",
            switchesDevice: true, stepUpWait: stepUpWait
        )
    }

    @Test func menuStatusSaysWhenTheDeviceIsHeldForAStreamSetAsideAndReadsSnapshotsWrittenBeforeIt() throws {
        // The wait as the switcher holds it is what the snapshot gives.
        let wait = StepUpWait(
            lifecycle: Self.item, rate: 96_000, depth: 24, startedRate: 48_000, startedDepth: 24, since: 100
        )
        let held = MenuDiagnosticsSnapshot.StepUp(wait)
        #expect(held == .init(rateHz: 96_000, bitDepth: 24, startsAtRateHz: 48_000, startsAtBitDepth: 24))

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MenuDiagnosticsStore(directory: directory)
        let next = MenuDiagnosticsSnapshot.Upcoming(
            stage: "prebuffered", rateHz: 48_000, bitDepth: 24, changesCurrentItem: false,
            setAside: .init(rateHz: 96_000, bitDepth: 24)
        )
        try store.write(snapshot(upcoming: next, stepUpWait: held))
        let read = try store.read()
        #expect(read.upcoming?.setAside == .init(rateHz: 96_000, bitDepth: 24))
        #expect(read.stepUpWait == held)
        let written = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(written.contains("\"stepUpWait\"") && written.contains("\"startsAtRateHz\""))

        // A track that began in a stream that is not lossless: the wait gives its rate and no depth.
        let lossyStart = MenuDiagnosticsSnapshot.StepUp(StepUpWait(
            lifecycle: Self.item, rate: 192_000, depth: 24, startedRate: 48_000, startedDepth: nil, since: 100
        ))
        try store.write(snapshot(stepUpWait: lossyStart))
        #expect(try store.read().stepUpWait == lossyStart)
        let lossyJSON = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(lossyJSON.contains("\"startsAtRateHz\"") && !lossyJSON.contains("startsAtBitDepth"))
        let format = try FormatOutput.make(snapshot(stepUpWait: lossyStart, deviceRate: 192_000))
        let formatWait = try #require(format["stepUpWait"] as? [String: Any])
        #expect(formatWait["rateHz"] as? Int == 192_000)
        #expect(formatWait["startsAtRateHz"] as? Int == 48_000)
        #expect(formatWait["startsAtBitDepth"] is NSNull)

        // Nothing set aside and no wait: neither is written, as in a snapshot from an earlier build.
        try store.write(snapshot(
            upcoming: .init(stage: "queued", rateHz: 44_100, bitDepth: 16, changesCurrentItem: false)
        ))
        let plain = try store.read()
        #expect(plain.upcoming?.rateHz == 44_100)
        #expect(plain.upcoming?.setAside == nil)
        #expect(plain.stepUpWait == nil)
        let json = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(!json.contains("setAside") && !json.contains("stepUpWait"))
    }

    @Test func theFormatToolSaysWhenTheDeviceIsAheadOfTheTrackOnPurpose() throws {
        // The track plays at 48 kHz into a device at 96 kHz. The wait is what says that is meant.
        let value = try FormatOutput.make(snapshot(
            upcoming: .init(
                stage: "queued", rateHz: 44_100, bitDepth: 16, changesCurrentItem: false,
                setAside: .init(rateHz: 44_100, bitDepth: 24)
            ),
            stepUpWait: .init(rateHz: 96_000, bitDepth: 24, startsAtRateHz: 48_000, startsAtBitDepth: 24)
        ))
        #expect(value["sourceRateHz"] as? Int == 48_000)
        #expect(value["deviceRateHz"] as? Int == 96_000)
        let wait = try #require(value["stepUpWait"] as? [String: Int])
        #expect(wait == ["rateHz": 96_000, "bitDepth": 24, "startsAtRateHz": 48_000, "startsAtBitDepth": 24])
        // What is next, with the stream Music set aside for it: here the same rate at a greater depth.
        let next = try #require(value["upcoming"] as? [String: Any])
        #expect(next["rateHz"] as? Int == 44_100)
        #expect(next["setAside"] as? [String: Int] == ["rateHz": 44_100, "bitDepth": 24])

        // No wait, and nothing set aside for what is next: each is null.
        let plain = try FormatOutput.make(snapshot(
            upcoming: .init(stage: "prebuffered", rateHz: 96_000, bitDepth: 24, changesCurrentItem: false),
            rate: 96_000
        ))
        #expect(plain["stepUpWait"] is NSNull)
        #expect((plain["upcoming"] as? [String: Any])?["setAside"] is NSNull)
        #expect(try FormatOutput.make(snapshot())["upcoming"] is NSNull)

        // Every key is in the schema, for the tool's output and for what is next.
        let required = try #require(FormatOutput.schema["required"] as? [String])
        #expect(Set(required) == Set(value.keys))
        let properties = try #require(FormatOutput.schema["properties"] as? [String: Any])
        let upcoming = try #require(properties["upcoming"] as? [String: Any])
        #expect(Set(try #require(upcoming["required"] as? [String])) == Set(next.keys))
        let waitSchema = try #require(properties["stepUpWait"] as? [String: Any])
        #expect(Set(try #require(waitSchema["required"] as? [String])) == Set(wait.keys))
    }

    @Test func theFormatToolRefusesAStreamSetAsideThatIsNoBetterThanTheOneChosen() {
        func next(_ rate: Int, _ depth: Int) -> MenuDiagnosticsSnapshot.Upcoming {
            .init(
                stage: "prebuffered", rateHz: 48_000, bitDepth: 24, changesCurrentItem: false,
                setAside: .init(rateHz: rate, bitDepth: depth)
            )
        }
        let refused = [
            // The same stream, a lesser one, and a rate or depth no stream has.
            snapshot(upcoming: next(48_000, 24)), snapshot(upcoming: next(44_100, 24)),
            snapshot(upcoming: next(48_000, 16)), snapshot(upcoming: next(0, 24)),
            snapshot(upcoming: next(96_000, 64)),
            snapshot(stepUpWait: .init(rateHz: 48_000, bitDepth: 24, startsAtRateHz: 48_000, startsAtBitDepth: 24)),
            snapshot(stepUpWait: .init(rateHz: 48_000, bitDepth: 24, startsAtRateHz: 96_000, startsAtBitDepth: 24)),
            snapshot(stepUpWait: .init(rateHz: 96_000, bitDepth: 24, startsAtRateHz: -1, startsAtBitDepth: 24)),
            snapshot(stepUpWait: .init(rateHz: 9_600_000, bitDepth: 24, startsAtRateHz: 48_000, startsAtBitDepth: 24))
        ]
        for value in refused {
            #expect(throws: SnapshotError.self) { _ = try FormatOutput.make(value) }
        }
    }
}
