import SwiftUI

public struct SbomDiffDetailSheet: View {
    let repo: WatchedRepo
    let onTestPolicyGate: () -> Void
    let onUnwatch: () -> Void
    let onDismiss: () -> Void

    @State private var selectedBucket: SbomDiffBucket?
    @State private var isForward = true

    private let tileColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    public var body: some View {
        NavigationStack {
            ZunePrismBackground(scrollProgress: selectedBucket == nil ? 2 : 3) {
                VStack(alignment: .leading, spacing: 0) {
                    headerSection
                    Rectangle().fill(ZunePalette.hairline).frame(height: 1)

                    Group {
                        if let snapshot = repo.latestSnapshot {
                            if snapshot.counts.totalChanges == 0 {
                                zeroChangesView(snapshot: snapshot)
                            } else if let bucket = selectedBucket {
                                condensedLogView(snapshot: snapshot, bucket: bucket)
                            } else {
                                metroTileGridView(snapshot: snapshot)
                            }
                        } else if let err = repo.lastError {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 16) {
                                    Text(err)
                                        .font(.system(size: 14))
                                        .foregroundStyle(ZunePalette.denyRed)
                                    unwatchButton
                                }
                                .padding(20)
                            }
                        } else {
                            HStack(spacing: 10) {
                                ProgressView().tint(ZunePalette.magenta)
                                Text("Fetching latest release SBOMs…")
                                    .font(.system(size: 14))
                                    .foregroundStyle(ZunePalette.inkMuted)
                            }
                            .padding(20)
                            Spacer()
                        }
                    }
                    .transition(
                        .asymmetric(
                            insertion: .move(edge: isForward ? .trailing : .leading).combined(with: .opacity),
                            removal: .move(edge: isForward ? .leading : .trailing).combined(with: .opacity)
                        )
                    )
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", action: onDismiss)
                        .foregroundStyle(ZunePalette.inkPrimary)
                }
            }
            .toolbarBackground(ZunePalette.surface, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(repo.slug)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(ZunePalette.inkPrimary)

            if let snapshot = repo.latestSnapshot {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(snapshot.prevTag) → \(snapshot.latestTag)")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(ZunePalette.orange)
                    Spacer()
                    if let dateText = formattedDate(snapshot.latestPublishedAt) {
                        Text(dateText)
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(ZunePalette.inkMuted)
                    }
                }

                Text("\(snapshot.sbomFormat) · \(snapshot.assetName)")
                    .font(.system(size: 12))
                    .foregroundStyle(ZunePalette.inkMuted)
                    .lineLimit(1)

                if let releaseURL = githubReleaseURL(slug: repo.slug, tag: snapshot.latestTag) {
                    Link(destination: releaseURL) {
                        HStack(spacing: 5) {
                            Text("View release & SBOM on GitHub")
                                .font(.system(size: 12, weight: .medium))
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 11))
                        }
                        .foregroundStyle(ZunePalette.cobalt)
                    }
                    .accessibilityIdentifier("diff_view_sbom_link")
                }

                SbomCountsStrip(counts: snapshot.counts)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func zeroChangesView(snapshot: SbomRepoDiffSnapshot) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("No dependency changes")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(ZunePalette.allowGreen)
                Text("Both \(snapshot.prevTag) and \(snapshot.latestTag) resolved identical SBOM component versions.")
                    .font(.system(size: 13))
                    .foregroundStyle(ZunePalette.inkMuted)
                testPolicyGateButton
                    .padding(.top, 8)
                unwatchButton
            }
            .padding(20)
        }
    }

    private func metroTileGridView(snapshot: SbomRepoDiffSnapshot) -> some View {
        let activeBuckets: [(SbomDiffBucket, Int)] = [
            (.downgrade, snapshot.counts.downgrade),
            (.major, snapshot.counts.major),
            (.removed, snapshot.counts.removed),
            (.added, snapshot.counts.added),
            (.minor, snapshot.counts.minor),
            (.patch, snapshot.counts.patch),
            (.other, snapshot.counts.other),
        ].filter { $0.1 > 0 }

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LazyVGrid(columns: tileColumns, spacing: 10) {
                    ForEach(activeBuckets, id: \.0) { bucket, count in
                        let tileColor = SbomBucketStyle.color(for: bucket)
                        Button {
                            isForward = true
                            withAnimation(.easeInOut(duration: 0.22)) {
                                selectedBucket = bucket
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                HStack {
                                    Text("\(count)")
                                        .font(.system(size: 38, weight: .ultraLight))
                                        .monospacedDigit()
                                        .foregroundStyle(Color.white)
                                    Spacer()
                                    Image(systemName: SbomBucketStyle.symbol(for: bucket))
                                        .font(.system(size: 16, weight: .regular))
                                        .foregroundStyle(Color.white.opacity(0.75))
                                }
                                Spacer()
                                Text(bucket.displayTitle.lowercased())
                                    .font(.system(size: 15, weight: .regular))
                                    .foregroundStyle(Color.white.opacity(0.95))
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
                            .background(tileColor)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("diff_tile_\(bucket.rawValue)")
                    }
                }

                testPolicyGateButton
                    .padding(.top, 6)
                unwatchButton
            }
            .padding(20)
        }
    }

    private func condensedLogView(snapshot: SbomRepoDiffSnapshot, bucket: SbomDiffBucket) -> some View {
        let items = snapshot.items.filter { $0.bucket == bucket }
        let totalInBucket = countFor(bucket, in: snapshot.counts)
        let accent = SbomBucketStyle.color(for: bucket)

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                isForward = false
                withAnimation(.easeInOut(duration: 0.22)) {
                    selectedBucket = nil
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.left")
                        .font(.system(size: 15))
                        .foregroundStyle(ZunePalette.inkPrimary)
                    Rectangle()
                        .fill(accent)
                        .frame(width: 8, height: 8)
                    Text("\(bucket.displayTitle.lowercased()) · \(totalInBucket)")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(ZunePalette.inkPrimary)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("diff_log_back")

            Rectangle().fill(ZunePalette.hairline).frame(height: 1)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(logPrefix(bucket))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(accent)
                                .frame(width: 10, alignment: .center)

                            Text(item.name)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(ZunePalette.inkPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Spacer(minLength: 6)

                            Text(compactVersion(item))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(ZunePalette.inkMuted)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 5)
                        .background(idx.isMultiple(of: 2) ? ZunePalette.black.opacity(0.45) : Color.clear)
                    }

                    if totalInBucket > items.count {
                        Text("… \(totalInBucket - items.count) more omitted (capped at \(SbomSemverDiffEngine.maxStoredItems) total items)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(ZunePalette.inkMuted)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                    }
                }
                .padding(.bottom, 24)
            }
        }
    }

    private var testPolicyGateButton: some View {
        Button("Test policy gate for this release") {
            onDismiss()
            onTestPolicyGate()
        }
        .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.orange, foreground: ZunePalette.orange))
        .accessibilityIdentifier("diff_test_policy_gate")
    }

    private var unwatchButton: some View {
        Button("Unwatch repository") {
            onUnwatch()
            onDismiss()
        }
        .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.denyRed, foreground: ZunePalette.denyRed))
    }

    private func countFor(_ bucket: SbomDiffBucket, in counts: SbomDiffCounts) -> Int {
        switch bucket {
        case .downgrade: return counts.downgrade
        case .major: return counts.major
        case .removed: return counts.removed
        case .added: return counts.added
        case .minor: return counts.minor
        case .patch: return counts.patch
        case .other: return counts.other
        }
    }

    private func logPrefix(_ bucket: SbomDiffBucket) -> String {
        switch bucket {
        case .added: return "+"
        case .removed: return "-"
        case .downgrade: return "↓"
        case .major: return "!"
        case .minor: return "↑"
        case .patch: return "·"
        case .other: return "~"
        }
    }

    private func compactVersion(_ item: SbomDiffItem) -> String {
        switch item.bucket {
        case .added:
            return item.newVersion ?? ""
        case .removed:
            return item.oldVersion ?? ""
        default:
            return "\(item.oldVersion ?? "") → \(item.newVersion ?? "")"
        }
    }

    private func githubReleaseURL(slug: String, tag: String) -> URL? {
        let encodedTag = tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? tag
        return URL(string: "https://github.com/\(slug)/releases/tag/\(encodedTag)")
    }

    private func formattedDate(_ iso: String) -> String? {
        let trimmed = iso.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = parser.date(from: trimmed) ?? ISO8601DateFormatter().date(from: trimmed)
        if let date {
            let fmt = DateFormatter()
            fmt.dateFormat = "MMM d, yyyy"
            return fmt.string(from: date)
        }
        return String(trimmed.prefix(10))
    }
}

