import SwiftUI

private struct SettingsRuleEntry: Identifiable {
    let id: String
    let title: String
    let subtitle: String
}

private let settingsRuleEntries: [SettingsRuleEntry] = [
    SettingsRuleEntry(id: "notify-agent-birth", title: "New agent created", subtitle: "Alert when an agent_birth entry joins the audit log"),
    SettingsRuleEntry(id: "notify-acl-widened", title: "Permissions updated", subtitle: "High-priority alert when acl_updated changes access"),
    SettingsRuleEntry(id: "notify-multikey-commit", title: "Timed lock completed", subtitle: "Quiet digest when a multi-key unlock commits"),
]

public struct SettingsScreen: View {
    let identity: DeviceIdentity?
    let accounts: [OtpAccount]
    let ledgers: [PairedLedger]
    let enabledRuleIds: Set<String>
    let needsNotificationPermission: Bool
    let onDeleteAccount: (String) -> Void
    let onDeleteLedger: (String) -> Void
    let onToggleRule: (String) -> Void
    let onRequestNotificationPermission: () -> Void
    let onCopyIdentity: (String) -> Void
    let onClearIgnoredCooldowns: () -> Void
    let onResetAllData: () -> Void

    @State private var showResetConfirm = false

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                sectionHeader("Paired verification codes", subtitle: "\(accounts.sizeLabel)")

                if accounts.isEmpty {
                    Text("No verification codes enrolled.")
                        .font(.system(size: 13))
                        .foregroundStyle(ZunePalette.inkMuted)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                    Rectangle().fill(ZunePalette.hairline).frame(height: 1)
                } else {
                    ForEach(accounts) { account in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.issuer)
                                    .font(.system(size: 16))
                                    .foregroundStyle(ZunePalette.inkPrimary)
                                let kind = account.kind == .keyturnRotating ? "10-digit rotating" : "\(account.digits)-digit TOTP"
                                Text("\(account.label) · \(kind)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(ZunePalette.inkMuted)
                            }
                            Spacer()
                            Button {
                                onDeleteAccount(account.id)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(ZunePalette.denyRed)
                                    .padding(8)
                            }
                            .accessibilityLabel("Delete code \(account.issuer)")
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        Rectangle().fill(ZunePalette.hairline).frame(height: 1)
                    }
                }

                sectionHeader("Paired servers & audit logs", subtitle: "\(ledgers.count) configured")
                    .padding(.top, 8)

                ForEach(ledgers) { ledger in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ledger.label)
                                .font(.system(size: 16))
                                .foregroundStyle(ZunePalette.inkPrimary)
                            let tLabel: String = {
                                switch ledger.transportKind {
                                case .demo: return "Offline demo"
                                case .aicomputerBunker: return "Paired node"
                                case .keyturnWeb: return "Switchboard"
                                }
                            }()
                            let detail = (ledger.directUrl?.isEmpty == false) ? ledger.directUrl! : tLabel
                            Text("\(tLabel) · \(detail)")
                                .font(.system(size: 12))
                                .foregroundStyle(ZunePalette.inkMuted)
                        }
                        Spacer()
                        Button {
                            onDeleteLedger(ledger.id)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(ZunePalette.denyRed)
                                .padding(8)
                        }
                        .accessibilityLabel("Remove server \(ledger.label)")
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    Rectangle().fill(ZunePalette.hairline).frame(height: 1)
                }

                sectionHeader("Notifications & local rules", subtitle: "Evaluated on-device after hash verification")
                    .padding(.top, 8)

                VStack(alignment: .leading, spacing: 8) {
                    if needsNotificationPermission {
                        Button("Enable approval notifications", action: onRequestNotificationPermission)
                            .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.orange, foreground: ZunePalette.orange))
                    }
                    ForEach(settingsRuleEntries) { rule in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.title).font(.system(size: 14)).foregroundStyle(ZunePalette.inkPrimary)
                                Text(rule.subtitle).font(.system(size: 12)).foregroundStyle(ZunePalette.inkMuted)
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
                .padding(.vertical, 6)

                Rectangle().fill(ZunePalette.hairline).frame(height: 1)

                sectionHeader("Device signing identity & storage", subtitle: "Keys never leave device hardware storage")
                    .padding(.top, 8)

                VStack(alignment: .leading, spacing: 10) {
                    if let id = identity {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Signing public key")
                                    .font(.system(size: 13))
                                    .foregroundStyle(ZunePalette.inkMuted)
                                Text("\(id.ed25519PublicKeyLabel.prefix(34))…")
                                    .font(.system(size: 13))
                                    .foregroundStyle(ZunePalette.inkPrimary)
                            }
                            Spacer()
                            Button {
                                onCopyIdentity(id.ed25519PublicKeyLabel)
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .foregroundStyle(ZunePalette.inkMuted)
                                    .padding(8)
                            }
                            .accessibilityLabel("Copy signing key")
                        }
                    }

                    Button("Clear ignored approval cooldowns", action: onClearIgnoredCooldowns)
                        .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.hairline, foreground: ZunePalette.inkPrimary))

                    Button("Reset all paired codes & servers") { showResetConfirm = true }
                        .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.denyRed, foreground: ZunePalette.denyRed))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
        .alert("Reset all local data?", isPresented: $showResetConfirm) {
            Button("Reset", role: .destructive, action: onResetAllData)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all enrolled verification codes, paired servers, and cached audit logs on this device.")
        }
    }

    private func sectionHeader(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 14))
                .foregroundStyle(ZunePalette.orange)
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(ZunePalette.inkMuted)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
}

private extension Array {
    var sizeLabel: String { "\(count) enrolled" }
}
