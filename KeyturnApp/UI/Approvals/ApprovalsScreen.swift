import SwiftUI

public struct ApprovalsScreen: View {
    let approvals: [PendingApproval]
    let multiKeyEvents: [MultiKeyEventState]
    let currentChainTipIndex: Int
    let nowEpochSec: Int64
    let onAllow: (PendingApproval) -> Void
    let onDeny: (PendingApproval) -> Void
    let onIgnore: (PendingApproval) -> Void
    let onBan: (PendingApproval) -> Void
    let onMultiKeyTurn: (MultiKeyEventState, String) -> Void
    let onSimulateRequest: (ApprovalKind) -> Void
    let onSimulateMultiKey: () -> Void
    var needsNotificationPermission: Bool = false
    var onRequestNotificationPermission: () -> Void = {}

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if needsNotificationPermission {
                    VStack(alignment: .leading, spacing: 0) {
                        Button("Enable approval notifications", action: onRequestNotificationPermission)
                            .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.orange, foreground: ZunePalette.orange))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    Rectangle().fill(ZunePalette.hairline).frame(height: 1)
                }

                if approvals.isEmpty && multiKeyEvents.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("No pending approvals")
                            .font(.system(size: 22, weight: .light))
                            .foregroundStyle(ZunePalette.inkPrimary)
                        Text("Public repos in Activity are watched passively. When a paired server, policy gate, or timed lock requests sign-off, it will appear here with a live countdown.")
                            .font(.system(size: 14, weight: .light))
                            .foregroundStyle(ZunePalette.inkMuted)

                        HStack(spacing: 10) {
                            Button("Test 2FA Prompt") {
                                onSimulateRequest(.twoFactor)
                            }
                            .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.hairline, foreground: ZunePalette.inkPrimary))

                            Button("Test Audit Alert") {
                                onSimulateRequest(.blockAlert)
                            }
                            .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.hairline, foreground: ZunePalette.inkPrimary))
                        }
                        .padding(.top, 4)

                        Button("Test 2-of-2 Unlock", action: onSimulateMultiKey)
                            .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.orange, foreground: ZunePalette.orange))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 24)

                    Rectangle().fill(ZunePalette.hairline).frame(height: 1)
                } else {
                    ForEach(multiKeyEvents) { event in
                        let remSec: Int64? = event.expiresAtMs > 0
                            ? max(0, (event.expiresAtMs / 1000) - nowEpochSec)
                            : nil
                        let firstIdx = event.validTurns.map(\.blockIndex).min()
                        let span = (firstIdx != nil && currentChainTipIndex >= firstIdx!)
                            ? currentChainTipIndex - firstIdx!
                            : 0
                        MultiKeyEventSlab(
                            event: event,
                            remainingSec: remSec,
                            currentBlockSpan: span,
                            onTurnChoice: { onMultiKeyTurn(event, $0) }
                        )
                        Rectangle().fill(ZunePalette.hairline).frame(height: 1)
                    }

                    ForEach(approvals) { item in
                        ApprovalSlab(
                            approval: item,
                            remainingSec: item.remainingSeconds(nowEpochSec),
                            onAllow: { onAllow(item) },
                            onDeny: { onDeny(item) },
                            onIgnore: { onIgnore(item) },
                            onBan: { onBan(item) }
                        )
                        Rectangle().fill(ZunePalette.hairline).frame(height: 1)
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
    }
}

private struct MultiKeyEventSlab: View {
    let event: MultiKeyEventState
    let remainingSec: Int64?
    let currentBlockSpan: Int
    let onTurnChoice: (String) -> Void