public enum SbomBucketStyle {
    public static func color(for bucket: SbomDiffBucket) -> Color {
        switch bucket {
        case .downgrade: return ZunePalette.denyRed
        case .major: return ZunePalette.magenta
        case .removed: return Color(red: 0.72, green: 0.16, blue: 0.24)
        case .added: return ZunePalette.cobalt
        case .minor: return ZunePalette.orange
        case .patch: return ZunePalette.allowGreen
        case .other: return Color(red: 0.26, green: 0.27, blue: 0.30)
        }
    }

    public static func symbol(for bucket: SbomDiffBucket) -> String {
        switch bucket {
        case .downgrade: return "arrow.down.right"
        case .major: return "exclamationmark.triangle"
        case .removed: return "minus"
        case .added: return "plus"
        case .minor: return "arrow.up.right"
        case .patch: return "wrench"
        case .other: return "ellipsis"
        }
    }
}

public struct SbomCountsStrip: View {
    let counts: SbomDiffCounts

    public var body: some View {
        if counts.totalChanges == 0 {
            Text("No dependency changes")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ZunePalette.allowGreen)
        } else {
            let entries: [(SbomDiffBucket, Int)] = [
                (.downgrade, counts.downgrade),
                (.major, counts.major),
                (.removed, counts.removed),
                (.added, counts.added),
                (.minor, counts.minor),
                (.patch, counts.patch),
                (.other, counts.other),
            ].filter { $0.1 > 0 }

            HStack(spacing: 12) {
                ForEach(entries, id: \.0) { bucket, value in
                    let color = SbomBucketStyle.color(for: bucket)
                    HStack(spacing: 4) {
                        Image(systemName: SbomBucketStyle.symbol(for: bucket))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(color)
                        Text("\(value)")
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(ZunePalette.inkPrimary)
                    }
                    .accessibilityLabel("\(value) \(bucket.displayTitle)")
                }
            }
        }
    }
}
