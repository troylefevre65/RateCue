// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Foundation
import Testing

struct UpdateCheckTests {
    /// GitHub's answer for RateCue's releases on 2026-12-04, with the fields the check does not read cut
    /// down: authors, asset lists and most of each body are left out.
    private static let captured = Data("""
        [
          {
            "url": "https://api.github.com/repos/troylefevre65/RateCue/releases/469635013",
            "html_url": "https://github.com/troylefevre65/RateCue/releases/tag/v0.3.0",
            "id": 469635013,
            "tag_name": "v0.3.0",
            "target_commitish": "main",
            "name": "RateCue 0.3.0 preview",
            "draft": false,
            "immutable": false,
            "prerelease": true,
            "created_at": "2026-12-04T19:36:30Z",
            "published_at": "2026-12-04T19:44:30Z",
            "assets": [{"name": "RateCue-0.3.0.zip", "size": 5469837}, {"name": "RateCue-0.3.0.zip.sha256", "size": 84}],
            "body": "RateCue shows the sample rate and bit depth of what Apple Music is playing."
          },
          {
            "url": "https://api.github.com/repos/troylefevre65/RateCue/releases/467304466",
            "html_url": "https://github.com/troylefevre65/RateCue/releases/tag/v0.2.1",
            "id": 467304466,
            "tag_name": "v0.2.1",
            "target_commitish": "main",
            "name": "RateCue 0.2.1 preview",
            "draft": false,
            "immutable": false,
            "prerelease": true,
            "created_at": "2026-11-30T01:17:38Z",
            "published_at": "2026-11-30T01:20:12Z",
            "assets": [{"name": "RateCue-0.2.1.zip"}, {"name": "RateCue-0.2.1.zip.sha256"}],
            "body": "RateCue shows the sample rate and bit depth of what Apple Music is playing."
          }
        ]
        """.utf8)

    private static func version(_ text: String) throws -> ReleaseVersion {
        try #require(ReleaseVersion(text))
    }

    private static func answering(_ body: String, status: Int = 200, limited: Bool = false) -> UpdateCheck.Transport {
        { _ in .success(UpdateCheck.Response(status: status, body: Data(body.utf8), limited: limited)) }
    }

