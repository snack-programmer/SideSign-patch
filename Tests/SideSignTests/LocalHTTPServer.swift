import Foundation
import Network

struct LocalHTTPRequest: Sendable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    var bodyString: String {
        String(data: body, encoding: .utf8) ?? ""
    }

    func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

struct LocalHTTPResponse: Sendable {
    let statusCode: Int
    let body: Data

    init(statusCode: Int = 200, body: Data = Data()) {
        self.statusCode = statusCode
        self.body = body
    }

    static func json(_ statusCode: Int, _ json: String) -> LocalHTTPResponse {
        LocalHTTPResponse(statusCode: statusCode, body: Data(json.utf8))
    }

    static func plist(_ statusCode: Int, _ object: [String: Any]) -> LocalHTTPResponse {
        let data = try? PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
        return LocalHTTPResponse(statusCode: statusCode, body: data ?? Data())
    }
}

final class LocalHTTPServer: @unchecked Sendable {
    private final class ContinuationGate: @unchecked Sendable {
        private let lock = NSLock()
        private var resumed = false

        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !resumed else { return false }
            resumed = true
            return true
        }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "LocalHTTPServer")
    private let responder: @Sendable (LocalHTTPRequest) -> LocalHTTPResponse
    private let lock = NSLock()
    private var recorded: [LocalHTTPRequest] = []

    var requests: [LocalHTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    init(responder: @escaping @Sendable (LocalHTTPRequest) -> LocalHTTPResponse) throws {
        self.responder = responder
        self.listener = try NWListener(using: NWParameters.tcp, on: .any)
    }

    deinit {
        listener.cancel()
    }

    func start() async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            let gate = ContinuationGate()

            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if gate.claim(), let port = self.listener.port?.rawValue {
                        continuation.resume(returning: URL(string: "http://127.0.0.1:\(port)")!)
                    }
                case .failed(let error):
                    if gate.claim() { continuation.resume(throwing: error) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var next = buffer
            if let data { next.append(data) }

            if let request = Self.parseRequest(next) {
                self.record(request)
                let response = self.responder(request)
                self.send(response, on: connection)
                return
            }

            if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: next)
            }
        }
    }

    private func record(_ request: LocalHTTPRequest) {
        lock.lock()
        recorded.append(request)
        lock.unlock()
    }

    private func send(_ response: LocalHTTPResponse, on connection: NWConnection) {
        let reason = response.statusCode == 200 ? "OK" : "Error"
        var header = "HTTP/1.1 \(response.statusCode) \(reason)\r\n"
        header += "Content-Type: application/json\r\n"
        header += "Content-Length: \(response.body.count)\r\n"
        header += "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(response.body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func parseRequest(_ data: Data) -> LocalHTTPRequest? {
        guard let headerRange = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerData = data.subdata(in: 0..<headerRange.lowerBound)
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count >= 2 else { return nil }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }

        let bodyStart = headerRange.upperBound
        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        guard data.count >= bodyStart + contentLength else { return nil }
        let body = data.subdata(in: bodyStart..<(bodyStart + contentLength))

        return LocalHTTPRequest(method: parts[0], path: parts[1], headers: headers, body: body)
    }
}
