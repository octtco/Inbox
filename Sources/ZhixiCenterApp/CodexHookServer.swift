import Foundation
import Network

final class CodexHookServer {
    var onEventData: ((Data) -> Void)?
    var onStatus: ((String) -> Void)?

    static let port: NWEndpoint.Port = 39_271
    private let queue = DispatchQueue(label: "local.zhixizhongxin.codex-hook")
    private var listener: NWListener?

    func start() {
        do {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: Self.port)
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            listener.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async {
                    switch state {
                    case .ready: self?.onStatus?("监听中")
                    case .failed: self?.onStatus?("启动失败")
                    default: break
                    }
                }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            onStatus?("启动失败")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ connection: NWConnection) {
        var buffer = Data()
        connection.start(queue: queue)

        func receiveNext() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
                if let data { buffer.append(data) }
                if let body = self?.httpBodyIfComplete(in: buffer) {
                    DispatchQueue.main.async { self?.onEventData?(body) }
                    self?.sendOK(to: connection)
                } else if complete || error != nil {
                    connection.cancel()
                } else {
                    receiveNext()
                }
            }
        }
        receiveNext()
    }

    private func httpBodyIfComplete(in request: Data) -> Data? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerRange = request.range(of: separator),
              let header = String(data: request[..<headerRange.lowerBound], encoding: .utf8) else {
            return nil
        }
        let contentLength = header
            .split(separator: "\r\n")
            .first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.split(separator: ":", maxSplits: 1)[1].trimmingCharacters(in: .whitespaces)) } ?? 0
        let bodyStart = headerRange.upperBound
        guard request.count >= bodyStart + contentLength else { return nil }
        return request.subdata(in: bodyStart..<(bodyStart + contentLength))
    }

    private func sendOK(to connection: NWConnection) {
        let response = Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nContent-Type: application/json\r\nConnection: close\r\n\r\n{}".utf8)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
