// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A version such as 0.3.0: whole numbers separated by dots, as the release tags and Info.plist carry it.
public struct ReleaseVersion: Comparable, Sendable, CustomStringConvertible {
    public let parts: [Int]

    /// Reads "0.3.0" or the tag "v0.3.0". Anything else, such as "0.3.0-beta" or "nightly", is not a version.
    public init?(_ text: String) {
        let digits = text.hasPrefix("v") ? text.dropFirst() : Substring(text)
        let fields = digits.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(fields.count) else { return nil }
        var parts: [Int] = []
        for field in fields {
            guard (1...9).contains(field.count), field.allSatisfy({ ("0"..."9").contains($0) }),
                  let value = Int(field) else { return nil }
            parts.append(value)
        }
        self.parts = parts
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    /// 0.3 and 0.3.0 are the same version.
    private var significant: ArraySlice<Int> {
        parts.prefix(parts.lastIndex { $0 != 0 }.map { $0 + 1 } ?? 0)
    }

    public static func == (left: ReleaseVersion, right: ReleaseVersion) -> Bool {
        left.significant.elementsEqual(right.significant)
    }

    public static func < (left: ReleaseVersion, right: ReleaseVersion) -> Bool {
        left.significant.lexicographicallyPrecedes(right.significant)
    }
}

/// One release from GitHub's list, kept only if its tag is a version.
public struct ListedRelease: Equatable, Sendable {
    public let version: ReleaseVersion
    public let tag: String

    /// The release's page. It is built from the tag, which holds only digits, dots and a leading "v", so
    /// no address from GitHub's answer is ever opened.
    public var page: URL { UpdateCheck.releasesPage.appendingPathComponent("tag").appendingPathComponent(tag) }
}

/// What to tell the listener after a check, and the page to offer.
public struct UpdateNotice: Equatable, Sendable {
    public let title: String
    public let detail: String
    public let pageButton: String
    public let page: URL
    /// True when opening the page is what the notice is for, so its button comes first.
    public let offersDownload: Bool
}

/// Asks GitHub which releases of RateCue are published and compares the newest with the running version.
/// It reads a list. It downloads and installs nothing.
public enum UpdateCheck {
    public static let repository = "troylefevre65/RateCue"
    public static let releasesPage = URL(string: "https://github.com/\(repository)/releases")!
    /// The list, not `releases/latest`: that one leaves out pre-releases, and every preview is one.
    static let listURL = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=20")!
    static let timeout: TimeInterval = 15
    static let largestAnswer = 4_000_000

    /// How often the automatic check asks, and how soon it asks again after a check that failed.
    public static let automaticInterval: TimeInterval = 24 * 60 * 60
    public static let retryInterval: TimeInterval = 60 * 60
    /// The automatic check never asks sooner than this after the app starts or the option is turned on.
    public static let shortestAutomaticDelay: TimeInterval = 30

    public enum Outcome: Equatable, Sendable {
        /// A release newer than the running version.
        case available(ListedRelease, current: ReleaseVersion)
        /// Nothing newer. `newest` is nil when GitHub lists no release with a version for a tag.
        case current(ReleaseVersion, newest: ListedRelease?)
    }

    public enum Failure: LocalizedError, Equatable, Sendable {
        case unknownVersion(String)
        case unreachable(String)
        case limited
        case status(Int)
        case unreadable

        public var errorDescription: String? {
            switch self {
            case let .unknownVersion(version):
                "This copy of RateCue has no version that can be compared with a release (\"\(version)\")."
            case let .unreachable(detail): "GitHub could not be reached. \(detail)"
            case .limited: "GitHub is limiting requests from this network for now. Try again in an hour."
            case let .status(code): "GitHub answered with HTTP \(code)."
            case .unreadable: "GitHub's answer was not a list of releases."
            }
        }
    }

    public struct Response: Sendable {
        public let status: Int
        public let body: Data
        /// True when GitHub says this network address has no requests left for the hour.
        public let limited: Bool

        public init(status: Int, body: Data, limited: Bool = false) {
            self.status = status
            self.body = body
            self.limited = limited
        }
    }

    public typealias Transport = @Sendable (URLRequest) -> Result<Response, Failure>

    /// The language the request names, whatever the Mac is set to. Left to itself the system names the languages of
    /// the Mac, in the listener's order.
    static let language = "en"

