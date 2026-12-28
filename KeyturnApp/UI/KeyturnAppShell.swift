import SwiftUI

private struct PageScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct PagerScrollOffsetModifier: ViewModifier {
    let pageWidth: CGFloat
    let onProgress: (CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geo in
                let width = max(1, geo.containerSize.width)
                return (geo.contentOffset.x - geo.contentInsets.leading) / width
            } action: { _, newValue in
                onProgress(newValue)
            }
        } else {
            content.onPreferenceChange(PageScrollOffsetKey.self) { progress in
                onProgress(progress)
            }
        }
    }
}

public struct KeyturnAppShell: View {
    @Bindable var viewModel: KeyturnViewModel
    @State private var showAddSheet = false
    @State private var showWatchRepoSheet = false
    @State private var dragScrollProgress: CGFloat = 0
    @State private var activeTabBinding: Int? = 0

    public init(viewModel: KeyturnViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ZunePrismBackground(scrollProgress: dragScrollProgress) {
            ZStack(alignment: .bottomTrailing) {
                VStack(spacing: 0) {
                    ZuneHeaderAndPivotStrip(
                        selectedTab: viewModel.selectedTab,
                        pendingCount: viewModel.pendingApprovals.count + viewModel.multiKeyEvents.count,
                        onSelectTab: { tab in
                            dragScrollProgress = CGFloat(tab)
                            withAnimation(.easeInOut(duration: 0.24)) {
                                viewModel.selectedTab = tab
                                activeTabBinding = tab
                            }
                        }
                    )

                    GeometryReader { geo in
                        let pageWidth = max(1, geo.size.width)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 0) {
                                CodesScreen(
                                    accounts: viewModel.accounts,
                                    nowEpochSec: viewModel.nowEpochSec,
                                    onCopyCode: { code in
                                        UIPasteboard.general.string = code
                                        viewModel.statusBanner = "Code copied"
                                    },
                                    onDeleteAccount: viewModel.deleteAccount
                                )
                                .frame(width: pageWidth)
                                .id(0)

                                ApprovalsScreen(
                                    approvals: viewModel.pendingApprovals,
                                    multiKeyEvents: viewModel.multiKeyEvents,
                                    currentChainTipIndex: viewModel.chainBlocks.last?.index ?? 0,
                                    nowEpochSec: viewModel.nowEpochSec,
                                    onAllow: { approval in
                                        BiometricGate.authenticate(
                                            reason: "Verify your identity to sign and record this decision."
                                        ) {
                                            viewModel.submitDecision(approval, decision: .allow)
                                        }
                                    },
                                    onDeny: { viewModel.submitDecision($0, decision: .deny) },
                                    onIgnore: viewModel.ignoreApproval,
                                    onBan: { approval in
                                        BiometricGate.authenticate(
                                            reason: "Verify your identity to ban this container and record it in the audit log."
                                        ) {
                                            viewModel.submitDecision(approval, decision: .banContainer)
                                        }
                                    },
                                    onMultiKeyTurn: { event, choice in
                                        let isFastReject = choice.caseInsensitiveCompare("reject") == .orderedSame ||
                                            choice.caseInsensitiveCompare("deny") == .orderedSame
                                        if isFastReject {
                                            viewModel.submitMultiKeyTurn(event, choice: choice)
                                        } else {
                                            BiometricGate.authenticate(
                                                reason: "Verify your identity to sign and submit this multi-key turn."
                                            ) {
                                                viewModel.submitMultiKeyTurn(event, choice: choice)
                                            }
                                        }
                                    },
                                    onSimulateRequest: { viewModel.triggerSimulatedApproval(kind: $0) },
                                    onSimulateMultiKey: viewModel.triggerSimulatedMultiKeyUnlock,
                                    needsNotificationPermission: viewModel.needsNotificationPermission,
                                    onRequestNotificationPermission: viewModel.requestNotificationPermission
                                )
                                .frame(width: pageWidth)
                                .id(1)

                                ActivityScreen(
                                    identity: viewModel.identity,
                                    ledgers: viewModel.ledgers,
                                    hasRealPairedNode: viewModel.hasRealPairedNode,
                                    selectedLedgerId: viewModel.selectedLedgerId,
                                    blocks: viewModel.chainBlocks,
                                    verification: viewModel.chainVerification,
                                    enabledRuleIds: viewModel.enabledRuleIds,
                                    liveSyncActive: viewModel.liveSyncActive,
                                    needsNotificationPermission: viewModel.needsNotificationPermission,
                                    rawChainYaml: viewModel.rawChainForSelectedLedger(),
                                    watchedRepos: viewModel.watchedRepos,
                                    refreshingRepoSlugs: viewModel.refreshingRepoSlugs,
                                    onSelectLedger: viewModel.selectLedger,
                                    onRefresh: {
                                        viewModel.refreshSelectedLedger()
                                        Task { await viewModel.refreshWatchedRepos(force: true) }
                                    },
                                    onToggleRule: viewModel.toggleNotificationRule,
                                    onRequestNotificationPermission: viewModel.requestNotificationPermission,
                                    onOpenWatchRepo: { showWatchRepoSheet = true },
                                    onUnwatchRepo: viewModel.unwatchRepo,
                                    onMarkRepoRead: viewModel.markRepoRead,
                                    onTestPolicyGate: viewModel.triggerSimulatedPolicyGate
                                )
                                .frame(width: pageWidth)
                                .id(2)

                                SettingsScreen(
                                    identity: viewModel.identity,
                                    accounts: viewModel.accounts,
                                    ledgers: viewModel.ledgers,
                                    watchedRepos: viewModel.watchedRepos,
                                    repoNotificationMode: viewModel.repoNotificationMode,
                                    enabledRuleIds: viewModel.enabledRuleIds,
                                    needsNotificationPermission: viewModel.needsNotificationPermission,
                                    onDeleteAccount: viewModel.deleteAccount,
                                    onDeleteLedger: viewModel.deleteLedger,
                                    onUnwatchRepo: viewModel.unwatchRepo,
                                    onOpenWatchRepo: { showWatchRepoSheet = true },
                                    onSetRepoNotificationMode: viewModel.setRepoNotificationMode,
                                    onToggleRule: viewModel.toggleNotificationRule,
                                    onRequestNotificationPermission: viewModel.requestNotificationPermission,
                                    onCopyIdentity: { text in
                                        UIPasteboard.general.string = text
                                        viewModel.statusBanner = "Copied signing key"
                                    },
                                    onClearIgnoredCooldowns: viewModel.clearIgnoredCooldowns,
                                    onResetAllData: viewModel.resetAllData
                                )
                                .frame(width: pageWidth)
                                .id(3)
                            }
                            .scrollTargetLayout()
                            .background(
                                GeometryReader { inner in
                                    Color.clear.preference(
                                        key: PageScrollOffsetKey.self,
                                        value: -inner.frame(in: .named("pager")).minX / pageWidth
                                    )
                                }
                            )
                        }
                        .coordinateSpace(name: "pager")
                        .scrollTargetBehavior(.paging)
                        .scrollPosition(id: $activeTabBinding)
                        .modifier(PagerScrollOffsetModifier(pageWidth: pageWidth) { dragScrollProgress = $0 })
                        .onChange(of: activeTabBinding) { _, newValue in
                            if let newValue, newValue != viewModel.selectedTab {
                                viewModel.selectedTab = newValue
                            }
                        }
                        .onChange(of: viewModel.selectedTab) { _, newValue in
                            dragScrollProgress = CGFloat(newValue)
                            if activeTabBinding != newValue {
                                withAnimation(.easeInOut(duration: 0.24)) {
                                    activeTabBinding = newValue
                                }
                            }
                        }
                    }
                }

                // Bottom-left toast banner
                if let banner = viewModel.statusBanner {
                    Text(banner)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(ZunePalette.inkPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(ZunePalette.surface)
                        .overlay(Rectangle().stroke(ZunePalette.hairline, lineWidth: 1))
                        .padding(.leading, 20)
                        .padding(.trailing, 88)
                        .padding(.bottom, 22)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                        .task(id: banner) {
                            try? await Task.sleep(for: .seconds(3))
                            if viewModel.statusBanner == banner {
                                withAnimation { viewModel.clearBanner() }
                            }
                        }
                }

                // Sharp-cornered Zune Magenta QR Scan FAB
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(Color.white)
                        .frame(width: 56, height: 56)
                        .background(ZunePalette.magenta)
                }
                .accessibilityIdentifier("scan_qr_fab")
                .accessibilityLabel("Scan QR code")
                .padding(.trailing, 20)
                .padding(.bottom, 18)
            }

