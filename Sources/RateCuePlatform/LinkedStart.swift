// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation
import MachO

/// Starts a program again by its own path when it was started through a link.
///
/// macOS looks for a program's bundle around the path it was started by. Through a link, such as the
/// one StreamWatch's installer makes to RateCue, that is the folder the link lies in. The program then
/// finds neither the version nor the credits of the app it is part of.
public enum LinkedStart {
    /// Comes back when there is no link to follow. It also comes back if macOS refuses the start: the
    /// program then goes on without its bundle, as it would have.
    public static func follow() {
        guard let started = startedPath(), let real = realPath(started),
              let bundle = realPath(Bundle.main.bundlePath),
              let own = ownPath(started: started, real: real, bundle: bundle) else { return }
        // The arguments are handed on as they came. The first is the program's own name.
        var arguments = Array(UnsafeBufferPointer(start: CommandLine.unsafeArgv, count: Int(CommandLine.argc)))
        guard !arguments.isEmpty else { return }
        arguments[0] = strdup(own)
        defer { free(arguments[0]) }
        execv(own, arguments + [nil])
    }

    /// The path to start again by. Nil when macOS found the app the program lies in, when the program
    /// lies in none, and when it was started by its real path already.
    static func ownPath(started: String, real: String, bundle: String) -> String? {
        let folder = URL(fileURLWithPath: real).deletingLastPathComponent()
        let contents = folder.deletingLastPathComponent()
        let app = contents.deletingLastPathComponent()
        guard started != real, folder.lastPathComponent == "MacOS", contents.lastPathComponent == "Contents",
              app.pathExtension == "app", app.path != bundle else { return nil }
        return real
    }

    /// The path the program was started by, with a link in it still a link.
    private static func startedPath() -> String? {
        var size = UInt32(PATH_MAX)
        let path = UnsafeMutablePointer<CChar>.allocate(capacity: Int(size))
        defer { path.deallocate() }
        return _NSGetExecutablePath(path, &size) == 0 ? String(cString: path) : nil
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
