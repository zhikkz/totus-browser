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
    static let title = "Totus test page"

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
