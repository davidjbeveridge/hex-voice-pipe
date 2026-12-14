import Foundation
import Observation

public struct DelimiterConfiguration: Equatable, Sendable {
    public let annotationStart: [String]
    public let annotationEnd: [String]
    public let commandStart: [String]
    public let commandEnd: [String]
    public let snapTrigger: [String]
    public let unframedSpeechBehavior: UnframedSpeechBehavior

    public init(
        annotationStart: [String] = ["annotation", "note"],
        annotationEnd: [String] = ["end annotation", "end note"],
        commandStart: [String] = ["command", "action"],
        commandEnd: [String] = ["end command", "end action"],
        snapTrigger: [String] = ["take screenshot", "snap"],
        unframedSpeechBehavior: UnframedSpeechBehavior = .ignore
    ) {
        self.annotationStart = Self.normalize(annotationStart)
        self.annotationEnd = Self.normalize(annotationEnd)
        self.commandStart = Self.normalize(commandStart)
        self.commandEnd = Self.normalize(commandEnd)
        self.snapTrigger = Self.normalize(snapTrigger)
        self.unframedSpeechBehavior = unframedSpeechBehavior
    }

    public static func parseCommaSeparated(_ raw: String) -> [String] {
        normalize(raw.split(separator: ",").map(String.init))
    }

    private static func normalize(_ phrases: [String]) -> [String] {
        var seen = Set<String>()
        return phrases
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
            .filter { seen.insert($0).inserted }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count {
                    return lhs.count > rhs.count
                }
                return lhs < rhs
            }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var annotationStartRaw: String
    public var annotationEndRaw: String
    public var commandStartRaw: String
    public var commandEndRaw: String
    public var snapTriggerRaw: String
    public var unframedSpeechBehavior: UnframedSpeechBehavior

    public var autoScreenshotOnAnnotation: Bool
    public var captureTarget: CaptureTarget
    public var annotationsFolderPath: String

    public var receiverMode: ReceiverMode
    public var pipeCommandTemplate: String
    public var webhookURLTemplate: String
    public var openCodeServerURL: String
    public var openCodeSessionId: String

    public init(
        annotationStartRaw: String = "annotation, note",
        annotationEndRaw: String = "end annotation, end note",
        commandStartRaw: String = "command, action",
        commandEndRaw: String = "end command, end action",
        snapTriggerRaw: String = "take screenshot, snap",
        unframedSpeechBehavior: UnframedSpeechBehavior = .ignore,
        autoScreenshotOnAnnotation: Bool = true,
        captureTarget: CaptureTarget = .frontmostWindow,
        annotationsFolderPath: String = "~/Documents/HexAnnotations",
        receiverMode: ReceiverMode = .unixPipe,
        pipeCommandTemplate: String = "opencode run --session {{sessionId}}",
        webhookURLTemplate: String = "http://127.0.0.1:4096/session/{{sessionId}}/message",
        openCodeServerURL: String = "http://127.0.0.1:4096",
        openCodeSessionId: String = "default"
    ) {
        self.annotationStartRaw = annotationStartRaw
        self.annotationEndRaw = annotationEndRaw
        self.commandStartRaw = commandStartRaw
        self.commandEndRaw = commandEndRaw
        self.snapTriggerRaw = snapTriggerRaw
        self.unframedSpeechBehavior = unframedSpeechBehavior
        self.autoScreenshotOnAnnotation = autoScreenshotOnAnnotation
        self.captureTarget = captureTarget
        self.annotationsFolderPath = annotationsFolderPath
        self.receiverMode = receiverMode
        self.pipeCommandTemplate = pipeCommandTemplate
        self.webhookURLTemplate = webhookURLTemplate
        self.openCodeServerURL = openCodeServerURL
        self.openCodeSessionId = openCodeSessionId
    }

    public static let `default` = AppSettings()

    public var delimiterConfiguration: DelimiterConfiguration {
        DelimiterConfiguration(
            annotationStart: DelimiterConfiguration.parseCommaSeparated(annotationStartRaw),
            annotationEnd: DelimiterConfiguration.parseCommaSeparated(annotationEndRaw),
            commandStart: DelimiterConfiguration.parseCommaSeparated(commandStartRaw),
            commandEnd: DelimiterConfiguration.parseCommaSeparated(commandEndRaw),
            snapTrigger: DelimiterConfiguration.parseCommaSeparated(snapTriggerRaw),
            unframedSpeechBehavior: unframedSpeechBehavior
        )
    }

    public var resolvedAnnotationsFolderURL: URL {
        let trimmed = annotationsFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = trimmed.isEmpty ? "~/Documents/HexAnnotations" : trimmed
        let expanded = (effective as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    public var primaryAnnotationKeyword: String {
        let first = annotationStartRaw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        return first ?? "annotation"
    }

    public var primaryCommandKeyword: String {
        let first = commandStartRaw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        return first ?? "command"
    }
}

@MainActor
@Observable
public final class SettingsStore {
    private static let defaultsKey = "com.davidjbeveridge.hex-voice-pipe.settings.v1"

    public var settings: AppSettings {
        didSet {
            persist()
        }
    }

    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        if let data = userDefaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = .default
        }
    }

    public func resetToDefaults() {
        settings = .default
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        userDefaults.set(data, forKey: Self.defaultsKey)
    }
}
