// Sources/Runtime/ImageDensity.swift
/*
 The size a PNG file is shown at on Linux when its Image is not resizable. A PNG can declare its
 pixels per meter (the pHYs chunk): a picture made for a 2x display has twice the pixels and declares
 144 pixels per inch, and AppKit shows it at pixels x 72 / density. GTK ignores the density and would
 show it at twice its size. A PNG that declares 96 per inch, as some drawing programs write, is shown
 at three quarters of its pixels, also as in AppKit. Other formats, and a PNG that declares none, are
 shown at one point per pixel, as GTK does.
*/

#if canImport(Glibc)
import Glibc
#endif
import CAdwaita

enum ImageDensity {
    /// Points per pixel, across and down, for the PNG at `path`; nil when it is not a PNG, declares
    /// no density, or declares 72 pixels per inch (one point per pixel).
    nonisolated static func pointsPerPixel(ofFile path: String) -> (x: Double, y: Double)? {
        guard let file = fopen(path, "rb") else { return nil }
        defer { fclose(file) }
        guard read(file, 8) == [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a] else { return nil }
        // The density comes before the image data. A bound, for a file made of tiny chunks.
        for _ in 0..<256 {
            guard let header = read(file, 8) else { return nil }
            let length = number(header[0..<4])
            switch Array(header[4..<8]) {
            case Array("pHYs".utf8):
                guard length == 9, let data = read(file, 9), data[8] == 1 else { return nil } // 1: per meter
                return points(perMeterX: number(data[0..<4]), perMeterY: number(data[4..<8]))
            case Array("IDAT".utf8), Array("IEND".utf8):
                return nil
            default:
                // The chunk's data and its 4-byte checksum.
                guard fseek(file, length + 4, SEEK_CUR) == 0 else { return nil }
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

    nonisolated private static func read(_ file: UnsafeMutablePointer<FILE>, _ count: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: count)
        return fread(&bytes, 1, count, file) == count ? bytes : nil
    }

    nonisolated private static func number(_ bytes: ArraySlice<UInt8>) -> Int {
        bytes.reduce(0) { $0 << 8 | Int($1) }
    }

    /// Shows the image file at `path` in a GtkPicture, at the size its density gives.
    @MainActor static func show(_ path: String, in picture: OpaquePointer) {
        guard let scale = pointsPerPixel(ofFile: path), let texture = gdk_texture_new_from_filename(path, nil) else {
            gtk_picture_set_filename(picture, path)
            return
        }
        defer { g_object_unref(UnsafeMutableRawPointer(texture)) }
        var bounds = graphene_rect_t()
        graphene_rect_init(&bounds, 0, 0, Float(Double(gdk_texture_get_width(texture)) * scale.x),
                           Float(Double(gdk_texture_get_height(texture)) * scale.y))
        // The texture keeps all its pixels, for a display with more than one per point.
        let snapshot = gtk_snapshot_new()!
        gtk_snapshot_append_scaled_texture(snapshot, texture, GSK_SCALING_FILTER_TRILINEAR, &bounds)
        let paintable = gtk_snapshot_free_to_paintable(snapshot, &bounds.size)
        gtk_picture_set_paintable(picture, paintable)
        if let paintable { g_object_unref(UnsafeMutableRawPointer(paintable)) }
    }
}
