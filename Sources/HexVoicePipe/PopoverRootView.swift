import SwiftUI

struct PopoverRootView: View {
    @Bindable var controller: AppController

    var body: some View {
        VStack(spacing: 0) {
            switch controller.popoverRoute {
            case .live:
                LiveStreamView(controller: controller)
                    .transition(.opacity)
            case .settings:
                SettingsView(controller: controller)
                    .transition(.opacity)
            }
        }
        .frame(width: Theme.popoverWidth, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.background)
        .preferredColorScheme(.dark)
        .task {
            await controller.refreshEnvironmentStatus()
        }
    }
}
