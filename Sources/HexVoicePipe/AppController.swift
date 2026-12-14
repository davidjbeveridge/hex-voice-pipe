import AppKit
import Foundation
import HexVoicePipeCore
@preconcurrency import KeyboardShortcuts
import Observation

enum PopoverRoute: Equatable {
    case live
    case settings
}

struct CapturedThumbnail: Identifiable, Equatable {
    let id = UUID()
    let relativePath: String
    let filename: String
    let absoluteURL: URL
    let image: NSImage?

    static func == (lhs: CapturedThumbnail, rhs: CapturedThumbnail) -> Bool {
        lhs.relativePath == rhs.relativePath && lhs.absoluteURL == rhs.absoluteURL
    }
}

@MainActor
@Observable
final class AppController {
    let settingsStore: SettingsStore
    private let hexClient: HexAPIClient
    private let audioCapture: AudioCaptureService
    private let screenshotService: any ScreenshotCapturing
    private let pipeDispatcher: PipeDispatcher
    private let openCodeClient: OpenCodeClient
    private let permissionService: PermissionService

    var popoverRoute: PopoverRoute = .live
    var streamStatus: StreamStatus = .idle
    var hexConnectionState: HexConnectionState = .notRunning(installed: true)
    var openCodeConnected: Bool = false
    var openCodeSessions: [OpenCodeSession] = []
    var permissions: PermissionSnapshot = PermissionSnapshot(microphone: false, screenRecording: false, accessibility: false)

    var showNewSessionPanel: Bool = false
    var newSessionTitle: String = ""
    var isCreatingOpenCodeSession: Bool = false

    var framingState: FramingState = .idle
    var activeScreenshots: [CapturedThumbnail] = []
    var latestStandaloneScreenshot: CapturedThumbnail?
    var partialStable: String = ""
    var partialTentative: String = ""
    var audioLevel: Float = 0

    var lastRouteType: BlockType?
    var lastRouteScreenshotCount: Int = 0
    var lastEmittedSummary: String?
    var statusNotice: String?

    private var stateMachine: DelimiterStateMachine
    private var activeHexSession: HexStreamSession?
    private var activeHexDiscovery: HexLocalAPIDiscovery?

    private var streamSupervisorTask: Task<Void, Never>?
    private var statusPollTask: Task<Void, Never>?
    private var lastExternalAppBundleId: String?
    private var workspaceObserver: NSObjectProtocol?
    private var processedSegmentIndices = Set<Int>()
    private var lastAudioSentAt: Date = .distantPast
    private var idleManualSnapCounter: Int = 0

    init(
        settingsStore: SettingsStore = SettingsStore(),
        hexClient: HexAPIClient = HexAPIClient(),
        audioCapture: AudioCaptureService = AudioCaptureService(),
        screenshotService: any ScreenshotCapturing = ScreenCaptureKitScreenshotService(),
        pipeDispatcher: PipeDispatcher = PipeDispatcher(),
        openCodeClient: OpenCodeClient = OpenCodeClient(),
        permissionService: PermissionService = PermissionService()
    ) {
        self.settingsStore = settingsStore
        self.hexClient = hexClient
        self.audioCapture = audioCapture
        self.screenshotService = screenshotService
        self.pipeDispatcher = pipeDispatcher
        self.openCodeClient = openCodeClient
        self.permissionService = permissionService
        self.stateMachine = DelimiterStateMachine(
            sessionId: DateFormatting.sessionIdentifier(),
            config: settingsStore.settings.delimiterConfiguration,
            autoScreenshotOnAnnotation: settingsStore.settings.autoScreenshotOnAnnotation
        )

        observeActiveApplications()
        registerGlobalShortcut()
        refreshPermissions()
        startStatusPolling()
    }

    // MARK: - Lifecycle & Polling