    private static func list(_ tags: [(tag: String, draft: Bool)]) -> String {
        "[" + tags.map { #"{"tag_name": "\#($0.tag)", "draft": \#($0.draft), "prerelease": true}"# }.joined(separator: ",") + "]"
    }

    @Test func versionsAreReadFromTagsAndFromTheAppAndNothingElseIsOne() throws {
        #expect(try Self.version("0.3.0").parts == [0, 3, 0])
        #expect(try Self.version("v0.3.0").parts == [0, 3, 0])
        #expect(try Self.version("12").parts == [12])
        #expect(try Self.version("10.0.1.2").description == "10.0.1.2")
        for text in ["", "v", "V0.3.0", "0.3.0-beta", "0.3.0+5", "0..3", ".3", "3.", "nightly", " 0.3.0", "0.3.0\n",
                     "1.2.3.4.5", "0.-3", "٠.٣.٠", "1234567890.1", "vv1.0", "1.0/../.."] {
            #expect(ReleaseVersion(text) == nil, "\(text) was read as a version")
        }
    }

    @Test func versionsCompareByNumberNotByText() throws {
        #expect(try Self.version("0.10.0") > Self.version("0.9.9"))
        #expect(try Self.version("0.3.1") > Self.version("0.3.0"))
        #expect(try Self.version("1.0") > Self.version("0.99.99"))
        #expect(try Self.version("0.3") == Self.version("0.3.0"))
        #expect(try Self.version("v0.3.0") == Self.version("0.3.0"))
        #expect(try Self.version("0.3") < Self.version("0.3.0.1"))
        #expect(try !(Self.version("0.3.0") < Self.version("0.3")))
        #expect(try Self.version("0") == Self.version("0.0"))
    }

    @Test func requestAsksForThePublicReleaseListAndCarriesOnlyTheVersion() throws {
        let request = UpdateCheck.request(current: try Self.version("0.3.0"))
        #expect(request.url?.absoluteString == "https://api.github.com/repos/troylefevre65/RateCue/releases?per_page=20")
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil)
        #expect(request.allHTTPHeaderFields == [
            "Accept": "application/vnd.github+json", "User-Agent": "RateCue/0.3.0", "Accept-Language": "en"
        ])
        #expect(!request.httpShouldHandleCookies)
        #expect(request.cachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
        #expect(request.timeoutInterval == 15)
    }

    /// What leaves the Mac, read by a listener on this Mac in GitHub's place. The system adds nothing of the Mac to it:
    /// one language whatever the Mac is set to, the program and its version alone, and no cookie.
    @Test func whatIsSentNamesOneLanguageAndNothingOfTheMac() throws {
        let listener = try OneRequest()
        var request = UpdateCheck.request(current: try Self.version("0.3.0"))
        request.url = URL(string: "http://127.0.0.1:\(listener.port)/repos/troylefevre65/RateCue/releases?per_page=20")
        let answer = UpdateCheck.send(request)
        let sent = try #require(listener.request())
        var headers: [String: [String]] = [:]
        for line in sent.components(separatedBy: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[line[..<colon].lowercased(), default: []].append(value)
        }
        #expect(sent.hasPrefix("GET /repos/troylefevre65/RateCue/releases?per_page=20 HTTP/1.1\r\n"))
        #expect(headers["accept-language"] == ["en"])
        #expect(headers["user-agent"] == ["RateCue/0.3.0"])
        #expect(headers["accept"] == ["application/vnd.github+json"])
        #expect(headers["cookie"] == nil)
        guard case let .success(response) = answer else {
            Issue.record("the listener was not answered: \(answer)")
            return
        }
        #expect(response.status == 200)
    }

    @Test func newestReleaseInGitHubsListIsComparedWithTheRunningVersion() throws {
        let transport: UpdateCheck.Transport = { _ in .success(UpdateCheck.Response(status: 200, body: Self.captured)) }
        let newest = ListedRelease(version: try Self.version("0.3.0"), tag: "v0.3.0")
        #expect(newest.page.absoluteString == "https://github.com/troylefevre65/RateCue/releases/tag/v0.3.0")

        // Every release in that list is a pre-release, and they are the ones to offer.
        #expect(UpdateCheck.run(currentVersion: "0.2.1", transport: transport)
            == .success(.available(newest, current: try Self.version("0.2.1"))))
        #expect(UpdateCheck.run(currentVersion: "0.3.0", transport: transport)
            == .success(.current(try Self.version("0.3.0"), newest: newest)))
        // A build made from source ahead of the releases is not told to go back.
        #expect(UpdateCheck.run(currentVersion: "0.4.0", transport: transport)
            == .success(.current(try Self.version("0.4.0"), newest: newest)))
    }

    @Test func newestIsChosenByVersionAndDraftsAndOtherTagsAreLeftOut() throws {
        let body = Self.list([
            ("v0.2.1", false), ("v0.10.0", false), ("v9.0.0", true), ("nightly", false),
            ("v0.11.0-rc1", false), ("v0.9.0", false)
        ])
        #expect(UpdateCheck.run(currentVersion: "0.9.0", transport: Self.answering(body))
            == .success(.available(ListedRelease(version: try Self.version("0.10.0"), tag: "v0.10.0"),
                                   current: try Self.version("0.9.0"))))
        // Rows that are not releases, or have no tag, are passed over.
        let odd = #"[{"tag_name": 7}, {"name": "no tag"}, {"tag_name": "v0.3.1", "html_url": "https://example.com/elsewhere"}]"#
        guard case let .success(.available(release, _)) = UpdateCheck.run(currentVersion: "0.3.0", transport: Self.answering(odd)) else {
            Issue.record("0.3.1 was not offered")
            return
        }
        // The page comes from the tag. The address in GitHub's answer is not used.
        #expect(release.page.absoluteString == "https://github.com/troylefevre65/RateCue/releases/tag/v0.3.1")
    }

    @Test func aListWithNoReleaseIsNotAnUpdate() throws {
        for body in ["[]", Self.list([("nightly", false), ("v1.0.0", true)])] {
            #expect(UpdateCheck.run(currentVersion: "0.3.0", transport: Self.answering(body))
                == .success(.current(try Self.version("0.3.0"), newest: nil)))
        }
    }

    @Test func answersThatAreNotAReleaseListAreFailures() {
        for body in [#"{"message": "Not Found"}"#, "", "<html>", "[1, 2]", #"["v9.9.9"]"#] {
            #expect(UpdateCheck.run(currentVersion: "0.3.0", transport: Self.answering(body)) == .failure(.unreadable))
        }
        let oversize = "[" + String(repeating: " ", count: UpdateCheck.largestAnswer) + "]"
        #expect(UpdateCheck.run(currentVersion: "0.3.0", transport: Self.answering(oversize)) == .failure(.unreadable))
    }

    @Test func gitHubsRefusalsAndAnUnreachableNetworkAreReported() {
        let newer = Self.list([("v9.0.0", false)])
        #expect(UpdateCheck.run(currentVersion: "0.3.0", transport: Self.answering(newer, status: 404)) == .failure(.status(404)))
        #expect(UpdateCheck.run(currentVersion: "0.3.0", transport: Self.answering(newer, status: 500)) == .failure(.status(500)))
        #expect(UpdateCheck.run(currentVersion: "0.3.0", transport: Self.answering(newer, status: 403)) == .failure(.status(403)))
        #expect(UpdateCheck.run(currentVersion: "0.3.0", transport: Self.answering(newer, status: 403, limited: true)) == .failure(.limited))
        #expect(UpdateCheck.run(currentVersion: "0.3.0", transport: Self.answering(newer, status: 429)) == .failure(.limited))
        #expect(UpdateCheck.run(currentVersion: "0.3.0", transport: { _ in .failure(.unreachable("The request timed out.")) })
            == .failure(.unreachable("The request timed out.")))
        // A copy with no usable version asks nothing: the transport here would have answered.
        for version in ["", "dev", "0.3.0-local"] {
            #expect(UpdateCheck.run(currentVersion: version, transport: Self.answering(newer)) == .failure(.unknownVersion(version)))
        }
    }

    @Test func noticesSayWhatWasFoundAndOfferTheRightPage() throws {
        let current = try Self.version("0.3.0")
        let release = ListedRelease(version: try Self.version("0.3.1"), tag: "v0.3.1")

        let available = UpdateCheck.notice(for: .success(.available(release, current: current)))
        #expect(available.title == "RateCue 0.3.1 is available")
        #expect(available.detail.hasPrefix("You have 0.3.0."))
        #expect(available.detail.contains("RateCue does not install updates itself."))
        #expect(available.offersDownload)
        #expect(available.pageButton == "Open Download Page")
        #expect(available.page == release.page)
        #expect(UpdateCheck.menuTitle(for: release) == "RateCue 0.3.1 Is Available…")

        let same = UpdateCheck.notice(for: .success(.current(current, newest: ListedRelease(version: current, tag: "v0.3.0"))))
        #expect(same.title == "RateCue is up to date")
        #expect(same.detail == "You have 0.3.0, the newest release.")
        #expect(!same.offersDownload)
        #expect(same.page == UpdateCheck.releasesPage)

        let ahead = UpdateCheck.notice(for: .success(.current(try Self.version("0.4.0"), newest: ListedRelease(version: current, tag: "v0.3.0"))))
        #expect(ahead.detail == "You have 0.4.0, which is newer than the newest release, 0.3.0.")

        let none = UpdateCheck.notice(for: .success(.current(current, newest: nil)))
        #expect(none.detail == "You have 0.3.0. GitHub lists no release of RateCue.")

        let failed = UpdateCheck.notice(for: .failure(.limited))
        #expect(failed.title == "RateCue could not check for updates")
        #expect(failed.detail.hasPrefix("GitHub is limiting requests from this network for now."))
        #expect(!failed.offersDownload)
        #expect(failed.page.absoluteString == "https://github.com/troylefevre65/RateCue/releases")
    }

    @Test func sessionLogLineNamesTheVersionsAndNothingElse() throws {
        let current = try Self.version("0.3.0")
        let release = ListedRelease(version: try Self.version("0.3.1"), tag: "v0.3.1")
        #expect(UpdateCheck.summary(of: .success(.available(release, current: current)))
            == "Update check: 0.3.1 is available; this is 0.3.0.")
        #expect(UpdateCheck.summary(of: .success(.current(current, newest: ListedRelease(version: current, tag: "v0.3.0"))))
            == "Update check: 0.3.0 is up to date; the newest release is 0.3.0.")
        #expect(UpdateCheck.summary(of: .success(.current(current, newest: nil)))
            == "Update check: 0.3.0 is up to date; no release is listed.")
        #expect(UpdateCheck.summary(of: .failure(.status(503))) == "Update check failed: GitHub answered with HTTP 503.")
    }

    @Test func automaticCheckAsksADayAfterAnAnswerAndAnHourAfterAFailure() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func delay(answered: TimeInterval?, failed: TimeInterval?) -> TimeInterval {
            UpdateCheck.automaticDelay(
                lastAnswered: answered.map { now.addingTimeInterval(-$0) }, lastFailed: failed.map { now.addingTimeInterval(-$0) }, now: now
            )
        }
        // Never asked: soon after launch, but not at launch.
        #expect(delay(answered: nil, failed: nil) == 30)
        // Asked an hour ago: 23 hours from now. Asked two days ago: soon.
        #expect(delay(answered: 3_600, failed: nil) == 23 * 3_600)
        #expect(delay(answered: 2 * 86_400, failed: nil) == 30)
        // A failure ten minutes ago: 50 minutes from now, whenever the last answer was.
        #expect(delay(answered: nil, failed: 600) == 3_000)
        #expect(delay(answered: 2 * 86_400, failed: 600) == 3_000)
        // An answer since the failure decides.
        #expect(delay(answered: 60, failed: 600) == 86_400 - 60)
        // A clock that was set back leaves a time in the future, which does not put the check off.
        #expect(delay(answered: -7 * 86_400, failed: nil) == 30)
        #expect(delay(answered: 3_600, failed: -600) == 23 * 3_600)
    }

    @Test func automaticCheckIsPutOffByOneMadeByHandWhileItWaited() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func due(answered: TimeInterval?, failed: TimeInterval? = nil) -> Bool {
            UpdateCheck.automaticCheckIsDue(
                lastAnswered: answered.map { now.addingTimeInterval(-$0) }, lastFailed: failed.map { now.addingTimeInterval(-$0) }, now: now
            )
        }
        #expect(due(answered: nil))
        #expect(due(answered: 86_400))
        // The wait began a day ago, and the listener checked by hand two hours ago.
        #expect(!due(answered: 7_200))
        #expect(!due(answered: 2 * 86_400, failed: 600))
        #expect(due(answered: 2 * 86_400, failed: 3_600))
    }

    @Test func automaticCheckIsOffUntilTurnedOnAndPersists() throws {
        let domain = try TestDomain()
        defer { domain.remove() }
        let store = SettingsStore(domain: domain.name)
        #expect(try !store.read().automaticUpdateCheck)
        try store.apply(try RateCueCLI.configurationEdits(["--automatic-update-check", "on"], devices: { [] }))
        #expect(try store.read().automaticUpdateCheck)
        try store.apply([.automaticUpdateCheck(false)])
        #expect(try !store.read().automaticUpdateCheck)
        #expect(throws: (any Error).self) {
            try RateCueCLI.configurationEdits(["--automatic-update-check", "yes"], devices: { [] })
        }
    }

    @Test func commandLineReportCarriesBothVersionsAndThePage() throws {
        let current = try Self.version("0.3.0")
        let release = ListedRelease(version: try Self.version("0.3.1"), tag: "v0.3.1")
        let available = RateCueCLI.UpdateReport(.available(release, current: current))
        #expect(available.updateAvailable)
        #expect(available.currentVersion == "0.3.0")
        #expect(available.newestVersion == "0.3.1")
        #expect(available.page == "https://github.com/troylefevre65/RateCue/releases/tag/v0.3.1")

        let none = RateCueCLI.UpdateReport(.current(current, newest: nil))
        #expect(!none.updateAvailable)
        #expect(none.newestVersion == nil)
        #expect(none.page == "https://github.com/troylefevre65/RateCue/releases")

        let keys = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(available)) as? [String: Any]).keys
        #expect(keys.sorted() == ["currentVersion", "newestVersion", "page", "updateAvailable"])
    }
}

