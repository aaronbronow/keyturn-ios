import BackgroundTasks
import SwiftUI

@main
struct KeyturnApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel = KeyturnViewModel()

    init() {
        KeyturnNotificationManager.shared.configureCategories()
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: KeyturnNotificationManager.bgRefreshTaskId,
            using: nil
        ) { task in
            let syncTask = Task {
                await KeyturnNotificationManager.shared.onBackgroundRefreshRequested?()
                KeyturnNotificationManager.shared.scheduleBackgroundRefresh()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = {
                syncTask.cancel()
                task.setTaskCompleted(success: false)
            }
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
                    KeyturnNotificationManager.shared.onBackgroundRefreshRequested = { [viewModel] in
                        await viewModel.syncAllPairedLedgers()
                    }
                    viewModel.refreshNotificationPermission()
                    KeyturnNotificationManager.shared.scheduleBackgroundRefresh()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        viewModel.refreshNotificationPermission()
                    }
                }
        }
    }
}
