// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation

public enum RateCueCLI {
    static let usage = """
    RateCue CLI
    Usage: RateCue <command>

      --help                                       Show this list of commands. Behind a command it does the
                                                    same, and the command is not carried out.
      --version                                    Show the application version and build.
      --credits                                    Show the bundled credits and notices.
      devices                                      List Core Audio outputs as JSON.
      config show                                  Read RateCue preferences as JSON.
      config set [options]                         Update RateCue preferences.
        --device <uid|exact-name|none>         The device RateCue shows and sets. It does not change where
                                               Music plays.
        --local-audio <file-or-folder> | --clear-local-audio
                                               Let RateCue read the header of that file, or of the files in
                                               that folder, so that a local lossless track is confirmed
                                               from the file itself; or stop reading them.
        --monitor-music <on|off>               Follow the track Music is playing and show its format
                                               (default off). The switching options need it on.
        --auto-switch <on|off>                 Set the device's sample rate when the rate read from the
                                               header of an authorized local file differs from it
                                               (default off). It does not set the bit depth.
        --midi-setup-switcher <on|off>         Beta: switch the selected device before the track-start deadline.
                                               Turned on, it acts at once, for the track that plays.
        --midi-match-bit-depth <on|off>        Let that switcher also set the device's output bit depth (default on).
                                               Turned on, it acts at once, for the track that plays.
        --midi-depth-room <on|off>             With --midi-match-bit-depth on: give the device at least 24 bits
                                               when available for a track Music turns down or up, to reduce
                                               the risk of losing precision. The device is then not at the
                                               track's own bit depth (default off). It acts at once, for the
                                               track that plays.
        --midi-switch-ahead <off|0...1000>     Beta: write the next track's buffered format this many
                                               milliseconds before the predicted track end.
        --midi-switch-pause <on|off>           Beta: pause Music a tenth of a second before the track
                                               ends for that write, wherever --midi-switch-ahead is set,
                                               and start it at the next track once the device has
                                               changed (default off).
        --midi-switch-step-up <on|off>         Beta: when Music starts a track in a lesser stream than
                                               the best it listed, set the device for the best one at
                                               the start of the track (default off).
        --show-rate <on|off>                   Show the sample rate in the menu bar (default on).
        --show-depth <on|off>                  Show the bit depth in the menu bar (default on).
        --show-mark <on|off>                   Show RateCue's mark, the waveform and the ring, in the menu bar
                                               (default on).
        --automatic-update-check <on|off>      Ask GitHub once a day whether a newer release is published
                                               (default off).
        --presentation-mode <on|off>           Keep the display awake, and the screen saver away, while
                                               Music is playing (default off). Needs --monitor-music on.
        --keep-alerts-off-output <on|off>      When macOS plays alerts and sound effects through the device
                                               chosen with --device, send them to the Mac's built-in
                                               output (default on).
        --auto-read-panel <on|off>             Beta: lets the menu app operate Music's Lossless panel.
        --developer-mode <on|off>              Enable the StreamWatch developer status/control surface.
      authorize-music                              Request Music Automation access explicitly.
      status                                       Read a fresh Music and device snapshot as JSON.
      menu-status                                  Read the running menu app's latest diagnostics.
      menu-tooltips                                Print what each row of the menu says when the pointer rests
                                                    on it, with the command that does the same, as JSON.
      check-for-updates                            Ask GitHub for the newest release and compare it with this
                                                    version. Installs nothing.
      assess-first-track <trace.json> [--deadline-ms <N>] [--timeline]
                                                    Assess an exported trace offline; no live collection.
      first-track-trace restart                    Restart capture in a trace-enabled menu app.
      first-track-trace stop                       Stop capture and drop its buffer.
      first-track-trace export [<output.json>]     Export that app's current trace to a file or stdout.
      first-track-trace capture <output.json> [--deadline-ms <N>] [--timeout-s <N>]
                                                    Restart, wait for playback to cover the deadline, export and assess.
      app logs                                     Read the running menu app's session log.
      app diagnostics                              Read its diagnostics text and access state.
      app qualification-snapshot                   Read its qualification snapshot.
      app login-item [status|on|off]               Read or change Launch at Login.
      app quit                                     Quit the running menu app.
      developer status                             Read StreamWatch collector, agent and model status.
      developer control <collector|agent> <start|stop|restart>
                                                    Control one user LaunchAgent after Developer Mode is on.
      developer report [--open]                    Say where the StreamWatch report is, whether it can be read
                                                    and how old it is. --open opens it.
      developer masters [--open]                   The same for StreamWatch's page of the week's masters: which
                                                    tracks were mastered loudest, and which most dynamically.
      developer model check                        Ask the endpoint in use whether it answers and offers the
                                                    model. Exit code 0 means ready.
      developer model list                         List the models saved for the StreamWatch agent.
      developer model add --name <name> --url <endpoint> --model <id> [options]
                                                    Save a model for the StreamWatch agent.
        --key-stdin                                Read the API key from standard input, never from an argument.
        --anthropic-login                          Sign in with the Anthropic CLI's login ('ant auth login'); no key is stored.
        --disable-thinking <on|off>                For local servers that accept that chat-template option.
        --cycle-pause <seconds>                    Rest between research cycles; the spending throttle.
        --allow-internet                           Required for an endpoint outside this Mac and network.
      developer model edit <name> [options]        Change a saved model: --name <new-name>, --url, --model,
                                                    --disable-thinking, --cycle-pause, --key-stdin, --clear-key,
                                                    --anthropic-login, --allow-internet. The model in use is
                                                    applied to the agent again. A saved key stays with its
                                                    host: --url to another host removes it.
      developer model use <name> [--allow-internet]
                                                    Point the agent at a saved model and restart it.
      developer model models <name>                List the models that endpoint offers.
      developer model remove <name>                Delete a saved model and its key.
      remote status                                Read RateCue Remote's helper: whether it is installed and
                                                    running, the remotes paired with it, and whether this
                                                    RateCue can manage it.
      remote handsets                              List the remotes paired with the helper.
      remote pair                                  Have the helper open a pairing for one remote, print its
                                                    link and the digits to type, and wait until a remote pairs
                                                    or the pairing runs out. Exit code 0 means a remote paired.
      remote forget <handset-id>                   Remove a paired remote. Its token stops working at once.
      remote control <start|stop|restart>          Control the helper's user LaunchAgent.
      log-format                                   Read current Music format events from unified logs.
      decoder-status [--last <seconds>]            Read Music's decoder lifecycles from unified logs: what is
                                                    rendering and what is buffered or queued next.
      log-helper [status|install|remove]           For an account that is not an administrator, which macOS
                                                    does not let read the system log: a system service that
                                                    keeps Music's decoder records in a file RateCue reads.
                                                    install and remove ask macOS for an administrator's name
                                                    and password, or run as they are under sudo.
      log-helper script <install|remove>           Print exactly what install or remove runs as root.
      probe-format [--panel|--fresh-panel]         Read unqualified Music format evidence without switching.
      playback <play|pause|next>                   Send one playback command to the running Music app.
      check --rate <Hz> --depth <bits> [options]    Check the current source format and Music output.
        --device <uid|exact-name>                  Defaults to the saved preferred device.
        --device-rate <Hz>                         Also check the device's nominal rate.
      test-fixture --kit <folder> [options]        Play and verify the 96 kHz / 24-bit test fixture once.
        --device <uid|exact-name>                  Defaults to the saved preferred device.
        --allow-interrupt                          Allow replacing active or paused playback.
      test-switch --kit <folder> --device <uid|exact-name> --allow-rate-write
                                                    Run a guarded 44.1 -> 96 -> 44.1 kHz lab trial.

      --make-qualification-kit <new-folder>        Generate and validate the fixture kit.
      --make-fixtures <new-folder>                  Generate the short fixture set.
      --compare-pcm <reference> <candidate> [--offset-frames <N>]
                                                    Compare complete stereo sample windows of two files offline.
      --diagnose                                   Print a human-readable output-device list.

    Run the executable without arguments to open RateCue. Status and check do not start Music,
    play tracks, request permissions, or change audio settings; they do not include amber panel
    estimates. Use probe-format for unqualified Music evidence. Playback and fixture trials
    can change playback; test-switch can change the selected device's rate.
    Device lists and configuration output can contain device identifiers or local paths.
    Check exit codes:
    0 = all assertions matched, 1 = mismatch or unavailable evidence, 2 = invalid invocation.
    """

