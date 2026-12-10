// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import Network

/// A server on the loopback interface, inside the test process. Web views reach it over real HTTP, so their
/// navigation responses carry its headers, which pages from a custom URL scheme do not.
class TotusLocalServer: @unchecked Sendable {
    let queue: DispatchQueue
    let lock = NSLock()
    private let listener: NWListener

    init(label: String) throws {
        queue = DispatchQueue(label: "totus.test.\(label)")
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Starts listening and returns the port.
    func listen() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return connection.cancel() }
            connection.start(queue: self.queue)
            self.accept(connection)
        }
        return try await withCheckedThrowingContinuation { continuation in
            let once = TotusResumeOnce()
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    guard let port = self?.listener.port?.rawValue else { return }
                    once.run { continuation.resume(returning: port) }
                case .failed(let error):
                    once.run { continuation.resume(throwing: error) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
    }

    /// Handles a connection the listener accepted. Subclasses override it.
    func accept(_ connection: NWConnection) {
        connection.cancel()
    }

    /// Reads until `delimiter`, then calls `body` with what came before it and what came after.
    func receive(on connection: NWConnection,
                 until delimiter: Data,
                 buffer: Data = Data(),
                 body: @escaping @Sendable (Data, Data) -> Void) {
        if let range = buffer.range(of: delimiter) {
            body(buffer.subdata(in: buffer.startIndex..<range.lowerBound),
                 buffer.subdata(in: range.upperBound..<buffer.endIndex))
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, error in
            guard let self, let data, !data.isEmpty, error == nil else {
                connection.cancel()
                return
            }
            self.receive(on: connection, until: delimiter, buffer: buffer + data, body: body)
        }
    }

    /// Reads exactly `count` bytes, after `buffer`.
    func receive(on connection: NWConnection,
                 count: Int,
                 buffer: Data = Data(),
                 body: @escaping @Sendable (Data, Data) -> Void) {
        if buffer.count >= count {
            body(buffer.prefix(count), buffer.dropFirst(count))
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, error in
            guard let self, let data, !data.isEmpty, error == nil else {
                connection.cancel()
                return
            }
            self.receive(on: connection, count: count, buffer: buffer + data, body: body)
        }
    }

    func send(_ data: Data, on connection: NWConnection, thenClose close: Bool = false) {
        connection.send(content: data, completion: .contentProcessed { _ in
            if close { connection.cancel() }
        })
    }
}

/// Serves the pages a test gives it, with their response headers.
final class TotusLocalHTTPServer: TotusLocalServer, @unchecked Sendable {
    struct Page {
        var body: String
        var headers: [String: String] = [:]
    }

    private var pages: [String: Page] = [:]
    private var requestedPaths: [String] = []
    private(set) var port: UInt16 = 0

    init() throws {
        try super.init(label: "http")
    }

    func start() async throws {
        port = try await listen()
    }

    func setPage(_ page: Page, at path: String) {
        lock.withLock { pages[path] = page }
    }

    var requests: [String] {
        lock.withLock { requestedPaths }
    }

    func url(_ path: String) -> URL {
        URL(string: "http://127.0.0.1:\(port)\(path)")!
    }

    override func accept(_ connection: NWConnection) {
        receive(on: connection, until: Data("\r\n\r\n".utf8)) { [weak self] head, _ in
            guard let self else { return connection.cancel() }
            self.send(self.response(to: head), on: connection, thenClose: true)
        }
    }

    /// The response to a request whose head (request line and headers) is `head`. Also answers requests that
    /// came through a proxy, whose request line has the absolute URL.
    func response(to head: Data) -> Data {
        let requestLine = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
        let target = requestLine.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        let path = URLComponents(string: target)?.path ?? target
        let page: Page? = lock.withLock {
            requestedPaths.append(path)
            return pages[path]
        }
        guard let page else {
            return Self.response(status: "404 Not Found", headers: [:], body: "Not found")
        }
        return Self.response(status: "200 OK", headers: page.headers, body: page.body)
    }

    static func response(status: String, headers: [String: String], body: String) -> Data {
        let bodyData = Data(body.utf8)
        var lines = ["HTTP/1.1 \(status)"]
        let allHeaders = headers.merging([
            "Content-Type": "text/html; charset=utf-8",
            "Content-Length": "\(bodyData.count)",
            "Connection": "close",
            "Cache-Control": "no-store",
        ]) { current, _ in current }
        lines += allHeaders.map { "\($0.key): \($0.value)" }.sorted()
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + bodyData
    }
}

/// Runs a closure once, however many times `run` is called.
final class TotusResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ body: () -> Void) {
        let shouldRun = lock.withLock {
            defer { done = true }
            return !done
        }
        if shouldRun { body() }
    }
}
