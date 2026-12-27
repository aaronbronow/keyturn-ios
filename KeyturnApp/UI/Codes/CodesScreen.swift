import SwiftUI

public struct CodesScreen: View {
    let accounts: [OtpAccount]
    let nowEpochSec: Int64
    let onCopyCode: (String) -> Void
    let onDeleteAccount: (String) -> Void

    public var body: some View {
        if accounts.isEmpty {
            VStack {
                Spacer()
                Text("No verification codes yet. Tap the scan button to add an account or policy gate.")
                    .font(.system(size: 16, weight: .light))
                    .foregroundStyle(ZunePalette.inkMuted)
                    .multilineTextAlignment(.leading)
                    .padding(24)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(accounts) { account in
                        OtpTunerSlab(
                            account: account,
                            nowEpochSec: nowEpochSec,
                            onCopyCode: onCopyCode,
                            onDelete: { onDeleteAccount(account.id) }
                        )
                        Rectangle()
                            .fill(ZunePalette.hairline)
                            .frame(height: 1)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 96)
            }
        }
    }
}

private struct OtpTunerSlab: View {
    let account: OtpAccount
    let nowEpochSec: Int64
    let onCopyCode: (String) -> Void
    let onDelete: () -> Void

    var body: some View {
        let remaining = TotpEngine.remainingSeconds(epochSeconds: nowEpochSec, periodSeconds: account.periodSeconds)
        let progress = min(1.0, max(0.0, CGFloat(remaining) / CGFloat(max(1, account.periodSeconds))))
        let pair = codePair()

        HStack(spacing: 14) {
            Rectangle()
                .fill(ZunePalette.gradient)
                .frame(width: 3)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.issuer)
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(ZunePalette.inkPrimary)
                        Text(account.label)
                            .font(.system(size: 13, weight: .light))
                            .foregroundStyle(ZunePalette.inkMuted)
                    }
                    Spacer()
                    Button {
                        if !pair.raw.isEmpty { onCopyCode(pair.raw) }
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 16))
                            .foregroundStyle(ZunePalette.inkMuted)
                            .padding(8)
                    }
                    .accessibilityLabel("Copy code")

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 16))
                            .foregroundStyle(ZunePalette.inkMuted)
                            .padding(8)
                    }
                    .accessibilityLabel("Remove \(account.issuer)")
                }

                Text(pair.display)
                    .font(.system(size: pair.display.count > 8 ? 34 : 44, weight: .light))
                    .monospacedDigit()
                    .tracking(1.5)
                    .foregroundStyle(ZunePalette.inkPrimary)
                    .padding(.top, 2)

                HStack(spacing: 12) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle()
                                .fill(ZunePalette.hairline)
                                .frame(height: 1.5)
                            Rectangle()
                                .fill(ZunePalette.inkMuted.opacity(0.55))
                                .frame(width: geo.size.width * progress, height: 1.5)
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .frame(height: 10)

                    Text("\(remaining)s")
                        .font(.system(size: 12, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(ZunePalette.inkMuted)
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 20)
        .contentShape(Rectangle())
        .onTapGesture {
            if !pair.raw.isEmpty { onCopyCode(pair.raw) }
        }
    }

    private func codePair() -> (display: String, raw: String) {
        if account.kind == .keyturnRotating,
           let startStep = account.startStep,
           let schedule = account.prefixSchedule, !schedule.isEmpty {
            let step = TotpEngine.timeStep(epochSeconds: nowEpochSec, periodSeconds: account.periodSeconds)
            let idx = Int(step - startStep)
            if schedule.indices.contains(idx) {
                let totp6 = TotpEngine.totpCodeFromBase32(
                    base32Secret: account.secretBase32,
                    epochSeconds: nowEpochSec,
                    periodSeconds: account.periodSeconds,
                    digits: 6,
                    algorithm: account.algorithm
                )
                let phone = TotpEngine.formatPhone10(prefix4: schedule[idx], totp6: totp6)
                return (phone.pretty, phone.raw10)
            }
            return ("Expired", "")
        }

        if account.kind == .keyturnRotating,
           let epochKey = account.epochKey, !epochKey.isEmpty,
           let slot = account.slot {
            let phone = TotpEngine.keyturnCode(
                base32Secret: account.secretBase32,
                epochKey: epochKey,
                slot: slot,
                epochSeconds: nowEpochSec,
                periodSeconds: account.periodSeconds
            )
            return (phone.pretty, phone.raw10)
        }

        let raw = TotpEngine.totpCodeFromBase32(
            base32Secret: account.secretBase32,
            epochSeconds: nowEpochSec,
            periodSeconds: account.periodSeconds,
            digits: account.digits,
            algorithm: account.algorithm
        )
        if raw.count == 6 {
            let idx = raw.index(raw.startIndex, offsetBy: 3)
            return ("\(raw[..<idx]) \(raw[idx...])", raw)
        }
        return (raw, raw)
    }
}
