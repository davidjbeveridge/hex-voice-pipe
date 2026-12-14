import AppKit
import HexVoicePipeCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

@main
struct HexVoicePipeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var controller = AppController()

    var body: some Scene {
        MenuBarExtra {
            PopoverRootView(controller: controller)
        } label: {
            MenuBarStatusIcon(
                status: controller.streamStatus,
                framingState: controller.framingState
            )
        }
        .menuBarExtraStyle(.window)
    }
}

enum MenuBarIconState: String, CaseIterable {
    case idle
    case streaming
    case annotation
    case command

    static func resolve(status: StreamStatus, framingState: FramingState) -> MenuBarIconState {
        switch framingState {
        case .bufferingAnnotation:
            return .annotation
        case .bufferingCommand:
            return .command
        case .idle:
            return status.isActive ? .streaming : .idle
        }
    }
}

enum AppResources {
    static var resourceBundle: Bundle {
        if let resURL = Bundle.main.resourceURL {
            let packagedBundleURL = resURL.appendingPathComponent("HexVoicePipe_HexVoicePipe.bundle")
            if let bundle = Bundle(url: packagedBundleURL) {
                return bundle
            }
        }
        let mainBundleURL = Bundle.main.bundleURL.appendingPathComponent("HexVoicePipe_HexVoicePipe.bundle")
        if let bundle = Bundle(url: mainBundleURL) {
            return bundle
        }
        return Bundle.module
    }

    static func loadTemplateMenuBarIcon(state: MenuBarIconState) -> NSImage {
        let baseName = "menubar-\(state.rawValue)"
        let bundle = resourceBundle

        let image = NSImage(size: NSSize(width: 18, height: 18))
        var loadedAny = false

        for suffix in ["", "@2x", "@3x"] {
            if let url = bundle.url(forResource: "\(baseName)\(suffix)", withExtension: "png"),
               let rep = NSBitmapImageRep(data: (try? Data(contentsOf: url)) ?? Data()) {
                rep.size = NSSize(width: 18, height: 18)
                image.addRepresentation(rep)
                loadedAny = true
            }
        }

        if loadedAny {
            image.isTemplate = true
            return image
        }

        // Fallback vector glyph if resources are unavailable
        let fallback = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: 1.5, y: 1.5, width: 15, height: 15))
            ring.lineWidth = 1.4
            ring.stroke()
            return true
        }
        fallback.isTemplate = true
        return fallback
    }

    static func loadHeaderAppIcon() -> NSImage? {
        guard let url = resourceBundle.url(forResource: "AppIconHeader", withExtension: "png") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }
}

private struct MenuBarStatusIcon: View {
    let status: StreamStatus
    let framingState: FramingState

    var body: some View {
        let iconState = MenuBarIconState.resolve(status: status, framingState: framingState)
        Image(nsImage: AppResources.loadTemplateMenuBarIcon(state: iconState))
            .renderingMode(.template)
            .accessibilityLabel("Hex Voice Pipe (\(iconState.rawValue))")
    }
}
