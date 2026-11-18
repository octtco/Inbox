import Foundation

public struct SSEDecoder {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) -> [Data] {
        buffer.append(data)
        let separator = Data([0x0A, 0x0A])
        var payloads: [Data] = []

        while let range = buffer.range(of: separator) {
            let eventData = buffer[..<range.lowerBound]
            buffer.removeSubrange(buffer.startIndex..<range.upperBound)
            guard let event = String(data: eventData, encoding: .utf8) else { continue }
            let payload = event
                .split(separator: "\n")
                .compactMap { line -> Substring? in
                    guard line.hasPrefix("data:") else { return nil }
                    return line.dropFirst(5).drop(while: { $0 == " " })
                }
                .joined(separator: "\n")
            if let data = payload.data(using: .utf8), !data.isEmpty {
                payloads.append(data)
            }
        }
        return payloads
    }
}
