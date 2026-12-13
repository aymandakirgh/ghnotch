import Foundation

/// One dispatched Server-Sent Event.
struct SSEEvent: Equatable {
    var event: String?
    /// All `data:` lines of the event joined with "\n".
    var data: String
    var id: String?
}

/// Incremental Server-Sent Events parser. Pure: feed it arbitrary byte chunks
/// (split anywhere, including inside a UTF-8 sequence or between CR and LF) and
/// collect the events completed so far.
struct SSEParser {
    private var buffer: [UInt8] = []
    private var dataLines: [String] = []
    private var eventName: String?
    private var lastID: String?

    init() {}

    mutating func feed(_ chunk: Data) -> [SSEEvent] {
        buffer.append(contentsOf: chunk)
        return drain(final: false)
    }

    mutating func feed(_ chunk: String) -> [SSEEvent] {
        feed(Data(chunk.utf8))
    }

    /// End of stream: processes an unterminated last line and dispatches a
    /// pending event that never got its blank line.
    mutating func finish() -> [SSEEvent] {
        var events = drain(final: true)
        if let event = dispatch() { events.append(event) }
        return events
    }

    private mutating func drain(final: Bool) -> [SSEEvent] {
        var events: [SSEEvent] = []
        var start = 0
        var index = 0
        while index < buffer.count {
            let byte = buffer[index]
            guard byte == 0x0A || byte == 0x0D else {
                index += 1
                continue
            }
            // A trailing CR may be the first half of CRLF: wait for more bytes.
            if byte == 0x0D, index + 1 == buffer.count, !final { break }
            let line = Array(buffer[start..<index])
            var next = index + 1
            if byte == 0x0D, next < buffer.count, buffer[next] == 0x0A { next += 1 }
            if let event = process(line: line) { events.append(event) }
            start = next
            index = next
        }
        buffer.removeFirst(start)
        if final, !buffer.isEmpty {
            let line = buffer
            buffer.removeAll()
            if let event = process(line: line) { events.append(event) }
        }
        return events
    }

    private mutating func process(line bytes: [UInt8]) -> SSEEvent? {
        if bytes.isEmpty { return dispatch() }
        let line = String(decoding: bytes, as: UTF8.self)
        if line.hasPrefix(":") { return nil }
        let field: String
        var value: String
        if let colon = line.firstIndex(of: ":") {
            field = String(line[..<colon])
            value = String(line[line.index(after: colon)...])
            if value.hasPrefix(" ") { value.removeFirst() }
        } else {
            field = line
            value = ""
        }
        switch field {
        case "data": dataLines.append(value)
        case "event": eventName = value
        case "id": lastID = value
        default: break
        }
        return nil
    }

    private mutating func dispatch() -> SSEEvent? {
        defer {
            dataLines.removeAll()
            eventName = nil
        }
        guard !dataLines.isEmpty else { return nil }
        return SSEEvent(event: eventName, data: dataLines.joined(separator: "\n"), id: lastID)
    }
}
