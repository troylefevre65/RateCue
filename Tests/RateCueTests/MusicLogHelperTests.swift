// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Foundation
import RateCueMCPCore
import Testing

/// The log helper: what is installed as root, what the daemon does, and how RateCue reads its file.
/// Nothing here runs as root. The daemon's program and both scripts are run as they are generated,
/// against a folder of their own, with stand-ins for `log`, `chown` and `launchctl`.
struct MusicLogHelperTests {
    private static let startMessage = "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: [QE Critical][0x7ba4dfe400|P/ZA]: "
        + "<0x7bb728aa00|I/BPP.01>: (2171): playback switches; startTime nan desiredRate is 1.000000 rate 0.000000 "
        + "at currentTime 0.000000 track 1 first image 0 Variant [<FigAlternate( 1):[0x7bb649d680] "
        + "[Peak/Avg 1140470/1001241] [AudioOnly] [AudioGroup audio-alac-stereo-44100-16] [alac] [StableID n01zzn8g8]>]"
    private static let reportMessage = "<<<< FigStreamPlayer >>>> fpfs_ReportAudioPlaybackThroughFigLog: [QE Critical]"
        + "[0x7ba4dfe400|P/ZA]: <0x7bb728aa00|I/BPP.01>: [AudioFormat qlac is  decodable] [AudioChannels 2] "
        + "[Spatialization Eligible yes] [Client permits multi: no, stereo: no] [Spatialization no] "
        + "[StereoSpatialization no] [Rendition Lossless] [SampleRate 44100] [BitDepth 16] [Immersive rendering no]"

    private static func line(_ message: String, _ time: String) throws -> String {
        String(decoding: try JSONSerialization.data(
            withJSONObject: ["timestamp": "2026-11-29 \(time)-0700", "eventMessage": message]
        ), as: UTF8.self)
    }

