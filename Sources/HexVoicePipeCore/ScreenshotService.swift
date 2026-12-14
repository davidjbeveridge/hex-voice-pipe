import AppKit
import CoreGraphics
import Foundation
import ImageIO
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers

public struct ScreenshotCaptureResult: Equatable, Sendable {
    public let relativePath: String
    public let absoluteURL: URL
    public let filename: String
    public let activeContext: ActiveWindowContext?

    public init(
        relativePath: String,
        absoluteURL: URL,
        filename: String,
        activeContext: ActiveWindowContext?
    ) {
        self.relativePath = relativePath
        self.absoluteURL = absoluteURL
        self.filename = filename
        self.activeContext = activeContext
    }
}

public protocol ScreenshotCapturing: Sendable {
    func capture(
        target: CaptureTarget,
        annotationsFolder: URL,
        sessionId: String,
        sequence: Int,
        index: Int,
        preferredAppBundleId: String?
    ) async throws -> ScreenshotCaptureResult

    func currentActiveContext(preferredAppBundleId: String?) async -> ActiveWindowContext?
}

public enum ScreenshotError: Error, LocalizedError, Sendable {
    case noDisplayAvailable
    case pngEncodingFailed
    case permissionDenied(String)

    public var errorDescription: String? {
        switch self {
        case .noDisplayAvailable:
            return "No active display available for ScreenCaptureKit."
        case .pngEncodingFailed:
            return "Failed to encode captured frame as PNG."
        case .permissionDenied(let detail):
            return "Screen Recording permission required: \(detail)"
        }
    }
}

public final class ScreenCaptureKitScreenshotService: ScreenshotCapturing, @unchecked Sendable {
    private let ownBundleId: String
    private let ownPID: pid_t

    public init(
        ownBundleId: String = Bundle.main.bundleIdentifier ?? "com.davidjbeveridge.hex-voice-pipe",
        ownPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) {
        self.ownBundleId = ownBundleId
        self.ownPID = ownPID
    }

    public func currentActiveContext(preferredAppBundleId: String?) async -> ActiveWindowContext? {
        let shareable: SCShareableContent
        do {
            shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            return await fallbackFrontmostAppContext(preferredAppBundleId: preferredAppBundleId)
        }

        let targetPID = await resolveTargetProcessID(preferredAppBundleId: preferredAppBundleId)
        if let window = selectTargetWindow(in: shareable.windows, preferredPID: targetPID) {
            return ActiveWindowContext(
                appName: window.owningApplication?.applicationName ?? "Unknown",
                bundleId: window.owningApplication?.bundleIdentifier ?? "",
                windowTitle: window.title ?? ""
            )
        }
        return await fallbackFrontmostAppContext(preferredAppBundleId: preferredAppBundleId)
    }

    public func capture(
        target: CaptureTarget,
        annotationsFolder: URL,
        sessionId: String,
        sequence: Int,
        index: Int,
        preferredAppBundleId: String?
    ) async throws -> ScreenshotCaptureResult {
        let shareable: SCShareableContent
        do {
            shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw ScreenshotError.permissionDenied(error.localizedDescription)
        }

        let targetPID = await resolveTargetProcessID(preferredAppBundleId: preferredAppBundleId)
        let candidateWindow = selectTargetWindow(in: shareable.windows, preferredPID: targetPID)

        let filter: SCContentFilter
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.scalesToFit = true

        var context: ActiveWindowContext?
        if let win = candidateWindow {
            context = ActiveWindowContext(
                appName: win.owningApplication?.applicationName ?? "Unknown",
                bundleId: win.owningApplication?.bundleIdentifier ?? "",
                windowTitle: win.title ?? ""
            )
        } else {
            context = await fallbackFrontmostAppContext(preferredAppBundleId: preferredAppBundleId)
        }

        switch target {
        case .frontmostWindow:
            if let window = candidateWindow {
                filter = SCContentFilter(desktopIndependentWindow: window)
                let scale = await MainActor.run { NSScreen.main?.backingScaleFactor ?? 2.0 }
                let (w, h) = clampedDimensions(width: window.frame.width * scale, height: window.frame.height * scale)
                config.width = w
                config.height = h
            } else {
                let (displayFilter, displaySize) = try await makeDisplayFilter(from: shareable)
                filter = displayFilter
                config.width = displaySize.width
                config.height = displaySize.height
            }

        case .activeDisplay:
            let (displayFilter, displaySize) = try await makeDisplayFilter(from: shareable)
            filter = displayFilter
            config.width = displaySize.width
            config.height = displaySize.height
        }

        let cgImage: CGImage
        do {
            cgImage = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )
        } catch {
            throw ScreenshotError.permissionDenied(error.localizedDescription)
        }

        guard let pngData = encodePNG(image: cgImage) else {
            throw ScreenshotError.pngEncodingFailed
        }

