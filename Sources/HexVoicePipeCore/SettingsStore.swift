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
    public var openCodeCommandTemplate: String
    public var openCodeServerURL: String
    public var openCodeSessionId: String
    public var openCodeWorkingDirectory: String
    public var openCodeSelectedSessionDirectory: String

    public var pipeCommandTemplate: String
    public var pipeWorkingDirectory: String
    public var webhookURLTemplate: String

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
        receiverMode: ReceiverMode = .openCode,
        openCodeCommandTemplate: String = "opencode run --session {{sessionId}}",
        openCodeServerURL: String = "",
        openCodeSessionId: String = "default",
        openCodeWorkingDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
        openCodeSelectedSessionDirectory: String = "",
        pipeCommandTemplate: String = "cat >> annotations.ndjson",
        pipeWorkingDirectory: String = "",
        webhookURLTemplate: String = "http://127.0.0.1:4096/session/{{sessionId}}/message"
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
        self.openCodeCommandTemplate = openCodeCommandTemplate
        self.openCodeServerURL = openCodeServerURL
        self.openCodeSessionId = openCodeSessionId
        self.openCodeWorkingDirectory = openCodeWorkingDirectory
        self.openCodeSelectedSessionDirectory = openCodeSelectedSessionDirectory
        self.pipeCommandTemplate = pipeCommandTemplate
        self.pipeWorkingDirectory = pipeWorkingDirectory
        self.webhookURLTemplate = webhookURLTemplate
    }

    public init(from decoder: Decoder) throws {
        let defaults = AppSettings.default
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.annotationStartRaw = try c.decodeIfPresent(String.self, forKey: .annotationStartRaw) ?? defaults.annotationStartRaw
        self.annotationEndRaw = try c.decodeIfPresent(String.self, forKey: .annotationEndRaw) ?? defaults.annotationEndRaw
        self.commandStartRaw = try c.decodeIfPresent(String.self, forKey: .commandStartRaw) ?? defaults.commandStartRaw
        self.commandEndRaw = try c.decodeIfPresent(String.self, forKey: .commandEndRaw) ?? defaults.commandEndRaw
        self.snapTriggerRaw = try c.decodeIfPresent(String.self, forKey: .snapTriggerRaw) ?? defaults.snapTriggerRaw
        self.unframedSpeechBehavior = try c.decodeIfPresent(UnframedSpeechBehavior.self, forKey: .unframedSpeechBehavior) ?? defaults.unframedSpeechBehavior
        self.autoScreenshotOnAnnotation = try c.decodeIfPresent(Bool.self, forKey: .autoScreenshotOnAnnotation) ?? defaults.autoScreenshotOnAnnotation
        self.captureTarget = try c.decodeIfPresent(CaptureTarget.self, forKey: .captureTarget) ?? defaults.captureTarget
        self.annotationsFolderPath = try c.decodeIfPresent(String.self, forKey: .annotationsFolderPath) ?? defaults.annotationsFolderPath
        self.receiverMode = try c.decodeIfPresent(ReceiverMode.self, forKey: .receiverMode) ?? defaults.receiverMode
        self.openCodeCommandTemplate = try c.decodeIfPresent(String.self, forKey: .openCodeCommandTemplate) ?? defaults.openCodeCommandTemplate
        self.openCodeServerURL = try c.decodeIfPresent(String.self, forKey: .openCodeServerURL) ?? defaults.openCodeServerURL
        self.openCodeSessionId = try c.decodeIfPresent(String.self, forKey: .openCodeSessionId) ?? defaults.openCodeSessionId
        self.openCodeWorkingDirectory = try c.decodeIfPresent(String.self, forKey: .openCodeWorkingDirectory) ?? defaults.openCodeWorkingDirectory
        self.openCodeSelectedSessionDirectory = try c.decodeIfPresent(String.self, forKey: .openCodeSelectedSessionDirectory) ?? defaults.openCodeSelectedSessionDirectory
        self.pipeCommandTemplate = try c.decodeIfPresent(String.self, forKey: .pipeCommandTemplate) ?? defaults.pipeCommandTemplate
        self.pipeWorkingDirectory = try c.decodeIfPresent(String.self, forKey: .pipeWorkingDirectory) ?? defaults.pipeWorkingDirectory
        self.webhookURLTemplate = try c.decodeIfPresent(String.self, forKey: .webhookURLTemplate) ?? defaults.webhookURLTemplate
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
        Self.resolveDirectoryURL(annotationsFolderPath, fallback: "~/Documents/HexAnnotations")
    }

    public var resolvedOpenCodeWorkingDirectoryURL: URL {
        let candidate = openCodeSelectedSessionDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? openCodeWorkingDirectory
            : openCodeSelectedSessionDirectory
        return Self.resolveDirectoryURL(candidate, fallback: FileManager.default.homeDirectoryForCurrentUser.path)
    }

    public var resolvedOpenCodeCreationDirectoryURL: URL {
        Self.resolveDirectoryURL(openCodeWorkingDirectory, fallback: FileManager.default.homeDirectoryForCurrentUser.path)
    }

    public var resolvedPipeWorkingDirectoryURL: URL {
        let trimmed = pipeWorkingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return resolvedAnnotationsFolderURL
        }
        return Self.resolveDirectoryURL(trimmed, fallback: resolvedAnnotationsFolderURL.path)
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

    public static func resolveDirectoryURL(_ raw: String, fallback: String) -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = trimmed.isEmpty ? fallback : trimmed
        let expanded = (effective as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
    }

    public static func abbreviateHomePath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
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
