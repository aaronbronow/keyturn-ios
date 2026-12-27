import SwiftUI

private struct RuleToggleItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
}

private let builtInRuleItems: [RuleToggleItem] = [
    RuleToggleItem(
        id: "notify-agent-birth",
        title: "New agent created",
        subtitle: "Alert when an agent_birth entry joins the audit log"
    ),
    RuleToggleItem(
        id: "notify-acl-widened",
        title: "Permissions updated",
        subtitle: "High-priority alert when acl_updated changes access"
    ),
    RuleToggleItem(
        id: "notify-multikey-commit",
        title: "Timed lock completed",
        subtitle: "Quiet digest when a multi-key unlock commits"
    ),
]

public struct ActivityScreen: View {
    let identity: DeviceIdentity?
    let ledgers: [PairedLedger]
    let selectedLedgerId: String?
    let blocks: [YamlChainBlock]
    let verification: YamlChainVerification
    let enabledRuleIds: Set<String>
    let liveSyncActive: Bool
    let needsNotificationPermission: Bool
    let rawChainYaml: String?
    let onSelectLedger: (String) -> Void
    let onRefresh: () -> Void
    let onToggleRule: (String) -> Void
    let onRequestNotificationPermission: () -> Void

    @State private var showRules = false

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if !ledgers.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 20) {
                            ForEach(ledgers) { ledger in
                                let selected = ledger.id == selectedLedgerId
                                Button {
                                    onSelectLedger(ledger.id)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(ledger.label)
                                            .font(.system(size: 15, weight: selected ? .regular : .light))
                                            .foregroundStyle(selected ? ZunePalette.inkPrimary : ZunePalette.inkMuted)
                                        if selected {
                                            Rectangle()
                                                .fill(ZunePalette.magenta)
                                                .frame(width: 36, height: 2)
                                        } else {
                                            Color.clear.frame(width: 36, height: 2)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                    }
                    Rectangle().fill(ZunePalette.hairline).frame(height: 1)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(
                            verification.valid
                                ? "Verified audit log · \(verification.blockCount) entries"
                                : "Integrity check failed (\(verification.tamperedComponent ?? "unknown"))"
                        )
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(verification.valid ? ZunePalette.allowGreen : ZunePalette.denyRed)

                        Spacer()

                        HStack(spacing: 4) {
                            Button {
                                withAnimation { showRules.toggle() }
                            } label: {
                                Image(systemName: "bell.badge")
                                    .foregroundStyle(showRules ? ZunePalette.orange : ZunePalette.inkMuted)
                                    .padding(8)
                            }
                            .accessibilityLabel("Notification rules")

                            Button(action: onRefresh) {
                                Image(systemName: "arrow.clockwise")
                                    .foregroundStyle(ZunePalette.inkMuted)
                                    .padding(8)
                            }
                            .accessibilityLabel("Sync ledger")

                            if let yaml = rawChainYaml, !yaml.isEmpty {
                                ShareLink(item: yaml, preview: SharePreview("keyturn-audit-log.yaml")) {
                                    Image(systemName: "square.and.arrow.down")
                                        .foregroundStyle(ZunePalette.inkMuted)
                                        .padding(8)
                                }
                                .accessibilityLabel("Export verified log")
                            }
                        }
                    }

                    Text("Segment budget: \(verification.blockCount) / \(MultiKeyReducer.maxSegmentBlocks)\(liveSyncActive ? " · live sync active" : "")")
                        .font(.system(size: 12))
                        .foregroundStyle(liveSyncActive ? ZunePalette.orange : ZunePalette.inkMuted)

                    if let head = verification.headMetaHash {
                        Text("Latest digest: \(head.prefix(16))…")
                            .font(.system(size: 12))
                            .foregroundStyle(ZunePalette.inkMuted)
                    }

                    if let id = identity {
                        Text("Device signing key: \(id.ed25519PublicKeyBase64.prefix(16))…")
                            .font(.system(size: 12))
                            .foregroundStyle(ZunePalette.inkMuted)
                    }

                    if needsNotificationPermission {
                        Button("Enable approval notifications", action: onRequestNotificationPermission)
                            .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.orange, foreground: ZunePalette.orange))
                            .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)

                Rectangle().fill(ZunePalette.hairline).frame(height: 1)

                if showRules {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Local alert rules")
                            .font(.system(size: 14))
                            .foregroundStyle(ZunePalette.orange)

                        ForEach(builtInRuleItems) { rule in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rule.title)
                                        .font(.system(size: 14))
                                        .foregroundStyle(ZunePalette.inkPrimary)
                                    Text(rule.subtitle)
                                        .font(.system(size: 12))
                                        .foregroundStyle(ZunePalette.inkMuted)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { enabledRuleIds.contains(rule.id) },
                                    set: { _ in onToggleRule(rule.id) }
                                ))
                                .labelsHidden()
                                .tint(ZunePalette.magenta)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)

                    Rectangle().fill(ZunePalette.hairline).frame(height: 1)
                }

                ForEach(blocks.reversed()) { block in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("#\(block.index) · \(block.eventType)")
                                .font(.system(size: 16))
                                .foregroundStyle(ZunePalette.inkPrimary)
                            Spacer()
                            Text(block.timestamp.prefix(19).replacingOccurrences(of: "T", with: " "))
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundStyle(ZunePalette.inkMuted)
                        }
                        Text(block.summary)
                            .font(.system(size: 14))
                            .foregroundStyle(ZunePalette.inkPrimary.opacity(0.85))
                        Text("digest \(block.metaHash.prefix(16))")
                            .font(.system(size: 12))
                            .foregroundStyle(ZunePalette.inkMuted)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)

                    Rectangle().fill(ZunePalette.hairline).frame(height: 1)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
    }
}