            if showAddSheet {
                AddAccountSheet(
                    onDismiss: { showAddSheet = false },
                    onSubmitPayload: { payload in
                        viewModel.ingestQrPayload(payload)
                        showAddSheet = false
                    },
                    onSubmitManual: { issuer, label, secret in
                        viewModel.addManualAccount(issuer: issuer, label: label, secret: secret)
                        showAddSheet = false
                    },
                    onWatchRepo: {
                        showAddSheet = false
                        showWatchRepoSheet = true
                    }
                )
                .transition(.opacity)
                .zIndex(10)
            }

            if !viewModel.hasCompletedWelcome {
                WelcomeSbomFlowView(
                    catalog: viewModel.sbomCatalog,
                    onComplete: { slugs in
                        withAnimation(.easeInOut(duration: 0.25)) {
                            viewModel.completeWelcome(selectedSlugs: slugs)
                        }
                    },
                    onSkip: {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            viewModel.skipWelcome()
                        }
                    }
                )
                .transition(.opacity)
                .zIndex(20)
            }
        }
        .sheet(isPresented: $showWatchRepoSheet) {
            WatchRepoSheet(
                catalog: viewModel.sbomCatalog,
                watchedSlugs: Set(viewModel.watchedRepos.map { $0.slug.lowercased() }),
                onWatch: { raw in
                    await viewModel.watchRepo(raw)
                },
                onDismiss: { showWatchRepoSheet = false }
            )
        }
    }
}

