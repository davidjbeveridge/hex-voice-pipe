import AppKit
import Dispatch
import Foundation
import HexVoicePipeCore

@main
struct HexVoicePipeCLIMain {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        do {
            let command = try CLIParser.parse(args)
            let exitCode = try await execute(command)
            exit(exitCode)
        } catch let error as CLIParseError {
            writeStderr("error: \(error.localizedDescription)\n")
            exit(2)
        } catch {
            writeStderr("error: \(error.localizedDescription)\n")
            exit(1)
        }
    }

    private static func execute(_ command: CLICommand) async throws -> Int32 {
        switch command {
        case .help:
            writeStdout(CLIHelp.usageText + "\n")
            return 0

        case .version:
            writeStdout(CLIHelp.version + "\n")
            return 0

        case .status(let opts):
            return await runStatus(opts)

        case .sessionsList(let opts):
            return try await runSessionsList(opts)

        case .sessionsNew(let opts):
            return try await runSessionsNew(opts)

        case .frame(let opts):
            return try await runFrame(opts)

        case .stream(let opts):
            return try await runStream(opts)
        }
    }

    // MARK: - `status`

    private static func runStatus(_ opts: CLIStatusOptions) async -> Int32 {
        let hexClient = HexAPIClient()
        let openCodeClient = OpenCodeClient()
        let hexState = await hexClient.checkStatus()
        let permissions = await MainActor.run { PermissionService().snapshot() }
        let endpoint = try? openCodeClient.resolveEndpoint(serverURLOverride: opts.openCodeURL ?? "")
        let sessions = try? await openCodeClient.listSessions(serverURL: opts.openCodeURL ?? "")

        if opts.json {
            var hexPayload: [String: Any] = [:]
            switch hexState {
            case .connected(let port, _):
                hexPayload = ["state": "connected", "port": port]
            case .modelNotLoaded(let port):
                hexPayload = ["state": "model-not-loaded", "port": port]
            case .notRunning(let installed):
                hexPayload = ["state": "not-running", "installed": installed]
            case .unreachable(let reason):
                hexPayload = ["state": "unreachable", "reason": reason]
            }

            let obj: [String: Any] = [
                "hex": hexPayload,
                "openCode": [
                    "reachable": sessions != nil,
                    "url": endpoint?.baseURL.absoluteString ?? "",
                    "sessionCount": sessions?.count ?? 0
                ],
                "permissions": [
                    "microphone": permissions.microphone,
                    "screenRecording": permissions.screenRecording,
                    "accessibility": permissions.accessibility
                ]
            ]
            if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: data, encoding: .utf8) {
                writeStdout(text + "\n")
            }
            return 0
        }

        switch hexState {
        case .connected(let port, _):
            writeStdout("Hex:         connected (127.0.0.1:\(port))\n")
        case .modelNotLoaded(let port):
            writeStdout("Hex:         model not loaded (127.0.0.1:\(port))\n")
        case .notRunning(let installed):
            writeStdout("Hex:         not running (installed: \(installed ? "yes" : "no"))\n")
        case .unreachable(let reason):
            writeStdout("Hex:         unreachable (\(reason))\n")
        }

        if let sessions {
            writeStdout("OpenCode:    reachable at \(endpoint?.baseURL.absoluteString ?? "") (\(sessions.count) sessions)\n")
        } else {
            writeStdout("OpenCode:    not reachable\n")
        }

        writeStdout("Permissions: mic=\(permissions.microphone ? "ok" : "missing") screen=\(permissions.screenRecording ? "ok" : "missing") accessibility=\(permissions.accessibility ? "ok" : "missing")\n")
        return 0
    }

    // MARK: - `sessions list` / `sessions new`

    private static func runSessionsList(_ opts: CLISessionsListOptions) async throws -> Int32 {
        let client = OpenCodeClient()
        let sessions = try await client.listSessions(
            serverURL: opts.openCodeURL ?? "",
            directoryFilter: opts.directoryFilter
        )

        if opts.json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            let data = try encoder.encode(sessions)
            if let text = String(data: data, encoding: .utf8) {
                writeStdout(text + "\n")
            }
            return 0
        }

        if sessions.isEmpty {
            writeStdout("No OpenCode sessions found.\n")
            return 0
        }

        for session in sessions {
            let dir = session.shortDirectory ?? "-"
            let title = (session.title?.isEmpty == false ? session.title! : "(untitled)")
            writeStdout("\(session.id)\t\(dir)\t\(title)\n")
        }
        return 0
    }

    private static func runSessionsNew(_ opts: CLISessionsNewOptions) async throws -> Int32 {
        let client = OpenCodeClient()
        let dir = opts.workingDir ?? FileManager.default.currentDirectoryPath
        let title = opts.title ?? "Hex Annotations \(DateFormatting.sessionIdentifier())"
        let created = try await client.createSession(
            serverURL: opts.openCodeURL ?? "",
            title: title,
            workingDirectory: dir
        )

        if opts.json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            let data = try encoder.encode(created)
            if let text = String(data: data, encoding: .utf8) {
                writeStdout(text + "\n")
            }
        } else {
            writeStdout("\(created.id)\n")
            if let boundDir = created.directory {
                writeStderr("Created OpenCode session \(created.id) in \(boundDir)\n")
            }
        }
        return 0
    }

    // MARK: - `frame` (offline stdin -> NDJSON stdout/pipe)

    private static func runFrame(_ opts: CLIStreamOptions) async throws -> Int32 {
        let baseSettings = await resolveBaseSettings(useAppSettings: opts.useAppSettings)
        var settings = opts.resolvedSettings(base: baseSettings)
        let sessionId = opts.sessionId ?? DateFormatting.sessionIdentifier()

        if case .openCodeNew(let title) = opts.output {
            settings = try await prepareNewOpenCodeSession(
                settings: settings,
                title: title,
                quiet: opts.quiet
            )
        } else if case .openCodeExisting(let sid) = opts.output {
            settings = try await enrichExistingSessionDirectory(settings: settings, sessionId: sid)
        }

        let coordinator = CLISessionCoordinator(
            settings: settings,
            outputDestination: opts.output,
            sessionId: sessionId,
            quiet: opts.quiet
        )

        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            await coordinator.ingestSegment(trimmed)
        }

        if opts.flushOnExit {
            await coordinator.flushRemaining()
        }
        return 0
    }

    // MARK: - `stream` (live mic -> Hex /streams -> NDJSON stdout/pipe)

    private static func runStream(_ opts: CLIStreamOptions) async throws -> Int32 {
        let baseSettings = await resolveBaseSettings(useAppSettings: opts.useAppSettings)
        var settings = opts.resolvedSettings(base: baseSettings)
        let sessionId = opts.sessionId ?? DateFormatting.sessionIdentifier()

        if case .openCodeNew(let title) = opts.output {
            settings = try await prepareNewOpenCodeSession(
                settings: settings,
                title: title,
                quiet: opts.quiet
            )
        } else if case .openCodeExisting(let sid) = opts.output {
            settings = try await enrichExistingSessionDirectory(settings: settings, sessionId: sid)
        }

        let permissionService = await MainActor.run { PermissionService() }
        let micGranted = await permissionService.requestMicrophoneIfNeeded()
        guard micGranted else {
            throw AudioCaptureError.microphoneNotAuthorized
        }

        let hexClient = HexAPIClient()
        let (hexSession, discovery) = try await hexClient.createStream()
        if !opts.quiet {
            writeStderr("Connected to Hex /streams/\(hexSession.id) on 127.0.0.1:\(discovery.port)\n")
            writeStderr("Framing: start=[\(settings.annotationStartRaw)] / [\(settings.commandStartRaw)], output=\(describeDestination(opts.output, settings: settings))\n")
        }

        let audioCapture = AudioCaptureService()
        let audioStream = try audioCapture.start()

        let coordinator = CLISessionCoordinator(
            settings: settings,
            outputDestination: opts.output,
            sessionId: sessionId,
            quiet: opts.quiet
        )

        let stopSignal = AsyncSignalFlag()
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        let sigIntSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        let sigTermSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
        sigIntSource.setEventHandler {
            Task { await stopSignal.trigger() }
        }
        sigTermSource.setEventHandler {
            Task { await stopSignal.trigger() }
        }
        sigIntSource.resume()
        sigTermSource.resume()
        defer {
            sigIntSource.cancel()
            sigTermSource.cancel()
        }

        let lastAudioTime = TimestampBox()

        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await stopSignal.wait()
                audioCapture.stop()
                _ = try? await hexClient.finishStream(stream: hexSession, discovery: discovery)
            }

            group.addTask {
                for await chunk in audioStream {
                    if await stopSignal.isTriggered { break }
                    do {
                        let res = try await hexClient.sendAudio(stream: hexSession, discovery: discovery, pcmData: chunk.pcmData)
                        await lastAudioTime.touch()
                        if res == .backlogFull {
                            try? await Task.sleep(nanoseconds: 400_000_000)
                        } else if res == .ended {
                            break
                        }
                    } catch {
                        if !opts.quiet {
                            writeStderr("audio push error: \(error.localizedDescription)\n")
                        }
                        break
                    }
                }
            }

            group.addTask {
                let intervalNs = UInt64(max(2.0, Double(hexSession.leaseMs) / 2_500.0) * 1_000_000_000)
                while !(await stopSignal.isTriggered) {
                    try? await Task.sleep(nanoseconds: intervalNs)
                    if await stopSignal.isTriggered { break }
                    if await lastAudioTime.elapsedSinceTouch() >= 2.5 {
                        let alive = (try? await hexClient.sendHeartbeat(stream: hexSession, discovery: discovery)) ?? true
                        if !alive { break }
                    }
                }
            }

            group.addTask {
                var processedIndices = Set<Int>()
                let events = hexClient.eventStream(stream: hexSession, discovery: discovery)
                do {
                    for try await event in events {
                        switch event {
                        case .ready:
                            break
                        case .partial(_, let stable, let tentative):
                            if opts.showPartials && !opts.quiet {
                                writeStderr("\r\u{001B}[K[partial] \(stable)\(tentative)")
                            }
                        case .segment(let seg):
                            if opts.showPartials && !opts.quiet {
                                writeStderr("\n")
                            }
                            guard !processedIndices.contains(seg.segment) else { continue }
                            processedIndices.insert(seg.segment)
                            await coordinator.ingestSegment(seg.text)
                        case .final(_, let segments, _):
                            for seg in segments where !processedIndices.contains(seg.segment) {
                                processedIndices.insert(seg.segment)
                                await coordinator.ingestSegment(seg.text)
                            }
                            await stopSignal.trigger()
                            return
                        case .paused:
                            if !opts.quiet { writeStderr("[paused: Hex dictation preempted stream]\n") }
                        case .resumed:
                            if !opts.quiet { writeStderr("[resumed]\n") }
                        case .error(let code, let message):
                            if !opts.quiet { writeStderr("stream error (\(code)): \(message ?? "")\n") }
                            await stopSignal.trigger()
                            return
                        case .cancelled:
                            await stopSignal.trigger()
                            return
                        }
                    }
                } catch {
                    if !(await stopSignal.isTriggered) && !opts.quiet {
                        writeStderr("SSE error: \(error.localizedDescription)\n")
                    }
                    await stopSignal.trigger()
                }
            }

            await group.next()
            await stopSignal.trigger()
            audioCapture.stop()
            group.cancelAll()
        }

        if opts.flushOnExit {
            await coordinator.flushRemaining()
        }
        return 0
    }

    // MARK: - Helpers

    private static func resolveBaseSettings(useAppSettings: Bool) async -> AppSettings {
        if useAppSettings {
            return await MainActor.run { SettingsStore().settings }
        }
        return .default
    }

    private static func prepareNewOpenCodeSession(
        settings: AppSettings,
        title: String?,
        quiet: Bool
    ) async throws -> AppSettings {
        let client = OpenCodeClient()
        let dir = settings.resolvedOpenCodeCreationDirectoryURL.path
        let effectiveTitle = (title?.isEmpty == false ? title! : "Hex Voice Pipe \(DateFormatting.sessionIdentifier())")
        let created = try await client.createSession(
            serverURL: settings.openCodeServerURL,
            title: effectiveTitle,
            workingDirectory: dir
        )
        var updated = settings
        updated.receiverMode = .openCode
        updated.openCodeSessionId = created.id
        updated.openCodeSelectedSessionDirectory = created.directory ?? dir
        if !quiet {
            writeStderr("Created OpenCode session \(created.id) in \(updated.openCodeSelectedSessionDirectory)\n")
        }
        return updated
    }

    private static func enrichExistingSessionDirectory(
        settings: AppSettings,
        sessionId: String
    ) async throws -> AppSettings {
        let client = OpenCodeClient()
        var updated = settings
        updated.receiverMode = .openCode
        updated.openCodeSessionId = sessionId
        if let sessions = try? await client.listSessions(serverURL: settings.openCodeServerURL),
           let matched = sessions.first(where: { $0.id == sessionId }),
           let dir = matched.directory {
            updated.openCodeSelectedSessionDirectory = dir
        }
        return updated
    }

    private static func describeDestination(_ output: CLIOutputDestination, settings: AppSettings) -> String {
        switch output {
        case .stdout:
            return "stdout (NDJSON)"
        case .exec(let cmd):
            return "exec(\(cmd)) @ \(settings.resolvedPipeWorkingDirectoryURL.path)"
        case .webhook(let url):
            return "webhook(\(url))"
        case .openCodeExisting(let id):
            return "opencode(\(id)) @ \(settings.resolvedOpenCodeWorkingDirectoryURL.path)"
        case .openCodeNew:
            return "opencode(\(settings.openCodeSessionId)) @ \(settings.resolvedOpenCodeWorkingDirectoryURL.path)"
        }
    }
}

