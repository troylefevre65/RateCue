// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import RateCuePlatform

/// A launchd that has one service. As the real one, it answers `bootout` while the program is still
/// ending, still finds the service then, and refuses to load it again before it is gone.
private final class FakeLaunchd: @unchecked Sendable {
    let home: URL
    var loaded = true
    var looksBeforeItIsGone = 0
    private(set) var told: [String] = []
    private(set) var pauses = 0
    private var looksLeft: Int?

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("streamwatch-control-\(UUID().uuidString)")
        let agents = home.appendingPathComponent("Library/LaunchAgents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        try "<plist/>".write(
            to: agents.appendingPathComponent("com.streamwatch.collector.plist"), atomically: true, encoding: .utf8
        )
    }

    deinit { try? FileManager.default.removeItem(at: home) }

    var developer: StreamWatchDeveloper {
        StreamWatchDeveloper(
            homeDirectory: home, userID: 501, runner: { [self] in run($0) }, anthropicCLI: nil,
            pause: { [self] _ in pauses += 1 }
        )
    }

    private func run(_ arguments: [String]) -> StreamWatchDeveloper.CommandResult {
        guard arguments[0] == "/bin/launchctl", arguments.contains(where: { $0.contains("collector") }) else {
            return .init(status: 113, stdout: "", stderr: "Could not find service")
        }
        if arguments[1] != "print" { told.append(arguments[1]) }
        switch arguments[1] {
        case "print":
            if let left = looksLeft {
                looksLeft = left > 0 ? left - 1 : nil
                loaded = left > 0
            }
            return loaded ? .init(status: 0, stdout: "\tstate = running\n\tpid = 41\n", stderr: "")
                : .init(status: 113, stdout: "", stderr: "Could not find service")
        case "bootout":
            looksLeft = looksBeforeItIsGone
        case "bootstrap":
            guard !loaded else { return .init(status: 5, stdout: "", stderr: "Bootstrap failed: 5: Input/output error\n") }
            loaded = true
        default:
            return .init(status: 64, stdout: "", stderr: "Unrecognized subcommand")
        }
        return .init(status: 0, stdout: "", stderr: "")
    }
}

struct StreamWatchControlTests {
    @Test func restartingWaitsUntilTheServiceIsGoneBeforeItIsLoadedAgain() throws {
        let launchd = try FakeLaunchd()
        launchd.looksBeforeItIsGone = 7
        let snapshot = try launchd.developer.control(service: .collector, command: .restart)
        #expect(launchd.told == ["bootout", "bootstrap"])
        #expect(launchd.pauses == 7)
        #expect(snapshot.collector.running)
    }

    @Test func stoppingWaitsUntilTheServiceIsGone() throws {
        let launchd = try FakeLaunchd()
        launchd.looksBeforeItIsGone = 3
        let snapshot = try launchd.developer.control(service: .collector, command: .stop)
        #expect(launchd.told == ["bootout"])
        #expect(launchd.pauses == 3)
        #expect(!snapshot.collector.loaded)
        #expect(!snapshot.collector.running)
    }

    @Test func aServiceThatNeverGoesEndsTheWaitWithWhatLaunchdSays() throws {
        let launchd = try FakeLaunchd()
        launchd.looksBeforeItIsGone = 1_000
        let developer = launchd.developer
        #expect(throws: StreamWatchDeveloper.Error(message: "Bootstrap failed: 5: Input/output error")) {
            _ = try developer.control(service: .collector, command: .restart)
        }
        #expect(launchd.pauses == 50)
    }

    @Test func startingAServiceThatIsStoppedWaitsForNothing() throws {
        let launchd = try FakeLaunchd()
        launchd.loaded = false
        let snapshot = try launchd.developer.control(service: .collector, command: .restart)
        #expect(launchd.told == ["bootstrap"])
        #expect(launchd.pauses == 0)
        #expect(snapshot.collector.running)
    }
}
