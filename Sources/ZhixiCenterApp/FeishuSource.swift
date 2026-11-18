import Foundation

final class FeishuSource {
    var onEvents: (([AppEvent]) -> Void)?
    var onStatus: ((String) -> Void)?
    var groupCheckpoint: (() -> Date?)?
    var onGroupEvents: (([AppEvent], Date) -> Void)?
    var onGroupError: ((String) -> Void)?

    private let executable = "/Users/liuyifu/.nvm/versions/node/v22.20.0/bin/lark-cli"
    private let queue = DispatchQueue(label: "local.zhixizhongxin.feishu")
    private var timer: Timer?
    private var refreshing = false

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        let pollStarted = Date()
        let groupStart = groupCheckpoint?()?.addingTimeInterval(-120) ?? pollStarted.addingTimeInterval(-86_400)
        onStatus?("同步中")
        queue.async { [weak self] in
            guard let self else { return }
            do {
                let mentions = try self.query(filter: ["--is-at-me"], category: "@我")
                let privateMessages = try self.query(filter: ["--chat-type", "p2p"], category: "私信")
                DispatchQueue.main.async {
                    self.onStatus?("刚刚同步")
                    self.onEvents?(mentions + privateMessages)
                }
            } catch {
                DispatchQueue.main.async {
                    self.onStatus?("同步失败")
                }
            }
            do {
                let formatter = ISO8601DateFormatter()
                let data = try self.run(command: "+chat-messages-list", filter: [
                    "--chat-id", MergeBGroupBatch.chatID, "--order", "asc",
                    "--start", formatter.string(from: groupStart),
                    "--end", formatter.string(from: pollStarted), "--page-all", "--page-limit", "100",
                ])
                let events = try MergeBGroupBatch.events(from: data)
                DispatchQueue.main.async {
                    self.onGroupEvents?(events, pollStarted)
                    self.refreshing = false
                }
            } catch {
                DispatchQueue.main.async {
                    self.onGroupError?(error.localizedDescription)
                    self.refreshing = false
                }
            }
        }
    }

    private func query(filter: [String], category: String) throws -> [AppEvent] {
        try FeishuParser.events(from: run(command: "+messages-search", filter: filter + ["--page-all", "--page-limit", "40", "--start", ISO8601DateFormatter().string(from: Date().addingTimeInterval(-7 * 86_400))]), category: category)
    }

    private func run(command: String, filter: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = [
            "im", command, "--as", "user",
            "--page-size", "50", "--no-reactions", "--format", "json",
        ] + filter

        var environment = ProcessInfo.processInfo.environment
        let binaryDirectory = URL(fileURLWithPath: executable).deletingLastPathComponent().path
        environment["PATH"] = binaryDirectory + ":/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = environment

        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 90, execute: timeout)
        defer { timeout.cancel() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "FeishuSource", code: Int(process.terminationStatus))
        }
        return data
    }
}