    private struct CommandError: LocalizedError {
        let message: String
        let exitCode: Int32

        init(_ message: String, exitCode: Int32 = 2) {
            self.message = message
            self.exitCode = exitCode
        }

        var errorDescription: String? { message }
    }

    private struct DeviceInfo: Encodable {
        struct Range: Encodable {
            let minimumHz: Double
            let maximumHz: Double
        }

        let uid: String
        let name: String
        let nominalRateHz: Int?
        let rateSettable: Bool
        let availableRates: [Range]
        /// The single output stream's physical bit depth; absent when the device has no or several streams.
        let bitDepth: Int?
        /// Integer depths the stream can take at the current rate without changing channels or mixing mode.
        let availableBitDepths: [Int]
        let bitDepthSettable: Bool
        /// True for the Mac's own output, such as its speakers.
        let builtIn: Bool
        /// True for the device macOS plays alerts and sound effects through.
        let playsAlerts: Bool

        init(_ device: OutputDevice, alerts: UInt32?) {
            uid = device.uid
            name = device.name
            nominalRateHz = device.nominalRate
            rateSettable = device.isRateSettable
            availableRates = device.availableRates.map { Range(minimumHz: $0.lowerBound, maximumHz: $0.upperBound) }
            bitDepth = device.physicalFormat?.bitDepth
            availableBitDepths = device.nominalRate.map(device.bitDepths(at:)) ?? []
            bitDepthSettable = !availableBitDepths.isEmpty
            builtIn = device.isBuiltIn
            playsAlerts = device.objectID == alerts
        }
    }

    private struct DecoderStatus: Encodable {
        /// A better stream Music set aside when it chose the stream it starts an item in, by its
        /// record of that choice. Music is expected to switch the item to it some seconds into the track.
        struct SetAside: Encodable {
            let rateHz: Int
            let bitDepth: Int
            /// The lesser stream Music chose. Both are absent for a stream that is not lossless.
            let chosenRateHz: Int?
            let chosenBitDepth: Int?
            let at: Date

            init(_ aside: DecoderLifecycleTracker.SetAside) {
                rateHz = aside.rate
                bitDepth = aside.depth
                chosenRateHz = aside.chosenRate
                chosenBitDepth = aside.chosenDepth
                at = aside.at
            }
        }

        /// How loud an item is on average and in its loudest three seconds, in LUFS, and its highest peak in
        /// dB from full scale, as Music holds them.
        struct Master: Encodable {
            let loudness: Double
            let loudestPassage: Double?
            let truePeak: Double?

            init(_ master: TrackMaster) {
                loudness = master.loudness
                loudestPassage = master.loudestPassage
                truePeak = master.truePeak
            }
        }

        struct Format: Encodable {
            let lifecycle: String
            let rateHz: Int
            let bitDepth: Int?
            /// True when the item's label and its report both say Dolby Atmos, or the report does and
            /// the label was not seen. Such a report has no bit depth.
            let dolbyAtmos: Bool
            /// What Music multiplies the item's samples by to even out its loudness, in percent: 100
            /// leaves them alone. Absent when that record was not in the window, or is not among those
            /// an older log helper keeps.
            let soundCheckLevel: Int?
            /// How the item was mastered: absent when that record was not in the window, or is not among
            /// those an older log helper keeps.
            let master: Master?
            let at: Date
            let since: Date?
            /// Absent when Music set nothing aside for the item, and once it has chosen again.
            let setAside: SetAside?
        }

        struct Next: Encodable {
            let stage: String
            let lifecycle: String
            let rateHz: Int
            let bitDepth: Int
            let since: Date
            let changesCurrentItem: Bool
            /// Absent when Music set nothing aside for the item.
            let setAside: SetAside?
        }

        struct NextDolbyAtmos: Encodable {
            let stage: String
            let lifecycle: String
            let since: Date
            let changesCurrentItem: Bool
        }

        struct FileReport: Encodable {
            let lifecycle: String
            let codec: String
            /// Absent when the audio queue of the item's pipeline was not in the window.
            let rateHz: Int?
            /// Absent when the codec's code is not one RateCue knows.
            let lossy: Bool?
            /// The position at which the file player scheduled the item's end. Absent when that
            /// record was not in the window, or is not among the records the log helper relays.
            let scheduledEndSeconds: Double?
            /// As for a decoder report.
            let soundCheckLevel: Int?
            let master: Master?
            let at: Date
        }

        let parserVersion = MusicDecoderEventParser.version
        let windowSeconds: Int
        let recordCount: Int
        let lifecycleCount: Int
        /// The item whose decoder report is the most recent. Not attributed to a track by this command.
        let latestReport: Format?
        let upcoming: Next?
        /// What plays next when it is a Dolby Atmos stream, whose label gives no rate. `upcoming` is
        /// then absent.
        let upcomingDolbyAtmos: NextDolbyAtmos?
        /// The most recent item Music's file player reported. Absent when the window has none. Not
        /// attributed to a track by this command.
        let latestFilePlayerReport: FileReport?
    }

    private struct Observation: Encodable {
        let message: String
        let playbackState: String?
        let sourceRateHz: Int?
        let sourceBitDepth: Int?
        let activeOutputs: [DeviceInfo]
        let preferredOutput: DeviceInfo?
        let monitorMusicEnabled: Bool
        /// Music's own volume, 0 to 100, read now. Absent when Music could not be read.
        let musicVolume: Int?

        @MainActor
        init(sample: PlaybackSample, settings: RateCueSettings) {
            message = sample.message
            playbackState = sample.playback?.state.rawValue
            sourceRateHz = sample.format?.rate
            sourceBitDepth = sample.format?.depth
            let alerts = AudioHardware.alertsOutput()
            activeOutputs = sample.activeOutputs.map { DeviceInfo($0, alerts: alerts) }
            preferredOutput = sample.preferredOutput(uid: settings.preferredOutputUID).map { DeviceInfo($0, alerts: alerts) }
            monitorMusicEnabled = settings.monitorMusic
            musicVolume = sample.playback == nil ? nil
                : RateCueCLI.musicPID.flatMap { (try? MusicObserver.soundVolume(pid: $0)) ?? nil }
        }
    }

