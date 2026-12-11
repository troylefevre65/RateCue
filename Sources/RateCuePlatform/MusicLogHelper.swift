// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The log helper, for an account that is not an administrator.
///
/// macOS lets only an administrator account read the system log. The helper is a launch daemon that
/// runs Apple's `log stream` with the predicate RateCue itself uses and appends each record to a file
/// that every account may read and only root may change. RateCue follows that file in place of the log.
///
/// The daemon takes no input: nothing an account can do changes what it runs. It is one property list
/// in `/Library/LaunchDaemons`, written once by an administrator, and its whole program is the text of
/// `daemonScript`. RateCue never runs anything as root after the installation.
public enum MusicLogHelper {
    public static let label = "org.ratecue.logfeed"
    static let feedName = "decoder-feed.ndjson"
    static let previousName = "decoder-feed.previous.ndjson"

    public struct Paths: Equatable, Sendable {
        public let plist: URL
        public let directory: URL
        /// The account that must own the directory and the files for RateCue to read them: root.
        let owner: UInt32

        public var feed: URL { directory.appendingPathComponent(MusicLogHelper.feedName) }
        public var previous: URL { directory.appendingPathComponent(MusicLogHelper.previousName) }

        public static let system = Paths(
            plist: URL(fileURLWithPath: "/Library/LaunchDaemons/\(MusicLogHelper.label).plist"),
            directory: URL(fileURLWithPath: "/Library/Application Support/RateCue"),
            owner: 0
        )
    }

    /// When the daemon moves the file aside and when it deletes the one it moved: a record is kept for
    /// between 12 and 24 hours of wall-clock time, however long the Mac sleeps. The file is also moved
    /// aside once it holds this many characters, so that nothing a process can log fills the disk:
    /// the two files together stay near 16 MB at most.
    struct Schedule: Equatable, Sendable {
        var rotateAfterMinutes = 720
        var deleteAfterMinutes = 720
        var checkEverySeconds = 600
        var maximumCharacters = 8_388_608
    }

    /// The programs the scripts run, by full path. Tests replace the two that need root.
    struct Tools: Equatable, Sendable {
        var log = "/usr/bin/log"
        var chown = "/usr/sbin/chown"
        var launchctl = "/bin/launchctl"
    }

    public enum Failure: LocalizedError, Equatable {
        case cancelled
        case failed(String)

        public var errorDescription: String? {
            switch self {
            case .cancelled: "The administrator's name and password were not given."
            case let .failed(reason): reason
            }
        }
    }

    // MARK: - What is installed

    /// A word for `sh`, whatever it holds.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The daemon's whole program. It appends each record `log stream` gives it to the feed, moves the
    /// feed aside when it is full, and in the background moves it aside when it is old and deletes the
    /// one moved before. Each record is appended by name, so the file can be moved at any moment.
    static func daemonScript(
        paths: Paths = .system, predicate: String = MusicDecoderEventParser.predicate,
        schedule: Schedule = Schedule(), tools: Tools = Tools()
    ) -> String {
        """
        umask 022
        d=\(quoted(paths.directory.path))
        f="$d/\(feedName)"
        p="$d/\(previousName)"
        /bin/mkdir -p "$d" || exit 1
        : >> "$f"
        (
          while :; do
            if [ -n "$(/usr/bin/find "$f" -Bmin +\(schedule.rotateAfterMinutes) 2>/dev/null)" ]; then /bin/mv -f "$f" "$p"; fi
            /usr/bin/find "$p" -mmin +\(schedule.deleteAfterMinutes) -delete 2>/dev/null
            : >> "$f"
            /bin/sleep \(schedule.checkEverySeconds)
          done
        ) &
        keeper=$!
        trap 'kill "$keeper" 2>/dev/null' EXIT
        n=$(/usr/bin/stat -f %z "$f" 2>/dev/null || echo 0)
        \(quoted(tools.log)) stream --style ndjson --predicate \(quoted(predicate)) | while IFS= read -r line; do
          printf '%s\\n' "$line" >> "$f"
          n=$((n + ${#line}))
          if [ "$n" -gt \(schedule.maximumCharacters) ]; then /bin/mv -f "$f" "$p"; n=0; fi
        done
        """
    }

    /// The launch daemon's property list, as the XML that is written to `/Library/LaunchDaemons`.
    static func propertyList(
        paths: Paths = .system, schedule: Schedule = Schedule(), tools: Tools = Tools()
    ) throws -> String {
        let job: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["/bin/sh", "-c", daemonScript(paths: paths, schedule: schedule, tools: tools)],
            "RunAtLoad": true,
            "KeepAlive": true
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
        let text = String(decoding: data, as: UTF8.self)
        return text.hasSuffix("\n") ? text : text + "\n"
    }

