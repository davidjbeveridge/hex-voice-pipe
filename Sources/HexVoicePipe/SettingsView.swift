import HexVoicePipeCore
import SwiftUI

struct SettingsView: View {
    @Bindable var controller: AppController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 12) {
                    delimitersSection
                    screenshotsSection
                    receiverSection
                    permissionsSection
                }
                .padding(.trailing, 2)
            }
            .frame(maxHeight: 495)
        }
        .padding(14)
        .onAppear {
            controller.refreshOpenCodeSessions()
            controller.refreshPermissions()
        }
    }

    private var headerBar: some View {
        HStack {
            Button {
                controller.syncSettingsToStateMachine()
                withAnimation(.easeInOut(duration: 0.16)) {
                    controller.popoverRoute = .live
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Back")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )
            }
            .buttonStyle(.plain)

            Spacer()

            Text("Settings")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)

            Spacer()

            Button("Reset") {
                controller.settingsStore.resetToDefaults()
                controller.syncSettingsToStateMachine()
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(Theme.textSecondary)
            .buttonStyle(.plain)
        }
    }

    // MARK: - 1. Delimiters & Framing

    private var delimitersSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Delimiters & Framing")

            labeledField("Annotation Start", text: binding(\.annotationStartRaw))
            labeledField("Annotation End", text: binding(\.annotationEndRaw))
            labeledField("Command Start", text: binding(\.commandStartRaw))
            labeledField("Command End", text: binding(\.commandEndRaw))
            labeledField("Screenshot Trigger", text: binding(\.snapTriggerRaw))

            HStack {
                Text("Unframed Speech")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Picker("", selection: binding(\.unframedSpeechBehavior)) {
                    ForEach(UnframedSpeechBehavior.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 195)
            }
        }
        .padding(10)
        .darkCard(cornerRadius: 10)
    }

    // MARK: - 2. Screenshots & Output

    private var screenshotsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Screenshots & Output")

            Toggle(isOn: binding(\.autoScreenshotOnAnnotation)) {
                Text("Auto-Screenshot on Annotation")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textPrimary)
            }
            .toggleStyle(.switch)
            .tint(Theme.accentGreen)

            HStack {
                Text("Capture Target")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Picker("", selection: binding(\.captureTarget)) {
                    ForEach(CaptureTarget.allCases) { target in
                        Text(target.displayName).tag(target)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 175)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Annotations Folder")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)

                HStack(spacing: 6) {
                    TextField("~/Documents/HexAnnotations", text: binding(\.annotationsFolderPath))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))

                    Button("Choose…") {
                        controller.chooseAnnotationsFolder()
                    }
                    .buttonStyle(ActionPillButtonStyle())
                    .controlSize(.small)
                }
            }
        }
        .padding(10)
        .darkCard(cornerRadius: 10)
    }

    // MARK: - 3. Receiver Pipe / OpenCode

    private var receiverSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Receiver Pipe / OpenCode")

            Picker("", selection: binding(\.receiverMode)) {
                ForEach(ReceiverMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            if controller.settingsStore.settings.receiverMode == .unixPipe {
                labeledField("Pipe Command", text: binding(\.pipeCommandTemplate), monospaced: true)
            } else {
                labeledField("Webhook URL", text: binding(\.webhookURLTemplate), monospaced: true)
            }

            labeledField("OpenCode Server URL", text: binding(\.openCodeServerURL), monospaced: true)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("OpenCode Session")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Button {
                        controller.refreshOpenCodeSessions()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("Refresh sessions from OpenCode server")
                }

                HStack(spacing: 6) {
                    if controller.openCodeSessions.isEmpty {
                        TextField("default", text: binding(\.openCodeSessionId))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                    } else {
                        Picker("", selection: binding(\.openCodeSessionId)) {
                            Text("default").tag("default")
                            ForEach(controller.openCodeSessions) { session in
                                Text(session.displayLabel).tag(session.id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                }
            }

            HStack(spacing: 6) {
                Button("New Annotation Session") {
                    controller.createNewOpenCodeSession()
                }
                .buttonStyle(ActionPillButtonStyle())
                .disabled(!controller.openCodeConnected)

                Button("Start OpenCode Server") {
                    controller.startOpenCodeServer()
                }
                .buttonStyle(ActionPillButtonStyle())
            }

            HStack {
                Button("Test Pipe Dispatch") {
                    controller.testPipeDispatch()
                }
                .buttonStyle(ActionPillButtonStyle())

                Spacer()

                if let notice = controller.statusNotice {
                    Text(notice)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(10)
        .darkCard(cornerRadius: 10)
    }

    // MARK: - 4. macOS Permissions

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionTitle("macOS Permissions")
                Spacer()
                Button {
                    controller.refreshPermissions()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }

            permissionRow(
                title: "Microphone",
                granted: controller.permissions.microphone,
                kind: .microphone,
                onRequest: { controller.requestMicrophonePermission() }
            )
            permissionRow(
                title: "Screen Recording",
                granted: controller.permissions.screenRecording,
                kind: .screenRecording,
                onRequest: { controller.requestScreenRecordingPermission() }
            )
            permissionRow(
                title: "Accessibility",
                granted: controller.permissions.accessibility,
                kind: .accessibility,
                onRequest: nil
            )
        }
        .padding(10)
        .darkCard(cornerRadius: 10)
    }

    // MARK: - Helpers

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Theme.textPrimary)
    }

    private func labeledField(_ title: String, text: Binding<String>, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
            TextField(title, text: text)
                .textFieldStyle(.roundedBorder)
                .font(monospaced ? .system(size: 11.5, design: .monospaced) : .system(size: 12))
        }
    }

    private func permissionRow(
        title: String,
        granted: Bool,
        kind: PermissionKind,
        onRequest: (() -> Void)?
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(granted ? Theme.accentGreen : Theme.amberBadgeText)

            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textPrimary)

            Spacer()

            if !granted, let onRequest {
                Button("Grant") {
                    onRequest()
                }
                .font(.system(size: 11))
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            Button("Open Settings") {
                controller.openSystemSettings(for: kind)
            }
            .font(.system(size: 11))
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { controller.settingsStore.settings[keyPath: keyPath] },
            set: { controller.settingsStore.settings[keyPath: keyPath] = $0 }
        )
    }
}
