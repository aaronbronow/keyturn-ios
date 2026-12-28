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

public enum ActivityFilter: String, CaseIterable {
    case all = "all"
    case repos = "repos"
    case nodes = "nodes"
}

public struct ActivityScreen: View {
    let identity: DeviceIdentity?
    let ledgers: [PairedLedger]
    let hasRealPairedNode: Bool
    let selectedLedgerId: String?
    let blocks: [YamlChainBlock]
    let verification: YamlChainVerification
    let enabledRuleIds: Set<String>
    let liveSyncActive: Bool
    let needsNotificationPermission: Bool
    let rawChainYaml: String?
    let watchedRepos: [WatchedRepo]
    let refreshingRepoSlugs: Set<String>
    let onSelectLedger: (String) -> Void
    let onRefresh: () -> Void
    let onToggleRule: (String) -> Void
    let onRequestNotificationPermission: () -> Void
    let onOpenWatchRepo: () -> Void
    let onUnwatchRepo: (String) -> Void
    let onMarkRepoRead: (String) -> Void
    let onTestPolicyGate: (WatchedRepo) -> Void

    @State private var filter: ActivityFilter = .all
    @State private var showRules = false
    @State private var detailRepoSlug: String?

    private var showReposSection: Bool {
        filter == .all || filter == .repos
    }

    private var showNodesSection: Bool {
        filter == .nodes || (filter == .all && hasRealPairedNode)
    }

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                filterBar
                Rectangle().fill(ZunePalette.hairline).frame(height: 1)

                if showReposSection {
                    reposSection
                }

                if showNodesSection {
                    nodesSection
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 96)
        }
        .refreshable {
            onRefresh()
        }
        .sheet(isPresented: Binding(
            get: { detailRepoSlug != nil },
            set: { if !$0 { detailRepoSlug = nil } }
        )) {
            if let slug = detailRepoSlug,
               let repo = watchedRepos.first(where: { $0.slug == slug }) {
                SbomDiffDetailSheet(
                    repo: repo,
                    onTestPolicyGate: { onTestPolicyGate(repo) },
                    onUnwatch: { onUnwatchRepo(repo.slug) },
                    onDismiss: { detailRepoSlug = nil }
                )
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: 18) {
            ForEach(ActivityFilter.allCases, id: \.self) { item in
                let selected = filter == item
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        filter = item
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.rawValue)
                            .font(.system(size: 16, weight: selected ? .regular : .light))
                            .foregroundStyle(selected ? ZunePalette.inkPrimary : ZunePalette.inkMuted)
                        if selected {
                            Rectangle()
                                .fill(ZunePalette.magenta)
                                .frame(width: 28, height: 2)
                        } else {
                            Color.clear.frame(width: 28, height: 2)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("activity_filter_\(item.rawValue)")
            }

            Spacer()

            HStack(spacing: 2) {
                Button(action: onOpenWatchRepo) {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(ZunePalette.inkPrimary)
                        .padding(8)
                }
                .accessibilityIdentifier("activity_add_repo")
                .accessibilityLabel("Watch repository")

                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .foregroundStyle(ZunePalette.inkMuted)
                        .padding(8)
                }
                .accessibilityLabel("Refresh activity")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var reposSection: some View {
        if watchedRepos.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("No watched repositories")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(ZunePalette.inkPrimary)
                Text("Follow public GitHub repos that publish release SBOMs to track semver dependency changes.")
                    .font(.system(size: 13))
                    .foregroundStyle(ZunePalette.inkMuted)
                Button("Watch a repository", action: onOpenWatchRepo)
                    .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.magenta, foreground: ZunePalette.inkPrimary))
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            Rectangle().fill(ZunePalette.hairline).frame(height: 1)
        } else {
            ForEach(sortedWatchedRepos) { repo in
                repoSlab(repo)
                Rectangle().fill(ZunePalette.hairline).frame(height: 1)
            }
        }
    }

    private var sortedWatchedRepos: [WatchedRepo] {
        watchedRepos.sorted { lhs, rhs in
            let lDate = lhs.latestSnapshot?.latestPublishedAt ?? ""
            let rDate = rhs.latestSnapshot?.latestPublishedAt ?? ""
            if lDate != rDate {
                return lDate > rDate
            }
            return lhs.addedAtEpochSec > rhs.addedAtEpochSec
        }
    }

    private func repoSlab(_ repo: WatchedRepo) -> some View {
        let accent: Color = {
            guard let counts = repo.latestSnapshot?.counts else { return ZunePalette.hairline }
            if counts.downgrade > 0 || counts.major > 0 { return ZunePalette.magenta }
            if counts.removed > 0 || counts.added > 0 || counts.minor > 0 { return ZunePalette.orange }
            return ZunePalette.allowGreen
        }()
        let isRefreshing = refreshingRepoSlugs.contains(repo.slug)

        return Button {
            onMarkRepoRead(repo.slug)
            detailRepoSlug = repo.slug
        } label: {
            HStack(spacing: 14) {
                Rectangle()
                    .fill(accent)
                    .frame(width: 3)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if repo.hasUnreadRelease {
                            Rectangle()
                                .fill(ZunePalette.magenta)
                                .frame(width: 6, height: 6)
                        }
                        Text(repo.slug)
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(ZunePalette.inkPrimary)
                            .lineLimit(1)
                        Spacer()
                        if isRefreshing {
                            ProgressView()
                                .scaleEffect(0.75)
                                .tint(ZunePalette.magenta)
                        } else if let snapshot = repo.latestSnapshot {
                            Text(snapshot.sbomFormat)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(ZunePalette.inkMuted)
                        }
                    }

                    if let snapshot = repo.latestSnapshot {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(snapshot.prevTag) → \(snapshot.latestTag)")
                                .font(.system(size: 14, weight: .light))
                                .foregroundStyle(ZunePalette.orange)
                                .lineLimit(1)
                            Spacer()
                            if let dateLabel = formattedReleaseDate(snapshot.latestPublishedAt) {
                                Text(dateLabel)
                                    .font(.system(size: 12))
                                    .monospacedDigit()
                                    .foregroundStyle(ZunePalette.inkMuted)
                            }
                        }
                    } else if let err = repo.lastError {
                        Text(err)
                            .font(.system(size: 13))
                            .foregroundStyle(ZunePalette.denyRed)
                    } else {
                        Text("Checking recent release SBOMs…")
                            .font(.system(size: 13))
                            .foregroundStyle(ZunePalette.inkMuted)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("repo_card_\(repo.slug)")
    }

    private func formattedReleaseDate(_ iso: String) -> String? {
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

    @ViewBuilder
    private var nodesSection: some View {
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
}
