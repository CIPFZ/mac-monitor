import Foundation
import Darwin

/// The descriptor owns the lock. Never unlink a live lock file.
final class InstanceLock {
    private let descriptor: Int32

    static func acquire() throws -> InstanceLock? {
        let base = try FileManager.default.url(for: .applicationSupportDirectory,
                                               in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.monitor.MenuMonitor")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try InstanceLock(at: directory.appendingPathComponent("instance.lock"))
    }

    init?(at url: URL) throws {
        let fd = open(url.path, O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            let code = errno
            if code == EWOULDBLOCK { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        descriptor = fd
    }

    deinit { close(descriptor) }
}
