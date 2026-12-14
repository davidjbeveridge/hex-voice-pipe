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
            MenuBarStatusIcon(status: controller.streamStatus)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarStatusIcon: View {
    let status: StreamStatus

    var body: some View {
        Image(nsImage: renderIconImage(for: status))
            .renderingMode(status.isActive ? .original : .template)
    }

    private func renderIconImage(for status: StreamStatus) -> NSImage {
        let hasDot = status.isActive || {
            if case .error = status { return true }
            return false
        }()
        let width: CGFloat = hasDot ? 27 : 20
        let height: CGFloat = 18
        let size = NSSize(width: width, height: height)

        let image = NSImage(size: size, flipped: false) { _ in
            let primaryColor: NSColor
            let dotColor: NSColor?

            switch status {
            case .streaming:
                primaryColor = NSColor(calibratedRed: 0.22, green: 0.85, blue: 0.45, alpha: 1.0)
                dotColor = primaryColor
            case .connecting, .preempted:
                primaryColor = NSColor(calibratedRed: 0.98, green: 0.78, blue: 0.34, alpha: 1.0)
                dotColor = primaryColor
            case .error:
                primaryColor = NSColor(calibratedRed: 0.95, green: 0.38, blue: 0.36, alpha: 1.0)
                dotColor = primaryColor
            case .idle:
                primaryColor = NSColor.labelColor
                dotColor = nil
            }

            // Outer ring centered at (9, 9)
            let circleRect = NSRect(x: 1.5, y: 1.5, width: 15, height: 15)
            let ring = NSBezierPath(ovalIn: circleRect)
            ring.lineWidth = 1.3
            primaryColor.setStroke()
            ring.stroke()

            // 5 vertical waveform bars
            let heights: [CGFloat] = [4.2, 7.6, 10.2, 7.2, 4.0]
            let barWidth: CGFloat = 1.45
            let spacing: CGFloat = 1.05
            let totalBarsWidth = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * spacing
            let startX = circleRect.midX - totalBarsWidth / 2.0

            primaryColor.setFill()
            for (idx, h) in heights.enumerated() {
                let x = startX + CGFloat(idx) * (barWidth + spacing)
                let y = circleRect.midY - h / 2.0
                let bar = NSBezierPath(
                    roundedRect: NSRect(x: x, y: y, width: barWidth, height: h),
                    xRadius: barWidth / 2.0,
                    yRadius: barWidth / 2.0
                )
                bar.fill()
            }

            if let dotColor {
                let dotRect = NSRect(x: 20.0, y: 7.0, width: 4.5, height: 4.5)
                let dot = NSBezierPath(ovalIn: dotRect)
                dotColor.setFill()
                dot.fill()
            }

            return true
        }

        image.isTemplate = !status.isActive && {
            if case .error = status { return false }
            return true
        }()
        return image
    }
}
