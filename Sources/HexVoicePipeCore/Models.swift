import Foundation

public enum BlockType: String, Codable, Sendable {
    case annotation
    case command
}

public enum UnframedSpeechBehavior: String, CaseIterable, Codable, Sendable, Identifiable {
    case ignore
    case autoAnnotation

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ignore:
            return "Ignore"
        case .autoAnnotation:
            return "Auto-Annotation"
        }
    }
}

public enum CaptureTarget: String, CaseIterable, Codable, Sendable, Identifiable {
    case frontmostWindow
    case activeDisplay

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .frontmostWindow:
            return "Frontmost Window"
        case .activeDisplay:
            return "Active Display"
        }
    }
}

public enum ReceiverMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case openCode
    case unixPipe
    case httpWebhook

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openCode:
            return "OpenCode"
        case .unixPipe:
            return "Unix Pipe"
        case .httpWebhook:
            return "Webhook"
        }
    }

    public var detailedDisplayName: String {
        switch self {
        case .openCode:
            return "OpenCode Session"
        case .unixPipe:
            return "Unix Subprocess Pipe (stdin)"
        case .httpWebhook:
            return "HTTP Webhook (POST)"
        }
    }
}

public struct ActiveWindowContext: Codable, Equatable, Sendable {
    public let appName: String
    public let bundleId: String
    public let windowTitle: String

    public init(appName: String, bundleId: String, windowTitle: String) {
        self.appName = appName
        self.bundleId = bundleId
        self.windowTitle = windowTitle
    }
}

public struct ActiveBlock: Equatable, Sendable {
    public let type: BlockType
    public let sequence: Int
    public let startedAt: Date
    public var textParts: [String]
    public var screenshots: [String]
    public var activeContext: ActiveWindowContext?

    public init(
        type: BlockType,
        sequence: Int,
        startedAt: Date,
        textParts: [String] = [],
        screenshots: [String] = [],
        activeContext: ActiveWindowContext? = nil
    ) {
        self.type = type
        self.sequence = sequence
        self.startedAt = startedAt
        self.textParts = textParts
        self.screenshots = screenshots
        self.activeContext = activeContext
    }

    public var joinedText: String {
        textParts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

public struct EmittedRecord: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let type: BlockType
    public let sessionId: String
    public let sequence: Int
    public let startedAt: String
    public let completedAt: String
    public let text: String
    public var screenshots: [String]
    public let activeContext: ActiveWindowContext?

    public init(
        schemaVersion: String = "1.0",
        type: BlockType,
        sessionId: String,
        sequence: Int,
        startedAt: String,
        completedAt: String,
        text: String,
        screenshots: [String],
        activeContext: ActiveWindowContext?
    ) {
        self.schemaVersion = schemaVersion
        self.type = type
        self.sessionId = sessionId
        self.sequence = sequence
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.text = text
        self.screenshots = screenshots
        self.activeContext = activeContext
    }
}

public enum StreamStatus: Equatable, Sendable {
    case idle
    case connecting
    case streaming
    case preempted
    case error(String)

    public var isActive: Bool {
        switch self {
        case .connecting, .streaming, .preempted:
            return true
        case .idle, .error:
            return false
        }
    }

    public var label: String {
        switch self {
        case .idle:
            return "Idle"
        case .connecting:
            return "Connecting"
        case .streaming:
            return "Streaming"
        case .preempted:
            return "Preempted"
        case .error:
            return "Error"
        }
    }
}

public enum HexConnectionState: Equatable, Sendable {
    case connected(port: Int, model: String?)
    case notRunning(installed: Bool)
    case modelNotLoaded(port: Int)
    case unreachable(String)
}

public struct PermissionSnapshot: Equatable, Sendable {
    public let microphone: Bool
    public let screenRecording: Bool
    public let accessibility: Bool

    public init(microphone: Bool, screenRecording: Bool, accessibility: Bool) {
        self.microphone = microphone
        self.screenRecording = screenRecording
        self.accessibility = accessibility
    }
}

public enum DateFormatting {
    public static func iso8601Milliseconds(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    public static func sessionIdentifier(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss'Z'"
        return formatter.string(from: date)
    }
}
