// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// What Music's description of a track's file says about its codec.
///
/// Music gives every track a kind, such as "AAC audio file". For a track it plays outside its streaming
/// player (seen for a file the listener uploaded and for one they bought) Music logs no decoder report,
/// and the kind is the one cue left about the format. When cues are few, the best information is shown as an estimate.
public enum TrackKind {
    /// True when the kind names a lossy codec, false when it names a lossless one, and nil when it says
    /// neither.
    ///
    /// A catalog item reads "Apple Music AAC audio file" whichever stream Music chooses for it, lossless
    /// ones included, so that kind describes the library entry and says nothing here. The text is in the
    /// language Music runs in; the codec names are matched, which were checked in English only.
    public static func isLossy(_ kind: String) -> Bool? {
        let text = kind.lowercased()
        if text.contains("apple music") { return nil }
        if text.contains("lossless") || text.contains("aiff") || text.contains("wav") { return false }
        if text.contains("aac") || text.contains("mp3") { return true }
        // "MPEG audio file" is MP3. An MPEG-4 file can hold either kind of codec.
        if text.contains("mpeg"), !text.contains("mpeg-4"), !text.contains("mpeg4") { return true }
        return nil
    }
}

/// Music's kind for one track, read once when the track has no decoder report.
public struct TrackKindCue: Equatable, Sendable {
    public let trackID: String
    /// Music's own text, such as "AAC audio file".
    public let kind: String

    public init(trackID: String, kind: String) {
        self.trackID = trackID
        self.kind = kind
    }

    public var isLossy: Bool? { TrackKind.isLossy(kind) }

    /// The diagnostics line.
    public var statusText: String {
        switch isLossy {
        case true?: "\(kind); shown as lossy, an estimate from Music's description of the file"
        case false?: "\(kind); a lossless file, and its bit depth is not known from the kind"
        case nil: "\(kind); says nothing about the format being played"
        }
    }
}
