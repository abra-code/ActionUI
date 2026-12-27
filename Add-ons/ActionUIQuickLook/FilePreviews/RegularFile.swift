// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// RegularFile.swift - reads of a file that somebody else named: a regular file only, never a folder, a device or a pipe,
// whose read would block, and never more than a limit. RegularFile+Windows.swift has the reads on Windows.

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

public enum RegularFile {
    /// The file's text when it is UTF-8 with no NUL byte (a byte no text file holds) and at most
    /// `limit` bytes long, else nil.
    public static func text(_ path: String, limit: Int) -> String? {
        guard let bytes = Self.bytes(path, limit: limit), !bytes.contains(0) else { return nil }
        // Decoding replaces each invalid sequence with U+FFFD, so valid UTF-8 is exactly what
        // decodes back to the same bytes.
        let text = String(decoding: bytes, as: UTF8.self)
        return text.utf8.elementsEqual(bytes) ? text : nil
    }

    /// The bytes of the regular file at `path` when it is at most `limit` bytes long, else nil.
    public static func bytes(_ path: String, limit: Int) -> [UInt8]? {
        // One byte more tells a longer file; none when no file can be longer, and nothing below 0.
        guard limit >= 0, let bytes = beginning(path, count: limit == .max ? limit : limit + 1), bytes.count <= limit else {
            return nil
        }
        return bytes
    }

    #if !os(Windows)
    /// The size of the regular file at `path`, following links; nil for anything else (a folder,
    /// a device or a pipe, which would block a read).
    public static func size(_ path: String) -> Int? {
        guard !path.utf8.contains(0) else { return nil }
        var information = stat()
        guard stat(path, &information) == 0, information.st_mode & S_IFMT == S_IFREG else { return nil }
        return Int(information.st_size)
    }

    /// The first `count` bytes of the regular file at `path`, fewer when it is shorter; nil when it cannot be read.
    /// The size checked before may be stale: the file can have grown or been replaced since. So
    /// this never reads more than `count` bytes, and opens without blocking and checks again that it
    /// opened a regular file, so a pipe put in its place is not waited on.
    static func beginning(_ path: String, count: Int) -> [UInt8]? {
        guard !path.utf8.contains(0) else { return nil }
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var information = stat()
        guard fstat(descriptor, &information) == 0, information.st_mode & S_IFMT == S_IFREG else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(min(max(Int(information.st_size), 0), count))
        var chunk = [UInt8](repeating: 0, count: min(64 * 1024, count))
        while bytes.count < count {
            let wanted = min(chunk.count, count - bytes.count)
            let got = chunk.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, wanted) }
            if got < 0 && errno == EINTR { continue }
            guard got >= 0 else { return nil }
            if got == 0 { break }
            bytes.append(contentsOf: chunk[..<got])
        }
        return bytes
    }
    #endif
}
