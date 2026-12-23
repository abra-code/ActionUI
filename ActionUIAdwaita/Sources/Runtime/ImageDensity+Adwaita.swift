// Sources/Runtime/ImageDensity+Adwaita.swift
// Shows a PNG file in a GtkPicture at the size its density gives (ImageDensity).

#if canImport(Glibc)
import Glibc
#endif
import CAdwaita

extension ImageDensity {
    /// Points per pixel for the file at `path`; nil for one point per pixel, and when it cannot be read.
    nonisolated static func pointsPerPixel(ofFile path: String) -> (x: Double, y: Double)? {
        guard let file = fopen(path, "rb") else { return nil }
        defer { fclose(file) }
        return pointsPerPixel(read: { count in
            var bytes = [UInt8](repeating: 0, count: count)
            return fread(&bytes, 1, count, file) == count ? bytes : nil
        }, skip: { fseek(file, $0, SEEK_CUR) == 0 })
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