        let safeSession = sanitizePathComponent(sessionId)
        let filename = String(format: "ann-%03d-%d.png", max(0, sequence), max(1, index))
        let relativePath = "assets/\(safeSession)/\(filename)"
        let assetDirectory = annotationsFolder
            .appendingPathComponent("assets", isDirectory: true)
            .appendingPathComponent(safeSession, isDirectory: true)

        try FileManager.default.createDirectory(at: assetDirectory, withIntermediateDirectories: true)
        let fileURL = assetDirectory.appendingPathComponent(filename)
        try pngData.write(to: fileURL, options: .atomic)

        return ScreenshotCaptureResult(
            relativePath: relativePath,
            absoluteURL: fileURL,
            filename: filename,
            activeContext: context
        )
    }

    // MARK: - Private Helpers

    @MainActor
    private func resolveTargetProcessID(preferredAppBundleId: String?) -> pid_t? {
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != ownPID,
           frontmost.bundleIdentifier != ownBundleId {
            return frontmost.processIdentifier
        }

        if let preferredAppBundleId,
           let matched = NSWorkspace.shared.runningApplications.first(where: {
               $0.bundleIdentifier == preferredAppBundleId && $0.processIdentifier != ownPID
           }) {
            return matched.processIdentifier
        }
        return nil
    }

    @MainActor
    private func fallbackFrontmostAppContext(preferredAppBundleId: String?) -> ActiveWindowContext? {
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != ownPID,
           frontmost.bundleIdentifier != ownBundleId {
            return ActiveWindowContext(
                appName: frontmost.localizedName ?? "Unknown",
                bundleId: frontmost.bundleIdentifier ?? "",
                windowTitle: ""
            )
        }

        if let preferredAppBundleId,
           let matched = NSWorkspace.shared.runningApplications.first(where: {
               $0.bundleIdentifier == preferredAppBundleId && $0.processIdentifier != ownPID
           }) {
            return ActiveWindowContext(
                appName: matched.localizedName ?? "Unknown",
                bundleId: matched.bundleIdentifier ?? "",
                windowTitle: ""
            )
        }
        return nil
    }

    private func selectTargetWindow(in windows: [SCWindow], preferredPID: pid_t?) -> SCWindow? {
        let eligible = windows.filter { window in
            guard window.isOnScreen, window.windowLayer == 0 else { return false }
            guard window.frame.width >= 80, window.frame.height >= 80 else { return false }
            let appPID = window.owningApplication?.processID
            let bundle = window.owningApplication?.bundleIdentifier
            if appPID == ownPID || bundle == ownBundleId {
                return false
            }
            if bundle == "com.apple.WindowServer" || bundle == "com.apple.dock" {
                return false
            }
            return true
        }

        if let preferredPID {
            let appWindows = eligible.filter { $0.owningApplication?.processID == preferredPID }
            if let bestForApp = appWindows.max(by: { area($0.frame) < area($1.frame) }) {
                return bestForApp
            }
        }

        return eligible.first
    }

    private func makeDisplayFilter(from shareable: SCShareableContent) async throws -> (SCContentFilter, (width: Int, height: Int)) {
        let mainDisplayID = await MainActor.run { () -> CGDirectDisplayID? in
            guard let number = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            return CGDirectDisplayID(number.uint32Value)
        }

        let display: SCDisplay
        if let mainDisplayID,
           let matched = shareable.displays.first(where: { $0.displayID == mainDisplayID }) {
            display = matched
        } else if let first = shareable.displays.first {
            display = first
        } else {
            throw ScreenshotError.noDisplayAvailable
        }

        let excludedApps = shareable.applications.filter { app in
            app.processID == ownPID || app.bundleIdentifier == ownBundleId
        }
        let excludedWindows = shareable.windows.filter { window in
            window.owningApplication?.processID == ownPID || window.owningApplication?.bundleIdentifier == ownBundleId
        }

        let filter = SCContentFilter(
            display: display,
            excludingApplications: excludedApps,
            exceptingWindows: excludedWindows
        )

        let scale = await MainActor.run { NSScreen.main?.backingScaleFactor ?? 2.0 }
        let dims = clampedDimensions(width: CGFloat(display.width) * scale, height: CGFloat(display.height) * scale)
        return (filter, dims)
    }

    private func clampedDimensions(width: CGFloat, height: CGFloat) -> (width: Int, height: Int) {
        let maxDimension: CGFloat = 3840
        let rawW = max(1, width)
        let rawH = max(1, height)
        let factor = min(1.0, maxDimension / max(rawW, rawH))
        return (
            width: max(1, Int((rawW * factor).rounded())),
            height: max(1, Int((rawH * factor).rounded()))
        )
    }

    private func area(_ rect: CGRect) -> CGFloat {
        rect.width * rect.height
    }

    private func encodePNG(image: CGImage) -> Data? {
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return mutableData as Data
    }

    private func sanitizePathComponent(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_T"))
        return value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }.reduce(into: "") { $0.append($1) }
    }
}
