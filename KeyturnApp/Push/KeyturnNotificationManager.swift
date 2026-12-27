import BackgroundTasks
import Foundation
import UIKit
import UserNotifications

/// Manages APNs/local notification categories, Time Sensitive alerts, tap-to-open routing
/// (no lock-screen breakout), and BGAppRefreshTask safety-net sync.
public final class KeyturnNotificationManager: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    public static let shared = KeyturnNotificationManager()
    public static let bgRefreshTaskId = "com.packablock.keyturn.chainsync"

    public static let categoryQuorum = "unlock_quorum"
    public static let categoryPrompts = "otp_prompts"
    public static let categoryStatus = "aicomputer_status"

    public var onOpenApprovalsRequested: (@MainActor () -> Void)?
    public var onBackgroundRefreshRequested: (@Sendable () async -> Void)?

    public func configureCategories() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let quorum = UNNotificationCategory(
            identifier: Self.categoryQuorum,
            actions: [],
            intentIdentifiers: [],
            options: []
        )
        let prompts = UNNotificationCategory(
            identifier: Self.categoryPrompts,
            actions: [],
            intentIdentifiers: [],
            options: []
        )
        let status = UNNotificationCategory(
            identifier: Self.categoryStatus,
            actions: [],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([quorum, prompts, status])
    }

    public func requestPermission(completion: @escaping @Sendable (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .sound, .badge]
        ) { granted, _ in
            completion(granted)
        }
    }

    public func requestPermissionIfNotDetermined(completion: @escaping @Sendable (Bool) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                self?.requestPermission(completion: completion)
            case .authorized, .provisional, .ephemeral:
                completion(true)
            default:
                completion(false)
            }
        }
    }

    public func requestPermissionOrOpenSettings(completion: @escaping @Sendable (Bool) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                self?.requestPermission(completion: completion)
            case .denied:
                Task { @MainActor in
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                    completion(false)
                }
            default:
                completion(true)
            }
        }
    }

    public func checkAuthorizationStatus(completion: @escaping @Sendable (Bool) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let authorized = settings.authorizationStatus == .authorized ||
                settings.authorizationStatus == .provisional
            completion(authorized)
        }
    }

    public func showChainRuleNotification(_ event: ChainNotificationEvent) {
        let content = UNMutableNotificationContent()
        content.title = event.title
        content.body = event.body
        content.categoryIdentifier = event.channel
        content.threadIdentifier = event.ledgerId
        content.userInfo = ["ledger_id": event.ledgerId, "block_index": event.blockIndex]
        switch event.channel {
        case Self.categoryQuorum:
            content.interruptionLevel = .timeSensitive
            content.sound = .default
        case Self.categoryPrompts:
            content.interruptionLevel = .active
            content.sound = .default
        default:
            content.interruptionLevel = .passive
        }
        let req = UNNotificationRequest(identifier: event.id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    public func showPendingApprovalNotification(_ approval: PendingApproval) {
        let content = UNMutableNotificationContent()
        content.title = approval.kind == .blockAlert
            ? "Audit alert on \(approval.ledgerLabel)"
            : "Approval requested"
        content.body = "Open Keyturn to review and respond."
        content.categoryIdentifier = Self.categoryQuorum
        content.interruptionLevel = .timeSensitive
        content.sound = .default
        content.userInfo = ["request_id": approval.requestId, "ledger_id": approval.ledgerId]
        let req = UNNotificationRequest(identifier: "approval:\(approval.requestId)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    public func showMultiKeyNotification(_ event: MultiKeyEventState) {
        let content = UNMutableNotificationContent()
        content.title = "Timed lock waiting (\(event.validTurns.count)/\(event.quorumRequired))"
        content.body = "Open Keyturn to review and turn your key."
        content.categoryIdentifier = Self.categoryQuorum
        content.interruptionLevel = .timeSensitive
        content.sound = .default
        content.userInfo = ["event_id": event.eventId, "topic": event.topic]
        let req = UNNotificationRequest(identifier: "mk:\(event.eventId)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    public func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.bgRefreshTaskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    // MARK: - UNUserNotificationCenterDelegate

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        await MainActor.run {
            self.onOpenApprovalsRequested?()
        }
    }
}