    /// A folder of the test's own, and the helper's paths inside it, owned by this account.
    private static func workspace() throws -> (folder: URL, paths: MusicLogHelper.Paths) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ratecue-helper-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (folder, MusicLogHelper.Paths(
            plist: folder.appendingPathComponent("\(MusicLogHelper.label).plist"),
            directory: folder.appendingPathComponent("Application Support/RateCue"), owner: getuid()
        ))
    }

    private static func write(_ text: String, to file: URL, mode: Int = 0o644) throws {
        try text.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
    }

    private static func text(_ file: URL) -> String {
        (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    }

    private static func mode(_ file: URL) -> Int? {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.posixPermissions] as? NSNumber)?.intValue
    }

    private static func wait(seconds: TimeInterval = 10, for condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return condition()
    }

    @discardableResult
    private static func run(_ executable: String, _ arguments: [String] = [], input: String? = nil) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let stdin = Pipe()
        process.standardInput = input == nil ? FileHandle.nullDevice : stdin
        try process.run()
        if let input {
            stdin.fileHandleForWriting.write(Data(input.utf8))
            try stdin.fileHandleForWriting.close()
        }
        process.waitUntilExit()
        return process.terminationStatus
    }

    // MARK: - The daemon

    @Test func daemonAppendsEachRecordMovesTheFileAsideAndDeletesTheOneBefore() throws {
        let kept = try Self.workspace(), dropped = try Self.workspace(), full = try Self.workspace()
        defer {
            // The daemon's children name their folder in their arguments.
            for folder in [kept.folder, dropped.folder, full.folder] {
                _ = try? Self.run("/usr/bin/pkill", ["-f", folder.lastPathComponent])
                try? FileManager.default.removeItem(at: folder)
            }
        }
        let first = try Self.line(Self.startMessage, "13:35:04.215039")
        let second = try Self.line(Self.reportMessage, "13:35:15.667462")
        // `log stream`: a header and a record, one more after the daemon's second check, and then silence.
        // The message holds a quote, a backslash and a dollar sign, as any text may.
        func daemon(
            _ place: (folder: URL, paths: MusicLogHelper.Paths), rotateAfterMinutes: Int = 0, deleteAfterMinutes: Int,
            maximumCharacters: Int = 8_388_608
        ) throws -> Process {
            let tool = place.folder.appendingPathComponent("log")
            let records = place.folder.appendingPathComponent("records")
            try Self.write("Filtering the log data using \"process == \"Music\"\"\n\(first)\n", to: records)
            let later = place.folder.appendingPathComponent("later")
            try Self.write(#"{"odd":"it's \"quoted\" \\ $HOME `id`"}"# + "\n\(second)\n", to: later)
            try Self.write(
                "#!/bin/sh\n[ \"$1\" = stream ] || exit 64\n/bin/sleep 0.3\n/bin/cat '\(records.path)'\n"
                    + "/bin/sleep 2.2\n/bin/cat '\(later.path)'\nexec /bin/sleep 30\n",
                to: tool, mode: 0o755
            )
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", MusicLogHelper.daemonScript(
                paths: place.paths,
                schedule: .init(
                    rotateAfterMinutes: rotateAfterMinutes, deleteAfterMinutes: deleteAfterMinutes,
                    checkEverySeconds: 2, maximumCharacters: maximumCharacters
                ),
                tools: .init(log: tool.path)
            )]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            return process
        }
        let keeping = try daemon(kept, deleteAfterMinutes: 1_000_000)
        let dropping = try daemon(dropped, deleteAfterMinutes: 0)
        // Never old enough to move, but full after any one record.
        let filling = try daemon(
            full, rotateAfterMinutes: 1_000_000, deleteAfterMinutes: 1_000_000, maximumCharacters: 10
        )
        defer { keeping.terminate(); dropping.terminate(); filling.terminate() }

        // The first record is in the feed, whole, and the feed is one only its owner can write.
        #expect(Self.wait { Self.text(kept.paths.feed).contains(first) })
        #expect(Self.mode(kept.paths.feed) == 0o644)
        #expect(Self.mode(kept.paths.directory) == 0o755)
        #expect(MusicLogHelper.feedIsTrusted(paths: kept.paths))
        // After a check the feed is the file moved aside, and what comes later is in a new feed.
        var newFeed = ""
        #expect(Self.wait {
            newFeed = Self.text(kept.paths.feed)
            return Self.text(kept.paths.previous).contains(first) && newFeed.contains(second)
        })
        // Every character arrived as it was written: nothing in a record is read as shell.
        #expect(newFeed.contains(#"{"odd":"it's \"quoted\" \\ $HOME `id`"}"#))
        #expect(!newFeed.contains(first))

        // A full file is moved aside whatever its age: each record in turn is the one moved, and the
        // one before it is gone.
        #expect(Self.wait { Self.text(full.paths.previous).contains(second) })
        #expect(!Self.text(full.paths.previous).contains(first) && !Self.text(full.paths.feed).contains(first))

        // With nothing kept, the file moved aside is deleted: the first record is in neither file.
        #expect(Self.wait { Self.text(dropped.paths.feed).contains(second) })
        #expect(Self.wait {
            !Self.text(dropped.paths.feed).contains(first) && !Self.text(dropped.paths.previous).contains(first)
        })
    }

    @Test func daemonProgramIsFixedTextThatNamesEveryToolByItsFullPath() throws {
        let script = MusicLogHelper.daemonScript()
        #expect(try Self.run("/bin/sh", ["-n", "-c", script]) == 0)
        #expect(script.contains("'/usr/bin/log' stream --style ndjson --predicate '\(MusicDecoderEventParser.predicate)'"))
        // The predicate is written into the service when it is installed, so a helper installed by an
        // earlier release goes on relaying that release's records: it lacks the newest of them.
        #expect(script.contains(#"eventMessage CONTAINS "bossScheduleReachedEndCallbackForTime""#))
        #expect(script.contains("d='/Library/Application Support/RateCue'"))
        // A record is kept for 12 to 24 hours.
        #expect(script.contains("-Bmin +720") && script.contains("-mmin +720 -delete"))
        // And a file is moved aside at 8 MB, however fast it filled.
        #expect(script.contains(#"if [ "$n" -gt 8388608 ]; then /bin/mv -f "$f" "$p"; n=0; fi"#))
        // No line starts a program found through PATH: its first word is a builtin or a full path.
        let builtins: Set<String> = ["umask", "d", "f", "p", ":", "(", ")", "while", "if", "done", "keeper", "trap", "printf", "n"]
        for line in script.split(separator: "\n") {
            let word = line.trimmingCharacters(in: .whitespaces).prefix { $0 != " " && $0 != "=" }
            #expect(word.hasPrefix("/") || word.hasPrefix("'/") || builtins.contains(String(word)), "\(word)")
        }
        // The predicate is one word to the shell whatever it holds.
        #expect(MusicLogHelper.quoted("it's") == #"'it'\''s'"#)
    }

    // MARK: - Installing and removing

    /// `launchctl`, for a folder: it remembers whether the service is loaded and writes down what it was asked.
    private static func launchctlStandIn(in folder: URL) throws -> (tool: String, calls: URL) {
        let calls = folder.appendingPathComponent("launchctl-calls")
        let loaded = folder.appendingPathComponent("loaded")
        let tool = folder.appendingPathComponent("launchctl")
        try write("""
            #!/bin/sh
            echo "$*" >> '\(calls.path)'
            case "$1" in
              print) [ -e '\(loaded.path)' ] ;;
              bootstrap) /usr/bin/plutil -lint "$3" >/dev/null && : > '\(loaded.path)' ;;
              bootout) /bin/rm -f '\(loaded.path)' ;;
              *) exit 64 ;;
            esac

            """, to: tool, mode: 0o755)
        return (tool.path, calls)
    }

    @Test func installWritesThePropertyListAndStartsTheDaemonAndRemoveLeavesNothing() throws {
        let place = try Self.workspace()
        defer { try? FileManager.default.removeItem(at: place.folder) }
        let launchctl = try Self.launchctlStandIn(in: place.folder)
        let tools = MusicLogHelper.Tools(chown: "/usr/bin/true", launchctl: launchctl.tool)
        let script = try MusicLogHelper.installScript(paths: place.paths, schedule: .init(), tools: tools)
        #expect(try Self.run("/bin/sh", ["-n"], input: script) == 0)

        // A link where the feed will be is removed, not written through.
        try FileManager.default.createDirectory(at: place.paths.directory, withIntermediateDirectories: true)
        let elsewhere = place.folder.appendingPathComponent("elsewhere")
        try Self.write("untouched\n", to: elsewhere)
        try FileManager.default.createSymbolicLink(at: place.paths.feed, withDestinationURL: elsewhere)

        #expect(try Self.run("/bin/sh", input: script) == 0)
        #expect(Self.text(elsewhere) == "untouched\n")
        #expect(!FileManager.default.fileExists(atPath: place.paths.feed.path))
        #expect(Self.mode(place.paths.directory) == 0o755)
        #expect(Self.mode(place.paths.plist) == 0o644)
        // The file is the property list the script holds, and its program is the daemon's, to the character.
        let written = try #require(try PropertyListSerialization.propertyList(
            from: Data(contentsOf: place.paths.plist), format: nil
        ) as? [String: Any])
        #expect(written["Label"] as? String == "org.ratecue.logfeed")
        #expect(written["RunAtLoad"] as? Bool == true && written["KeepAlive"] as? Bool == true)
        #expect(written["ProgramArguments"] as? [String]
            == ["/bin/sh", "-c", MusicLogHelper.daemonScript(paths: place.paths, tools: tools)])
        #expect(Set(written.keys) == ["Label", "RunAtLoad", "KeepAlive", "ProgramArguments"])
        #expect(Self.text(launchctl.calls) == """
            print system/org.ratecue.logfeed
            bootstrap system \(place.paths.plist.path)

            """)

        // Installed again, the running daemon is stopped first and waited for.
        try FileManager.default.removeItem(at: launchctl.calls)
        #expect(try Self.run("/bin/sh", input: script) == 0)
        #expect(Self.text(launchctl.calls) == """
            print system/org.ratecue.logfeed
            bootout system/org.ratecue.logfeed
            print system/org.ratecue.logfeed
            bootstrap system \(place.paths.plist.path)

            """)

        // Removal stops it and takes the property list, both files and the folder.
        try Self.write("a record\n", to: place.paths.feed)
        try Self.write("an older record\n", to: place.paths.previous)
        let removal = MusicLogHelper.removeScript(paths: place.paths, tools: tools)
        #expect(try Self.run("/bin/sh", ["-n"], input: removal) == 0)
        #expect(try Self.run("/bin/sh", input: removal) == 0)
        for gone in [place.paths.plist, place.paths.feed, place.paths.previous, place.paths.directory] {
            #expect(!FileManager.default.fileExists(atPath: gone.path))
        }
        #expect(!FileManager.default.fileExists(atPath: place.folder.appendingPathComponent("loaded").path))
        // Removing what is not there is not an error.
        #expect(try Self.run("/bin/sh", input: removal) == 0)
    }

    @Test func installRefusesAFolderThatIsALink() throws {
        let place = try Self.workspace()
        defer { try? FileManager.default.removeItem(at: place.folder) }
        let launchctl = try Self.launchctlStandIn(in: place.folder)
        let target = place.folder.appendingPathComponent("target")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: place.paths.directory.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(at: place.paths.directory, withDestinationURL: target)
        let script = try MusicLogHelper.installScript(
            paths: place.paths, schedule: .init(), tools: .init(chown: "/usr/bin/true", launchctl: launchctl.tool)
        )
        #expect(try Self.run("/bin/sh", input: script) == 1)
        #expect(!FileManager.default.fileExists(atPath: place.paths.plist.path))
        #expect(Self.text(launchctl.calls).isEmpty)
    }

    @Test func theScriptsForThisMacNameOnlyTheHelpersOwnFiles() throws {
        let install = try MusicLogHelper.installScript(), remove = MusicLogHelper.removeScript()
        for script in [install, remove] {
            #expect(try Self.run("/bin/sh", ["-n"], input: script) == 0)
            #expect(script.contains("'/bin/launchctl' bootout system/org.ratecue.logfeed"))
        }
        #expect(install.contains("'/usr/sbin/chown' root:wheel '/Library/LaunchDaemons/org.ratecue.logfeed.plist'"))
        #expect(install.hasSuffix("'/bin/launchctl' bootstrap system '/Library/LaunchDaemons/org.ratecue.logfeed.plist'\n"))
        #expect(remove.contains(
            "/bin/rm -f '/Library/LaunchDaemons/org.ratecue.logfeed.plist' "
                + "'/Library/Application Support/RateCue/decoder-feed.ndjson' "
                + "'/Library/Application Support/RateCue/decoder-feed.previous.ndjson'"
        ))
        // Every path either script names is one of the helper's four, or a tool.
        let paths = try NSRegularExpression(pattern: #"'(/Library/[^']*)'"#)
        let allowed: Set<String> = [
            "/Library/Application Support/RateCue", "/Library/Application Support/RateCue/decoder-feed.ndjson",
            "/Library/Application Support/RateCue/decoder-feed.previous.ndjson",
            "/Library/LaunchDaemons/org.ratecue.logfeed.plist"
        ]
        for script in [install, remove] {
            let named = paths.matches(in: script, range: NSRange(script.startIndex..., in: script)).compactMap {
                Range($0.range(at: 1), in: script).map { String(script[$0]) }
            }
            #expect(!named.isEmpty && Set(named).isSubset(of: allowed), "\(Set(named).subtracting(allowed))")
        }
    }

    @Test func macOSIsHandedTheScriptUnchangedAndARefusalIsToldFromAFailure() throws {
        let place = try Self.workspace()
        defer { try? FileManager.default.removeItem(at: place.folder) }
        // The real installation script, carried through AppleScript to a shell that only copies it out.
        let install = try MusicLogHelper.installScript()
        let copy = place.folder.appendingPathComponent("copy")
        let carrier = "/bin/cat > '\(copy.path)' <<'CARRIED_TO_THE_SHELL'\n\(install)CARRIED_TO_THE_SHELL\n"
        let source = MusicLogHelper.appleScript(running: carrier, prompt: "", privileged: false)
        #expect(try Self.run("/usr/bin/osascript", input: source) == 0)
        #expect(Self.text(copy) == install)

        let asked = MusicLogHelper.appleScript(running: "echo \"a\" \\ b", prompt: "RateCue \"asks\"")
        #expect(asked == #"do shell script "echo \"a\" \\ b" with prompt "RateCue \"asks\"" with administrator privileges"# + "\n")

        #expect(MusicLogHelper.failure(osascriptErrors: "0:71: execution error: User canceled. (-128)\n") == .cancelled)
        #expect(MusicLogHelper.failure(osascriptErrors: "0:9: execution error: Bootstrap failed: 5: Input/output error (1)\n")
            == .failed("Bootstrap failed: 5: Input/output error (1)"))
        #expect(MusicLogHelper.failure(osascriptErrors: "") == .failed("macOS did not run the script, and did not say why."))
        #expect(MusicLogHelper.Failure.cancelled.localizedDescription == "The administrator's name and password were not given.")
    }

    // MARK: - Reading the file

    @Test func onlyAFileThatItsOwnerAloneCanWriteIsRead() throws {
        let place = try Self.workspace()
        defer { try? FileManager.default.removeItem(at: place.folder) }
        let paths = place.paths
        // Nothing installed: the account asks the log, administrator or not.
        #expect(!MusicLogHelper.feedIsTrusted(paths: paths))
        #expect(MusicLogAccess.source(accountIsAdministrator: false, helper: paths) == .systemLog)

        try FileManager.default.createDirectory(
            at: paths.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755]
        )
        try Self.write("", to: paths.feed)
        #expect(MusicLogHelper.feedIsTrusted(paths: paths))
        #expect(MusicLogAccess.source(accountIsAdministrator: false, helper: paths) == .helper(paths))
        // An administrator reads the log itself, helper or no helper.
        #expect(MusicLogAccess.source(accountIsAdministrator: true, helper: paths) == .systemLog)

        // Owned by another account: the system's own paths ask for root, and this file is not root's.
        let asRoot = MusicLogHelper.Paths(plist: paths.plist, directory: paths.directory, owner: 0)
        #expect(!MusicLogHelper.feedIsTrusted(paths: asRoot))
        #expect(MusicLogHelper.Paths.system.owner == 0)

        // Writable by anyone else, file or folder: not read.
        for writable in [0o664, 0o646, 0o666] {
            try FileManager.default.setAttributes([.posixPermissions: writable], ofItemAtPath: paths.feed.path)
            #expect(!MusicLogHelper.feedIsTrusted(paths: paths))
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: paths.feed.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: paths.directory.path)
        #expect(!MusicLogHelper.feedIsTrusted(paths: paths))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: paths.directory.path)
        #expect(MusicLogHelper.feedIsTrusted(paths: paths))

        // A link in the file's place: not read, wherever it leads.
        let real = place.folder.appendingPathComponent("real")
        try Self.write("", to: real)
        try FileManager.default.removeItem(at: paths.feed)
        try FileManager.default.createSymbolicLink(at: paths.feed, withDestinationURL: real)
        #expect(!MusicLogHelper.feedIsTrusted(paths: paths))
        #expect(MusicLogAccess.source(accountIsAdministrator: false, helper: paths) == .systemLog)
        #expect(throws: MusicLogHelper.Failure.self) {
            try MusicLogHelper.records(paths: paths, from: .distantPast, to: .distantFuture)
        }
    }

    @Test func recordsOfAStretchOfTimeComeFromBothFilesAndReadAsTheLogDoes() throws {
        let place = try Self.workspace()
        defer { try? FileManager.default.removeItem(at: place.folder) }
        let paths = place.paths
        try FileManager.default.createDirectory(
            at: paths.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755]
        )
        // The file moved aside holds the start of the track; the feed holds its report and a later track.
        try Self.write([
            "Filtering the log data using \"process == \"Music\"\"",
            try Self.line(Self.startMessage, "13:35:04.215039")
        ].joined(separator: "\n") + "\n", to: paths.previous)
        try Self.write([
            "Filtering the log data using \"process == \"Music\"\"",
            "{ not a record",
            #"{"timestamp":"no time","eventMessage":"x"}"#,
            try Self.line(Self.reportMessage, "13:35:15.667462"),
            try Self.line(Self.reportMessage, "14:10:00.000000")
        ].joined(separator: "\n") + "\n", to: paths.feed)

        let format = ISO8601DateFormatter()
        func at(_ time: String) throws -> Date { try #require(format.date(from: "2026-11-29T\(time)-07:00")) }
        let both = try MusicLogHelper.records(paths: paths, from: try at("13:35:00"), to: try at("13:36:00"))
        let events = try MusicDecoderEventParser.events(jsonArray: both)
        #expect(events.map(\.kind) == [.prebuffered, .reported])
        #expect(events.map(\.lifecycle) == ["<0x7bb728aa00|I/BPP.01>", "<0x7bb728aa00|I/BPP.01>"])
        #expect(events.last?.rate == 44_100 && events.last?.depth == 16)
        // The same array reads as the older parser's evidence: a report paired with its start.
        #expect(try MusicLogEvidenceReader.parse(both).contains { $0.source == .decoder && $0.rate == 44_100 })

        // A stretch that holds nothing is an empty array, not an error.
        let none = try MusicLogHelper.records(paths: paths, from: try at("15:00:00"), to: try at("16:00:00"))
        #expect(String(decoding: none, as: UTF8.self) == "[]")
        #expect(try MusicDecoderEventParser.events(jsonArray: none).isEmpty)
        // Only the later report.
        let later = try MusicLogHelper.records(paths: paths, from: try at("14:00:00"), to: try at("14:30:00"))
        #expect(try MusicDecoderEventParser.events(jsonArray: later).map(\.kind) == [.reported])

        // The stretch `log show` is asked for, as two moments with the same second of slack.
        let now = try at("13:35:10")
        let last = MusicLogEvidenceReader.Window.last(30).bounds(now: now)
        #expect(last.start == now.addingTimeInterval(-31) && last.end == now.addingTimeInterval(1))
        #expect(MusicLogEvidenceReader.Window.last(30).arguments == ["--last", "30s"])
        let between = MusicLogEvidenceReader.Window.between(try at("13:35:00"), try at("13:36:00"))
        #expect(between.arguments == ["--start", "2026-11-29 20:34:59+0000", "--end", "2026-11-29 20:36:01+0000"])
        #expect(between.bounds().start == (try at("13:34:59")))
        #expect(between.bounds().end == (try at("13:36:01")))
    }

    @Test func recordsAreReadFromTheEndOfTheFileAndComeBackInTheOrderTheyWereWritten() throws {
        let place = try Self.workspace()
        defer { try? FileManager.default.removeItem(at: place.folder) }
        let paths = place.paths
        try FileManager.default.createDirectory(
            at: paths.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755]
        )
        // Hours of records, with the stretch asked for at the end, as it nearly always is. The file
        // moved aside ends where the feed begins, and the daemon is in the middle of writing a line.
        try Self.write([
            try Self.line(Self.startMessage, "09:00:00.000000"),
            try Self.line(Self.startMessage, "13:34:59.900000")
        ].joined(separator: "\n") + "\n", to: paths.previous)
        let unfinished = String(try Self.line(Self.reportMessage, "13:35:20.000000").dropLast(12))
        try Self.write([
            "Filtering the log data using \"process == \"Music\"\"",
            try Self.line(Self.startMessage, "13:35:04.215039"),
            try Self.line(Self.reportMessage, "13:35:15.667462"),
            unfinished
        ].joined(separator: "\n"), to: paths.feed)

        let format = ISO8601DateFormatter()
        func at(_ time: String) throws -> Date { try #require(format.date(from: "2026-11-29T\(time)-07:00")) }
        func kinds(_ from: String, _ to: String) throws -> [MusicDecoderEvent.Kind] {
            try MusicDecoderEventParser.events(
                jsonArray: MusicLogHelper.records(paths: paths, from: try at(from), to: try at(to))
            ).map(\.kind)
        }
        // The line still being written is left out, and the array still reads.
        #expect(try kinds("13:35:00", "13:36:00") == [.prebuffered, .reported])
        // A stretch that reaches into the file moved aside takes its records from both, oldest first.
        let across = try MusicLogHelper.records(paths: paths, from: try at("13:34:59"), to: try at("13:36:00"))
        let times = try MusicDecoderEventParser.events(jsonArray: across).map(\.at)
        #expect(times.count == 3)
        #expect(times == times.sorted())
        // An old stretch is still found, past everything written since.
        #expect(try kinds("08:59:00", "09:01:00") == [.prebuffered])
        #expect(try kinds("10:00:00", "11:00:00").isEmpty)
    }

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [MusicDecoderEvent] = []
        private var states: [MusicDecoderFeed.State] = []

        func add(_ batch: [MusicDecoderEvent]) { lock.withLock { events.append(contentsOf: batch) } }
        func add(_ state: MusicDecoderFeed.State) { lock.withLock { states.append(state) } }
        var kinds: [MusicDecoderEvent.Kind] { lock.withLock { events.map(\.kind) } }
        var running: Bool { lock.withLock { states.last?.isRunning == true } }
    }

    @Test func feedFollowsTheHelpersFileFromItsEndAndThroughItsBeingMovedAside() throws {
        let place = try Self.workspace()
        defer { try? FileManager.default.removeItem(at: place.folder) }
        let paths = place.paths
        try FileManager.default.createDirectory(
            at: paths.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755]
        )
        // What was written before RateCue started is not played back as if it were happening now.
        try Self.write(try Self.line(Self.reportMessage, "13:00:00.000000") + "\n", to: paths.feed)
        func append(_ text: String) throws {
            let handle = try FileHandle(forWritingTo: paths.feed)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((text + "\n").utf8))
        }

        let command = MusicDecoderFeed.Command.following(.helper(paths))
        #expect(command.executable.path == "/usr/bin/tail")
        #expect(command.arguments == ["-n", "0", "-F", paths.feed.path])
        let direct = MusicDecoderFeed.Command.following(.systemLog)
        #expect(direct.executable.path == "/usr/bin/log")
        #expect(direct.arguments == ["stream", "--style", "ndjson", "--predicate", MusicDecoderEventParser.predicate])

        let collector = Collector()
        let feed = MusicDecoderFeed(
            source: { .helper(paths) }, onEvents: { collector.add($0) }, onState: { collector.add($0) }
        )
        feed.start()
        defer { feed.stopAndWait() }
        #expect(Self.wait { collector.running })
        #expect(feed.source == .helper(paths))
        // `tail` has to be at the end of the file before the first record is appended.
        Thread.sleep(forTimeInterval: 0.5)
        try append(try Self.line(Self.startMessage, "13:35:04.215039"))
        #expect(Self.wait { collector.kinds == [.prebuffered] })

        // The daemon moves the file aside and starts a new one: the feed goes on with the new one.
        try FileManager.default.moveItem(at: paths.feed, to: paths.previous)
        try Self.write("", to: paths.feed)
        try append(try Self.line(Self.reportMessage, "13:35:15.667462"))
        #expect(Self.wait { collector.kinds == [.prebuffered, .reported] })
    }

    // MARK: - Whether the daemon is still running

    @Test func aStoppedOrReplacedDaemonIsNoticedAndAnUnchangedOneCostsNoProcess() throws {
        var watch = MusicLogHelper.Watch()
        // Nothing known: launchd is asked.
        #expect(watch.daemon == nil && !watch.notRunning)
        #expect(watch.shouldAsk(now: 100, lastAsked: nil, exists: { _ in true }))
        // First seen running: nothing to say.
        #expect(watch.note(.running(pid: 412)) == .none)
        // While its process is there, launchd is not asked again, however long it has been.
        #expect(!watch.shouldAsk(now: 100_000, lastAsked: 100, exists: { $0 == 412 }))
        // The process is gone: ask.
        #expect(watch.shouldAsk(now: 101, lastAsked: 100, exists: { _ in false }))
        #expect(watch.note(.notRunning("not loaded")) == .stopped("not loaded"))
        #expect(watch.notRunning)
        // Still down, for another reason: said once, and asked about every fifteen seconds.
        #expect(watch.note(.notRunning("loaded, not running")) == .none)
        #expect(watch.daemon == .notRunning("loaded, not running"))
        #expect(!watch.shouldAsk(now: 110, lastAsked: 101, exists: { _ in true }))
        #expect(watch.shouldAsk(now: 116, lastAsked: 101, exists: { _ in true }))
        #expect(MusicLogHelper.Watch.retryInterval == 15)
        // Running again: records were missed while it was not.
        #expect(watch.note(.running(pid: 500)) == .resumed(pid: 500))
        #expect(!watch.notRunning)
        #expect(watch.note(.running(pid: 500)) == .none)
        // launchd started it again between two looks: another process, so records were missed.
        #expect(watch.note(.running(pid: 733)) == .resumed(pid: 733))

        // Looked at for the first time while it is down: that is said too.
        var late = MusicLogHelper.Watch()
        #expect(late.note(.notRunning("not loaded")) == .stopped("not loaded"))

        // This process exists; so does launchd's, which this account may not signal; one that has ended does not.
        #expect(MusicLogHelper.processExists(getpid()))
        #expect(MusicLogHelper.processExists(1))
        let ended = Process()
        ended.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try ended.run()
        ended.waitUntilExit()
        #expect(!MusicLogHelper.processExists(ended.processIdentifier))

        #expect(MusicLogHelper.stoppedLogLine("not loaded")
            == "Log helper: its service is not running (not loaded). No records arrive, and formats stay estimates until it runs.")
        #expect(MusicLogHelper.resumedLogLine(pid: 500).hasPrefix("Log helper: its service is running (PID 500) after a time it was not."))
        #expect(MusicLogHelper.notRunningMenuTitle == "⚠ The Log Helper Is Not Running…")
    }

    @Test func menuStatusSaysWhetherTheHelpersServiceIsRunningAndReadsSnapshotsWrittenBeforeIt() throws {
        func snapshot(logHelper: String? = nil) -> MenuDiagnosticsSnapshot {
            MenuDiagnosticsSnapshot(
                snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
                menuTitle: "≈44.1 kHz / —", certainty: "Music-reported rate, unverified", correlationScore: 0,
                correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
                correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil,
                decoderFeed: "live", displayRateHz: 44_100, displayLossy: false, certaintyLevel: "estimated",
                logHelper: logHelper
            )
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MenuDiagnosticsStore(directory: directory)
        for state in ["running", "notRunning"] {
            try store.write(snapshot(logHelper: state))
            #expect(try store.read().logHelper == state)
            // An assistant reads the same word.
            #expect(try FormatOutput.make(snapshot(logHelper: state))["logHelper"] as? String == state)
        }
        // An account that reads the log itself, and a build without the field: absent, and null to an assistant.
        try store.write(snapshot())
        #expect(try store.read().logHelper == nil)
        #expect(!(try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))).contains("logHelper"))
        let direct = try FormatOutput.make(snapshot())
        #expect(direct["logHelper"] is NSNull)
        // The key is in the tool's schema with the two words and null, and no other word is passed on.
        let properties = try #require(FormatOutput.schema["properties"] as? [String: Any])
        let words = try #require((properties["logHelper"] as? [String: Any])?["enum"] as? [Any])
        #expect(words.compactMap { $0 as? String } == ["running", "notRunning"] && words.contains { $0 is NSNull })
        #expect(try #require(FormatOutput.schema["required"] as? [String]).contains("logHelper"))
        #expect(throws: SnapshotError.self) { _ = try FormatOutput.make(snapshot(logHelper: "paused")) }
    }

    // MARK: - What is said

    @Test func statusSaysWhatIsInstalledAndWhereThisAccountReads() throws {
        #expect(MusicLogHelper.daemon(printed: "", status: 113) == .notRunning("not loaded"))
        let running = MusicLogHelper.daemon(
            printed: "system/org.ratecue.logfeed = {\n\tactive count = 1\n\tstate = running\n\n\tprogram = /bin/sh\n\tpid = 412\n}",
            status: 0
        )
        #expect(running == .running(pid: 412) && running.isRunning && running.text == "running (PID 412)")
        let stopped = MusicLogHelper.daemon(printed: "system/org.ratecue.logfeed = {\n\tstate = not running\n}", status: 0)
        #expect(stopped == .notRunning("loaded, not running") && !stopped.isRunning && stopped.text == "loaded, not running")
        // A launchctl that cannot be run is not a running daemon.
        #expect(MusicLogHelper.daemon(tools: .init(launchctl: "/nonexistent/launchctl")) == .notRunning("launchd could not be asked"))

        func status(installed: Bool, trusted: Bool, administrator: Bool) -> MusicLogHelper.Status {
            .init(
                installed: installed, feedTrusted: trusted, lastWriteAt: nil, daemon: "running (PID 412)",
                accountIsAdministrator: administrator, source: trusted && !administrator ? "helper" : "systemLog",
                feedPath: MusicLogHelper.Paths.system.feed.path
            )
        }
        #expect(status(installed: false, trusted: false, administrator: false).summary
            == "The log helper is not installed. This account is not an administrator, so formats stay estimates.")
        #expect(status(installed: false, trusted: false, administrator: true).summary
            == "The log helper is not installed. This account is an administrator and reads the system log itself.")
        #expect(status(installed: true, trusted: true, administrator: false).summary
            == "The log helper is installed (running (PID 412)), and RateCue reads Music's records through it.")
        #expect(status(installed: true, trusted: true, administrator: true).summary
            == "The log helper is installed (running (PID 412)). This account is an administrator and reads the system log itself.")
        #expect(status(installed: true, trusted: false, administrator: false).summary.contains("missing or is not one only root can write"))

        let place = try Self.workspace()
        defer { try? FileManager.default.removeItem(at: place.folder) }
        #expect(MusicLogHelper.briefStatus(paths: place.paths, accountIsAdministrator: false) == "not installed")
        try Self.write("", to: place.paths.plist)
        #expect(MusicLogHelper.briefStatus(paths: place.paths, accountIsAdministrator: true)
            == "installed; not used, because this account reads the system log itself")
        #expect(MusicLogHelper.briefStatus(paths: place.paths, accountIsAdministrator: false)
            == "installed, but its file is missing or is not one only root can write")
        try FileManager.default.createDirectory(
            at: place.paths.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755]
        )
        try Self.write("", to: place.paths.feed)
        #expect(MusicLogHelper.briefStatus(paths: place.paths, accountIsAdministrator: false)
            == "installed; Music's records are read through it")

        // The menu's line asks to be chosen, and what it opens names both ways out.
        #expect(MusicLogAccess.menuTitle.hasSuffix("…"))
        #expect(MusicLogHelper.optionsText.contains("Install the log helper") && MusicLogHelper.optionsText.contains("Users & Groups"))
        #expect(MusicLogHelper.installText.contains("/Library/Application Support/RateCue/decoder-feed.ndjson"))
        #expect(MusicLogHelper.installText.contains("org.ratecue.logfeed") && MusicLogHelper.installText.contains("as root"))
    }
}