    var body: some View {
        let label: String = {
            switch event.intent {
            case "unlock": return "Timed Lock"
            case "distance_lock": return "Distance-Gated Lock"
            case "vote": return "Multi-Key Vote"
            default: return "Multi-Key Approval"
            }
        }()
        let dtlExceeded = !event.validTurns.isEmpty &&
            event.distanceToLiveBlocks > 0 &&
            currentBlockSpan >= event.distanceToLiveBlocks
        let blocksLeft = max(0, event.distanceToLiveBlocks - currentBlockSpan)
        let accent = dtlExceeded ? ZunePalette.denyRed : ZunePalette.orange
        let choices = event.choices.isEmpty ? [event.intent] : event.choices

        HStack(spacing: 14) {
            Rectangle().fill(accent).frame(width: 3)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(
                        dtlExceeded
                            ? "Block-Distance Exceeded · \(currentBlockSpan) / \(event.distanceToLiveBlocks) blocks"
                            : "\(label) · \(event.validTurns.count) of \(event.quorumRequired) keys"
                    )
                    .font(.system(size: 13))
                    .foregroundStyle(accent)

                    Spacer()

                    Text(remainingSec.map { "\($0)s left" } ?? "\(blocksLeft) blocks left")
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .foregroundStyle(((remainingSec ?? 99) <= 15 || dtlExceeded) ? ZunePalette.denyRed : ZunePalette.inkMuted)
                }

                Text(event.message.isEmpty ? event.topic : event.message)
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(ZunePalette.inkPrimary)

                Text(
                    dtlExceeded
                        ? "Too many blocks arrived after Key #1 — quorum cannot commit (fail-closed)."
                        : (remainingSec == nil
                            ? "No time limit · valid for \(blocksLeft) more blocks · \(event.eventId)"
                            : "\(event.topic) · span \(currentBlockSpan) / \(event.distanceToLiveBlocks) blocks · \(event.eventId)")
                )
                .font(.system(size: 12))
                .foregroundStyle(dtlExceeded ? ZunePalette.denyRed : ZunePalette.inkMuted)

                HStack(spacing: 10) {
                    ForEach(choices, id: \.self) { choice in
                        let isReject = choice.caseInsensitiveCompare("reject") == .orderedSame ||
                            choice.caseInsensitiveCompare("deny") == .orderedSame
                        let btnLabel: String = {
                            if (event.intent == "unlock" || event.intent == "distance_lock") &&
                                (choice == "unlock" || choice == "distance_lock") {
                                return "Turn Key"
                            }
                            if event.intent == "vote" { return "Vote: \(choice)" }
                            return choice.prefix(1).uppercased() + choice.dropFirst()
                        }()

                        if isReject {
                            Button(btnLabel) { onTurnChoice(choice) }
                                .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.denyRed, foreground: ZunePalette.denyRed))
                                .frame(maxWidth: .infinity)
                        } else {
                            Button(dtlExceeded ? "Blocked (DTL Exceeded)" : btnLabel) {
                                onTurnChoice(choice)
                            }
                            .disabled(dtlExceeded)
                            .buttonStyle(ZuneSolidButtonStyle(background: ZunePalette.orange))
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
    }
}

private struct ApprovalSlab: View {
    let approval: PendingApproval
    let remainingSec: Int64
    let onAllow: () -> Void
    let onDeny: () -> Void
    let onIgnore: () -> Void
    let onBan: () -> Void

    var body: some View {
        let barColor = approval.kind == .blockAlert ? ZunePalette.denyRed : ZunePalette.magenta

        HStack(spacing: 14) {
            Rectangle().fill(barColor).frame(width: 3)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(approval.ledgerLabel)
                        .font(.system(size: 13))
                        .foregroundStyle(ZunePalette.orange)
                    Spacer()
                    Text("\(remainingSec)s left")
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .foregroundStyle(remainingSec <= 20 ? ZunePalette.denyRed : ZunePalette.inkMuted)
                }

                Text(approval.title)
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(ZunePalette.inkPrimary)

                Text(approval.detail)
                    .font(.system(size: 14))
                    .foregroundStyle(ZunePalette.inkPrimary.opacity(0.85))

                Text("\(approval.policyScope) · \(approval.requestId)")
                    .font(.system(size: 12))
                    .foregroundStyle(ZunePalette.inkMuted)

                HStack(spacing: 8) {
                    Button("Deny", action: onDeny)
                        .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.denyRed, foreground: ZunePalette.denyRed))
                    Button("Ignore", action: onIgnore)
                        .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.hairline, foreground: ZunePalette.inkMuted))
                    Button("Allow", action: onAllow)
                        .buttonStyle(ZuneSolidButtonStyle(background: ZunePalette.allowGreen))
                }

                if approval.kind == .blockAlert {
                    Button("Ban Container", action: onBan)
                        .buttonStyle(ZuneSolidButtonStyle(background: ZunePalette.denyRed))
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
    }
}

public struct ZuneOutlineButtonStyle: ButtonStyle {
    let borderColor: Color
    let foreground: Color

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(configuration.isPressed ? borderColor.opacity(0.14) : Color.clear)
            .overlay(Rectangle().stroke(borderColor, lineWidth: 1))
    }
}

public struct ZuneSolidButtonStyle: ButtonStyle {
    let background: Color

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(background.opacity(configuration.isPressed ? 0.78 : 1.0))
    }
}
