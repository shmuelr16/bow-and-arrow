import CryptoKit
import Foundation

/// The first lines of a browser's request.
struct WebRequest {
    var method: String, path: String, headers: [String: String]

    enum Reading { case incomplete, bad, request(WebRequest, rest: Data) }
    static let limit = 16_384

    static func read(_ data: Data) -> Reading {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return data.count > limit ? .bad : .incomplete }
        guard end.lowerBound - data.startIndex <= limit, let text = String(data: data[..<end.lowerBound], encoding: .utf8) else { return .bad }
        let lines = text.components(separatedBy: "\r\n"), first = lines[0].split(separator: " ")
        guard first.count == 3, first[2].hasPrefix("HTTP/1.") else { return .bad }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .bad }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let path = first[1].split(separator: "?", omittingEmptySubsequences: false).first.map(String.init) ?? "/"
        return .request(WebRequest(method: String(first[0]), path: path, headers: headers), rest: Data(data[end.upperBound...]))
    }

    /// The answer that turns this connection into a WebSocket. Only the game's own page may ask for it.
    var webSocketAnswer: Data? {
        guard method == "GET", headers["upgrade"]?.lowercased() == "websocket", headers["sec-websocket-version"] == "13",
              let key = headers["sec-websocket-key"], let host = headers["host"], let origin = headers["origin"],
              origin == "https://\(host)" || origin == "http://\(host)" else { return nil }
        let accept = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
        return Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n".utf8)
    }

    static func answer(_ status: String, type: String = "text/plain; charset=utf-8", body: Data) -> Data {
        Data("""
        HTTP/1.1 \(status)\r
        Content-Type: \(type)\r
        Content-Length: \(body.count)\r
        Cache-Control: no-store\r
        X-Content-Type-Options: nosniff\r
        Referrer-Policy: no-referrer\r
        Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:; connect-src 'self' ws: wss:; frame-ancestors 'none'\r
        Connection: close\r
        \r

        """.utf8) + body
    }
}

/// WebSocket messages: short ones only, which is all this game needs.
struct WebSocketReader {
    enum Message: Equatable { case text(Data), ping(Data), close }
    struct Broken: Error {}
    static let limit = 4096
    private var buffer: [UInt8] = []

    mutating func add(_ data: Data) throws -> [Message] {
        buffer += data
        var found: [Message] = [], at = 0
        while buffer.count - at >= 2 {
            let head = buffer[at], mask = buffer[at + 1]
            // A browser always masks, and never needs several parts for a message this short.
            guard head & 0xF0 == 0x80, mask & 0x80 != 0 else { throw Broken() }
            var length = Int(mask & 0x7F), start = at + 2
            if length == 126 {
                guard buffer.count >= at + 4 else { break }
                length = Int(buffer[at + 2]) << 8 | Int(buffer[at + 3]); start = at + 4
            }
            guard length <= Self.limit, mask & 0x7F != 127 else { throw Broken() }
            guard buffer.count >= start + 4 + length else { break }
            let key = buffer[start..<start + 4], body = Data((0..<length).map { buffer[start + 4 + $0] ^ key[start + $0 % 4] })
            at = start + 4 + length
            switch head & 0x0F {
            case 1, 2: found.append(.text(body))
            case 8: found.append(.close)
            case 9: found.append(.ping(body))
            case 10: break
            default: throw Broken()
            }
        }
        buffer.removeFirst(at)
        return found
    }

    static func frame(_ body: Data, kind: UInt8 = 1) -> Data {
        var d = Data([0x80 | kind])
        if body.count < 126 { d.append(UInt8(body.count)) } else { d.append(contentsOf: [126, UInt8(body.count >> 8 & 255), UInt8(body.count & 255)]) }
        return d + body
    }
}

/// This Mac's place in the local network.
struct LocalNetwork: Equatable {
    var name: String, address: UInt32, mask: UInt32
    var text: String { Self.text(address) }

    static func text(_ a: UInt32) -> String { [24, 16, 8, 0].map { String(a >> $0 & 255) }.joined(separator: ".") }
    static func number(_ text: String) -> UInt32? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard parts.count == 4, !parts.contains(nil) else { return nil }
        return parts.reduce(0) { $0 << 8 | UInt32($1!) }
    }
    /// Wi-Fi and cable only: a phone can't reach a VPN's address.
    static func all() -> [LocalNetwork] {
        var first: UnsafeMutablePointer<ifaddrs>?, found: [LocalNetwork] = []
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        for p in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let i = p?.pointee, let a = i.ifa_addr, let m = i.ifa_netmask, a.pointee.sa_family == UInt8(AF_INET), i.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            let name = String(cString: i.ifa_name)
            func value(_ s: UnsafeMutablePointer<sockaddr>) -> UInt32 { s.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) } }
            if name.hasPrefix("en"), value(a) >> 16 != 0xA9FE { found.append(.init(name: name, address: value(a), mask: value(m))) }
        }
        return found
    }
    /// True for this Mac itself and for devices in one of its own networks.
    static func isLocal(_ other: UInt32, networks: [LocalNetwork]) -> Bool {
        other >> 24 == 127 || networks.contains { $0.mask != 0 && other & $0.mask == $0.address & $0.mask }
    }
}
