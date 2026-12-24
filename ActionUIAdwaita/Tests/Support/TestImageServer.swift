// Tests/Support/TestImageServer.swift
/*
 Test images for the URL loading tests: PNG bytes and files of a given size, and an http server on
 the loopback address (libsoup's SoupServer, on the main loop) that serves the PNG at
 /image.png (and after a second at /slow.png), text at /text.txt, ActionUI JSON at /view.json, and 404
 for anything else. It counts the requests it answers. /trickle.bin comes in 100 pieces over a second.
 Redirects: /redirect-stalled to /image.png (relative) with a body that never ends, /loop to itself,
 /to-file to a file URL, /to-never to /never.json. HastyServer is a plain socket server that answers
 before it is asked.
*/

import XCTest
import CAdwaita
import CSoup
@testable import ActionUI

@MainActor
enum TestImages {
    /// A red PNG of this size, as bytes.
    static func png(width: Int32, height: Int32) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: Int(width * height * 4))
        for index in stride(from: 0, to: pixels.count, by: 4) {
            pixels[index] = 255
            pixels[index + 3] = 255
        }
        let bytes = g_bytes_new(pixels, gsize(pixels.count))!
        defer { g_bytes_unref(bytes) }
        let texture = gdk_memory_texture_new(width, height, GDK_MEMORY_R8G8B8A8, bytes, gsize(width * 4))!
        defer { g_object_unref(UnsafeMutableRawPointer(texture)) }
        let png = gdk_texture_save_to_png_bytes(texture)!
        defer { g_bytes_unref(png) }
        var size: gsize = 0
        let data = g_bytes_get_data(png, &size)!
        return Array(UnsafeRawBufferPointer(start: data, count: Int(size)))
    }

    /// Writes `bytes` to a new file in the temporary folder; returns its path.
    static func file(_ bytes: [UInt8], name: String) throws -> String {
        let path = NSTemporaryDirectory() + "actionui-\(ProcessInfo.processInfo.processIdentifier)-\(name)"
        try Data(bytes).write(to: URL(fileURLWithPath: path))
        return path
    }

    /// The file URL of a path.
    static func fileURL(_ path: String) -> String {
        URL(fileURLWithPath: path).absoluteString
    }
}

/// What the server serves; read by its C handler, on the main thread.
nonisolated(unsafe) private var servedPNG: [UInt8] = []
nonisolated(unsafe) private var servedJSON = ""
nonisolated(unsafe) private var servedRequests = 0
/// The size of the body "/big.bin" serves (zero bytes).
nonisolated(unsafe) var servedBigSize = 0

/// Answers a paused /slow.png request with the PNG, then releases the reference taken for it.
private let answerSlowly: @convention(c) (gpointer?) -> gboolean = { data in
    guard let data else { return 0 }
    let message = OpaquePointer(data)
    soup_server_message_set_status(message, 200, nil)
    servedPNG.withUnsafeBufferPointer { buffer in
        soup_server_message_set_response(message, "image/png", SOUP_MEMORY_COPY, buffer.baseAddress, gsize(buffer.count))
    }
    soup_server_message_unpause(message)
    g_object_unref(data)
    return 0   // G_SOURCE_REMOVE
}

/// The pieces of /trickle.bin still to send.
nonisolated(unsafe) private var servedPieces = 0

/// Sends the next piece of a /trickle.bin body, then its end.
private let sendPiece: @convention(c) (gpointer?) -> gboolean = { data in
    guard let data else { return 0 }
    let message = OpaquePointer(data)
    let body = soup_server_message_get_response_body(message)
    servedPieces -= 1
    if servedPieces > 0 {
        soup_message_body_append(body, SOUP_MEMORY_COPY, "piece", 5)
    } else {
        soup_message_body_complete(body)
    }
    soup_server_message_unpause(message)
    guard servedPieces == 0 else { return 1 }   // G_SOURCE_CONTINUE
    g_object_unref(data)
    return 0
}