/// Listens on this Mac for one request, keeps what it was sent, and answers with an empty list.
private final class OneRequest: @unchecked Sendable {
    let port: UInt16
    private let listening: Int32
    private let lock = NSLock()
    private var text: String?
    private let done = DispatchSemaphore(value: 0)

    init() throws {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                bind(descriptor, raw, length) == 0 && listen(descriptor, 1) == 0 && getsockname(descriptor, raw, &length) == 0
            }
        }
        guard bound else {
            close(descriptor)
            throw POSIXError(.EADDRNOTAVAIL)
        }
        listening = descriptor
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in serve() }
    }

    private func serve() {
        defer {
            close(listening)
            done.signal()
        }
        // Nobody may come: the test then ends without an answer, and not never.
        var waiting = pollfd(fd: listening, events: Int16(POLLIN), revents: 0)
        guard poll(&waiting, 1, 10_000) == 1 else { return }
        let client = accept(listening, nil, nil)
        guard client >= 0 else { return }
        defer { close(client) }
        var received = Data(), buffer = [UInt8](repeating: 0, count: 4_096)
        while received.range(of: Data("\r\n\r\n".utf8)) == nil {
            let count = read(client, &buffer, buffer.count)
            guard count > 0 else { break }
            received.append(buffer, count: count)
        }
        lock.lock()
        text = String(decoding: received, as: UTF8.self)
        lock.unlock()
        let answer = Array("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n[]".utf8)
        _ = write(client, answer, answer.count)
    }

    /// What was sent, once it was.
    func request() -> String? {
        _ = done.wait(timeout: .now() + 12)
        lock.lock()
        defer { lock.unlock() }
        return text
    }
}
