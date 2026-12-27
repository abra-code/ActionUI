// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// RegularFile+Windows.swift - the size and the bytes of a regular file on Windows: never a folder, a device or a pipe
// (whose read would block), checked again on the open handle, as on POSIX.

#if os(Windows)

import WinSDK

extension RegularFile {
    /// SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION (WinBase.h; the second is a macro Swift does not
    /// import): a named pipe's server that the path reaches ("//./pipe/name" passes the absolute-path check)
    /// may learn who connects through this open but cannot act as this user. Ignored for a file on a disk.
    private static let identificationOnly = DWORD(0x0010_0000) | DWORD(0x0001_0000)

    /// An open handle to `path` for reading, following links, sharing with other readers and writers;
    /// nil when it cannot be opened.
    private static func openForReading(_ path: String) -> HANDLE? {
        guard !path.utf8.contains(0) else { return nil }
        let handle = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ) | DWORD(FILE_SHARE_WRITE) | DWORD(FILE_SHARE_DELETE),
                        nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL) | identificationOnly, nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return nil }
        return handle
    }

    /// The size of `handle`'s file when it is a regular file on a disk (not a folder, device or pipe).
    private static func regularSize(_ handle: HANDLE) -> Int? {
        guard GetFileType(handle) == DWORD(FILE_TYPE_DISK) else { return nil }
        var information = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(handle, &information),
              information.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) == 0 else { return nil }
        return Int(information.nFileSizeHigh) << 32 | Int(information.nFileSizeLow)
    }

    /// The size of the regular file at `path`, following links; nil for anything else.
    public static func size(_ path: String) -> Int? {
        guard let handle = openForReading(path) else { return nil }
        defer { CloseHandle(handle) }
        return regularSize(handle)
    }

    /// The first `count` bytes of the regular file at `path`, fewer when it is shorter; nil when it cannot be read. The
    /// size checked before may be stale, so this checks the opened file again and never reads more than `count` bytes.
    static func beginning(_ path: String, count: Int) -> [UInt8]? {
        guard let handle = openForReading(path) else { return nil }
        defer { CloseHandle(handle) }
        guard let size = regularSize(handle) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(min(max(size, 0), count))
        var chunk = [UInt8](repeating: 0, count: min(64 * 1024, count))
        while bytes.count < count {
            let wanted = min(chunk.count, count - bytes.count)
            var got: DWORD = 0
            let read = chunk.withUnsafeMutableBytes { ReadFile(handle, $0.baseAddress, DWORD(wanted), &got, nil) }
            guard read else { return nil }
            if got == 0 { break }
            bytes.append(contentsOf: chunk[..<Int(got)])
        }
        return bytes
    }
}

#endif
