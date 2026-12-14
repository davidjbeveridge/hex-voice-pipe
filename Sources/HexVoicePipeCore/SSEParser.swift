import Foundation

public struct HexSegmentPayload: Codable, Equatable, Sendable {
    public let segment: Int
    public let startMs: Int
    public let endMs: Int
    public let text: String

    public init(segment: Int, startMs: Int, endMs: Int, text: String) {
        self.segment = segment
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
    }
}

public enum HexSSEEvent: Equatable, Sendable {
    case ready(id: String, model: String?, language: String?, partials: Bool)
    case partial(segment: Int, stable: String, tentative: String)
    case segment(HexSegmentPayload)
    case final(text: String, segments: [HexSegmentPayload], durationMs: Int)
    case paused(reason: String?)
    case resumed
    case error(code: String, message: String?)
    case cancelled
}

public struct SSEParser: Sendable {
    private var lineBuffer = Data()

    public init() {}

    public mutating func feed(_ chunk: Data) -> [HexSSEEvent] {
        lineBuffer.append(chunk)
        var events: [HexSSEEvent] = []

        while let newlineIndex = lineBuffer.firstIndex(of: 0x0A) {
            let lineData = lineBuffer[..<newlineIndex]
            lineBuffer.removeSubrange(...newlineIndex)

            guard var line = String(data: lineData, encoding: .utf8) else {
                continue
            }
            if line.hasSuffix("\r") {
                line.removeLast()
            }
            if let event = Self.parseLine(line) {
                events.append(event)
            }
        }

        return events
    }

    public mutating func finish() -> [HexSSEEvent] {
        guard !lineBuffer.isEmpty,
              let line = String(data: lineBuffer, encoding: .utf8) else {
            lineBuffer.removeAll()
            return []
        }
        lineBuffer.removeAll()
        if let event = Self.parseLine(line) {
            return [event]
        }
        return []
    }

    public static func parseLine(_ rawLine: String) -> HexSSEEvent? {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix(":") else {
            return nil
        }
        guard trimmed.hasPrefix("data:") else {
            return nil
        }

        let payloadString = trimmed.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
        guard !payloadString.isEmpty,
              let data = payloadString.data(using: .utf8) else {
            return nil
        }

        return try? decodeEventPayload(data)
    }

    public static func decodeEventPayload(_ data: Data) throws -> HexSSEEvent? {
        let envelope = try JSONDecoder().decode(RawSSEEnvelope.self, from: data)
        switch envelope.type {
        case "ready":
            return .ready(
                id: envelope.id?.stringValue ?? "",
                model: envelope.model,
                language: envelope.language,
                partials: envelope.partials ?? false
            )
        case "partial":
            return .partial(
                segment: envelope.segment ?? 0,
                stable: envelope.stable ?? "",
                tentative: envelope.tentative ?? ""
            )
        case "segment":
            return .segment(
                HexSegmentPayload(
                    segment: envelope.segment ?? 0,
                    startMs: envelope.startMs ?? 0,
                    endMs: envelope.endMs ?? 0,
                    text: envelope.text ?? ""
                )
            )
        case "final":
            return .final(
                text: envelope.text ?? "",
                segments: envelope.segments ?? [],
                durationMs: envelope.durationMs ?? 0
            )
        case "paused":
            return .paused(reason: envelope.reason ?? envelope.message)
        case "resumed":
            return .resumed
        case "error":
            return .error(
                code: envelope.code ?? "unknown-error",
                message: envelope.message
            )
        case "cancelled":
            return .cancelled
        default:
            return nil
        }
    }
}

private struct RawSSEEnvelope: Decodable {
    let type: String
    let id: FlexibleIdentifier?
    let model: String?
    let language: String?
    let partials: Bool?
    let segment: Int?
    let stable: String?
    let tentative: String?
    let startMs: Int?
    let endMs: Int?
    let text: String?
    let segments: [HexSegmentPayload]?
    let durationMs: Int?
    let code: String?
    let message: String?
    let reason: String?
}

public enum FlexibleIdentifier: Decodable, Equatable, Sendable {
    case string(String)
    case int(Int64)

    public var stringValue: String {
        switch self {
        case .string(let s): return s
        case .int(let n): return String(n)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intVal = try? container.decode(Int64.self) {
            self = .int(intVal)
        } else if let strVal = try? container.decode(String.self) {
            self = .string(strVal)
        } else {
            throw DecodingError.typeMismatch(
                FlexibleIdentifier.self,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected String or Int64 identifier")
            )
        }
    }
}
