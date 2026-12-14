import Foundation

public struct DispatchReceipt: Equatable, Sendable {
    public let sequence: Int
    public let mode: ReceiverMode
    public let targetDescription: String
    public let stdoutPreview: String

    public init(sequence: Int, mode: ReceiverMode, targetDescription: String, stdoutPreview: String = "") {
        self.sequence = sequence
        self.mode = mode
        self.targetDescription = targetDescription
        self.stdoutPreview = stdoutPreview
    }
}

public enum PipeDispatchError: Error, LocalizedError, Equatable, Sendable {
    case emptyCommand
    case invalidWebhookURL(String)
    case subprocessFailed(exitCode: Int32, stderr: String)
    case httpFailed(statusCode: Int, body: String)

    public var errorDescription: String? {
        switch self {
        case .emptyCommand:
            return "Pipe command template is empty."
        case .invalidWebhookURL(let url):
            return "Invalid webhook URL: \(url)"
        case .subprocessFailed(let code, let stderr):
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty ? "Pipe command exited with status \(code)." : "Pipe command exited (\(code)): \(detail)"
        case .httpFailed(let status, let body):
            return "Webhook returned HTTP \(status): \(body)"
        }
    }
}

public actor PipeDispatcher {
    private let urlSession: URLSession

    public init(urlSession: URLSession = .shared) {
        self.urlSession = urlSession
    }

    public static func encodeNDJSONLine(_ record: EmittedRecord) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var data = try encoder.encode(record)
        data.append(0x0A) // '\n'
        return data
    }

    public static func substituteTemplate(_ template: String, sessionId: String, urlEncode: Bool = false) -> String {
        let effective = sessionId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "default" : sessionId
        let replacement: String
        if urlEncode {
            replacement = effective.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? effective
        } else {
            replacement = effective
        }
        return template.replacingOccurrences(of: "{{sessionId}}", with: replacement)
    }

    public func dispatch(_ record: EmittedRecord, settings: AppSettings) async throws -> DispatchReceipt {
        let annotationsDir = settings.resolvedAnnotationsFolderURL
        try FileManager.default.createDirectory(at: annotationsDir, withIntermediateDirectories: true)

        switch settings.receiverMode {
        case .openCode:
            let workingDirectory = settings.resolvedOpenCodeWorkingDirectoryURL
            try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
            let command = Self.substituteTemplate(settings.openCodeCommandTemplate, sessionId: settings.openCodeSessionId)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return try await dispatchSubprocess(
                record,
                mode: .openCode,
                command: command,
                workingDirectory: workingDirectory,
                annotationsDirectory: annotationsDir
            )

        case .unixPipe:
            let workingDirectory = settings.resolvedPipeWorkingDirectoryURL
            try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
            let command = Self.substituteTemplate(settings.pipeCommandTemplate, sessionId: settings.openCodeSessionId)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return try await dispatchSubprocess(
                record,
                mode: .unixPipe,
                command: command,
                workingDirectory: workingDirectory,
                annotationsDirectory: annotationsDir
            )

        case .httpWebhook:
            return try await dispatchWebhook(record, settings: settings)
        }
    }

    private func dispatchSubprocess(
        _ record: EmittedRecord,
        mode: ReceiverMode,
        command: String,
        workingDirectory: URL,
        annotationsDirectory: URL
    ) async throws -> DispatchReceipt {
        guard !command.isEmpty else {
            throw PipeDispatchError.emptyCommand
        }

        let ndjsonLine = try Self.encodeNDJSONLine(record)
        let env = augmentedEnvironment(
            annotationsDirectory: annotationsDirectory.path,
            workingDirectory: workingDirectory.path
        )

        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-c", command]
            process.currentDirectoryURL = workingDirectory
            process.environment = env

            let stdinPipe = Pipe()
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardInput = stdinPipe
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            process.terminationHandler = { proc in
                let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let stdoutStr = String(data: stdoutData, encoding: .utf8) ?? ""
                let stderrStr = String(data: stderrData, encoding: .utf8) ?? ""

                if proc.terminationStatus == 0 {
                    continuation.resume(
                        returning: DispatchReceipt(
                            sequence: record.sequence,
                            mode: mode,
                            targetDescription: command,
                            stdoutPreview: stdoutStr.trimmingCharacters(in: .whitespacesAndNewlines)
                        )
                    )
                } else {
                    continuation.resume(
                        throwing: PipeDispatchError.subprocessFailed(
                            exitCode: proc.terminationStatus,
                            stderr: stderrStr
                        )
                    )
                }
            }

            do {
                try process.run()
                try stdinPipe.fileHandleForWriting.write(contentsOf: ndjsonLine)
                try stdinPipe.fileHandleForWriting.close()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }

    private func dispatchWebhook(_ record: EmittedRecord, settings: AppSettings) async throws -> DispatchReceipt {
        let resolvedURLString = Self.substituteTemplate(
            settings.webhookURLTemplate,
            sessionId: settings.openCodeSessionId,
            urlEncode: true
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        guard let url = URL(string: resolvedURLString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw PipeDispatchError.invalidWebhookURL(resolvedURLString)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let payload = try encoder.encode(record)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(String(payload.count), forHTTPHeaderField: "Content-Length")
        request.setValue("1.0", forHTTPHeaderField: "X-Hex-Voice-Pipe-Schema")

        let (data, response) = try await urlSession.upload(for: request, from: payload)
        guard let http = response as? HTTPURLResponse else {
            throw PipeDispatchError.httpFailed(statusCode: -1, body: "Non-HTTP response")
        }

        guard (200...299).contains(http.statusCode) else {
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            throw PipeDispatchError.httpFailed(statusCode: http.statusCode, body: bodyText)
        }

        let preview = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return DispatchReceipt(
            sequence: record.sequence,
            mode: .httpWebhook,
            targetDescription: resolvedURLString,
            stdoutPreview: preview
        )
    }

    private func augmentedEnvironment(annotationsDirectory: String, workingDirectory: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extraPaths = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.opencode/bin",
            "\(home)/.local/share/kibisis/launchers"
        ]
        let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = (extraPaths + [existingPath]).joined(separator: ":")
        env["HEX_ANNOTATIONS_DIR"] = annotationsDirectory
        env["HEX_WORKING_DIR"] = workingDirectory
        return env
    }
}
