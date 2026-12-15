// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import Network
@testable import Client

enum TotusTestServerError: Error {
    case closed
    case unexpected(String)
}

/// Lets only the first of several callbacks resume a continuation.
final class TotusResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.withLock {
            defer { claimed = true }
            return !claimed
        }
    }
}

/// A TCP connection read and written with async calls. Only one task reads it at a time.
final class TotusTestConnection: @unchecked Sendable {
    let connection: NWConnection
    private var buffer = Data()

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    func start(queue: DispatchQueue) async throws {
        let once = TotusResumeOnce()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.claim() { continuation.resume() }
                case .failed(let error), .waiting(let error):
                    if once.claim() { continuation.resume(throwing: error) }
                case .cancelled:
                    if once.claim() { continuation.resume(throwing: TotusTestServerError.closed) }
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    func read(count: Int) async throws -> Data {
        while buffer.count < count {
            guard let more = try await receive() else { throw TotusTestServerError.closed }
            buffer.append(more)
        }
        let result = Data(buffer.prefix(count))
        buffer = Data(buffer.dropFirst(count))
        return result
    }

    /// The bytes up to and including `delimiter`.
    func read(until delimiter: Data, limit: Int = 65_536) async throws -> Data {
        while true {
            if let range = buffer.range(of: delimiter) {
                let result = Data(buffer[buffer.startIndex..<range.upperBound])
                buffer = Data(buffer[range.upperBound...])
                return result
            }
            guard buffer.count < limit, let more = try await receive() else { throw TotusTestServerError.closed }
            buffer.append(more)
        }
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    /// Copies what arrives here to `other` until either side closes, then closes both.
    func pipe(to other: TotusTestConnection) async {
        var pending = buffer
        buffer = Data()
        while true {
            if !pending.isEmpty {
                do { try await other.send(pending) } catch { break }
            }
            guard let data = try? await receive() else { break }
            pending = data
        }
        connection.cancel()
        other.connection.cancel()
    }

    /// The next bytes, or nil once the peer has closed the connection.
    private func receive() async throws -> Data? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if let error {
                    continuation.resume(throwing: error)
                } else if isComplete {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }
}

/// Accepts TCP connections on a loopback port and hands each one to `handle`.
final class TotusTestListener: @unchecked Sendable {
    let queue = DispatchQueue(label: "totus.test-listener")
    private let listener: NWListener
    private let lock = NSLock()
    private var connections: [TotusTestConnection] = []
    private var accepted = 0

    init(handle: @escaping @Sendable (TotusTestConnection) async -> Void) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self, queue = self.queue] connection in
            guard let self else {
                connection.cancel()
                return
            }
            let wrapped = TotusTestConnection(connection)
            self.lock.withLock { self.accepted += 1 }
            self.track(wrapped)
            Task {
                do {
                    try await wrapped.start(queue: queue)
                } catch {
                    return
                }
                await handle(wrapped)
            }
        }
    }

    /// The number of connections accepted so far.
    var acceptedCount: Int {
        lock.withLock { accepted }
    }

    /// Starts listening and returns the port.
    func start() async throws -> UInt16 {
        let once = TotusResumeOnce()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    if once.claim() { continuation.resume(returning: self?.listener.port?.rawValue ?? 0) }
                case .failed(let error), .waiting(let error):
                    if once.claim() { continuation.resume(throwing: error) }
                case .cancelled:
                    if once.claim() { continuation.resume(throwing: TotusTestServerError.closed) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    /// Closes the connection when the listener stops.
    func track(_ connection: TotusTestConnection) {
        lock.withLock { connections.append(connection) }
    }

    /// Stops accepting connections and closes every open one.
    func stop() {
        listener.cancel()
        let open = lock.withLock {
            defer { connections.removeAll() }
            return connections
        }
        open.forEach { $0.connection.cancel() }
    }
}

/// A web server on loopback that answers every request with the same small page, never cached.
final class TotusTestTarget: @unchecked Sendable {
    static let title = "Totus proxy target"

    private let listener: TotusTestListener
    private let log: TotusTestRequestLog

    /// - Parameter headers: header lines every response carries too, such as `Set-Cookie: a=b; Path=/`.
    init(headers: [String] = []) throws {
        let log = TotusTestRequestLog()
        self.log = log
        listener = try TotusTestListener { connection in
            await TotusTestTarget.serve(connection, headers: headers, log: log)
        }
    }

    /// Connections the server accepted.
    var connectionCount: Int { listener.acceptedCount }

    /// The request line and headers of each request the server received, in order.
    var requestHeads: [String] { log.heads }

    func start() async throws -> UInt16 {
        try await listener.start()
    }

    func stop() {
        listener.stop()
    }

    private static func serve(_ connection: TotusTestConnection, headers: [String], log: TotusTestRequestLog) async {
        let body = Data("<!DOCTYPE html><html><head><title>\(title)</title></head><body>OK</body></html>".utf8)
        let head = ([
            "HTTP/1.1 200 OK",
            "Content-Type: text/html; charset=utf-8",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
        ] + headers + ["", ""]).joined(separator: "\r\n")
        while let request = try? await connection.read(until: Data("\r\n\r\n".utf8)) {
            log.append(String(decoding: request, as: UTF8.self))
            guard (try? await connection.send(Data(head.utf8) + body)) != nil else { break }
        }
        connection.connection.cancel()
    }
}

private final class TotusTestRequestLog: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [String] = []

    var heads: [String] { lock.withLock { all } }

    func append(_ head: String) {
        lock.withLock { all.append(head) }
    }
}

