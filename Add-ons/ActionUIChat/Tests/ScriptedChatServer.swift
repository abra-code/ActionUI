// Add-ons/ActionUIChat/Tests/ScriptedChatServer.swift
//
// A server on 127.0.0.1 for the element's test on Linux. It speaks as much of an OpenAI-compatible server and of a
// chatview-acp-bridge as one question and its answer need. The transports' own tests live in the ChatView repo.

#if os(Linux)

import CAdwaita
import Dispatch
import FoundationEssentials
import Glibc

final class ScriptedChatServer: @unchecked Sendable {
    let port: UInt16
    private let listener: Int32

    init?() {
        listener = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let listener = listener
        let isBound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                bind(listener, address, length) == 0 && listen(listener, 8) == 0 && getsockname(listener, address, &length) == 0
            }
        }
        port = UInt16(bigEndian: address.sin_port)
        guard isBound else {
            close(listener)
            return nil
        }
        let queue = DispatchQueue(label: "chat server", attributes: .concurrent)
        queue.async {
            while true {
                let client = accept(listener, nil, nil)
                guard client >= 0 else { return }
                queue.async {
                    Connection(descriptor: client).serve()
                    close(client)
                }
            }
        }
    }

    func stop() {
        // Closing alone would leave accept() waiting.
        shutdown(listener, Int32(SHUT_RDWR))
        close(listener)
    }

    private struct Connection {
        let descriptor: Int32

        func serve() {
            var head = ""
            while !head.hasSuffix("\r\n\r\n") {
                guard let byte = read(1) else { return }
                head += String(decoding: byte, as: UTF8.self)
            }
            func field(_ name: String) -> String? {
                head.split(separator: "\r\n").first { $0.lowercased().hasPrefix(name + ":") }
                    .map { $0.dropFirst(name.count + 1).filter { $0 != " " } }
            }
            if let key = field("sec-websocket-key") {
                serveBridge(key)
                return
            }
            guard let body = read(field("content-length").flatMap { Int($0) } ?? 0) else { return }
            var answer = #"{"data":[{"id":"scripted-model"}]}"#
            if head.hasPrefix("POST /v1/chat/completions ") {
                let question = String(decoding: body, as: UTF8.self)
                let word = question.contains("scripted-model") && question.contains("Hello server") ? "Hello" : "What?"
                answer = "data: {\"choices\":[{\"delta\":{\"content\":\"\(word) \"}}]}\n\n"
                    + "data: {\"choices\":[{\"delta\":{\"content\":\"from the server\"}}]}\n\ndata: [DONE]\n\n"
            }
            write(Array("HTTP/1.1 200 OK\r\nContent-Length: \(answer.utf8.count)\r\nConnection: close\r\n\r\n\(answer)".utf8))
        }

        private struct Request: Decodable {
            let id: Int?
            let method: String
        }

        private func serveBridge(_ key: String) {
            let hex = g_compute_checksum_for_string(G_CHECKSUM_SHA1, key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11", -1)!
            let digits = Array(String(cString: hex))
            g_free(hex)
            let digest = Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...$0 + 1]), radix: 16)! })
            write(Array(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                         + "Sec-WebSocket-Accept: \(digest.base64EncodedString())\r\n\r\n").utf8))
            while let text = readText() {
                guard let request = try? JSONDecoder().decode(Request.self, from: Data(text)), let id = request.id else { continue }
                let result = switch request.method {
                case "initialize": #"{"protocolVersion":1,"agentInfo":{"name":"scripted"}}"#
                case "session/new": #"{"sessionId":"s1"}"#
                default: #"{"turn":1}"#
                }
                writeText(#"{"jsonrpc":"2.0","id":\#(id),"result":\#(result)}"#)
                if request.method == "session/prompt" {
                    writeText(#"{"jsonrpc":"2.0","method":"session/update","params":{"seq":1,"sessionId":"s1","update":"#
                              + #"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Hello from the agent"}}}}"#)
                    writeText(#"{"jsonrpc":"2.0","method":"bridge/turn_ended","params":{"seq":2,"sessionId":"s1","turn":1,"stopReason":"end_turn"}}"#)
                }
            }
        }

        /// The text of the next frame, or nil at any other frame and at the end.
        private func readText() -> [UInt8]? {
            guard let start = read(2), start[0] == 0x81 else { return nil }
            var size = Int(start[1] & 0x7F)
            if size >= 126 {
                guard let long = read(size == 126 ? 2 : 8) else { return nil }
                size = long.reduce(0) { $0 << 8 | Int($1) }
            }
            guard let mask = read(4), let masked = read(size) else { return nil }
            return masked.enumerated().map { $1 ^ mask[$0 & 3] }
        }

        private func writeText(_ text: String) {
            let bytes = Array(text.utf8)
            let size = bytes.count < 126 ? [UInt8(bytes.count)] : [126, UInt8(bytes.count >> 8), UInt8(bytes.count & 0xFF)]
            write([0x81] + size + bytes)
        }

        private func read(_ count: Int) -> [UInt8]? {
            var bytes = [UInt8](repeating: 0, count: count)
            guard count == 0 || recv(descriptor, &bytes, count, Int32(MSG_WAITALL)) == count else { return nil }
            return bytes
        }

        private func write(_ bytes: [UInt8]) {
            _ = send(descriptor, bytes, bytes.count, Int32(MSG_NOSIGNAL))
        }
    }
}

#endif
