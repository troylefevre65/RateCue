// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The bench's time. Nothing waits for real: what is due next is done next, and the clock is then at that moment.
/// Two things due at the same moment are done in the order in which they were asked for, so the same inputs
/// give the same run every time.
///
/// The bench runs on the main actor, and a write on a thread of its own, as in the app. The two never run at
/// once: the bench stands still while the write's thread runs, and that thread stands still from where it sleeps
/// until the bench comes to the moment it wakes at. That is what makes `@unchecked Sendable` true here and for
/// the made-up device and the made-up Music, which both sides use.
final class VirtualClock: @unchecked Sendable {
    typealias Work = @MainActor () -> Void

    /// A thing asked for, to take it back.
    struct Ticket: Hashable { fileprivate let order: Int }

    private struct Entry {
        let at: TimeInterval
        let order: Int
        let work: Work
    }

    /// The seconds since the made-up Mac started. Not from zero, so that a time that was never set shows.
    private(set) var now: TimeInterval = 5_000
    private var entries: [Entry] = []
    private var lastOrder = 0

    /// The time of day, which runs with `now`.
    var wallClock: Date { Self.date(at: now) }
    /// The time of day at a moment of `now`. The day is made up.
    static func date(at uptime: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_900_000_000 + uptime) }

    @discardableResult
    func at(_ time: TimeInterval, _ work: @escaping Work) -> Ticket {
        lastOrder += 1
        let entry = Entry(at: max(time, now), order: lastOrder, work: work)
        // Kept so that the next is at the end.
        let index = entries.firstIndex { ($0.at, $0.order) < (entry.at, entry.order) } ?? entries.count
        entries.insert(entry, at: index)
        return Ticket(order: entry.order)
    }

    @discardableResult
    func after(_ seconds: TimeInterval, _ work: @escaping Work) -> Ticket { at(now + seconds, work) }

    func cancel(_ ticket: Ticket?) {
        guard let ticket else { return }
        entries.removeAll { $0.order == ticket.order }
    }

    /// Does all that is due until `end`, and is at `end` then.
    @MainActor func run(until end: TimeInterval) {
        while let next = entries.last, next.at <= end {
            entries.removeLast()
            now = max(now, next.at)
            next.work()
        }
        now = max(now, end)
    }
}

/// A thread that works while the bench waits for it: one for RateCue's looks, and one for each of its writes.
final class VirtualWorker: @unchecked Sendable {
    private let clock: VirtualClock
    private let go = DispatchSemaphore(value: 0)
    private let back = DispatchSemaphore(value: 0)
    private var job: (work: @Sendable () -> Void, ended: VirtualClock.Work)?
    private var hasThread = false

    init(clock: VirtualClock) { self.clock = clock }

    /// Runs `work` until it sleeps or ends. `ended` is called on the main actor, at the moment it ended. One
    /// piece of work at a time.
    @MainActor func start(_ work: @escaping @Sendable () -> Void, ended: @escaping VirtualClock.Work) {
        job = (work, ended)
        if !hasThread {
            hasThread = true
            let thread = Thread { [self] in
                while true {
                    go.wait()
                    guard let job else { return }
                    job.work()
                    self.job = nil
                    clock.after(0, job.ended)
                    back.signal()
                }
            }
            thread.qualityOfService = .userInitiated
            thread.stackSize = 1 << 20
            thread.start()
        }
        resume()
    }

    /// Lets the thread go. Not while it has work.
    @MainActor func stop() {
        guard hasThread, job == nil else { return }
        hasThread = false
        go.signal()
    }

    /// Called on the worker's thread: gives the bench its turn until `seconds` have passed.
    func sleep(_ seconds: TimeInterval) {
        clock.after(max(0, seconds)) { [self] in resume() }
        back.signal()
        go.wait()
    }

    @MainActor private func resume() {
        go.signal()
        back.wait()
    }
}
