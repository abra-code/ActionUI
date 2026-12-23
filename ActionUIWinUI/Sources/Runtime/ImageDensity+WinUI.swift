// Sources/Runtime/ImageDensity+WinUI.swift
// Reads a PNG file's density on Windows (ImageDensity).

import ucrt

extension ImageDensity {
    /// Points per pixel for the file at `path`, a regular file (Image.isRegularFile, asked first: a device or
    /// a pipe is never opened); nil for one point per pixel, and when it cannot be read.
    nonisolated static func pointsPerPixel(ofFile path: String) -> (x: Double, y: Double)? {
        let opened = path.withCString(encodedAs: UTF16.self) { path in
            "rb".withCString(encodedAs: UTF16.self) { mode in _wfsopen(path, mode, _SH_DENYNO) }
        }
        guard let file = opened else { return nil }
        defer { fclose(file) }
        return pointsPerPixel(read: { count in
            var bytes = [UInt8](repeating: 0, count: count)
            return fread(&bytes, 1, count, file) == count ? bytes : nil
        }, skip: { _fseeki64(file, Int64($0), SEEK_CUR) == 0 })
    }
}
