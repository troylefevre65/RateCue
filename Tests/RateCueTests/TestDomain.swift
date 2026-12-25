// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A preference domain for one test, in a temporary folder that goes when the test ends.
///
/// The domain is the path of a file, which macOS takes in the place of a name, as `defaults` does.
/// With a name, macOS keeps the file in `~/Library/Preferences`, and it stays there: a domain whose
/// preferences were all removed has an empty file, which macOS writes again seconds after it is
/// deleted. On Dec 25, 2026 the tests had left 1,361 of those on one Mac.
struct TestDomain {
    let name: String
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("ratecue-settings-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        name = folder.appendingPathComponent("settings").path
    }

    func remove() {
        try? FileManager.default.removeItem(at: folder)
    }
}
