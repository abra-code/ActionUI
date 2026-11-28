// ActionUIWinUI/Apps/Demo/Sources/ActionUIWinUIDemo/HostSurfaceDemoClient.swift
/*
 The app side of the HostSurface demo (the add-ons' Resources/HostSurface.json) on Windows, as
 HostSurfaceDemoClient is in the add-ons' test app on the Mac: the surface is cleared to a color that
 cycles over time, with a trail of white squares where the pointer drags; scrolling shifts the color
 and the C key clears the trail. On Windows the element is a frame sink, so the client draws each
 frame on the CPU and presents its pixels (ActionUIHostSurface.presentPixels), where the Mac client
 draws with Metal. It shows the client contract: build on "created", resize on "changed", stop drawing
 while suspended, let go of everything on "destroyed", draw on frame callbacks, and take input. The
 toggles under the surface change its properties through the model, as a host would.
*/

import ActionUIHostSurface
import ActionUISwiftAdapter
import ucrt

@MainActor
final class HostSurfaceDemoClient: HostSurfaceDelegate {
    static let shared = HostSurfaceDemoClient()

    /// One live surface: its size in pixels, its scale, where the pointer dragged (in pixels), and
    /// whether it is suspended.
    private struct Surface {
        var width = 0
        var height = 0
        var scale = 1.0
        var trail: [(x: Int, y: Int)] = []
        var suspended = false
    }

    private var surfaces: [UInt64: Surface] = [:]
    private var hueShift = 0.0
    /// The frame being drawn, one opaque BGRA pixel per element (blue in the low byte), reused between frames.
    private var pixels: [UInt32] = []
    private static let squareSide = 16
    private static let trailLength = 400

    static func install() {
        ActionUIHostSurface.setDelegate(shared, forSurfaceName: "demo.metal")
        ActionUISwift.registerActionHandler(actionID: "hostSurface.animate") { _, windowUUID, viewID, _, _ in
            let on = ActionUISwift.getElementValue(windowUUID: windowUUID, viewID: viewID) as? Bool ?? false
            ActionUISwift.setElementProperty(windowUUID: windowUUID, viewID: 90, propertyName: "continuous", value: on)
        }
        ActionUISwift.registerActionHandler(actionID: "hostSurface.hidden") { _, windowUUID, viewID, _, _ in
            let on = ActionUISwift.getElementValue(windowUUID: windowUUID, viewID: viewID) as? Bool ?? false
            ActionUISwift.setElementProperty(windowUUID: windowUUID, viewID: 90, propertyName: "hidden", value: on)
        }
        ActionUISwift.registerActionHandler(actionID: "hostSurface.padding") { _, windowUUID, viewID, _, _ in
            let on = ActionUISwift.getElementValue(windowUUID: windowUUID, viewID: viewID) as? Bool ?? false
            ActionUISwift.setElementProperty(windowUUID: windowUUID, viewID: 90, propertyName: "padding", value: on ? 24 : 0)
        }
    }

    func hostSurface(_ surface: HostSurfaceInfo, event: HostSurfaceEvent) {
        print("[HostSurface] \(event) #\(surface.surfaceID) view \(surface.viewID) \(surface.widthPixels)x\(surface.heightPixels) px at scale \(surface.scale)")
        let id = surface.surfaceID
        switch event {
        case .created, .changed:
            var state = surfaces[id] ?? Surface()
            state.width = surface.widthPixels
            state.height = surface.heightPixels
            state.scale = surface.scale
            surfaces[id] = state
            // Not continuous: one frame shows the new size.
            ActionUIHostSurface.requestFrame(surfaceID: id)
        case .suspended:
            surfaces[id]?.suspended = true
        case .resumed:
            surfaces[id]?.suspended = false
            ActionUIHostSurface.requestFrame(surfaceID: id)
        case .destroyed:
            surfaces[id] = nil
            if surfaces.isEmpty {
                pixels = []
            }
        }
    }

    func hostSurfaceInput(_ surface: HostSurfaceInfo, event: HostSurfaceInput) {
        let id = surface.surfaceID
        guard var state = surfaces[id] else { return }
        switch event.kind {
        case AUIHostInputPointerDown, AUIHostInputPointerDrag:
            state.trail.append((x: Int(event.event.x * state.scale), y: Int(event.event.y * state.scale)))
            state.trail = Array(state.trail.suffix(Self.trailLength))
        case AUIHostInputScroll:
            hueShift += event.event.deltaY / 200
        case AUIHostInputKeyDown:
            print("[HostSurface] key \(event.code) text \(event.text ?? "")")
            if event.code == "KeyC" {
                state.trail = []
            }
        case AUIHostInputFocusIn, AUIHostInputFocusOut:
            print("[HostSurface] \(event.kind == AUIHostInputFocusIn ? "focus in" : "focus out")")
        default:
            return
        }
        surfaces[id] = state
        ActionUIHostSurface.requestFrame(surfaceID: id)
    }

    func hostSurfaceFrame(_ surface: HostSurfaceInfo, timestamp: Double) {
        guard let state = surfaces[surface.surfaceID], !state.suspended, state.width > 0, state.height > 0 else { return }
        let width = state.width
        let height = state.height
        // The background: the Mac client's color, as one opaque BGRA pixel.
        let phase = timestamp.truncatingRemainder(dividingBy: 6) / 6 * 2 * Double.pi + hueShift
        let background = Self.pixel(red: 0.5 + 0.4 * cos(phase), green: 0.5 + 0.4 * cos(phase - 2.1),
                                    blue: 0.5 + 0.4 * cos(phase + 2.1))
        if pixels.count == width * height {
            pixels.withUnsafeMutableBufferPointer { $0.update(repeating: background) }
        } else {
            pixels = Array(repeating: background, count: width * height)
        }
        // The trail: a white square at each point, those reaching past the frame left out as on the Mac.
        let side = Self.squareSide
        let white = Self.pixel(red: 1, green: 1, blue: 1)
        pixels.withUnsafeMutableBufferPointer { frame in
            for point in state.trail {
                let left = point.x - side / 2
                let top = point.y - side / 2
                guard left >= 0, top >= 0, left + side <= width, top + side <= height else { continue }
                for row in top..<(top + side) {
                    let start = row * width + left
                    UnsafeMutableBufferPointer(rebasing: frame[start..<(start + side)]).update(repeating: white)
                }
            }
        }
        // Premultiplied BGRA, which the sink copies row by row: alpha is 255, so it is the same image as BGRX,
        // which the sink converts byte by byte (tens of milliseconds a frame at 1600 by 800 pixels in a debug build).
        pixels.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            ActionUIHostSurface.presentPixels(surfaceID: surface.surfaceID, width: width, height: height, stride: width * 4,
                                              format: Int32(AUIHostPixelBGRA8Premultiplied.rawValue), pixels: base)
        }
    }

    /// An opaque BGRA pixel of the color (components from 0 to 1): blue in the low byte, alpha 255 in the high byte.
    private static func pixel(red: Double, green: Double, blue: Double) -> UInt32 {
        func byte(_ value: Double) -> UInt32 { UInt32(max(0, min(255, (value * 255).rounded()))) }
        return 0xFF00_0000 | byte(red) << 16 | byte(green) << 8 | byte(blue)
    }
}
