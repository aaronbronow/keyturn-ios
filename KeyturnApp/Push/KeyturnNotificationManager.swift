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

    public func showRepoReleaseNotification(repoSlug: String, diff: SbomRepoDiffSnapshot) {
        let content = UNMutableNotificationContent()
        content.title = "\(repoSlug) \(diff.latestTag)"
        let summary: String
        if diff.counts.totalChanges == 0 {
            summary = "New release \(diff.prevTag) → \(diff.latestTag) with no dependency changes."
        } else {
            var parts: [String] = []
            if diff.counts.downgrade > 0 { parts.append("\(diff.counts.downgrade) downgrade") }
            if diff.counts.major > 0 { parts.append("\(diff.counts.major) major") }
            if diff.counts.minor > 0 { parts.append("\(diff.counts.minor) minor") }
            if diff.counts.patch > 0 { parts.append("\(diff.counts.patch) patch") }
            if diff.counts.added > 0 { parts.append("+\(diff.counts.added)") }
            if diff.counts.removed > 0 { parts.append("-\(diff.counts.removed)") }
            summary = "\(diff.prevTag) → \(diff.latestTag): " + parts.joined(separator: " · ")
        }
        content.body = summary
        content.categoryIdentifier = Self.categoryStatus
        content.interruptionLevel = diff.counts.hasHighSeverity ? .active : .passive
        content.sound = diff.counts.hasHighSeverity ? .default : nil
        content.userInfo = ["repo_slug": repoSlug, "latest_tag": diff.latestTag]
        let req = UNNotificationRequest(
            identifier: "repo:\(repoSlug):\(diff.latestTag)",
            content: content,
            trigger: nil
        )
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