    struct UpdateReport: Encodable, Equatable {
        let currentVersion: String
        let newestVersion: String?
        let updateAvailable: Bool
        let page: String

        init(_ outcome: UpdateCheck.Outcome) {
            switch outcome {
            case let .available(release, current):
                currentVersion = current.description
                newestVersion = release.version.description
                updateAvailable = true
                page = release.page.absoluteString
            case let .current(current, newest):
                currentVersion = current.description
                newestVersion = newest?.version.description
                updateAvailable = false
                page = (newest?.page ?? UpdateCheck.releasesPage).absoluteString
            }
        }
    }

    private struct CheckResult: Encodable {
        let passed: Bool
        let issues: [String]
        let observation: Observation
    }

    /// True where the words ask for the list of commands: `help` first, or `--help` or `-h` anywhere among them.
    /// The list is shown then and the command is not carried out, so `devices --help` lists no device.
    public static func asksForHelp(_ args: [String]) -> Bool {
        args.first == "help" || args.contains("--help") || args.contains("-h")
    }

    @MainActor
    public static func run(_ args: [String]) -> Int32 {
        guard !asksForHelp(args) else {
            print(usage)
            return 0
        }
        let store = SettingsStore()
        do {
            switch args.first {
            case "version", "--version":
                try requireArgumentCount(args, 1)
                print(try AppInformation().versionDescription)
            case "credits", "--credits":
                try requireArgumentCount(args, 1)
                print(try AppInformation.credits())
            case "devices":
                try requireArgumentCount(args, 1)
                let alerts = AudioHardware.alertsOutput()
                try printJSON(connectedDevices().map { DeviceInfo($0, alerts: alerts) })
            case "config":
                switch args.dropFirst().first {
                case "show":
                    try requireArgumentCount(args, 2)
                case "set":
                    let edits = try configurationEdits(Array(args.dropFirst(2)), devices: connectedDevices)
                    try store.apply(edits)
                default:
                    throw CommandError("Use 'config show' or 'config set'.")
                }
                try printJSON(store.read())
            case "authorize-music":
                try requireArgumentCount(args, 1)
                guard let pid = musicPID else { throw CommandError("Open Music before requesting Automation access.", exitCode: 1) }
                let status = MusicObserver.requestPermission(pid: pid)
                guard status == 0 else {
                    throw CommandError("Music Automation unavailable (\(status)). Review System Settings > Privacy & Security > Automation for this launcher.",
                                       exitCode: 1)
                }
                print("Music Automation is authorized for this launcher.")
            case "status":
                try requireArgumentCount(args, 1)
                let settings = try store.read()
                try printJSON(Observation(sample: observe(settings), settings: settings))
            case "menu-status":
                try requireArgumentCount(args, 1)
                let snapshot = try MenuDiagnosticsStore().read()
                guard snapshot.schemaVersion == 2 else {
                    throw CommandError("Unsupported menu diagnostics schema \(snapshot.schemaVersion).", exitCode: 1)
                }
                guard validMenuSnapshot(snapshot, now: Date()) else {
                    throw CommandError("Menu diagnostics are stale or no longer belong to a running RateCue app.", exitCode: 1)
                }
                try printJSON(snapshot, dateEncodingStrategy: .iso8601)
            case "menu-tooltips":
                try requireArgumentCount(args, 1)
                try printJSON(MenuCommands.Report())
            case "check-for-updates":
                try requireArgumentCount(args, 1)
                switch UpdateCheck.run(currentVersion: try AppInformation().version) {
                case let .success(outcome): try printJSON(UpdateReport(outcome))
                case let .failure(failure): throw CommandError(failure.localizedDescription, exitCode: 1)
                }
            case "assess-first-track":
                let usage = "Use assess-first-track <trace.json> [--deadline-ms <1...120000>] [--timeline]."
                guard args.count >= 2 else { throw CommandError(usage) }
                var deadline = 10_000
                var timeline = false
                var options = args.dropFirst(2)
                while let option = options.popFirst() {
                    switch option {
                    case "--timeline" where !timeline: timeline = true
                    case "--deadline-ms":
                        guard let value = options.popFirst().flatMap({ Int($0) }), (1...120_000).contains(value) else {
                            throw CommandError("--deadline-ms must be an integer from 1 to 120000.")
                        }
                        deadline = value
                    default: throw CommandError(usage)
                    }
                }
                do {
                    let trace = try FirstTrackTrace.read(from: URL(fileURLWithPath: args[1]))
                    try printJSON(FirstTrackAssessment.assess(
                        trace, deadlineMilliseconds: deadline, includeTimeline: timeline
                    ))
                } catch {
                    throw CommandError("First-track trace is unreadable, oversized, malformed, or unsupported.", exitCode: 1)
                }
            case "first-track-trace":
                let usage = "Use first-track-trace restart | stop | export [<output.json>] | "
                    + "capture <output.json> [--deadline-ms <1...120000>] [--timeout-s <1...3600>]."
                func save(_ trace: FirstTrackTrace, to path: String) throws {
                    do { try trace.encoded().write(to: URL(fileURLWithPath: path), options: .atomic) } catch {
                        throw CommandError("Could not write the trace to the selected file.", exitCode: 1)
                    }
                }
                func trace(restart: Bool = false) throws -> FirstTrackTrace {
                    do { return try FirstTrackTrace.request(restart: restart) } catch { throw appFailure(error) }
                }
                switch args.dropFirst().first {
                case "restart" where args.count == 2:
                    _ = try trace(restart: true)
                    print("First-track capture restarted; waiting for playback.")
                case "stop" where args.count == 2:
                    _ = try appRequest(.traceStop)
                    print("First-track capture stopped and its buffer dropped.")
                case "export" where args.count <= 3:
                    let trace = try trace()
                    if args.count == 3 {
                        try save(trace, to: args[2])
                    } else {
                        FileHandle.standardOutput.write(try trace.encoded() + Data([10]))
                    }
                case "capture" where args.count >= 3:
                    var deadline = 10_000
                    var timeout = 600
                    var options = args.dropFirst(3)
                    while let option = options.popFirst() {
                        guard let value = options.popFirst().flatMap({ Int($0) }) else { throw CommandError(usage) }
                        switch option {
                        case "--deadline-ms" where (1...120_000).contains(value): deadline = value
                        case "--timeout-s" where (1...3_600).contains(value): timeout = value
                        default: throw CommandError(usage)
                        }
                    }
                    var capture = try trace(restart: true)
                    let giveUp = Date().addingTimeInterval(TimeInterval(timeout))
                    while !capture.covers(deadlineMilliseconds: deadline) {
                        guard Date() < giveUp else {
                            throw CommandError(
                                "Playback did not cover the deadline within \(timeout) s; nothing was written.", exitCode: 1
                            )
                        }
                        Thread.sleep(forTimeInterval: 1)
                        capture = try trace()
                    }
                    try save(capture, to: args[2])
                    try printJSON(FirstTrackAssessment.assess(capture, deadlineMilliseconds: deadline))
                default: throw CommandError(usage)
                }
            case "app":
                let usage = "Use app logs | diagnostics | qualification-snapshot | login-item [status|on|off] | quit."
                let action: AppExchange.Action
                var argument: String?
                switch (args.dropFirst().first, args.count) {
                case ("logs", 2): action = .logs
                case ("diagnostics", 2): action = .diagnostics
                case ("qualification-snapshot", 2): action = .qualificationSnapshot
                case ("quit", 2): action = .quit
                case ("login-item", 2), ("login-item", 3):
                    action = .loginItem
                    argument = args.count == 3 ? args[2] : "status"
                    guard AppExchange.Action.loginItem.arguments!.contains(argument!) else { throw CommandError(usage) }
                default: throw CommandError(usage)
                }
                let result = try appRequest(action, argument: argument)
                guard JSONSerialization.isValidJSONObject(result) else {
                    throw CommandError("The RateCue menu app returned an invalid response.", exitCode: 1)
                }
                var data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
                data.append(10)
                FileHandle.standardOutput.write(data)
            case "remote":
                try remoteCommand(Array(args.dropFirst()))
            case "developer":
                let usage = "Use developer status | control <collector|agent> <start|stop|restart> | report [--open] | "
                    + "masters [--open] | model <list|check|add|edit|use|models|remove>."
                let settings = try store.read()
                guard settings.developerMode else {
                    throw CommandError(
                        "Developer Mode is off. Run 'RateCue config set --developer-mode on' first.",
                        exitCode: 1
                    )
                }
                let developer = StreamWatchDeveloper()
                if args.dropFirst().first == "model" {
                    return try modelCommand(Array(args.dropFirst(2)), developer: developer, models: StreamWatchModels())
                }
                switch (args.dropFirst().first, args.count) {
                case ("status", 2):
                    try printJSON(developer.snapshot(checkLLM: true))
                case ("control", 4):
                    guard let service = StreamWatchDeveloper.Service(rawValue: args[2]),
                          let control = StreamWatchDeveloper.Control(rawValue: args[3]) else {
                        throw CommandError(usage)
                    }
                    try printJSON(developer.control(service: service, command: control))
                case ("report", 2), ("report", 3), ("masters", 2), ("masters", 3):
                    guard args.count == 2 || args[2] == "--open" else { throw CommandError(usage) }
                    let masters = args[1] == "masters"
                    let page = masters ? developer.masters() : developer.report()
                    try printJSON(page)
                    if args.count == 3 {
                        guard page.available, NSWorkspace.shared.open(URL(fileURLWithPath: page.path)) else {
                            throw CommandError(
                                masters
                                    ? "The page of the week's masters could not be opened. " + StreamWatchDeveloper.noMastersYet
                                    : "The StreamWatch report could not be opened. It may not have been written yet.",
                                exitCode: 1
                            )
                        }
                    }
                default:
                    throw CommandError(usage)
                }
            case "log-format":
                try requireArgumentCount(args, 1)
                try printJSON(MusicLogEvidenceReader.collect(last: 900), dateEncodingStrategy: .iso8601)
            case "log-helper":
                let usage = "Use log-helper [status|install|remove] or log-helper script <install|remove>."
                switch (args.dropFirst().first ?? "status", args.count) {
                case ("status", ...2):
                    try printJSON(MusicLogHelper.status(), dateEncodingStrategy: .iso8601)
                case ("install", 2):
                    try MusicLogHelper.install()
                    print(MusicLogHelper.status().summary)
                case ("remove", 2):
                    try MusicLogHelper.remove()
                    print(MusicLogHelper.status().summary)
                case ("script", 3) where args[2] == "install":
                    print(try MusicLogHelper.installScript(), terminator: "")
                case ("script", 3) where args[2] == "remove":
                    print(MusicLogHelper.removeScript(), terminator: "")
                default:
                    throw CommandError(usage)
                }
            case "decoder-status":
                let options = try parseOptions(Array(args.dropFirst()), allowed: ["--last"])
                let seconds = try options["--last"].map { _ in try positiveInteger(options, "--last") } ?? 900
                guard seconds <= 3_600 else { throw CommandError("--last must be at most 3600 seconds.") }
                let events = try MusicLogEvidenceReader.collectEvents(last: seconds)
                var tracker = DecoderLifecycleTracker()
                tracker.ingest(events)
                var filePlayer = FilePlayerTracker()
                filePlayer.ingest(events)
                var levels = MusicLevelTracker()
                levels.ingest(events)
                let latest = tracker.lifecycles.filter { $0.lastReport != nil }
                    .max { $0.lastReport!.at < $1.lastReport!.at }
                try printJSON(
                    DecoderStatus(
                        windowSeconds: seconds, recordCount: events.count, lifecycleCount: tracker.lifecycles.count,
                        latestReport: latest.flatMap { lifecycle in
                            lifecycle.lastReport.map {
                                .init(lifecycle: lifecycle.tag, rateHz: $0.rate, bitDepth: $0.depth,
                                      dolbyAtmos: lifecycle.reportsDolbyAtmos,
                                      soundCheckLevel: MusicLevel.percent(levels.level(of: lifecycle.tag)),
                                      master: levels.master(of: lifecycle.tag).map(DecoderStatus.Master.init),
                                      at: $0.at,
                                      since: lifecycle.formatSince,
                                      setAside: tracker.setAside(for: lifecycle.tag).map(DecoderStatus.SetAside.init))
                            }
                        },
                        upcoming: tracker.upcoming(now: Date()).map {
                            .init(stage: $0.stage.rawValue, lifecycle: $0.lifecycle, rateHz: $0.rate,
                                  bitDepth: $0.depth, since: $0.since, changesCurrentItem: $0.changesCurrentItem,
                                  setAside: tracker.setAside(for: $0.lifecycle).map(DecoderStatus.SetAside.init))
                        },
                        upcomingDolbyAtmos: tracker.upcomingDolbyAtmos(now: Date()).map {
                            .init(stage: $0.stage.rawValue, lifecycle: $0.lifecycle, since: $0.since,
                                  changesCurrentItem: $0.changesCurrentItem)
                        },
                        latestFilePlayerReport: filePlayer.latest.map {
                            .init(lifecycle: $0.lifecycle, codec: $0.codec, rateHz: $0.rate,
                                  lossy: AudioCodecCode.isLossy($0.codec), scheduledEndSeconds: $0.mediaEnd,
                                  soundCheckLevel: MusicLevel.percent(levels.level(of: $0.lifecycle)),
                                  master: levels.master(of: $0.lifecycle).map(DecoderStatus.Master.init), at: $0.at)
                        }
                    ),
                    dateEncodingStrategy: .iso8601
                )
            case "probe-format":
                let options = try parseOptions(Array(args.dropFirst()), allowed: [], flags: ["--panel", "--fresh-panel"])
                guard options["--panel"] == nil || options["--fresh-panel"] == nil else {
                    throw CommandError("Use either --panel or --fresh-panel, not both.")
                }
                guard let pid = musicPID else { throw CommandError("Open Music before probing the format.", exitCode: 1) }
                let permission = MusicObserver.requestPermission(pid: pid, askIfNeeded: false)
                guard permission == 0 else {
                    throw CommandError("Music Automation unavailable (\(permission)). Run authorize-music explicitly.", exitCode: 1)
                }
                if options["--fresh-panel"] != nil {
                    let result = try MusicObserver.probeFreshPanel(pid: pid) {
                        FileHandle.standardError.write(Data("Open Music's Lossless panel now; waiting up to 15 seconds.\n".utf8))
                    }
                    try printJSON(result)
                } else {
                    try printJSON(MusicObserver.probeFormat(pid: pid, readPanel: options["--panel"] != nil))
                }
            case "playback":
                try requireArgumentCount(args, 2)
                guard let action = MusicObserver.TransportAction(rawValue: args[1]) else {
                    throw CommandError("Use 'playback play', 'playback pause', or 'playback next'.")
                }
                guard let pid = musicPID else { throw CommandError("Open Music before controlling playback.", exitCode: 1) }
                let permission = MusicObserver.requestPermission(pid: pid, askIfNeeded: false)
                guard permission == 0 else {
                    throw CommandError("Music Automation unavailable (\(permission)). Run authorize-music explicitly.", exitCode: 1)
                }
                let result = try MusicObserver.control(action, pid: pid)
                try printJSON(result)
                return result.confirmed ? 0 : 1
            case "check":
                let options = try parseOptions(Array(args.dropFirst()), allowed: ["--rate", "--depth", "--device", "--device-rate"])
                let rate = try positiveInteger(options, "--rate")
                let depth = try positiveInteger(options, "--depth")
                guard depth <= 32 else { throw CommandError("--depth must be at most 32.") }
                let deviceRate = try options["--device-rate"].map { _ in try positiveInteger(options, "--device-rate") }
                let settings = try store.read()
                let uid = try expectedDevice(options["--device"], settings: settings)
                let sample = observe(settings)
                let issues = check(sample: sample, rate: rate, depth: depth, uid: uid, deviceRate: deviceRate)
                try printJSON(CheckResult(passed: issues.isEmpty, issues: issues, observation: Observation(sample: sample, settings: settings)))
                return issues.isEmpty ? 0 : 1
            case "test-fixture":
                return try runFixture(Array(args.dropFirst()), store: store)
            case "test-switch":
                return try runSwitchTrial(Array(args.dropFirst()), store: store)
            default:
                throw CommandError("Unknown command '\(args.first ?? "")'. Run 'RateCue --help' for usage.")
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("RateCue: \(error.localizedDescription)\n".utf8))
            return (error as? CommandError)?.exitCode ?? 1
        }
    }