private struct ZuneHeaderAndPivotStrip: View {
    let selectedTab: Int
    let pendingCount: Int
    let onSelectTab: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Rectangle()
                    .fill(ZunePalette.gradient)
                    .frame(width: 4, height: 20)
                HStack(spacing: 6) {
                    Text("keyturn")
                        .font(.system(size: 16, weight: .light))
                        .foregroundStyle(ZunePalette.inkPrimary)
                        .tracking(0.5)
                    Text("authenticator")
                        .font(.system(size: 16, weight: .ultraLight))
                        .foregroundStyle(ZunePalette.inkMuted)
                        .tracking(0.5)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        Color.clear.frame(width: 20, height: 1).id("pivot_start")
                        HStack(alignment: .bottom, spacing: 24) {
                            pivotButton(label: "codes", index: 0, badge: 0)
                            pivotButton(label: "approvals", index: 1, badge: pendingCount)
                            pivotButton(label: "activity", index: 2, badge: 0)
                            pivotButton(label: "settings", index: 3, badge: 0)
                        }
                        Color.clear.frame(width: 20, height: 1).id("pivot_end")
                    }
                    .padding(.top, 10)
                }
                .onChange(of: selectedTab) { _, newTab in
                    withAnimation(.easeInOut(duration: 0.22)) {
                        if newTab >= 2 {
                            proxy.scrollTo("pivot_end", anchor: .trailing)
                        } else {
                            proxy.scrollTo("pivot_start", anchor: .leading)
                        }
                    }
                }
            }

            Rectangle()
                .fill(ZunePalette.hairline)
                .frame(height: 1)
                .padding(.top, 10)
        }
    }

    private func pivotButton(label: String, index: Int, badge: Int) -> some View {
        Button {
            onSelectTab(index)
        } label: {
            HStack(alignment: .top, spacing: 4) {
                Text(label)
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(selectedTab == index ? ZunePalette.inkPrimary : ZunePalette.inkMuted)
                    .tracking(-0.5)
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ZunePalette.magenta)
                }
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tab_\(label)")
        .id(index)
    }
}
