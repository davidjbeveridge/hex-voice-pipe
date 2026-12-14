import HexVoicePipeCore
@preconcurrency import KeyboardShortcuts
import SwiftUI

struct LiveStreamView: View {
    @Bindable var controller: AppController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerBar
            primaryControlSection
            activeBufferCard
            liveTranscriptTicker
            receiverTargetCard
            globalShortcutRow
            connectionStatusRow

            if let notice = controller.statusNotice, !notice.isEmpty {
                noticeBanner(notice)
            }

            Divider()
                .overlay(Color.white.opacity(0.08))

            footerSummary
        }
        .padding(12)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 1. Header Bar

    private var headerBar: some View {
        HStack(spacing: 10) {
            Group {
                if let headerIcon = AppResources.loadHeaderAppIcon() {
                    Image(nsImage: headerIcon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 34, height: 34)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.accentGreenBadgeFill)
                            .frame(width: 34, height: 34)
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Theme.accentGreenBadgeBorder, lineWidth: 1)
                            .frame(width: 34, height: 34)
                        BrandWaveformGlyph()
                    }
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("Hex Voice Pipe")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)

                statusBadgePill
            }

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    controller.popoverRoute = .settings
                }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings")
        }
    }

    private var statusBadgePill: some View {
        let (dotColor, bgColor, borderColor, textColor): (Color, Color, Color, Color) = {
            switch controller.streamStatus {
            case .streaming:
                return (Theme.accentGreen, Theme.accentGreenBadgeFill, Theme.accentGreenBadgeBorder, Theme.accentGreen)
            case .connecting:
                return (Theme.amberBadgeText, Theme.amberBadgeFill.opacity(0.65), Theme.amberBadgeText.opacity(0.45), Theme.amberBadgeText)
            case .preempted:
                return (Theme.amberBadgeText, Theme.amberBadgeFill, Theme.amberBadgeText.opacity(0.55), Theme.amberBadgeText)
            case .error:
                return (Theme.errorRed, Theme.errorRed.opacity(0.18), Theme.errorRed.opacity(0.45), Theme.errorRed)
            case .idle:
                return (Theme.textMuted, Color.white.opacity(0.06), Color.white.opacity(0.12), Theme.textSecondary)
            }
        }()

        return HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
            Text(controller.streamStatus.label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(textColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2.5)
        .background(
            Capsule(style: .continuous)
                .fill(bgColor)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(borderColor, lineWidth: 0.75)
        )
    }

    // MARK: - 2. Primary Control Row

    private var primaryControlSection: some View {
        VStack(spacing: 8) {
            HStack {
                Text(controller.streamStatus.isActive ? "Stop Streaming" : "Start Streaming")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)

                Spacer()

                if let shortcut = KeyboardShortcuts.getShortcut(for: .toggleLiveAnnotation) {
                    Text("(\(shortcut.compactDisplayString))")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Theme.textMuted)
                }

                Toggle(
                    "",
                    isOn: Binding(
                        get: { controller.streamStatus.isActive },
                        set: { newValue in
                            if newValue {
                                controller.startStreaming()
                            } else {
                                controller.stopStreaming()
                            }
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Theme.accentGreen)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .darkCard(cornerRadius: 9, fill: Theme.elevatedCardBackground)

            HStack(spacing: 8) {
                Button {
                    controller.flushBufferManually()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.right.to.line")
                            .font(.system(size: 12, weight: .medium))
                        Text("Flush Buffer")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionPillButtonStyle())
                .disabled(!controller.framingState.isBuffering)
                .opacity(controller.framingState.isBuffering ? 1.0 : 0.65)

                Button {
                    controller.snapScreenshotManually()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 12, weight: .medium))
                        Text("Snap Screenshot")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionPillButtonStyle())
            }
        }
    }

    // MARK: - 3. Active Buffer Card

    @ViewBuilder
    private var activeBufferCard: some View {
        if let block = controller.framingState.activeBlock {
            let isAnnotation = block.type == .annotation
            let badgeFill = isAnnotation ? Theme.amberBadgeFill : Theme.commandBadgeFill
            let badgeText = isAnnotation ? Theme.amberBadgeText : Theme.commandBadgeText
            let badgeLabel = isAnnotation ? "Buffering Annotation" : "Buffering Command"
            let badgeIcon = isAnnotation ? "doc.text" : "terminal"

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Image(systemName: badgeIcon)
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(badgeLabel)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(badgeText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(badgeFill)
                        )

                        TimelineView(.periodic(from: .now, by: 1.0)) { context in
                            let elapsed = max(0, Int(context.date.timeIntervalSince(block.startedAt)))
                            Text(formatElapsed(elapsed))
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(Theme.textPrimary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color.white.opacity(0.11))
                                )
                        }
                    }

                    ScrollView {
                        Text(block.joinedText.isEmpty ? "Listening across pauses… say \"\(isAnnotation ? "end annotation" : "end command")\" when done." : block.joinedText)
                            .font(.system(size: 12.5))
                            .foregroundStyle(block.joinedText.isEmpty ? Theme.textMuted : Theme.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxHeight: 84)

                    Button {
                        controller.flushBufferManually()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 10.5, weight: .medium))
                            Text("Flush")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(0.11))
                        )
                    }
                    .buttonStyle(.plain)
                }

                if let latestThumb = controller.activeScreenshots.last {
                    thumbnailPreviewColumn(latestThumb, count: controller.activeScreenshots.count)
                }
            }
            .padding(11)
            .darkCard(cornerRadius: 10, fill: Theme.cardBackground)
        } else {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform.badge.mic")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        Text("Buffer Idle")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                    }

                    Text("Say \"\(controller.settingsStore.settings.primaryAnnotationKeyword)\" or \"\(controller.settingsStore.settings.primaryCommandKeyword)\" to start a pause-immune block.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    if let summary = controller.lastEmittedSummary {
                        Text(summary)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.accentGreen)
                    }
                }

                Spacer(minLength: 4)

                if let standalone = controller.latestStandaloneScreenshot {
                    thumbnailPreviewColumn(standalone, count: 1)
                }
            }
            .padding(11)
            .darkCard(cornerRadius: 10, fill: Theme.cardBackground)
        }
    }

    private func thumbnailPreviewColumn(_ thumb: CapturedThumbnail, count: Int) -> some View {
        VStack(spacing: 4) {
            Button {
                controller.openScreenshot(thumb)
            } label: {
                Group {
                    if let nsImage = thumb.image {
                        Image(nsImage: nsImage)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        ZStack {
                            Color.black.opacity(0.3)
                            Image(systemName: "photo")
                                .foregroundStyle(Theme.textMuted)
                        }
                    }
                }
                .frame(width: 96, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .help("Click to open \(thumb.filename)")

            Text(thumb.filename)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 100)

            Text(count == 1 ? "1 image" : "\(count) images")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: - 4. Hex Live Transcript Ticker

    private var liveTranscriptTicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Hex Live Transcript (partial):")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(Theme.textSecondary)

            HStack(alignment: .center, spacing: 8) {
                Group {
                    if controller.partialStable.isEmpty && controller.partialTentative.isEmpty {
                        Text(controller.streamStatus.isActive ? "Listening for speech…" : "Start streaming to view live Hex partials")
                            .foregroundStyle(Theme.textMuted)
                    } else {
                        (Text(controller.partialStable)
                            .foregroundStyle(Theme.textPrimary)
                            .fontWeight(.medium)
                        + Text(controller.partialTentative)
                            .foregroundStyle(Theme.textSecondary))
                    }
                }
                .font(.system(size: 12.5))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

                WaveformView(
                    level: controller.audioLevel,
                    isAnimating: controller.streamStatus == .streaming,
                    barColor: controller.streamStatus == .streaming ? Theme.accentGreen : Theme.textMuted
                )
            }

            HStack(spacing: 6) {
                if let lastType = controller.lastRouteType {
                    Text(lastType == .annotation ? "[Annotation]" : "[Command]")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                        )
                }

                if controller.lastRouteScreenshotCount > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 9.5))
                        Text("+\(controller.lastRouteScreenshotCount)")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    )
                }
            }
        }
        .padding(11)
        .darkCard(cornerRadius: 10, fill: Theme.cardBackground)
    }

    // MARK: - 5. In-Popover Receiver Target & Session Selector

    private var receiverTargetCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("Pipe To:")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)

                Picker(
                    "",
                    selection: Binding(
                        get: { controller.settingsStore.settings.receiverMode },
                        set: { controller.settingsStore.settings.receiverMode = $0 }
                    )
                ) {
                    ForEach(ReceiverMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
            }

            switch controller.settingsStore.settings.receiverMode {
            case .openCode:
                openCodeSessionSelector
            case .unixPipe:
                unixPipeSummaryRow
            case .httpWebhook:
                webhookSummaryRow
            }
        }
        .padding(10)
        .darkCard(cornerRadius: 10, fill: Theme.cardBackground)
    }

    private var openCodeSessionSelector: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if controller.openCodeSessions.isEmpty {
                    TextField(
                        "Session ID",
                        text: Binding(
                            get: { controller.settingsStore.settings.openCodeSessionId },
                            set: { controller.selectOpenCodeSessionById($0) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                } else {
                    Picker(
                        "",
                        selection: Binding(
                            get: { controller.settingsStore.settings.openCodeSessionId },
                            set: { controller.selectOpenCodeSessionById($0) }
                        )
                    ) {
                        if !controller.openCodeSessions.contains(where: { $0.id == controller.settingsStore.settings.openCodeSessionId }) {
                            Text(controller.settingsStore.settings.openCodeSessionId)
                                .tag(controller.settingsStore.settings.openCodeSessionId)
                        }
                        ForEach(controller.openCodeSessions) { session in
                            Text(session.displayLabel).tag(session.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                }

                Button {
                    controller.refreshOpenCodeSessions()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Refresh OpenCode sessions")

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        controller.showNewSessionPanel.toggle()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: controller.showNewSessionPanel ? "minus" : "plus")
                            .font(.system(size: 10, weight: .semibold))
                        Text("New")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.11))
                    )
                }
                .buttonStyle(.plain)
                .help("Start a new OpenCode session in a chosen directory")
            }

            if !controller.showNewSessionPanel {
                let boundDir = controller.settingsStore.settings.resolvedOpenCodeWorkingDirectoryURL.path
                HStack(spacing: 5) {
                    Image(systemName: "folder")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textMuted)
                    Text("Dir: \(AppSettings.abbreviateHomePath(boundDir))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textSecondary)
                        Text(AppSettings.abbreviateHomePath(controller.settingsStore.settings.resolvedOpenCodeCreationDirectoryURL.path))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Choose…") {
                            controller.chooseOpenCodeWorkingDirectory()
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    TextField("Session title (optional)", text: $controller.newSessionTitle)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))

                    HStack(spacing: 6) {
                        Button("Cancel") {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                controller.showNewSessionPanel = false
                            }
                        }
                        .font(.system(size: 11))
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Spacer()

                        if !controller.openCodeConnected {
                            Button("Start Service") {
                                controller.startOpenCodeServer()
                            }
                            .font(.system(size: 11))
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Button {
                            controller.createNewOpenCodeSession()
                        } label: {
                            Text(controller.isCreatingOpenCodeSession ? "Creating…" : "Create Session")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accentGreen)
                        .controlSize(.small)
                        .disabled(controller.isCreatingOpenCodeSession || !controller.openCodeConnected)
                    }
                }
                .padding(8)
                .darkCard(cornerRadius: 8, fill: Color.black.opacity(0.22))
            }
        }
    }

    private var unixPipeSummaryRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(controller.settingsStore.settings.pipeCommandTemplate)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Edit") {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        controller.popoverRoute = .settings
                    }
                }
                .font(.system(size: 10.5, weight: .medium))
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            Text("CWD: \(AppSettings.abbreviateHomePath(controller.settingsStore.settings.resolvedPipeWorkingDirectoryURL.path))")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var webhookSummaryRow: some View {
        HStack(spacing: 6) {
            Text(controller.settingsStore.settings.webhookURLTemplate)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button("Edit") {
                withAnimation(.easeInOut(duration: 0.16)) {
                    controller.popoverRoute = .settings
                }
            }
            .font(.system(size: 10.5, weight: .medium))
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
    }

    // MARK: - 6. Global Shortcut & Status Footer

    private var globalShortcutRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "keyboard")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)
            Text("Global Shortcut:")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textPrimary)

            Spacer()

            KeyboardShortcuts.Recorder(for: .toggleLiveAnnotation)
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .darkCard(cornerRadius: 9, fill: Theme.cardBackground)
    }

    private var connectionStatusRow: some View {
        HStack(spacing: 8) {
            hexStatusView
                .layoutPriority(1)

            Spacer(minLength: 6)

            receiverStatusView
        }
        .padding(.horizontal, 2)
    }

    @ViewBuilder
    private var receiverStatusView: some View {
        switch controller.settingsStore.settings.receiverMode {
        case .openCode:
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    controller.popoverRoute = .settings
                }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(controller.openCodeConnected ? Theme.accentGreen : Theme.textMuted)
                        .frame(width: 7, height: 7)
                    Text("OpenCode: \(shortSessionLabel)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .help("Configure OpenCode receiver in Settings")

        case .unixPipe:
            HStack(spacing: 5) {
                Circle()
                    .fill(Theme.accentGreen)
                    .frame(width: 7, height: 7)
                Text("Pipe: Unix stdin")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
            }

        case .httpWebhook:
            HStack(spacing: 5) {
                Circle()
                    .fill(Theme.commandBadgeText)
                    .frame(width: 7, height: 7)
                Text("Webhook: POST")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
            }
        }
    }

    @ViewBuilder
    private var hexStatusView: some View {
        switch controller.hexConnectionState {
        case .connected(let port, _):
            HStack(spacing: 5) {
                Circle()
                    .fill(Theme.accentGreen)
                    .frame(width: 7, height: 7)
                Text("Hex Connected (Port \(String(port)))")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
            }
        case .modelNotLoaded(let port):
            HStack(spacing: 5) {
                Circle()
                    .fill(Theme.amberBadgeText)
                    .frame(width: 7, height: 7)
                Text("Model Not Loaded (:\(String(port)))")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.amberBadgeText)
            }
        case .notRunning(let installed):
            HStack(spacing: 6) {
                Circle()
                    .fill(Theme.errorRed)
                    .frame(width: 7, height: 7)
                if installed {
                    Text("Hex Not Running")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Button("Launch") {
                        controller.launchHexApp()
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                } else {
                    Text("Hex Not Installed")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Button("Install Hex") {
                        controller.copyHexBrewInstallCommand()
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        case .unreachable(let reason):
            HStack(spacing: 5) {
                Circle()
                    .fill(Theme.errorRed)
                    .frame(width: 7, height: 7)
                Text("Hex: \(reason)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.errorRed)
                    .lineLimit(1)
            }
        }
    }

    private func noticeBanner(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
            Spacer()
            Button {
                controller.statusNotice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Theme.textMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .darkCard(cornerRadius: 7, fill: Color.white.opacity(0.04))
    }

    private var footerSummary: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Delimiters: \"\(controller.settingsStore.settings.primaryAnnotationKeyword)\" / \"\(controller.settingsStore.settings.primaryCommandKeyword)\"")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)

                Spacer()

                Button {
                    controller.quitApp()
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                }
                .buttonStyle(.plain)
                .help("Quit Hex Voice Pipe")
            }

            HStack(spacing: 10) {
                Text("Permissions:")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)

                permissionChip(
                    title: "Microphone",
                    granted: controller.permissions.microphone,
                    kind: .microphone
                )

                permissionChip(
                    title: "Screen Recording",
                    granted: controller.permissions.screenRecording,
                    kind: .screenRecording
                )
            }
        }
        .padding(.horizontal, 2)
    }

    private func permissionChip(title: String, granted: Bool, kind: PermissionKind) -> some View {
        Button {
            if !granted {
                controller.openSystemSettings(for: kind)
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: granted ? "checkmark" : "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(granted ? Theme.textPrimary : Theme.amberBadgeText)
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(granted ? Theme.textPrimary : Theme.amberBadgeText)
            }
        }
        .buttonStyle(.plain)
        .help(granted ? "\(title) permission granted" : "Click to open System Settings → \(title)")
    }

    private var shortSessionLabel: String {
        let id = controller.settingsStore.settings.openCodeSessionId
        if let matched = controller.openCodeSessions.first(where: { $0.id == id }) {
            return matched.title?.isEmpty == false ? matched.title! : String(matched.id.prefix(10))
        }
        return id.isEmpty ? "default" : id
    }

    private func formatElapsed(_ seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