    @MainActor
    private static var musicPID: pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: PlaybackSample.musicBundleID).first?.processIdentifier
    }

    static func validMenuSnapshot(
        _ snapshot: MenuDiagnosticsSnapshot, now: Date, maximumAge: TimeInterval = 5,
        isCurrentMenuProcess: (pid_t) -> Bool = { AppIdentity.isMenuApp($0) }
    ) -> Bool {
        MenuDiagnosticsStore.isCurrent(snapshot, now: now, maximumAge: maximumAge,
                                       isCurrentMenuProcess: isCurrentMenuProcess)
    }

    @MainActor
    private static func observe(_ settings: RateCueSettings) -> PlaybackSample {
        PlaybackSample.collect(pid: musicPID, automation: settings.monitorMusic, folder: settings.authorizedAudio, checkPermission: true)
    }

    @MainActor
    private static func runFixture(_ args: [String], store: SettingsStore) throws -> Int32 {
        let options = try parseOptions(args, allowed: ["--kit", "--device"], flags: ["--allow-interrupt"])
        guard let kit = options["--kit"] else { throw CommandError("Pass --kit with the path to a qualification kit.") }
        let settings = try store.read()
        guard !settings.autoSwitch else {
            throw CommandError("Turn Auto Switch off before starting the fixture trial.", exitCode: 1)
        }
        let uid = try expectedDevice(options["--device"], settings: settings)
        guard let pid = musicPID else { throw CommandError("Open Music before running the fixture trial.", exitCode: 1) }
        let permission = MusicObserver.requestPermission(pid: pid, askIfNeeded: false)
        guard permission == 0 else {
            throw CommandError("Music Automation unavailable (\(permission)). Run authorize-music explicitly.", exitCode: 1)
        }
        let fixture = try QualificationFixtures.prepareTrial(in: URL(fileURLWithPath: kit, isDirectory: true))
        guard try !store.read().autoSwitch else {
            throw CommandError("Auto Switch was enabled before the fixture could start.", exitCode: 1)
        }
        try MusicObserver.playFixture(fixture, pid: pid, allowInterrupt: options["--allow-interrupt"] != nil)
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        repeat {
            let sample = PlaybackSample.collect(pid: pid, automation: true, folder: fixture)
            var issues = check(sample: sample, rate: QualificationFixtures.trialRate, depth: QualificationFixtures.trialDepth,
                               uid: uid, deviceRate: nil, fixture: fixture)
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            let autoSwitchEnabled = try store.read().autoSwitch
            if remaining <= 0 { issues.append("The fixture was not verified within the 10-second observation window.") }
            if autoSwitchEnabled { issues.append("Auto Switch was enabled during the fixture trial.") }
            if issues.isEmpty || remaining <= 0 || autoSwitchEnabled {
                var trialSettings = settings
                trialSettings.monitorMusic = true
                try printJSON(CheckResult(passed: issues.isEmpty, issues: issues,
                                          observation: Observation(sample: sample, settings: trialSettings)))
                return issues.isEmpty ? 0 : 1
            }
            Thread.sleep(forTimeInterval: min(0.2, remaining))
        } while true
    }

    /// `remote ...`: RateCue Remote's helper, read and managed as the menu does it.
    static func remoteCommand(_ args: [String], helper: RemoteHelper = RemoteHelper()) throws {
        let usage = "Use remote status | handsets | pair | forget <handset-id> | control <start|stop|restart>."
        do {
            switch (args.first, args.count) {
            case ("status", 1):
                try printJSON(RemoteStatusReport(helper.snapshot()))
            case ("handsets", 1):
                try printJSON(try helper.handsets())
            case ("forget", 2):
                try helper.forget(id: args[1])
                try printJSON(["removed": args[1]])
            case ("control", 2):
                guard let control = RemoteHelper.Control(rawValue: args[1]) else { throw CommandError(usage) }
                guard helper.isInstalled else { throw RemoteHelper.notInstalled }
                try printJSON(RemoteStatusReport(try helper.control(control)))
            case ("pair", 1):
                try remotePair(try helper.pairing())
            default:
                throw CommandError(usage)
            }
        } catch let error as RemoteHelper.Error {
            throw CommandError(error.message, exitCode: 1)
        }
    }

    /// What `remote status` and `remote control` print: how the helper stands, in the fields RateCue
    /// read and in the words the menu has for them, and whether this RateCue can manage it.
    struct RemoteStatusReport: Encodable {
        let snapshot: RemoteHelper.Snapshot

        init(_ snapshot: RemoteHelper.Snapshot) { self.snapshot = snapshot }

        private enum Key: String, CodingKey {
            case status, manageable, note
        }

        func encode(to encoder: Encoder) throws {
            try snapshot.encode(to: encoder)
            var more = encoder.container(keyedBy: Key.self)
            try more.encode(snapshot.statusText, forKey: .status)
            try more.encode(snapshot.manageable, forKey: .manageable)
            try more.encodeIfPresent(snapshot.managementNote, forKey: .note)
        }
    }

    /// What `remote pair` prints, once when the pairing opens and once when it ends.
    private struct RemotePairingReport: Encodable {
        var pairing: RemoteHelper.Pairing?
        var paired: [String: String]?
        var closed: Bool?
    }

    private static func remotePair(_ session: RemoteHelper.PairingSession) throws {
        let done = DispatchSemaphore(value: 0)
        let outcome = PairingOutcome()
        session.start { event in
            switch event {
            case let .opened(pairing): try? printJSON(RemotePairingReport(pairing: pairing))
            case let .paired(id, name): try? printJSON(RemotePairingReport(paired: ["id": id, "name": name]))
            case .closed: try? printJSON(RemotePairingReport(closed: true))
            case .failed: break
            }
            if event.ends {
                outcome.set(event)
                done.signal()
            }
        }
        done.wait()
        switch outcome.value {
        case .paired: return
        case let .failed(message): throw CommandError(message, exitCode: 1)
        default: throw CommandError("The pairing closed with no remote paired.", exitCode: 1)
        }
    }

    private final class PairingOutcome: @unchecked Sendable {
        private let lock = NSLock()
        private var event: RemoteHelper.PairingEvent?

        var value: RemoteHelper.PairingEvent? {
            lock.lock()
            defer { lock.unlock() }
            return event
        }

        func set(_ new: RemoteHelper.PairingEvent) {
            lock.lock()
            event = new
            lock.unlock()
        }
    }

    /// What `developer model check` prints: the endpoint in use and what a look at it found.
    struct ModelCheckReport: Encodable, Equatable {
        let readiness: String
        let status: String
        let model: String?
        let location: String?
        let host: String?
        let reachable: Bool
        let modelAvailable: Bool
        let keyRefused: Bool

        init(_ llm: StreamWatchDeveloper.LLMSnapshot) {
            readiness = llm.readiness.rawValue
            status = llm.statusText
            model = llm.model
            location = llm.location?.rawValue
            host = llm.host
            reachable = llm.reachable
            modelAvailable = llm.modelAvailable
            keyRefused = llm.keyRefused
        }
    }

    private struct ModelListing: Encodable {
        let name: String
        let model: String
        let host: String?
        let location: String
        let hasKey: Bool
        let credential: String
        let active: Bool
        let disableThinking: Bool
        let cyclePauseSeconds: Int
    }

    /// The saved models of the StreamWatch agent. An API key arrives on standard input, so that it is
    /// never an argument another process can read.
    static func modelCommand(
        _ args: [String], developer: StreamWatchDeveloper, models: StreamWatchModels,
        readKey: () -> String? = { readLine(strippingNewline: true) }
    ) throws -> Int32 {
        let usage = "Use developer model list | check | add ... | edit <name> ... | use <name> | models <name> | "
            + "remove <name>."
        try models.adoptCurrentConfiguration()
        func profile(_ name: String) throws -> ModelProfile {
            guard let found = models.profile(named: name) else {
                throw CommandError("No saved model is named '\(name)'. Run 'developer model list'.", exitCode: 1)
            }
            return found
        }
        func requireConsent(_ profile: ModelProfile, _ options: [String: String]) throws {
            guard profile.reach != .internet || options["--allow-internet"] != nil else {
                throw CommandError(
                    profile.hostedNotice(agentVerified: models.agentSupport() == .supported)
                        + "\n\nPass --allow-internet to accept that.", exitCode: 1
                )
            }
        }
        switch args.first {
        case "list" where args.count == 1:
            let state = models.state()
            try printJSON(state.profiles.map {
                ModelListing(
                    name: $0.name, model: $0.model, host: $0.host, location: $0.reach.rawValue,
                    hasKey: state.keyed.contains($0.id),
                    credential: $0.usesAnthropicLogin ? "anthropicLogin" : state.keyed.contains($0.id) ? "key" : "none",
                    active: $0.id == state.activeID,
                    disableThinking: $0.disableThinking, cyclePauseSeconds: $0.cyclePauseSeconds
                )
            })
        case "check" where args.count == 1:
            // What Check Model Endpoint does: the endpoint in use is asked, a hosted one included,
            // because a person asked.
            let llm = developer.snapshot(check: .full).llm
            try printJSON(ModelCheckReport(llm))
            return llm.readiness == .ready ? 0 : 1
        case "add":
            let options = try parseOptions(
                Array(args.dropFirst()),
                allowed: ["--name", "--url", "--model", "--disable-thinking", "--cycle-pause"],
                flags: ["--key-stdin", "--allow-internet", "--anthropic-login"]
            )
            if options["--anthropic-login"] != nil, options["--key-stdin"] != nil {
                throw CommandError("Pass --anthropic-login or --key-stdin, not both.")
            }
            guard let name = options["--name"], let url = options["--url"], let model = options["--model"] else {
                throw CommandError("Pass --name, --url and --model.")
            }
            if let value = options["--disable-thinking"], value != "on", value != "off" {
                throw CommandError("--disable-thinking expects 'on' or 'off'.")
            }
            let pause = try options["--cycle-pause"].map { _ in try positiveInteger(options, "--cycle-pause") }
            let new = ModelProfile(
                name: name, baseURL: url, model: model,
                disableThinking: options["--disable-thinking"] == "on", cyclePauseSeconds: pause,
                anthropicLogin: options["--anthropic-login"] != nil
            )
            do { try new.validate() } catch { throw CommandError(error.localizedDescription) }
            try requireConsent(new, options)
            var key = StreamWatchModels.KeyChange.keep
            if options["--key-stdin"] != nil {
                let line = readKey()?.trimmingCharacters(in: .whitespaces) ?? ""
                guard !line.isEmpty else { throw CommandError("No API key arrived on standard input.") }
                key = .set(line)
            }
            do { try models.save(new, key: key) } catch { throw CommandError(error.localizedDescription, exitCode: 1) }
            print("Saved \(new.name). Run 'developer model use \"\(new.name)\"' to point the agent at it.")
        case "edit":
            // What Edit Model does. Only the fields named change; the rest are kept.
            guard args.count >= 2 else { throw CommandError(usage) }
            let existing = try profile(args[1])
            let options = try parseOptions(
                Array(args.dropFirst(2)),
                allowed: ["--name", "--url", "--model", "--disable-thinking", "--cycle-pause"],
                flags: ["--key-stdin", "--clear-key", "--allow-internet", "--anthropic-login"]
            )
            guard options.keys.contains(where: { $0 != "--allow-internet" }) else {
                throw CommandError("Pass what to change: --name, --url, --model, --disable-thinking, --cycle-pause, "
                    + "--key-stdin, --clear-key or --anthropic-login.")
            }
            guard ["--key-stdin", "--clear-key", "--anthropic-login"].filter({ options[$0] != nil }).count <= 1 else {
                throw CommandError("Pass only one of --key-stdin, --clear-key and --anthropic-login.")
            }
            if let value = options["--disable-thinking"], value != "on", value != "off" {
                throw CommandError("--disable-thinking expects 'on' or 'off'.")
            }
            let pause = try options["--cycle-pause"].map { _ in try positiveInteger(options, "--cycle-pause") }
            // A key, or its removal, ends signing in with the Anthropic login; the login needs no key.
            let login = options["--anthropic-login"] != nil
                || (existing.usesAnthropicLogin && options["--key-stdin"] == nil && options["--clear-key"] == nil)
            let edited = ModelProfile(
                id: existing.id, name: options["--name"] ?? existing.name, baseURL: options["--url"] ?? existing.baseURL,
                model: options["--model"] ?? existing.model,
                disableThinking: options["--disable-thinking"].map { $0 == "on" } ?? existing.disableThinking,
                cyclePauseSeconds: pause ?? existing.cyclePauseSeconds, anthropicLogin: login
            )
            do { try edited.validate() } catch { throw CommandError(error.localizedDescription) }
            try requireConsent(edited, options)
            var key = StreamWatchModels.KeyChange.keep
            // A saved key belongs to the host it was saved for. It is never carried to another one, as in Edit Model.
            let before = models.state()
            var leftBehind = false
            if options["--key-stdin"] != nil {
                let line = readKey()?.trimmingCharacters(in: .whitespaces) ?? ""
                guard !line.isEmpty else { throw CommandError("No API key arrived on standard input.") }
                key = .set(line)
            } else if options["--clear-key"] != nil || options["--anthropic-login"] != nil {
                key = .clear
            } else if !edited.isAtTheHost(of: existing) {
                key = .clear
                leftBehind = before.keyed.contains(existing.id)
            }
            // Which model is in use is read from the agent's settings, so it is asked before they differ.
            let inUse = before.activeID == existing.id
            do { try models.save(edited, key: key) } catch { throw CommandError(error.localizedDescription, exitCode: 1) }
            if leftBehind {
                print("The saved API key was removed: \(edited.name) is at another host now. "
                    + "Save one for it with 'developer model edit \"\(edited.name)\" --key-stdin'.")
            }
            guard inUse else {
                print("Saved \(edited.name).")
                break
            }
            // The agent reads the model in use from its settings file, so the change is written there too.
            try applyToAgent(edited, developer: developer, models: models)
        case "use":
            let options = try parseOptions(Array(args.dropFirst(2)), allowed: [], flags: ["--allow-internet"])
            guard args.count >= 2 else { throw CommandError(usage) }
            let selected = try profile(args[1])
            try requireConsent(selected, options)
            try applyToAgent(selected, developer: developer, models: models)
        case "models" where args.count == 2:
            switch models.models(for: try profile(args[1])) {
            case let .success(ids): try printJSON(ids)
            case let .failure(failure): throw CommandError(failure.message, exitCode: 1)
            }
        case "remove" where args.count == 2:
            do { try models.remove(id: try profile(args[1]).id) } catch let error as StreamWatchModels.Failure {
                throw CommandError(error.message, exitCode: 1)
            }
            print("Removed \(args[1]).")
        default:
            throw CommandError(usage)
        }
        return 0
    }

    /// Writes a saved model into the agent's settings and restarts the agent if it is running.
    private static func applyToAgent(
        _ profile: ModelProfile, developer: StreamWatchDeveloper, models: StreamWatchModels
    ) throws {
        do { try models.activate(id: profile.id) } catch {
            throw CommandError(error.localizedDescription, exitCode: 1)
        }
        // The agent reads its settings when it starts. One that was stopped stays stopped.
        let snapshot = developer.snapshot(checkLLM: false)
        if !snapshot.agent.running {
            FileHandle.standardError.write(Data("The agent is not running; it will use \(profile.name) when started.\n".utf8))
        }
        try printJSON(snapshot.agent.running
            ? developer.control(service: .agent, command: .restart) : snapshot)
    }

    private static func expectedDevice(_ selector: String?, settings: RateCueSettings) throws -> String {
        if let selector { return try resolveDevice(selector, in: connectedDevices()).uid }
        guard let uid = settings.preferredOutputUID else {
            throw CommandError("Pass --device or configure a preferred output first.")
        }
        return uid
    }

    @MainActor
    private static func runSwitchTrial(_ args: [String], store: SettingsStore) throws -> Int32 {
        let options = try parseOptions(args, allowed: ["--kit", "--device"], flags: ["--allow-rate-write"])
        guard let kit = options["--kit"], let selector = options["--device"], options["--allow-rate-write"] != nil else {
            throw CommandError("Pass --kit, an explicit --device, and --allow-rate-write for the hardware trial.")
        }
        guard try !store.read().autoSwitch else {
            throw CommandError("Turn regular Auto Switch off before running the lab trial.", exitCode: 1)
        }
        let device = try resolveDevice(selector, in: connectedDevices())
        guard device.isWiredExternal, device.nominalRate == 44_100, device.supports(44_100), device.supports(96_000) else {
            throw CommandError("The trial requires a wired output already set to 44100 Hz with both 44100 and 96000 Hz writable.", exitCode: 1)
        }
        guard let pid = musicPID else { throw CommandError("Open Music before running the switch trial.", exitCode: 1) }
        let permission = MusicObserver.requestPermission(pid: pid, askIfNeeded: false)
        guard permission == 0 else {
            throw CommandError("Music Automation unavailable (\(permission)). Run authorize-music explicitly.", exitCode: 1)
        }
        let directory = URL(fileURLWithPath: kit, isDirectory: true)
        func fixture(_ rate: Int, _ depth: Int) throws -> SwitchTrial.Fixture {
            SwitchTrial.Fixture(file: try QualificationFixtures.prepareTrial(in: directory, rate: rate, depth: depth),
                                rate: rate, depth: depth)
        }
        let high = try fixture(96_000, 24)
        let baseline = try fixture(44_100, 16)
        let sameRate = try fixture(44_100, 24)
        let driver = SwitchTrial.Driver(
            now: { ProcessInfo.processInfo.systemUptime },
            sleep: Thread.sleep(forTimeInterval:),
            play: { file, prior in
                guard try !store.read().autoSwitch else {
                    throw CommandError("Auto Switch was enabled; the lab trial cannot continue.", exitCode: 1)
                }
                return try MusicObserver.playFixture(file, pid: pid, allowInterrupt: false, replacing: prior)
            },
            observe: { PlaybackSample.collect(pid: pid, automation: true, folder: $0) },
            write: { request, current, file in
                guard try !store.read().autoSwitch, try MusicObserver.playingFixture(file, pid: pid),
                      AudioHardware.musicHasExclusiveOutput(pid: pid, deviceID: current.objectID) else {
                    throw CommandError("The fixture or exclusive Music route changed before the write.", exitCode: 1)
                }
                return AudioHardware.setRate(request.rate, device: current, musicPID: pid, deadline: request.deadline)
            },
            readRate: { AudioHardware.readRate(on: device) }
        )
        let report = SwitchTrial.run(device: device, high: high, baseline: baseline, sameRate: sameRate, driver: driver)
        try printJSON(report)
        return report.passed ? 0 : 1
    }

    static func check(sample: PlaybackSample, rate: Int, depth: Int, uid: String, deviceRate: Int?, fixture: URL? = nil) -> [String] {
        var issues: [String] = []
        if sample.playback?.state != .playing { issues.append("Music playback is not confirmed.") }
        if let fixture, sample.playback?.file?.resolvingSymlinksInPath().standardizedFileURL != fixture {
            issues.append("Music did not identify the exact fixture. A library copy outside the test scope cannot verify this trial.")
        }
        if sample.format?.rate != rate { issues.append("Expected source sample rate \(rate) Hz.") }
        if sample.format?.depth != depth { issues.append("Expected source bit depth \(depth).") }
        let expected = sample.preferredOutput(uid: uid)
        if expected.map({ sample.route == [$0.objectID] }) != true {
            issues.append("Music is not confirmed on the expected single output.")
        }
        if let deviceRate, expected?.nominalRate != deviceRate {
            issues.append("Expected device nominal rate \(deviceRate) Hz.")
        }
        return issues
    }

    static func configurationEdits(_ args: [String], devices: () throws -> [OutputDevice]) throws -> [SettingEdit] {
        let options = try parseOptions(
            args, allowed: ["--device", "--local-audio", "--monitor-music", "--auto-switch", "--show-rate", "--show-depth",
                            "--show-mark", "--auto-read-panel", "--developer-mode", "--midi-setup-switcher", "--midi-match-bit-depth",
                            "--midi-depth-room", "--midi-switch-ahead", "--midi-switch-pause", "--midi-switch-step-up",
                            "--automatic-update-check",
                            "--presentation-mode", "--keep-alerts-off-output"],
            flags: ["--clear-local-audio"]
        )
        guard !options.isEmpty else { throw CommandError("Provide at least one option to 'config set'.") }
        guard options["--local-audio"] == nil || options["--clear-local-audio"] == nil else {
            throw CommandError("Use only one of --local-audio and --clear-local-audio.")
        }
        var edits: [SettingEdit] = []
        for (key, edit) in [
            ("--monitor-music", SettingEdit.monitorMusic),
            ("--auto-switch", SettingEdit.autoSwitch),
            ("--show-rate", SettingEdit.showSampleRate),
            ("--show-depth", SettingEdit.showBitDepth),
            ("--show-mark", SettingEdit.showMark),
            ("--auto-read-panel", SettingEdit.autoReadMusicPanel),
            ("--developer-mode", SettingEdit.developerMode),
            ("--midi-setup-switcher", SettingEdit.midiSetupSwitcher),
            ("--midi-match-bit-depth", SettingEdit.midiSetupMatchBitDepth),
            ("--midi-depth-room", SettingEdit.midiSetupDepthRoom),
            ("--midi-switch-pause", SettingEdit.midiSetupPauseDuringSwitch),
            ("--midi-switch-step-up", SettingEdit.midiSetupSwitchForStepUp),
            ("--automatic-update-check", SettingEdit.automaticUpdateCheck),
            ("--presentation-mode", SettingEdit.presentationMode),
            ("--keep-alerts-off-output", SettingEdit.keepAlertsOffOutput)
        ] {
            if let value = options[key] {
                guard value == "on" || value == "off" else { throw CommandError("\(key) expects 'on' or 'off'.") }
                edits.append(edit(value == "on"))
            }
        }
        if let value = options["--midi-switch-ahead"] {
            if value == "off" {
                edits.append(.midiSetupPredictiveLead(nil))
            } else if let lead = Int(value), (0...1_000).contains(lead) {
                edits.append(.midiSetupPredictiveLead(lead))
            } else {
                throw CommandError("--midi-switch-ahead expects 'off' or a whole number of milliseconds from 0 to 1000.")
            }
        }
        if let path = options["--local-audio"] {
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
            let properties = try? url.resourceValues(forKeys: [.isReadableKey, .isDirectoryKey, .isRegularFileKey])
            guard properties?.isReadable == true, properties?.isDirectory == true || properties?.isRegularFile == true else {
                throw CommandError("--local-audio needs an existing, readable file or directory.")
            }
            edits.append(.localAudio(url))
        } else if options["--clear-local-audio"] != nil {
            edits.append(.localAudio(nil))
        }
        if let selector = options["--device"] {
            let uid = selector == "none" ? nil : try resolveDevice(selector, in: devices()).uid
            edits.append(.device(uid))
        }
        return edits
    }

    static func resolveDevice(_ selector: String, in devices: [OutputDevice]) throws -> OutputDevice {
        let byUID = devices.filter { $0.uid == selector }
        let matches = byUID.isEmpty ? devices.filter { $0.name == selector } : byUID
        guard let device = matches.first else {
            throw CommandError("No connected output matches '\(selector)'. Run 'RateCue devices' to list outputs.")
        }
        guard matches.count == 1 else { throw CommandError("'\(selector)' is ambiguous. Select an exact UID from 'RateCue devices'.") }
        return device
    }

    private static func connectedDevices() throws -> [OutputDevice] {
        guard let outputs = AudioHardware.outputs() else { throw CommandError("Core Audio device list unavailable.", exitCode: 1) }
        return outputs
    }

    private static func parseOptions(_ args: [String], allowed: Set<String>, flags: Set<String> = []) throws -> [String: String] {
        var options: [String: String] = [:]
        var index = 0
        while index < args.count {
            let key = args[index]
            guard allowed.contains(key) || flags.contains(key) else { throw CommandError("Unknown option '\(key)'.") }
            guard options[key] == nil else { throw CommandError("Option \(key) was given more than once.") }
            index += 1
            if flags.contains(key) {
                options[key] = ""
            } else {
                guard index < args.count, !args[index].isEmpty, !args[index].hasPrefix("--") else {
                    throw CommandError("Missing value for \(key).")
                }
                options[key] = args[index]
                index += 1
            }
        }
        return options
    }

    private static func positiveInteger(_ options: [String: String], _ key: String) throws -> Int {
        guard let value = options[key].flatMap(Int.init), value > 0 else {
            throw CommandError("\(key) requires a positive integer.")
        }
        return value
    }

    private static func appFailure(_ error: Error) -> CommandError {
        let message = switch error as? AppExchange.Failure {
        case .traceDisabled: "The running RateCue menu app was not launched with RATECUE_FIRST_TRACK_TRACE=1."
        case .traceStopped: "First-track capture is stopped. Run 'first-track-trace restart'."
        case .musicUnavailable: "Music is not running or Automation access is unavailable."
        case .noResponse: "No running RateCue menu app responded."
        default: "The RateCue menu app could not complete the request."
        }
        return CommandError(message, exitCode: 1)
    }

    private static func appRequest(_ action: AppExchange.Action, argument: String? = nil) throws -> Any {
        do { return try AppExchange.send(action, argument: argument) } catch { throw appFailure(error) }
    }

    private static func requireArgumentCount(_ args: [String], _ count: Int) throws {
        guard args.count == count else { throw CommandError("Unexpected arguments. Run 'RateCue --help' for usage.") }
    }

    private static func printJSON(
        _ value: some Encodable, dateEncodingStrategy: JSONEncoder.DateEncodingStrategy = .deferredToDate
    ) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = dateEncodingStrategy
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(value)
        data.append(0x0A)
        try FileHandle.standardOutput.write(contentsOf: data)
    }
}