    /// The whole of what is sent: a request for the public release list, with the running version as
    /// the user agent GitHub requires, and with the one language. No cookie, no account, nothing about
    /// Music, the device or the Mac.
    public static func request(current: ReleaseVersion) -> URLRequest {
        var request = URLRequest(url: listURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("RateCue/\(current)", forHTTPHeaderField: "User-Agent")
        request.setValue(language, forHTTPHeaderField: "Accept-Language")
        request.httpShouldHandleCookies = false
        return request
    }

    /// The releases in GitHub's answer that are published and tagged with a version. Nil when the answer
    /// is not a list.
    static func releases(in body: Data) -> [ListedRelease]? {
        guard body.count <= largestAnswer,
              let rows = try? JSONSerialization.jsonObject(with: body) as? [[String: Any]] else { return nil }
        return rows.compactMap { row in
            guard row["draft"] as? Bool != true, let tag = row["tag_name"] as? String,
                  let version = ReleaseVersion(tag) else { return nil }
            return ListedRelease(version: version, tag: tag)
        }
    }

    static func outcome(of response: Response, current: ReleaseVersion) -> Result<Outcome, Failure> {
        if response.status == 429 || (response.status == 403 && response.limited) { return .failure(.limited) }
        guard response.status == 200 else { return .failure(.status(response.status)) }
        guard let releases = releases(in: response.body) else { return .failure(.unreadable) }
        // GitHub lists the most recent first, and `max` keeps the first of equals.
        guard let newest = releases.max(by: { $0.version < $1.version }) else { return .success(.current(current, newest: nil)) }
        return .success(newest.version > current ? .available(newest, current: current) : .current(current, newest: newest))
    }

    /// Makes the check. It blocks until GitHub answers or the request times out, so call it off the main thread.
    public static func run(currentVersion: String, transport: Transport = send) -> Result<Outcome, Failure> {
        guard let current = ReleaseVersion(currentVersion) else { return .failure(.unknownVersion(currentVersion)) }
        return transport(request(current: current)).flatMap { outcome(of: $0, current: current) }
    }

    /// Sends one request in a session that keeps no cookies, cache or credentials.
    public static func send(_ request: URLRequest) -> Result<Response, Failure> {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        // For a request that does not say it itself. What a request says goes over this.
        configuration.httpAdditionalHeaders = ["Accept-Language": language]
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout + 5
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let answer = Answer()
        let answered = DispatchSemaphore(value: 0)
        session.dataTask(with: request) { body, response, error in
            if let body, let response = response as? HTTPURLResponse {
                answer.set(.success(Response(
                    status: response.statusCode, body: body,
                    limited: response.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0"
                )))
            } else {
                answer.set(.failure(.unreachable(error?.localizedDescription ?? "It gave no answer.")))
            }
            answered.signal()
        }.resume()
        answered.wait()
        return answer.value
    }

    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Result<Response, Failure> = .failure(.unreachable("It gave no answer."))

        var value: Result<Response, Failure> { lock.withLock { stored } }
        func set(_ result: Result<Response, Failure>) { lock.withLock { stored = result } }
    }

    /// How long the automatic check waits before it asks again: a day after a check that was answered, an
    /// hour after one that was not. A check the listener made by hand counts as well.
    public static func automaticDelay(lastAnswered: Date?, lastFailed: Date?, now: Date) -> TimeInterval {
        // A time later than now is left by a clock that was set back, and says nothing.
        let due = [lastAnswered.flatMap { $0 <= now ? $0.addingTimeInterval(automaticInterval) : nil },
                   lastFailed.flatMap { $0 <= now ? $0.addingTimeInterval(retryInterval) : nil }].compactMap { $0 }.max() ?? now
        return max(due.timeIntervalSince(now), shortestAutomaticDelay)
    }

    /// True when the wait that `automaticDelay` gives is over. A check made by hand in the meantime makes
    /// it false again.
    public static func automaticCheckIsDue(lastAnswered: Date?, lastFailed: Date?, now: Date) -> Bool {
        automaticDelay(lastAnswered: lastAnswered, lastFailed: lastFailed, now: now) <= shortestAutomaticDelay
    }

    public static func menuTitle(for release: ListedRelease) -> String {
        "RateCue \(release.version) Is Available…"
    }

    public static func notice(for result: Result<Outcome, Failure>) -> UpdateNotice {
        switch result {
        case let .success(.available(release, current)):
            return UpdateNotice(
                title: "RateCue \(release.version) is available",
                detail: """
                    You have \(current). The download page has the new version and what changed in it.

                    RateCue does not install updates itself. To update, quit RateCue, replace the app in your Applications folder with the new one, and open it. Your settings are kept.
                    """,
                pageButton: "Open Download Page", page: release.page, offersDownload: true
            )
        case let .success(.current(current, newest)):
            let detail = switch newest {
            case let newest? where newest.version == current: "You have \(current), the newest release."
            case let newest?: "You have \(current), which is newer than the newest release, \(newest.version)."
            case nil: "You have \(current). GitHub lists no release of RateCue."
            }
            return UpdateNotice(
                title: "RateCue is up to date", detail: detail,
                pageButton: "Open Releases Page", page: releasesPage, offersDownload: false
            )
        case let .failure(failure):
            return UpdateNotice(
                title: "RateCue could not check for updates",
                detail: "\(failure.localizedDescription)\n\nThe releases page lists every version.",
                pageButton: "Open Releases Page", page: releasesPage, offersDownload: false
            )
        }
    }

    /// One line for the session log.
    public static func summary(of result: Result<Outcome, Failure>) -> String {
        switch result {
        case let .success(.available(release, current)): "Update check: \(release.version) is available; this is \(current)."
        case let .success(.current(current, newest)):
            "Update check: \(current) is up to date" + (newest.map { "; the newest release is \($0.version)." } ?? "; no release is listed.")
        case let .failure(failure): "Update check failed: \(failure.localizedDescription)"
        }
    }
}
