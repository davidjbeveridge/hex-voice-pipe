import SwiftUI

struct PopoverRootView: View {
    @Bindable var controller: AppController

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            switch controller.popoverRoute {
            case .live:
                LiveStreamView(controller: controller)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            case .settings:
                SettingsView(controller: controller)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .frame(width: Theme.popoverWidth)
        .preferredColorScheme(.dark)
        .task {
            await controller.refreshEnvironmentStatus()
        }
    }
}