/// An HTTP CONNECT or SOCKS5 proxy on loopback. Whatever host a client asks for, it connects to the target
/// server, and records the host as the client named it.
final class TotusTestProxy: @unchecked Sendable {
    enum Kind: Sendable {
        case httpConnect
        case socks5
    }

    private let kind: Kind
    private let targetPort: UInt16
    private let credential: TotusProxyCredential?
    private let lock = NSLock()
    private var hosts: [String] = []
    private var forwarded = 0
    private var listener: TotusTestListener?

    /// - Parameter credential: the username and password clients must give, or nil for none.
    init(kind: Kind, targetPort: UInt16, credential: TotusProxyCredential? = nil) {
        self.kind = kind
        self.targetPort = targetPort
        self.credential = credential
    }

    /// The hosts clients asked for, in order.
    var requestedHosts: [String] {
        lock.withLock { hosts }
    }

    /// Connections the proxy made to the target.
    var forwardedCount: Int {
        lock.withLock { forwarded }
    }

    func start() async throws -> UInt16 {
        let listener = try TotusTestListener { [weak self] client in
            await self?.serve(client)
        }
        lock.withLock { self.listener = listener }
        return try await listener.start()
    }

    func stop() {
        lock.withLock { self.listener }?.stop()
    }

    private func serve(_ client: TotusTestConnection) async {
        guard let listener = lock.withLock({ self.listener }) else { return }
        do {
            let host = try await kind == .httpConnect ? httpConnectHandshake(client) : socksHandshake(client)
            guard let port = NWEndpoint.Port(rawValue: targetPort) else { return }
            let target = TotusTestConnection(NWConnection(host: .ipv4(.loopback), port: port, using: .tcp))
            listener.track(target)
            try await target.start(queue: listener.queue)
            lock.withLock {
                hosts.append(host)
                forwarded += 1
            }
            switch kind {
            case .httpConnect:
                try await client.send(Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8))
            case .socks5:
                try await client.send(Data([5, 0, 0, 1, 0, 0, 0, 0, 0, 0]))
            }
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await client.pipe(to: target) }
                group.addTask { await target.pipe(to: client) }
            }
        } catch {
            client.connection.cancel()
        }
    }

    /// Reads CONNECT requests until one has the right credentials, and returns its host.
    private func httpConnectHandshake(_ client: TotusTestConnection) async throws -> String {
        while true {
            let head = String(decoding: try await client.read(until: Data("\r\n\r\n".utf8)), as: UTF8.self)
            let lines = head.components(separatedBy: "\r\n")
            let parts = lines[0].split(separator: " ")
            guard parts.count == 3, parts[0] == "CONNECT" else { throw TotusTestServerError.unexpected(lines[0]) }
            if let credential {
                let token = Data("\(credential.username):\(credential.password)".utf8).base64EncodedString()
                let authorized = lines.contains { line in
                    line.lowercased().hasPrefix("proxy-authorization:")
                        && line.dropFirst("proxy-authorization:".count).trimmingCharacters(in: .whitespaces)
                            == "Basic \(token)"
                }
                guard authorized else {
                    let challenge = "HTTP/1.1 407 Proxy Authentication Required\r\n"
                        + "Proxy-Authenticate: Basic realm=\"Totus\"\r\nContent-Length: 0\r\n\r\n"
                    try await client.send(Data(challenge.utf8))
                    continue
                }
            }
            let authority = String(parts[1])
            guard let colon = authority.lastIndex(of: ":") else { return authority }
            return String(authority[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        }
    }

    /// Reads the SOCKS5 greeting, authentication and CONNECT request, and returns the host it names.
    private func socksHandshake(_ client: TotusTestConnection) async throws -> String {
        let greeting = try await client.read(count: 2)
        guard greeting[0] == 5 else { throw TotusTestServerError.unexpected("SOCKS version \(greeting[0])") }
        let methods = try await client.read(count: Int(greeting[1]))
        if let credential {
            guard methods.contains(2) else {
                try await client.send(Data([5, 0xFF]))
                throw TotusTestServerError.unexpected("no username and password")
            }
            try await client.send(Data([5, 2]))
            let userLength = try await client.read(count: 2)[1]
            let username = String(decoding: try await client.read(count: Int(userLength)), as: UTF8.self)
            let passwordLength = try await client.read(count: 1)[0]
            let password = String(decoding: try await client.read(count: Int(passwordLength)), as: UTF8.self)
            guard username == credential.username, password == credential.password else {
                try await client.send(Data([1, 1]))
                throw TotusTestServerError.unexpected("wrong username or password")
            }
            try await client.send(Data([1, 0]))
        } else {
            guard methods.contains(0) else {
                try await client.send(Data([5, 0xFF]))
                throw TotusTestServerError.unexpected("authentication required by the client")
            }
            try await client.send(Data([5, 0]))
        }

        let request = try await client.read(count: 4)
        guard request[0] == 5, request[1] == 1 else { throw TotusTestServerError.unexpected("SOCKS command") }
        let host: String
        switch request[3] {
        case 1:
            host = try await client.read(count: 4).map { String($0) }.joined(separator: ".")
        case 3:
            let length = try await client.read(count: 1)[0]
            host = String(decoding: try await client.read(count: Int(length)), as: UTF8.self)
        case 4:
            let address = try await client.read(count: 16)
            host = IPv6Address(address).map { "\($0)" } ?? address.map { String($0) }.joined(separator: ":")
        default:
            throw TotusTestServerError.unexpected("SOCKS address type \(request[3])")
        }
        _ = try await client.read(count: 2)
        return host
    }
}
