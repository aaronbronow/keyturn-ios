import BackgroundTasks
import SwiftUI

@main
struct KeyturnApp: App {
    @State private var viewModel = KeyturnViewModel()

    init() {
        KeyturnNotificationManager.shared.configureCategories()
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: KeyturnNotificationManager.bgRefreshTaskId,
            using: nil
        ) { task in
            task.setTaskCompleted(success: true)
            KeyturnNotificationManager.shared.scheduleBackgroundRefresh()
        }
    }

    var body: some Scene {
        WindowGroup {
            KeyturnAppShell(viewModel: viewModel)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    let raw = url.absoluteString
                    if raw.hasPrefix("otpauth://") || raw.hasPrefix("keyturn://") {
                        viewModel.ingestQrPayload(raw)
                    }
                }
                .onAppear {
                    KeyturnNotificationManager.shared.onOpenApprovalsRequested = {
                        viewModel.selectedTab = 1
                        viewModel.refreshSelectedLedger()
                    }
                    viewModel.refreshNotificationPermission()
                    KeyturnNotificationManager.shared.scheduleBackgroundRefresh()
                }
        }
    }
}
