import Foundation

/// Incrementally reads JSON Lines events produced by the network extension.
final class EventLogTail {
    private let fileURL: URL
    private let decoder: JSONDecoder
    private var offset: UInt64 = 0
    private var buffer = Data()

    init(fileURL: URL) {
        self.fileURL = fileURL
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    func reset() {
        offset = 0
        buffer.removeAll(keepingCapacity: true)
    }

    func readNewEvents() -> [FlowEvent] {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let sizeNumber = attributes[.size] as? NSNumber else {
            return []
        }
        let size = sizeNumber.uint64Value
        if size < offset {
            // File was truncated or replaced (for example "clear logs").
            offset = 0
            buffer.removeAll(keepingCapacity: true)
        }
        guard size > offset else { return [] }

        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return [] }
        defer { try? handle.close() }

        do {
            try handle.seek(toOffset: offset)
            let data = try handle.readToEnd() ?? Data()
            offset += UInt64(data.count)
            buffer.append(data)
        } catch {
            return []
        }

        var events: [FlowEvent] = []
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            let lineData = Data(buffer[buffer.startIndex..<newlineIndex])
            buffer.removeSubrange(buffer.startIndex...newlineIndex)
            guard !lineData.isEmpty else { continue }
            if let event = try? decoder.decode(FlowEvent.self, from: lineData) {
                events.append(event)
            }
        }
        return events
    }
}