    private func observeActiveApplications() {
        let ownBundleId = Bundle.main.bundleIdentifier ?? "com.davidjbeveridge.hex-voice-pipe"
        if let current = NSWorkspace.shared.frontmostApplication,
           current.bundleIdentifier != ownBundleId {
            lastExternalAppBundleId = current.bundleIdentifier
        }

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleId = app.bundleIdentifier,
                  bundleId != ownBundleId else {
                return
            }
            Task { @MainActor [weak self] in
                self?.lastExternalAppBundleId = bundleId
            }
        }
    }

    private func registerGlobalShortcut() {
        KeyboardShortcuts.onKeyUp(for: .toggleLiveAnnotation) { [weak self] in
            Task { @MainActor [weak self] in
                self?.toggleStreaming()
            }
        }
    }

    private func startStatusPolling() {
        statusPollTask?.cancel()
        statusPollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshEnvironmentStatus()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func refreshEnvironmentStatus() async {
        refreshPermissions()
        async let hexStatus = hexClient.checkStatus()
        async let sessionsResult = try? openCodeClient.listSessions(serverURL: settingsStore.settings.openCodeServerURL)

        hexConnectionState = await hexStatus
        if let sessions = await sessionsResult {
            openCodeConnected = true
            openCodeSessions = sessions

            // Sync directory metadata if the selected session is in the refreshed list
            let selectedId = settingsStore.settings.openCodeSessionId
            if let matched = sessions.first(where: { $0.id == selectedId }),
               let dir = matched.directory,
               settingsStore.settings.openCodeSelectedSessionDirectory != dir {
                settingsStore.settings.openCodeSelectedSessionDirectory = dir
            } else if selectedId == "default", let first = sessions.first {
                selectOpenCodeSession(first)
            }
        } else {
            openCodeConnected = false
        }
    }

    func refreshPermissions() {
        permissions = permissionService.snapshot()
    }

    func syncSettingsToStateMachine() {
        stateMachine.config = settingsStore.settings.delimiterConfiguration
        stateMachine.autoScreenshotOnAnnotation = settingsStore.settings.autoScreenshotOnAnnotation
    }

    // MARK: - OpenCode Session & Directory Management

    var selectedOpenCodeSession: OpenCodeSession? {
        openCodeSessions.first { $0.id == settingsStore.settings.openCodeSessionId }
    }

    func selectOpenCodeSession(_ session: OpenCodeSession) {
        settingsStore.settings.openCodeSessionId = session.id
        settingsStore.settings.openCodeSelectedSessionDirectory = session.directory ?? ""
        if let dir = session.directory, !dir.isEmpty {
            settingsStore.settings.openCodeWorkingDirectory = dir
        }
    }

    func selectOpenCodeSessionById(_ sessionId: String) {
        settingsStore.settings.openCodeSessionId = sessionId
        if let matched = openCodeSessions.first(where: { $0.id == sessionId }) {
            settingsStore.settings.openCodeSelectedSessionDirectory = matched.directory ?? ""
            if let dir = matched.directory, !dir.isEmpty {
                settingsStore.settings.openCodeWorkingDirectory = dir
            }
        } else {
            settingsStore.settings.openCodeSelectedSessionDirectory = ""
        }
    }

    func createNewOpenCodeSession(title: String? = nil) {
        guard !isCreatingOpenCodeSession else { return }
        isCreatingOpenCodeSession = true

        let trimmedTitle = (title ?? newSessionTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = trimmedTitle.isEmpty
            ? "Hex Annotations \(DateFormatting.sessionIdentifier())"
            : trimmedTitle
        let workingDir = settingsStore.settings.resolvedOpenCodeCreationDirectoryURL.path

        Task {
            defer { isCreatingOpenCodeSession = false }
            do {
                let created = try await openCodeClient.createSession(
                    serverURL: settingsStore.settings.openCodeServerURL,
                    title: effectiveTitle,
                    workingDirectory: workingDir
                )
                settingsStore.settings.receiverMode = .openCode
                settingsStore.settings.openCodeSessionId = created.id
                settingsStore.settings.openCodeSelectedSessionDirectory = created.directory ?? workingDir
                newSessionTitle = ""
                showNewSessionPanel = false
                await refreshEnvironmentStatus()
                let dirName = URL(fileURLWithPath: created.directory ?? workingDir).lastPathComponent
                statusNotice = "Created session in \(dirName)"
            } catch {
                statusNotice = error.localizedDescription
            }
        }
    }

    func chooseOpenCodeWorkingDirectory() {
        chooseFolder(
            prompt: "Select Working Directory for OpenCode Session",
            initialURL: settingsStore.settings.resolvedOpenCodeCreationDirectoryURL
        ) { [weak self] url in
            self?.settingsStore.settings.openCodeWorkingDirectory = url.path
        }
    }

    func choosePipeWorkingDirectory() {
        chooseFolder(
            prompt: "Select Working Directory for Unix Pipe",
            initialURL: settingsStore.settings.resolvedPipeWorkingDirectoryURL
        ) { [weak self] url in
            self?.settingsStore.settings.pipeWorkingDirectory = url.path
        }
    }

    func chooseAnnotationsFolder() {
        chooseFolder(
            prompt: "Select Annotations Folder",
            initialURL: settingsStore.settings.resolvedAnnotationsFolderURL
        ) { [weak self] url in
            self?.settingsStore.settings.annotationsFolderPath = url.path
        }
    }

    private func chooseFolder(prompt: String, initialURL: URL, onSelect: (URL) -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = initialURL
        panel.prompt = prompt

        if panel.runModal() == .OK, let url = panel.url {
            onSelect(url)
        }
    }

    // MARK: - Streaming Control

    func toggleStreaming() {
        if streamStatus.isActive {
            stopStreaming()
        } else {
            startStreaming()
        }
    }

    func startStreaming() {
        guard !streamStatus.isActive else { return }
        syncSettingsToStateMachine()
        statusNotice = nil
        partialStable = ""
        partialTentative = ""
        processedSegmentIndices.removeAll()

        streamStatus = .connecting

        streamSupervisorTask?.cancel()
        streamSupervisorTask = Task { [weak self] in
            await self?.runStreamingSession()
        }
    }

    func stopStreaming() {
        guard streamStatus.isActive || streamSupervisorTask != nil else { return }

        streamSupervisorTask?.cancel()
        streamSupervisorTask = nil
        audioCapture.stop()
        audioLevel = 0

        let session = activeHexSession
        let discovery = activeHexDiscovery
        activeHexSession = nil
        activeHexDiscovery = nil
        streamStatus = .idle

        if let session, let discovery {
            Task { [hexClient] in
                if let final = try? await hexClient.finishStream(stream: session, discovery: discovery) {
                    await MainActor.run { [weak self] in
                        self?.reconcileFinalSegments(final.segments)
                    }
                }
            }
        }
    }

    private func runStreamingSession() async {
        let micGranted = await permissionService.requestMicrophoneIfNeeded()
        refreshPermissions()
        guard micGranted else {
            streamStatus = .error("Microphone permission required")
            statusNotice = "Grant Microphone access in System Settings."
            return
        }

        let created: (session: HexStreamSession, discovery: HexLocalAPIDiscovery)
        do {
            created = try await hexClient.createStream()
        } catch let apiError as HexAPIError {
            switch apiError {
            case .streamBusy:
                streamStatus = .error("Hex stream busy")
                statusNotice = "Another Hex stream is active."
            case .modelNotLoaded(_, let msg):
                streamStatus = .error("Model not loaded")
                statusNotice = msg ?? "Load a dictation model in Hex first."
                if let disc = try? HexLocalAPIDiscovery.load() {
                    hexConnectionState = .modelNotLoaded(port: disc.port)
                }
            case .discoveryMissing:
                streamStatus = .error("Hex not running")
                statusNotice = "Launch Hex before starting a live pipe."
                await refreshEnvironmentStatus()
            default:
                streamStatus = .error(apiError.localizedDescription)
                statusNotice = apiError.localizedDescription
            }
            return
        } catch {
            streamStatus = .error(error.localizedDescription)
            statusNotice = error.localizedDescription
            return
        }

        let session = created.session
        let discovery = created.discovery
        activeHexSession = session
        activeHexDiscovery = discovery
        hexConnectionState = .connected(port: discovery.port, model: session.model)

        let audioStream: AsyncStream<AudioChunk>
        do {
            audioStream = try audioCapture.start()
        } catch {
            await hexClient.cancelStream(stream: session, discovery: discovery)
            activeHexSession = nil
            activeHexDiscovery = nil
            streamStatus = .error(error.localizedDescription)
            statusNotice = error.localizedDescription
            return
        }

        streamStatus = .streaming
        lastAudioSentAt = Date()

        await withTaskGroup(of: Void.self) { group in
            group.addTask { [weak self] in
                await self?.pumpAudio(audioStream, session: session, discovery: discovery)
            }
            group.addTask { [weak self] in
                await self?.pumpHeartbeats(session: session, discovery: discovery)
            }
            group.addTask { [weak self] in
                await self?.consumeEvents(session: session, discovery: discovery)
            }

            await group.next()
            group.cancelAll()
        }

        audioCapture.stop()
        audioLevel = 0
        if activeHexSession?.id == session.id {
            activeHexSession = nil
            activeHexDiscovery = nil
        }
        if case .error = streamStatus {
            // Preserve error message
        } else {
            streamStatus = .idle
        }
    }

    private func pumpAudio(
        _ audioStream: AsyncStream<AudioChunk>,
        session: HexStreamSession,
        discovery: HexLocalAPIDiscovery
    ) async {
        for await chunk in audioStream {
            if Task.isCancelled { break }
            audioLevel = chunk.rmsLevel

            do {
                let result = try await hexClient.sendAudio(
                    stream: session,
                    discovery: discovery,
                    pcmData: chunk.pcmData
                )
                lastAudioSentAt = Date()

                switch result {
                case .queued:
                    if streamStatus == .preempted {
                        streamStatus = .streaming
                    }
                case .backlogFull:
                    streamStatus = .preempted
                    try? await Task.sleep(nanoseconds: 500_000_000)
                case .ended:
                    return
                }
            } catch {
                if !Task.isCancelled {
                    statusNotice = error.localizedDescription
                }
                return
            }
        }
    }

    private func pumpHeartbeats(session: HexStreamSession, discovery: HexLocalAPIDiscovery) async {
        let intervalSeconds = max(2.0, Double(session.leaseMs) / 2_500.0)
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(intervalSeconds * 1_000_000_000))
            if Task.isCancelled { break }

            let sinceAudio = Date().timeIntervalSince(lastAudioSentAt)
            if sinceAudio >= 2.5 {
                let alive = (try? await hexClient.sendHeartbeat(stream: session, discovery: discovery)) ?? true
                if !alive {
                    return
                }
            }
        }
    }

    private func consumeEvents(session: HexStreamSession, discovery: HexLocalAPIDiscovery) async {
        let events = hexClient.eventStream(stream: session, discovery: discovery)
        do {
            for try await event in events {
                if Task.isCancelled { break }
                await handleSSEEvent(event)
            }
        } catch {
            if !Task.isCancelled {
                streamStatus = .error(error.localizedDescription)
                statusNotice = error.localizedDescription
            }
        }
    }

    private func handleSSEEvent(_ event: HexSSEEvent) async {
        switch event {
        case .ready(_, let model, _, _):
            if let port = activeHexDiscovery?.port {
                hexConnectionState = .connected(port: port, model: model)
            }
            if streamStatus == .connecting {
                streamStatus = .streaming
            }

        case .partial(_, let stable, let tentative):
            partialStable = stable
            partialTentative = tentative

        case .segment(let segment):
            guard !processedSegmentIndices.contains(segment.segment) else { return }
            processedSegmentIndices.insert(segment.segment)
            partialStable = ""
            partialTentative = ""
            await ingestFinalizedSegment(segment.text)

        case .final(_, let segments, _):
            reconcileFinalSegments(segments)

        case .paused:
            streamStatus = .preempted

        case .resumed:
            if streamStatus == .preempted {
                streamStatus = .streaming
            }

        case .error(let code, let message):
            streamStatus = .error(message ?? code)
            statusNotice = "Hex stream error: \(message ?? code)"

        case .cancelled:
            streamStatus = .idle
        }
    }

    private func reconcileFinalSegments(_ segments: [HexSegmentPayload]) {
        let unseen = segments.filter { !processedSegmentIndices.contains($0.segment) }
        guard !unseen.isEmpty else { return }
        Task {
            for seg in unseen {
                processedSegmentIndices.insert(seg.segment)
                await ingestFinalizedSegment(seg.text)
            }
        }
    }

    // MARK: - Delimiter Framing & Effects

    func ingestFinalizedSegment(_ text: String) async {
        syncSettingsToStateMachine()
        let context = await screenshotService.currentActiveContext(preferredAppBundleId: lastExternalAppBundleId)
        let effects = stateMachine.processSegment(text, at: Date(), context: context)
        framingState = stateMachine.state

        await executeEffects(effects, fallbackContext: context)
    }

    private func executeEffects(_ effects: [StateMachineEffect], fallbackContext: ActiveWindowContext?) async {
        var capturedPathsBySequence: [Int: [String]] = [:]

        for effect in effects {
            switch effect {
            case .captureScreenshot(let sequence, let index, let attachToActiveBlock):
                do {
                    let result = try await screenshotService.capture(
                        target: settingsStore.settings.captureTarget,
                        annotationsFolder: settingsStore.settings.resolvedAnnotationsFolderURL,
                        sessionId: stateMachine.sessionId,
                        sequence: sequence,
                        index: index,
                        preferredAppBundleId: lastExternalAppBundleId
                    )
                    capturedPathsBySequence[sequence, default: []].append(result.relativePath)

                    if attachToActiveBlock {
                        stateMachine.attachScreenshot(relativePath: result.relativePath, sequence: sequence)
                        framingState = stateMachine.state
                        syncActiveThumbnailsFromState()
                    } else {
                        let thumb = makeThumbnail(from: result)
                        latestStandaloneScreenshot = thumb
                    }
                    refreshPermissions()
                } catch {
                    statusNotice = error.localizedDescription
                }

            case .emitBlock(var record):
                if let extraPaths = capturedPathsBySequence[record.sequence] {
                    for path in extraPaths where !record.screenshots.contains(path) {
                        record.screenshots.append(path)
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

                lastRouteType = record.type
                lastRouteScreenshotCount = record.screenshots.count
                activeScreenshots.removeAll()
                framingState = stateMachine.state

                await dispatchRecord(record)

            case .ignoredUnframed:
                break
            }
        }
    }

    private func dispatchRecord(_ record: EmittedRecord) async {
        do {
            let receipt = try await pipeDispatcher.dispatch(record, settings: settingsStore.settings)
            lastEmittedSummary = "Dispatched #\(receipt.sequence) (\(record.type.rawValue))"
            statusNotice = "Emitted \(record.type.rawValue) #\(receipt.sequence)"
        } catch {
            statusNotice = error.localizedDescription
        }
    }

    private func syncActiveThumbnailsFromState() {
        guard let block = framingState.activeBlock else {
            activeScreenshots = []
            return
        }
        let baseFolder = settingsStore.settings.resolvedAnnotationsFolderURL
        activeScreenshots = block.screenshots.map { rel in
            let url = baseFolder.appendingPathComponent(rel)
            return CapturedThumbnail(
                relativePath: rel,
                filename: url.lastPathComponent,
                absoluteURL: url,
                image: NSImage(contentsOf: url)
            )
        }
    }

    private func makeThumbnail(from result: ScreenshotCaptureResult) -> CapturedThumbnail {
        CapturedThumbnail(
            relativePath: result.relativePath,
            filename: result.filename,
            absoluteURL: result.absoluteURL,
            image: NSImage(contentsOf: result.absoluteURL)
        )
    }

    // MARK: - Manual Actions

    func flushBufferManually() {
        Task {
            let context = await screenshotService.currentActiveContext(preferredAppBundleId: lastExternalAppBundleId)
            guard let record = stateMachine.flush(at: Date(), context: context) else {
                statusNotice = "Buffer is empty."
                return
            }
            framingState = stateMachine.state
            activeScreenshots.removeAll()
            lastRouteType = record.type
            lastRouteScreenshotCount = record.screenshots.count
            await dispatchRecord(record)
        }
    }

    func snapScreenshotManually() {
        Task {
            let activeBlock = stateMachine.state.activeBlock
            let targetSequence: Int
            let nextIndex: Int
            let attachToBlock: Bool

            if let activeBlock {
                targetSequence = activeBlock.sequence
                nextIndex = activeBlock.screenshots.count + 1
                attachToBlock = true
            } else {
                idleManualSnapCounter += 1
                targetSequence = 0
                nextIndex = idleManualSnapCounter
                attachToBlock = false
            }

            do {
                let result = try await screenshotService.capture(
                    target: settingsStore.settings.captureTarget,
                    annotationsFolder: settingsStore.settings.resolvedAnnotationsFolderURL,
                    sessionId: stateMachine.sessionId,
                    sequence: targetSequence,
                    index: nextIndex,
                    preferredAppBundleId: lastExternalAppBundleId
                )

                if attachToBlock {
                    stateMachine.attachScreenshot(relativePath: result.relativePath, sequence: targetSequence)
                    framingState = stateMachine.state
                    syncActiveThumbnailsFromState()
                    statusNotice = "Attached \(result.filename)"
                } else {
                    let thumb = makeThumbnail(from: result)
                    latestStandaloneScreenshot = thumb
                    lastRouteScreenshotCount += 1
                    statusNotice = "Saved \(result.filename)"
                }
                refreshPermissions()
            } catch {
                statusNotice = error.localizedDescription
            }
        }
    }

    func openScreenshot(_ thumb: CapturedThumbnail) {
        NSWorkspace.shared.open(thumb.absoluteURL)
    }

    // MARK: - Hex & OpenCode Helpers

    func launchHexApp() {
        let hexURL = URL(fileURLWithPath: "/Applications/Hex.app")
        guard FileManager.default.fileExists(atPath: hexURL.path) else {
            copyHexBrewInstallCommand()
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: hexURL, configuration: config) { [weak self] _, error in
            Task { @MainActor [weak self] in
                if let error {
                    self?.statusNotice = error.localizedDescription
                } else {
                    self?.statusNotice = "Launching Hex..."
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    await self?.refreshEnvironmentStatus()
                }
            }
        }
    }

    func copyHexBrewInstallCommand() {
        let cmd = "brew install --cask anomalyco/tap/hex"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        statusNotice = "Copied: \(cmd)"
    }

    func refreshOpenCodeSessions() {
        Task {
            await refreshEnvironmentStatus()
        }
    }

    func startOpenCodeServer() {
        Task {
            do {
                statusNotice = "Starting OpenCode service..."
                try await openCodeClient.startServer(serverURL: settingsStore.settings.openCodeServerURL)
                await refreshEnvironmentStatus()
                statusNotice = "OpenCode service running."
            } catch {
                statusNotice = error.localizedDescription
            }
        }
    }

    func testPipeDispatch() {
        Task {
            let now = Date()
            let sample = EmittedRecord(
                type: .annotation,
                sessionId: stateMachine.sessionId,
                sequence: 0,
                startedAt: DateFormatting.iso8601Milliseconds(now),
                completedAt: DateFormatting.iso8601Milliseconds(now),
                text: "Connectivity test payload from Hex Voice Pipe.",
                screenshots: [],
                activeContext: await screenshotService.currentActiveContext(preferredAppBundleId: lastExternalAppBundleId)
            )
            await dispatchRecord(sample)
        }
    }

    func openSystemSettings(for kind: PermissionKind) {
        permissionService.openSystemSettings(for: kind)
    }

    func requestMicrophonePermission() {
        Task {
            _ = await permissionService.requestMicrophoneIfNeeded()
            refreshPermissions()
        }
    }

    func requestScreenRecordingPermission() {
        _ = permissionService.requestScreenRecording()
        refreshPermissions()
    }

    func quitApp() {
        stopStreaming()
        NSApplication.shared.terminate(nil)
    }
}