private let handleRequest: @convention(c) (UnsafeMutablePointer<SoupServer>?, OpaquePointer?, UnsafePointer<CChar>?, OpaquePointer?, gpointer?) -> Void = { _, message, path, _, _ in
    guard let message else { return }
    servedRequests += 1
    switch path.map({ String(cString: $0) }) {
    case "/image.png":
        soup_server_message_set_status(message, 200, nil)
        servedPNG.withUnsafeBufferPointer { buffer in
            soup_server_message_set_response(message, "image/png", SOUP_MEMORY_COPY, buffer.baseAddress, gsize(buffer.count))
        }
    case "/slow.png":
        // Answered a second later, on the main loop.
        soup_server_message_pause(message)
        g_timeout_add(1000, answerSlowly, g_object_ref(UnsafeMutableRawPointer(message)))
    case "/text.txt":
        soup_server_message_set_status(message, 200, nil)
        soup_server_message_set_response(message, "text/plain", SOUP_MEMORY_COPY, "not an image", 12)
    case "/view.json":
        soup_server_message_set_status(message, 200, nil)
        let bytes = Array(servedJSON.utf8)
        bytes.withUnsafeBufferPointer { buffer in
            soup_server_message_set_response(message, "application/json", SOUP_MEMORY_COPY, buffer.baseAddress, gsize(buffer.count))
        }
    case "/big.bin":
        soup_server_message_set_status(message, 200, nil)
        let bytes = [UInt8](repeating: 0, count: servedBigSize)
        bytes.withUnsafeBufferPointer { buffer in
            soup_server_message_set_response(message, "application/octet-stream", SOUP_MEMORY_COPY, buffer.baseAddress, gsize(buffer.count))
        }
    case "/trickle.bin":
        soup_server_message_set_status(message, 200, nil)
        soup_message_headers_set_encoding(soup_server_message_get_response_headers(message), SOUP_ENCODING_CHUNKED)
        servedPieces = 100
        g_timeout_add(10, sendPiece, g_object_ref(UnsafeMutableRawPointer(message)))
    case "/redirect-stalled":
        // A redirect whose body never ends: a client that reads it before following waits for good.
        soup_server_message_set_status(message, 302, nil)
        let headers = soup_server_message_get_response_headers(message)
        soup_message_headers_replace(headers, "Location", "/image.png")
        soup_message_headers_set_encoding(headers, SOUP_ENCODING_CHUNKED)
        soup_message_body_append(soup_server_message_get_response_body(message), SOUP_MEMORY_COPY, "partial", 7)
    case "/loop":
        soup_server_message_set_status(message, 302, nil)
        soup_message_headers_replace(soup_server_message_get_response_headers(message), "Location", "/loop")
    case "/to-file":
        soup_server_message_set_status(message, 301, nil)
        soup_message_headers_replace(soup_server_message_get_response_headers(message), "Location", "file:///etc/hostname")
    case "/to-never":
        soup_server_message_set_status(message, 307, nil)
        soup_message_headers_replace(soup_server_message_get_response_headers(message), "Location", "never.json")
    case "/never.json":
        // Never answered: the request waits until the client gives up or the server stops.
        soup_server_message_pause(message)
    default:
        soup_server_message_set_status(message, 404, nil)
    }
}

@MainActor
final class TestImageServer {
    private let server: UnsafeMutablePointer<SoupServer>
    /// The server's address, "http://127.0.0.1:<port>", without a trailing slash.
    let base: String

    init(png: [UInt8], json: String = "") throws {
        servedPNG = png
        servedJSON = json
        servedRequests = 0
        server = typed(OpaquePointer(g_object_new_with_properties(soup_server_get_type(), 0, nil, nil)!))
        soup_server_add_handler(server, nil, handleRequest, nil, nil)
        var error: UnsafeMutablePointer<GError>?
        guard soup_server_listen_local(server, 0, SOUP_SERVER_LISTEN_IPV4_ONLY, &error) != 0 else {
            let message = error.map { String(cString: $0.pointee.message) } ?? "unknown error"
            if let error { g_error_free(error) }
            g_object_unref(UnsafeMutableRawPointer(server))
            throw XCTSkip("no loopback http server: \(message)")
        }
        let uris = soup_server_get_uris(server)
        defer { g_slist_free_full(uris) { g_uri_unref(OpaquePointer($0)) } }
        let first = OpaquePointer(uris!.pointee.data!)
        let text = takeGString(g_uri_to_string(first)) ?? ""
        base = text.hasSuffix("/") ? String(text.dropLast()) : text
    }

    /// The requests answered since the server started.
    var requests: Int { servedRequests }

    func stop() {
        soup_server_disconnect(server)
        g_object_unref(UnsafeMutableRawPointer(server))
    }
}

/// The connections of HastyServer, kept open until it stops.
nonisolated(unsafe) private var hastyConnections: [UnsafeMutableRawPointer] = []

private let answerAtOnce: @convention(c) (OpaquePointer?, OpaquePointer?, OpaquePointer?, gpointer?) -> gboolean = { _, connection, _, _ in
    guard let connection else { return 0 }
    let answer = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nhi"
    g_output_stream_write_all(g_io_stream_get_output_stream(typed(connection)), answer, gsize(answer.utf8.count), nil, nil, nil)
    hastyConnections.append(g_object_ref(UnsafeMutableRawPointer(connection)))
    return 1
}

/// A server on the loopback address that answers each connection before it has a request, so that a
/// client finds the answer there at its first look.
@MainActor
final class HastyServer {
    private let service: OpaquePointer
    let base: String

    init() throws {
        service = OpaquePointer(g_socket_service_new()!)
        let loopback = g_inet_address_new_loopback(G_SOCKET_FAMILY_IPV4)!
        let address = g_inet_socket_address_new(loopback, 0)!
        g_object_unref(UnsafeMutableRawPointer(loopback))
        defer { g_object_unref(UnsafeMutableRawPointer(address)) }
        var bound: UnsafeMutablePointer<GSocketAddress>?
        guard g_socket_listener_add_address(typed(service), address, G_SOCKET_TYPE_STREAM, G_SOCKET_PROTOCOL_TCP, nil, &bound, nil) != 0,
              let bound else {
            g_object_unref(UnsafeMutableRawPointer(service))
            throw XCTSkip("no loopback server")
        }
        base = "http://127.0.0.1:\(g_inet_socket_address_get_port(typed(OpaquePointer(bound))))"
        g_object_unref(UnsafeMutableRawPointer(bound))
        g_signal_connect_data(UnsafeMutableRawPointer(service), "incoming", unsafeBitCast(answerAtOnce, to: GCallback.self), nil, nil,
                              GConnectFlags(rawValue: 0))
        g_socket_service_start(typed(service))
    }

    func stop() {
        g_socket_service_stop(typed(service))
        g_socket_listener_close(typed(service))
        g_object_unref(UnsafeMutableRawPointer(service))
        hastyConnections.forEach { g_object_unref($0) }
        hastyConnections = []
    }
}