    private static let heredocEnd = "RATECUE_LOG_HELPER_PLIST"

    /// Stops the daemon if it is loaded and waits, up to five seconds, until launchd has let go of it.
    private static func stopLines(tools: Tools) -> [String] {
        let launchctl = quoted(tools.launchctl), service = "system/\(label)"
        return [
            "if \(launchctl) print \(service) >/dev/null 2>&1; then",
            "  \(launchctl) bootout \(service) 2>/dev/null || true",
            "  n=0",
            "  while \(launchctl) print \(service) >/dev/null 2>&1 && [ \"$n\" -lt 50 ]; do /bin/sleep 0.1; n=$((n+1)); done",
            "fi"
        ]
    }

    /// Everything the installation runs as root, as text an administrator can read first.
    public static func installScript(paths: Paths = .system) throws -> String {
        try installScript(paths: paths, schedule: Schedule(), tools: Tools())
    }

    static func installScript(paths: Paths, schedule: Schedule, tools: Tools) throws -> String {
        let xml = try propertyList(paths: paths, schedule: schedule, tools: tools)
        guard !xml.split(separator: "\n").contains(Substring(heredocEnd)) else {
            throw Failure.failed("The property list holds the line that ends it in the script.")
        }
        let directory = quoted(paths.directory.path), plist = quoted(paths.plist.path)
        let lines = [
            "# RateCue log helper: a launch daemon that appends Music's decoder records from the system log",
            "# to \(paths.feed.path), for an account that may not read the log itself.",
            "set -eu",
            "umask 022",
            "if [ -L \(directory) ]; then echo \(quoted("Nothing was installed: \(paths.directory.path) is a symbolic link.")) >&2; exit 1; fi"
        ] + stopLines(tools: tools) + [
            "/bin/mkdir -p \(directory)",
            "\(quoted(tools.chown)) root:wheel \(directory)",
            "/bin/chmod 755 \(directory)",
            "/bin/rm -f \(quoted(paths.feed.path)) \(quoted(paths.previous.path)) \(plist)",
            "/bin/cat > \(plist) <<'\(heredocEnd)'",
            xml + heredocEnd,
            "\(quoted(tools.chown)) root:wheel \(plist)",
            "/bin/chmod 644 \(plist)",
            "\(quoted(tools.launchctl)) bootstrap system \(plist)"
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    /// Everything the removal runs as root: the daemon, its property list and the records it kept.
    public static func removeScript(paths: Paths = .system) -> String {
        removeScript(paths: paths, tools: Tools())
    }

    static func removeScript(paths: Paths, tools: Tools) -> String {
        let lines = [
            "# Removes the RateCue log helper: its launch daemon, its property list and the records it kept.",
            "set -u"
        ] + stopLines(tools: tools) + [
            "/bin/rm -f \(quoted(paths.plist.path)) \(quoted(paths.feed.path)) \(quoted(paths.previous.path))",
            "/bin/rmdir \(quoted(paths.directory.path)) 2>/dev/null || true"
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Running it as an administrator

    /// AppleScript that hands the script to macOS, which asks for an administrator's name and
    /// password in its own dialog. RateCue is given neither.
    static func appleScript(running script: String, prompt: String, privileged: Bool = true) -> String {
        func literal(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        return "do shell script \(literal(script))"
            + (privileged ? " with prompt \(literal(prompt)) with administrator privileges" : "") + "\n"
    }

    private static func run(_ executable: String, arguments: [String] = [], input: String) throws -> (status: Int32, errors: String) {
        let process = Process()
        let stdin = Pipe(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = stdin
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try? stdin.fileHandleForWriting.close()
        let said = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: said.prefix(4096), as: UTF8.self))
    }

    /// What `osascript` wrote when the script did not finish: the person's refusal, or the reason.
    static func failure(osascriptErrors text: String) -> Failure {
        if text.contains("(-128)") { return .cancelled }
        var reason = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = reason.range(of: "execution error: ") { reason = String(reason[range.upperBound...]) }
        return .failed(reason.isEmpty ? "macOS did not run the script, and did not say why." : reason)
    }

    /// Runs a script as root. As root already, it is run as it is. Otherwise macOS asks for an
    /// administrator's name and password, and waits for as long as the person takes.
    static func runAsRoot(_ script: String, prompt: String) throws {
        if geteuid() == 0 {
            let result = try run("/bin/sh", input: script)
            guard result.status == 0 else {
                let reason = result.errors.trimmingCharacters(in: .whitespacesAndNewlines)
                throw Failure.failed(reason.isEmpty ? "The script ended with status \(result.status)." : reason)
            }
        } else {
            let result = try run("/usr/bin/osascript", input: appleScript(running: script, prompt: prompt))
            guard result.status == 0 else { throw failure(osascriptErrors: result.errors) }
        }
    }

    public static let installPrompt = "RateCue wants to install its log helper, which reads Music's decoder records from the system log."
    public static let removePrompt = "RateCue wants to remove its log helper."

    /// Installs the helper and waits, for up to five seconds, for the daemon to make its file.
    public static func install() throws {
        try runAsRoot(installScript(), prompt: installPrompt)
        let deadline = Date().addingTimeInterval(5)
        while !feedIsTrusted(), Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
    }

    public static func remove() throws {
        try runAsRoot(removeScript(), prompt: removePrompt)
    }

    // MARK: - Reading what it wrote

    /// Whether the item is what the helper makes: of that kind, owned by root, and writable by no one else.
    /// A symbolic link is neither kind.
    static func isTrusted(_ url: URL, kind: FileAttributeType, owner: UInt32) -> Bool {
        guard let found = try? FileManager.default.attributesOfItem(atPath: url.path),
              found[.type] as? FileAttributeType == kind,
              (found[.ownerAccountID] as? NSNumber)?.uint32Value == owner,
              let mode = (found[.posixPermissions] as? NSNumber)?.intValue else { return false }
        return mode & 0o022 == 0
    }

    /// Whether the feed is there and only root can have written it. RateCue reads no other feed:
    /// a record in it counts as one Music logged.
    public static func feedIsTrusted(paths: Paths = .system) -> Bool {
        isTrusted(paths.directory, kind: .typeDirectory, owner: paths.owner)
            && isTrusted(paths.feed, kind: .typeRegular, owner: paths.owner)
    }

    private struct Stamp: Decodable {
        let timestamp: String
        let eventMessage: String
    }

    /// How far out of order two neighbouring records of the file may be. The daemon appends them as
    /// the log gives them, which is in order of time to well within this.
    static let recordOrderSlack: TimeInterval = 5

    /// The records the helper kept for a stretch of time, as the one array `log show --style json`
    /// gives, so that the same parsers read both.
    ///
    /// The file is read from its end, and the reading stops at the first record older than the
    /// stretch: what is asked for is nearly always the last minute of a file that holds hours. Only
    /// the time of a record is looked at on the way; a record that is kept is decoded as before.
    static func records(paths: Paths = .system, from start: Date, to end: Date) throws -> Data {
        guard feedIsTrusted(paths: paths) else {
            throw Failure.failed("The log helper's file is missing, or is not one only root can write.")
        }
        let formatter = MusicDecoderEventParser.timestampFormatter()
        let decoder = JSONDecoder()
        let oldest = start.addingTimeInterval(-recordOrderSlack)
        var kept: [Data] = []
        var reachedStart = false
        for file in [paths.feed, paths.previous] where !reachedStart {
            guard isTrusted(file, kind: .typeRegular, owner: paths.owner),
                  let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { continue }
            var upper = data.endIndex
            while upper > data.startIndex {
                let lower = data[data.startIndex..<upper].lastIndex(of: 0x0A).map { data.index(after: $0) }
                    ?? data.startIndex
                let line = data[lower..<upper]
                upper = lower > data.startIndex ? data.index(before: lower) : data.startIndex
                // A line the daemon is still writing has no end yet.
                guard line.first == UInt8(ascii: "{"), line.last == UInt8(ascii: "}"),
                      line.count <= MusicDecoderFeed.maximumLineLength,
                      let at = time(of: line, formatter: formatter) else { continue }
                if at < oldest {
                    reachedStart = true
                    break
                }
                guard at >= start, at <= end, (try? decoder.decode(Stamp.self, from: line)) != nil else { continue }
                kept.append(Data(line))
            }
        }
        var array = Data("[".utf8)
        array.append(contentsOf: kept.reversed().joined(separator: Data(",".utf8)))
        array.append(Data("]".utf8))
        return array
    }

    private static let timestampKey = Data(#""timestamp":""#.utf8)

    /// The time of one record, read from its `timestamp` without decoding the rest of it. A quotation
    /// mark inside a JSON string is escaped, so the key as written here is the record's own.
    private static func time(of line: Data, formatter: DateFormatter) -> Date? {
        guard let key = line.range(of: timestampKey),
              let close = line[key.upperBound...].firstIndex(of: UInt8(ascii: "\"")) else { return nil }
        return formatter.date(from: String(decoding: line[key.upperBound..<close], as: UTF8.self))
    }

    // MARK: - Status

    public struct Status: Equatable, Sendable, Encodable {
        /// The launch daemon's property list is in `/Library/LaunchDaemons`.
        public let installed: Bool
        /// The file is there, owned by root and writable by no one else.
        public let feedTrusted: Bool
        /// When the helper last wrote a record, or made the file.
        public let lastWriteAt: Date?
        /// launchd's word for the daemon: `running (PID 412)`, `loaded, not running` or `not loaded`.
        public let daemon: String
        public let accountIsAdministrator: Bool
        /// Where this account's RateCue reads Music's records: `systemLog` or `helper`.
        public let source: String
        public let feedPath: String

        public var summary: String {
            if !installed {
                return accountIsAdministrator
                    ? "The log helper is not installed. This account is an administrator and reads the system log itself."
                    : "The log helper is not installed. This account is not an administrator, so formats stay estimates."
            }
            if accountIsAdministrator {
                return "The log helper is installed (\(daemon)). This account is an administrator and reads the system log itself."
            }
            return feedTrusted
                ? "The log helper is installed (\(daemon)), and RateCue reads Music's records through it."
                : "The log helper is installed (\(daemon)), but its file is missing or is not one only root can write."
        }
    }

    /// What launchd says of the daemon.
    public enum Daemon: Equatable, Sendable {
        case running(pid: Int32)
        /// `not loaded`, or `loaded, not running`.
        case notRunning(String)

        public var text: String {
            switch self {
            case let .running(pid): "running (PID \(pid))"
            case let .notRunning(why): why
            }
        }

        public var isRunning: Bool {
            if case .running = self { return true }
            return false
        }
    }

    /// `launchctl print system/<label>`, read.
    static func daemon(printed text: String, status: Int32) -> Daemon {
        guard status == 0 else { return .notRunning("not loaded") }
        if text.contains("state = running"),
           let pid = text.firstMatch(of: #/\n\s*pid = ([0-9]+)/#).flatMap({ Int32($0.1) }) {
            return .running(pid: pid)
        }
        return .notRunning("loaded, not running")
    }

    /// Asks launchd whether the daemon is running: one short process, and no administrator is needed.
    public static func daemon() -> Daemon {
        daemon(tools: Tools())
    }

    static func daemon(tools: Tools) -> Daemon {
        let printed = Process()
        let output = Pipe()
        printed.executableURL = URL(fileURLWithPath: tools.launchctl)
        printed.arguments = ["print", "system/\(label)"]
        printed.standardOutput = output
        printed.standardError = FileHandle.nullDevice
        guard (try? printed.run()) != nil else { return .notRunning("launchd could not be asked") }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        printed.waitUntilExit()
        return daemon(printed: text, status: printed.terminationStatus)
    }

    /// Whether a process with that identifier exists. The signal sent is none at all: a process this
    /// account may not signal, as root's is, answers "not permitted", and one that is gone "no such process".
    public static func processExists(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// What RateCue remembers of the daemon between looks, while it reads through the helper.
    ///
    /// The file is there whether or not anything is writing it, so the file alone cannot say that
    /// records have stopped. A daemon that is not running, or that is another process than it was,
    /// means records Music logged in between are not in the file.
    public struct Watch: Equatable, Sendable {
        public enum Change: Equatable, Sendable {
            case none
            /// It is not running, and was running or had not been looked at.
            case stopped(String)
            /// It is running after it was not, or as another process than before.
            case resumed(pid: Int32)
        }

        /// How often launchd is asked about a daemon that is not running.
        public static let retryInterval: TimeInterval = 15
        public private(set) var daemon: Daemon?

        public init() {}

        public var notRunning: Bool {
            if case .notRunning = daemon { return true }
            return false
        }

        public mutating func note(_ found: Daemon) -> Change {
            defer { daemon = found }
            switch (daemon, found) {
            case let (.running?, .notRunning(why)), let (nil, .notRunning(why)): return .stopped(why)
            case let (.notRunning?, .running(pid)): return .resumed(pid: pid)
            case let (.running(before)?, .running(pid)) where before != pid: return .resumed(pid: pid)
            default: return .none
            }
        }

        /// Whether launchd has to be asked now. A running daemon is asked about again only when its
        /// process is gone, and seeing that starts no process. One that is not running is asked about
        /// every fifteen seconds.
        public func shouldAsk(
            now: TimeInterval, lastAsked: TimeInterval?, exists: (Int32) -> Bool = MusicLogHelper.processExists
        ) -> Bool {
            switch daemon {
            case nil: true
            case let .running(pid): !exists(pid)
            case .notRunning: lastAsked.map { now - $0 >= Self.retryInterval } ?? true
            }
        }
    }

    public static func status() -> Status {
        status(paths: .system, tools: Tools())
    }

    static func status(paths: Paths, tools: Tools) -> Status {
        let daemon = daemon(tools: tools).text
        let administrator = MusicLogAccess.accountIsAdministrator
        let trusted = feedIsTrusted(paths: paths)
        let written = (try? FileManager.default.attributesOfItem(atPath: paths.feed.path))?[.modificationDate] as? Date
        return Status(
            installed: FileManager.default.fileExists(atPath: paths.plist.path), feedTrusted: trusted,
            lastWriteAt: trusted ? written : nil, daemon: daemon, accountIsAdministrator: administrator,
            source: MusicLogAccess.source(accountIsAdministrator: administrator, helper: paths) == .systemLog
                ? "systemLog" : "helper",
            feedPath: paths.feed.path
        )
    }

    /// The same in a few words and without asking launchd, for the diagnostics text.
    public static func briefStatus(
        paths: Paths = .system, accountIsAdministrator: Bool = MusicLogAccess.accountIsAdministrator
    ) -> String {
        guard FileManager.default.fileExists(atPath: paths.plist.path) else { return "not installed" }
        if accountIsAdministrator { return "installed; not used, because this account reads the system log itself" }
        return feedIsTrusted(paths: paths)
            ? "installed; Music's records are read through it"
            : "installed, but its file is missing or is not one only root can write"
    }

    // MARK: - Words for the menu, its alerts and the command line

    public static let notRunningMenuTitle = "⚠ The Log Helper Is Not Running…"
    public static let notRunningToolTip = "RateCue reads Music's records through the log helper, and its "
        + "system service is not running. No records arrive, so formats stay estimates. Choose this to "
        + "see its state and to install it again, which starts it."
    public static func stoppedLogLine(_ why: String) -> String {
        "Log helper: its service is not running (\(why)). No records arrive, and formats stay estimates until it runs."
    }
    public static func resumedLogLine(pid: Int32) -> String {
        "Log helper: its service is running (PID \(pid)) after a time it was not. "
            + "What Music logged in that time is missing; following its file afresh."
    }

    public static let menuToolTip = "For an account that is not an administrator: a system service that "
        + "keeps Music's decoder records where RateCue can read them. Shows whether it is installed, "
        + "and installs or removes it."
    public static let aboutText = """
        macOS lets only an administrator account read the system log, where Music writes the records \
        RateCue confirms a format from. The log helper is a system service that keeps those records, for \
        up to a day, in a file any account on this Mac can read and only the system can change. \
        Installing or removing it needs an administrator's name and password, which macOS asks for itself.
        """
    public static let afterInstallText = "The next track Music queues can be confirmed. A track that was "
        + "already queued stays an estimate until it ends."

    public static let optionsTitle = "RateCue cannot confirm formats from this account"
    public static let optionsText = """
        RateCue confirms a format from the records Music writes to the system log, and macOS lets only an \
        administrator account read that log. This account is not one, so every format stays an estimate.

        There are two ways to change that.

        Install the log helper. A system service runs Apple's log tool with RateCue's filter for Music and \
        keeps the matching records, for up to a day, in a file that only the system can change. Any account \
        on this Mac can read that file. macOS asks for an administrator's name and password once, to \
        install it. This account stays as it is.

        Or use an administrator account. In System Settings → Users & Groups an administrator can turn on \
        “Allow this user to administer this computer” for this account. Log out and in afterwards.
        """
    public static let installTitle = "Install the RateCue log helper?"
    public static var installText: String {
        """
        This adds one system service, \(label), that starts with the Mac and runs as root. It runs Apple's \
        log tool with RateCue's filter for Music and appends the matching records to
        \(Paths.system.feed.path)

        The records say when Music started, buffered and skipped a track and in what format. They hold no \
        title. Any account on this Mac can read the file, only the system can change it, and a record is \
        kept for a day at most. The service takes no input from RateCue or from any account.

        macOS will now ask for an administrator's name and password. RateCue is not given them. \
        “RateCue log-helper script install” prints exactly what is run, and Music Evidence → Log Helper… \
        removes it again.
        """
    }
}
