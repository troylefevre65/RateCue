// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import RateCuePlatform

// The stream labels RateCue keeps from one run to the next. Music names the variant it selected for
// an item once, before the item plays, and a RateCue that was restarted used to have lost it: the
// track playing stayed an estimate however often it was resumed or started over. The labels are now
// written to a file as they change and read back for the same Music process. A decoder report is
// never kept: a format is confirmed only by a report this run reads.
extension RateCueApp {
    /// Reads back the labels kept for the Music process now followed. It runs once for each tracker:
    /// at launch, when Music is started again, and when monitoring is turned back on.
    func restoreDecoderLabels() {
        guard decoderLabelsAwaitRestore, automation, let pid = decoderProcessID,
              let music = MusicProcessIdentity.current(pid) else { return }
        decoderLabelsAwaitRestore = false
        musicIdentity = music
        switch decoderLabelStore.read(for: music) {
        case .nothingKept:
            break
        case .otherMusicProcess:
            appendLog("Stream labels kept for another run of Music were discarded.")
        case let .kept(file):
            decoderTracker.restore(file.labels)
            let count = decoderTracker.earlierLabelCount
            guard count > 0 else { break }
            decoderLabelGap = (file.savedAt, file.followedSince)
            decoderLabelGapAttempts = 0
            keptLabelsNote = "Music's log for the time RateCue was not following it is still to be read"
            appendLog("Read back the stream labels of \(count) item\(count == 1 ? "" : "s") kept by an earlier run of RateCue.")
        }
    }

    /// Reads Music's log for the time between the kept file and the live stream. When that is in the
    /// tracker, nothing Music selected in between is missing, and the kept labels can say what plays
    /// next as well as back a report.
    func readDecoderLabelGap() {
        guard let gap = decoderLabelGap, decoderLabelGapTask == nil, automation,
              case let .running(since) = decoderFeedState,
              Date().timeIntervalSince(since) >= DecoderLabelStore.settleTime else { return }
        let away = DecoderLabelStore.durationText(since.timeIntervalSince(gap.savedAt))
        guard let window = DecoderLabelStore.gapWindow(savedAt: gap.savedAt, feedSince: since) else {
            decoderLabelGap = nil
            keptLabelsNote = "they back a decoder report and do not say what is next: "
                + "RateCue was not following Music for \(away)"
            appendLog("RateCue was not following Music for \(away). The kept labels back a decoder report and do not say what is next.")
            return
        }
        let pid = decoderProcessID
        decoderLabelGapTask = Task { [weak self] in
            let outcome = await Task.detached {
                Result { try MusicLogEvidenceReader.collectEvents(from: window.lowerBound, to: window.upperBound) }
            }.value
            guard let self else { return }
            self.decoderLabelGapTask = nil
            // The tracker this read was for may be gone: Music was started again, monitoring was turned
            // off, or the stream began again. The next pass reads for what is there then.
            guard !Task.isCancelled, self.automation, self.decoderProcessID == pid,
                  self.decoderLabelGap?.savedAt == gap.savedAt, self.decoderFeedState == .running(since: since) else {
                return
            }
            switch outcome {
            case let .success(events):
                self.decoderLabelGap = nil
                self.decoderTracker.ingest(events)
                self.filePlayerTracker.ingest(events)
                self.levelTracker.ingest(events)
                self.decoderTracker.confirmEarlierLabelsAreCurrent(since: gap.followedSince)
                self.decoderLabelsFollowedSince = min(gap.followedSince, since)
                // The file is written again with the longer stretch.
                self.decoderLabelsSaved = nil
                self.keptLabelsNote = "Music's log was read for the \(away) RateCue was not following it"
                self.appendLog("Read Music's log for the \(away) RateCue was not following it. The kept labels can also say what is next.")
                self.audioRefresh.signal()
            case .failure:
                self.decoderLabelGapAttempts += 1
                guard self.decoderLabelGapAttempts >= 2 else { return }
                self.decoderLabelGap = nil
                self.keptLabelsNote = "they back a decoder report and do not say what is next: "
                    + "Music's log for the time RateCue was not following it could not be read"
                self.appendLog("Music's log for the time RateCue was not following it could not be read. The kept labels back a decoder report and do not say what is next.")
            }
        }
    }

    /// Writes the labels when they have changed, and whenever `force` is set: as RateCue quits or
    /// stops following Music, so that the file says when that was.
    func saveDecoderLabels(force: Bool = false) {
        // Nothing is written before the kept file has been read back, or it would be lost.
        guard !decoderLabelsAwaitRestore, let music = musicIdentity,
              let followedSince = decoderLabelsFollowedSince else { return }
        let labels = decoderTracker.labels
        guard !labels.isEmpty, force || labels != decoderLabelsSaved else { return }
        do {
            try decoderLabelStore.write(labels, music: music, followedSince: followedSince)
            decoderLabelsSaved = labels
            decoderLabelsWriteFailed = false
        } catch {
            decoderLabelsSaved = labels
            guard !decoderLabelsWriteFailed else { return }
            decoderLabelsWriteFailed = true
            appendLog("The stream labels could not be kept: \(error.localizedDescription)")
        }
    }

    /// The pass made after each look at Music: read the log for the time away, then keep what changed.
    func keepDecoderLabels() {
        readDecoderLabelGap()
        saveDecoderLabels()
    }

    /// Forgets what is known of the kept labels, for a tracker that is being replaced.
    func resetKeptLabels() {
        decoderLabelsAwaitRestore = true
        decoderLabelGapTask?.cancel()
        decoderLabelGapTask = nil
        decoderLabelGap = nil
        decoderLabelsSaved = nil
        musicIdentity = nil
        keptLabelsNote = nil
    }

    /// The same as values, for `menu-status` and the MCP adapter. Nil when this run rests on no kept label.
    var keptLabelsReport: MenuDiagnosticsSnapshot.KeptStreamLabels? {
        let count = decoderTracker.earlierLabelCount
        guard count > 0 else { return nil }
        let use = decoderLabelGap != nil ? "awaitingLog"
            : decoderTracker.earlierLabelsCurrentSince != nil ? "reportAndNext" : "reportOnly"
        return .init(items: count, use: use)
    }

    /// The line in Copy Diagnostics.
    var keptLabelsDescription: String {
        let count = decoderTracker.earlierLabelCount
        guard count > 0 || keptLabelsNote != nil else { return "none read back" }
        return "\(count) item\(count == 1 ? "" : "s") read back from an earlier run"
            + (keptLabelsNote.map { "; \($0)" } ?? "")
    }
}
