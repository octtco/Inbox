import Foundation

final class GotYourFilesSource: NSObject, URLSessionDataDelegate {
    var onEvents: (([AppEvent]) -> Void)?
    var onStatus: ((String) -> Void)?

    private let baseURL = URL(string: "http://127.0.0.1:3000")!
    private var decoder = SSEDecoder()
    private var streamTask: URLSessionDataTask?
    private var retryWorkItem: DispatchWorkItem?
    private var running = false
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)

    func start() {
        running = true
        refresh()
        connect()
    }

    func stop() {
        running = false
        retryWorkItem?.cancel()
        streamTask?.cancel()
        session.invalidateAndCancel()
    }

    func refresh() {
        let url = baseURL.appendingPathComponent("api/lan/inbox")
        URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            guard let self else { return }
            if let data, error == nil, let events = try? GotYourFilesParser.events(fromInbox: data) {
                DispatchQueue.main.async {
                    self.onEvents?(events)
                }
            } else {
                DispatchQueue.main.async {
                    self.onStatus?("不可用")
                }
            }
        }.resume()
    }

    private func connect() {
        guard running else { return }
        onStatus?("连接中")
        let url = baseURL.appendingPathComponent("api/lan/stream")
        streamTask = session.dataTask(with: url)
        streamTask?.resume()
    }

    private func scheduleReconnect() {
        guard running else { return }
        retryWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.refresh()
            self?.connect()
        }
        retryWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: item)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        DispatchQueue.main.async { [weak self] in self?.onStatus?("已连接") }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        for payload in decoder.append(data) {
            if let event = try? GotYourFilesParser.event(fromSSEData: payload) {
                DispatchQueue.main.async { [weak self] in
                    self?.onEvents?([event])
                }
            }
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        DispatchQueue.main.async { [weak self] in
            self?.onStatus?("重连中")
            self?.scheduleReconnect()
        }
    }
}