// MARK: - Coordinator & Utilities

private actor CLISessionCoordinator {
    private var stateMachine: DelimiterStateMachine
    private let settings: AppSettings
    private let outputDestination: CLIOutputDestination
    private let screenshotService = ScreenCaptureKitScreenshotService()
    private let pipeDispatcher = PipeDispatcher()
    private let quiet: Bool

    init(
        settings: AppSettings,
        outputDestination: CLIOutputDestination,
        sessionId: String,
        quiet: Bool
    ) {
        self.settings = settings
        self.outputDestination = outputDestination
        self.quiet = quiet
        self.stateMachine = DelimiterStateMachine(
            sessionId: sessionId,
            config: settings.delimiterConfiguration,
            autoScreenshotOnAnnotation: settings.autoScreenshotOnAnnotation
        )
    }

    func ingestSegment(_ text: String) async {
        let context = await screenshotService.currentActiveContext(preferredAppBundleId: nil)
        let effects = stateMachine.processSegment(text, at: Date(), context: context)
        await execute(effects, fallbackContext: context)
    }

    func flushRemaining() async {
        let context = await screenshotService.currentActiveContext(preferredAppBundleId: nil)
        guard let record = stateMachine.flush(at: Date(), context: context) else { return }
        await emit(record)
    }

    private func execute(_ effects: [StateMachineEffect], fallbackContext: ActiveWindowContext?) async {
        var capturedBySequence: [Int: [String]] = [:]

        for effect in effects {
            switch effect {
            case .captureScreenshot(let sequence, let index, let attachToActiveBlock):
                do {
                    let res = try await screenshotService.capture(
                        target: settings.captureTarget,
                        annotationsFolder: settings.resolvedAnnotationsFolderURL,
                        sessionId: stateMachine.sessionId,
                        sequence: sequence,
                        index: index,
                        preferredAppBundleId: nil
                    )
                    capturedBySequence[sequence, default: []].append(res.relativePath)
                    if attachToActiveBlock {
                        stateMachine.attachScreenshot(relativePath: res.relativePath, sequence: sequence)
                    }
                    if !quiet {
                        writeStderr("Captured \(res.relativePath)\n")
                    }
                } catch {
                    if !quiet {
                        writeStderr("Screenshot failed: \(error.localizedDescription)\n")
                    }
                }

            case .emitBlock(var record):
                if let extra = capturedBySequence[record.sequence] {
                    for p in extra where !record.screenshots.contains(p) {
                        record.screenshots.append(p)
                    }
                }
                if record.activeContext == nil, let fallbackContext {
                    record = EmittedRecord(
                        schemaVersion: record.schemaVersion,
                        type: record.type,
                        sessionId: record.sessionId,
                        sequence: record.sequence,
                        startedAt: record.startedAt,
                        completedAt: record.completedAt,
                        text: record.text,
                        screenshots: record.screenshots,
                        activeContext: fallbackContext
                    )
                }
                await emit(record)

            case .ignoredUnframed:
                break
            }
        }
    }

    private func emit(_ record: EmittedRecord) async {
        switch outputDestination {
        case .stdout:
            do {
                let lineData = try PipeDispatcher.encodeNDJSONLine(record)
                try FileHandle.standardOutput.write(contentsOf: lineData)
                fflush(stdout)
            } catch {
                writeStderr("stdout write failed: \(error.localizedDescription)\n")
            }

        case .exec, .webhook, .openCodeExisting, .openCodeNew:
            do {
                let receipt = try await pipeDispatcher.dispatch(record, settings: settings)
                if !quiet {
                    writeStderr("Dispatched #\(receipt.sequence) -> \(receipt.targetDescription)\n")
                }
            } catch {
                writeStderr("Dispatch failed: \(error.localizedDescription)\n")
            }
        }
    }
}

private actor AsyncSignalFlag {
    private(set) var isTriggered = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func trigger() {
        guard !isTriggered else { return }
        isTriggered = true
        let pending = waiters
        waiters.removeAll()
        for cont in pending {
            cont.resume()
        }
    }

    func wait() async {
        if isTriggered { return }
        await withCheckedContinuation { cont in
            if isTriggered {
                cont.resume()
            } else {
                waiters.append(cont)
            }
        }
    }
}

private actor TimestampBox {
    private var lastTouch = Date()

    func touch() {
        lastTouch = Date()
    }

    func elapsedSinceTouch() -> TimeInterval {
        Date().timeIntervalSince(lastTouch)
    }
}

private func writeStdout(_ text: String) {
    guard let data = text.data(using: .utf8) else { return }
    try? FileHandle.standardOutput.write(contentsOf: data)
    fflush(stdout)
}

private func writeStderr(_ text: String) {
    guard let data = text.data(using: .utf8) else { return }
    try? FileHandle.standardError.write(contentsOf: data)
    fflush(stderr)
}
