// Sources/Runtime/ImageDensity.swift
/*
 The size a PNG file is shown at on Linux and Windows when its Image is not resizable. A PNG can declare
 its pixels per meter (the pHYs chunk): a picture made for a 2x display has twice the pixels and declares
 144 pixels per inch, and AppKit shows it at pixels x 72 / density. GTK and WinUI ignore the density and
 would show it at twice its size. A PNG that declares 96 per inch, as some drawing programs write, is
 shown at three quarters of its pixels, also as in AppKit. Other formats, and a PNG that declares none,
 are shown at one point per pixel. (UIKit ignores the density, so Android does too.)

 Each renderer opens the file (ImageDensity+Adwaita.swift, ImageDensity+WinUI.swift).
*/

enum ImageDensity {
    /// Points per pixel, across and down, for a PNG read from its start: `read` gives the next bytes, that
    /// many or nil, and `skip` passes over bytes. Nil when it is not a PNG, declares no density, or declares
    /// 72 pixels per inch (one point per pixel).
    nonisolated static func pointsPerPixel(read: (Int) -> [UInt8]?, skip: (Int) -> Bool) -> (x: Double, y: Double)? {
        guard read(8) == [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a] else { return nil }
        // The density comes before the image data. A bound, for a file made of tiny chunks.
        for _ in 0..<256 {
            guard let header = read(8) else { return nil }
            let length = number(header[0..<4])
            switch Array(header[4..<8]) {
            case Array("pHYs".utf8):
                guard length == 9, let data = read(9), data[8] == 1 else { return nil } // 1: per meter
                return points(perMeterX: number(data[0..<4]), perMeterY: number(data[4..<8]))
            case Array("IDAT".utf8), Array("IEND".utf8):
                return nil
            default:
                // The chunk's data and its 4-byte checksum.
                guard skip(length + 4) else { return nil }
            }
        }
        return nil
    }

    /// Densities from 18 to 1152 per inch (4 times to 1/16 of the pixel size); others are taken as a
    /// mistake in the file.
    nonisolated private static func points(perMeterX x: Int, perMeterY y: Int) -> (x: Double, y: Double)? {
        // A PNG holds whole pixels per meter, so 72 per inch is 2834.65 written as 2835.
        let perInch = (x: (Double(x) * 0.0254).rounded(), y: (Double(y) * 0.0254).rounded())
        guard (18...1152).contains(perInch.x), (18...1152).contains(perInch.y), perInch != (72, 72) else { return nil }
        return (72 / perInch.x, 72 / perInch.y)
    }

    nonisolated private static func number(_ bytes: ArraySlice<UInt8>) -> Int {
        bytes.reduce(0) { $0 << 8 | Int($1) }
    }
}
