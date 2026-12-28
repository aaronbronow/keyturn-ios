import Foundation
import Observation

@MainActor
@Observable
public final class KeyturnViewModel {
    public var nowEpochSec: Int64 = Int64(Date().timeIntervalSince1970)
    public var identity: DeviceIdentity?
    public var accounts: [OtpAccount] = []
    public var ledgers: [PairedLedger] = []
    public var selectedLedgerId: String?
    public var pendingApprovals: [PendingApproval] = []
    public var multiKeyEvents: [MultiKeyEventState] = []
    public var chainBlocks: [YamlChainBlock] = []
    public var chainVerification: YamlChainVerification = YamlChainVerification(valid: true, blockCount: 0, headMetaHash: nil)
    public var enabledRuleIds: Set<String> = PersistedAppState.defaultEnabledRules
    public var recentRuleAlerts: [ChainNotificationEvent] = []
    public var liveSyncActive: Bool = false
    public var statusBanner: String?
    public var isBusy: Bool = false
    public var needsNotificationPermission: Bool = false
    public var selectedTab: Int = 0
    public let sbomCatalog: SbomWatchlistCatalog
    public var hasCompletedWelcome: Bool = false
    public var watchedRepos: [WatchedRepo] = []
    public var repoNotificationMode: RepoNotificationMode = .off
    public var refreshingRepoSlugs: Set<String> = []

    public var hasRealPairedNode: Bool {
        ledgers.contains { $0.transportKind != .demo }
    }

    private let accountStore: AccountStore
    private let chainStore: YamlChainStore
    private let keyManager: DeviceKeyManager
    private let demoTransport: DemoLedgerTransport
    private let webTransport: KeyturnWebTransport
    private let bunkerTransport: BunkerRelayTransport

    private var persistedCache: PersistedAppState
    private var notifiedApprovalIds = Set<String>()
    private var notifiedMultiKeyIds = Set<String>()
    @ObservationIgnored nonisolated(unsafe) private var tickerTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var pollTask: Task<Void, Never>?

    public init(
        accountStore: AccountStore = .defaultStore(),
        chainStore: YamlChainStore = .defaultStore(),
        keyManager: DeviceKeyManager = DeviceKeyManager()
    ) {
        self.accountStore = accountStore
        self.chainStore = chainStore
        self.keyManager = keyManager
        self.demoTransport = DemoLedgerTransport(chainStore: chainStore)
        self.webTransport = KeyturnWebTransport()
        self.bunkerTransport = BunkerRelayTransport(keyManager: keyManager)

        let id = keyManager.getIdentity()
        let catalog = SbomWatchlistCatalog.loadBundled()
        self.sbomCatalog = catalog
        let persisted = accountStore.load()
        let resolvedLedgers = persisted.ledgers.isEmpty ? [Self.defaultDemoLedger()] : persisted.ledgers
        self.persistedCache = PersistedAppState(
            accounts: persisted.accounts,
            ledgers: resolvedLedgers,
            ruleCursors: persisted.ruleCursors,
            seenRuleKeys: persisted.seenRuleKeys,
            enabledRuleIds: persisted.enabledRuleIds,
            ignoredFingerprints: persisted.ignoredFingerprints,
            hasCompletedWelcome: persisted.hasCompletedWelcome,
            watchedRepos: persisted.watchedRepos,
            repoNotificationMode: persisted.repoNotificationMode
        )
        if persisted.ledgers.isEmpty {
            accountStore.save(persistedCache)
        }

        for ledger in resolvedLedgers where ledger.transportKind == .demo {
            demoTransport.seedDemoChainIfEmpty(ledger)
        }

        let initialSelected = resolvedLedgers.first?.id
        let initialBlocks = initialSelected.map { chainStore.readBlocks($0) } ?? []
        let initialVerification = initialSelected.map { chainStore.verify($0) }
            ?? YamlChainVerification(valid: true, blockCount: 0, headMetaHash: nil)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        self.identity = id
        self.accounts = persisted.accounts
        self.ledgers = resolvedLedgers
        self.selectedLedgerId = initialSelected
        self.chainBlocks = initialBlocks
        self.chainVerification = initialVerification
        self.multiKeyEvents = Self.activeMultiKeyEvents(initialBlocks, nowMs: nowMs)
        self.enabledRuleIds = persistedCache.enabledRuleIds
        self.hasCompletedWelcome = persistedCache.hasCompletedWelcome
        self.watchedRepos = persistedCache.watchedRepos
        self.repoNotificationMode = persistedCache.repoNotificationMode
        self.liveSyncActive = resolvedLedgers.first.map {
            $0.transportKind != .demo && !($0.directUrl ?? "").isEmpty
        } ?? false

        startLoops()
    }

    deinit {
        tickerTask?.cancel()
        pollTask?.cancel()
    }

    private func startLoops() {
        tickerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { break }
                let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                let nowSec = nowMs / 1000
                self.nowEpochSec = nowSec
                self.pendingApprovals.removeAll { $0.isExpired(nowSec) }
                self.multiKeyEvents = Self.activeMultiKeyEvents(self.chainBlocks, nowMs: nowMs)
            }
        }

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard let self else { break }
                guard !self.isBusy else { continue }
                await self.syncAllPairedLedgers()
            }
        }
    }

    public func syncAllPairedLedgers() async {
        let targets = ledgers.filter {
            $0.transportKind != .demo && !($0.directUrl ?? "").isEmpty
        }
        for ledger in targets {
            await syncLedger(ledger, showStatusBanner: false)
        }
    }

    private func transport(for ledger: PairedLedger) -> LedgerSyncTransport {
        switch ledger.transportKind {
        case .demo: return demoTransport
        case .aicomputerBunker: return bunkerTransport
        case .keyturnWeb: return webTransport
        }
    }

    private func currentLedger() -> PairedLedger? {
        ledgers.first { $0.id == selectedLedgerId } ?? ledgers.first
    }

    public func clearBanner() {
        statusBanner = nil
    }

    public func selectLedger(_ ledgerId: String) {
        selectedLedgerId = ledgerId
        let ledger = ledgers.first { $0.id == ledgerId }
        let blocks = chainStore.readBlocks(ledgerId)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        chainBlocks = blocks
        chainVerification = chainStore.verify(ledgerId)
        multiKeyEvents = Self.activeMultiKeyEvents(blocks, nowMs: nowMs)
        liveSyncActive = ledger.map { $0.transportKind != .demo && !($0.directUrl ?? "").isEmpty } ?? false
        if let ledger, ledger.transportKind != .demo, !(ledger.directUrl ?? "").isEmpty {
            Task { await syncLedger(ledger, showStatusBanner: false) }
        }
    }

    public func refreshSelectedLedger() {
        guard let ledger = currentLedger() else { return }
        Task { await syncLedger(ledger, showStatusBanner: true) }
    }

    private func syncLedger(_ ledger: PairedLedger, showStatusBanner: Bool) async {
        if showStatusBanner { isBusy = true }
        let t = transport(for: ledger)
        let syncResult = await t.syncChain(ledger: ledger)
        if case .success(let raw) = syncResult, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chainStore.writeRaw(ledger.id, rawYaml: raw)
        }
        let pendingResult = await t.fetchPendingApprovals(ledger: ledger)
        let blocks = chainStore.readBlocks(ledger.id)
        let verification = chainStore.verify(ledger.id)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let nowSec = nowMs / 1000

        let matched = (verification.valid && !blocks.isEmpty) ? evaluateRules(for: ledger, blocks: blocks) : []
        let activeIgnored = persistedCache.ignoredFingerprints.filter { $0.value > nowSec }
        let fetchedPending = (try? pendingResult.get())?.filter { ap in
            !ap.isExpired(nowSec) && activeIgnored[Self.ignoreKey(ap)] == nil
        }
        let activeMK = Self.activeMultiKeyEvents(blocks, nowMs: nowMs)

        if ledger.transportKind != .demo {
            for ap in fetchedPending ?? [] {
                if notifiedApprovalIds.insert(ap.requestId).inserted {
                    KeyturnNotificationManager.shared.showPendingApprovalNotification(ap)
                }
            }
            let tipIndex = blocks.last?.index ?? 0
            for ev in activeMK {
                let firstIdx = ev.validTurns.map(\.blockIndex).min()
                let dtlExceeded = firstIdx.map { ev.distanceToLiveBlocks > 0 && (tipIndex - $0) >= ev.distanceToLiveBlocks } ?? false
                if !dtlExceeded && notifiedMultiKeyIds.insert(ev.eventId).inserted {
                    KeyturnNotificationManager.shared.showMultiKeyNotification(ev)
                }
            }
        }

        if selectedLedgerId == ledger.id || showStatusBanner {
            if let fp = fetchedPending {
                let others = pendingApprovals.filter { $0.ledgerId != ledger.id }
                pendingApprovals = (fp + others).filter { !$0.isExpired(nowSec) }
            }
            chainBlocks = blocks
            chainVerification = verification
            multiKeyEvents = activeMK
            if !matched.isEmpty {
                recentRuleAlerts = Array((matched + recentRuleAlerts).prefix(20))
            }
        }
        isBusy = false
        if showStatusBanner {
            if case .failure(let err) = syncResult {
                statusBanner = err.localizedDescription
            } else {
                statusBanner = "Synced \(ledger.label)"
            }
        }
    }

    private func evaluateRules(for ledger: PairedLedger, blocks: [YamlChainBlock]) -> [ChainNotificationEvent] {
        let isBackfill = persistedCache.ruleCursors[ledger.id] == nil
        let activeRules = ChainNotificationRuleEvaluator.defaultRules().map {
            $0.withEnabled(persistedCache.enabledRuleIds.contains($0.id))
        }
        let eval = ChainNotificationRuleEvaluator.evaluate(
            ledgerId: ledger.id,
            ledgerLabel: ledger.label,
            blocks: blocks,
            rules: activeRules,
            state: RuleCursorState(
                lastEvaluatedBlockIndex: persistedCache.ruleCursors[ledger.id] ?? -1,
                seenKeys: persistedCache.seenRuleKeys
            ),
            isInitialBackfill: isBackfill
        )
        persistedCache.ruleCursors[ledger.id] = eval.nextState.lastEvaluatedBlockIndex
        persistedCache.seenRuleKeys = eval.nextState.seenKeys
        accountStore.save(persistedCache)
        for ev in eval.notifications {
            KeyturnNotificationManager.shared.showChainRuleNotification(ev)
        }
        return eval.notifications
    }

    public func toggleNotificationRule(_ ruleId: String) {
        if enabledRuleIds.contains(ruleId) {
            enabledRuleIds.remove(ruleId)
        } else {
            enabledRuleIds.insert(ruleId)
        }
        persistedCache.enabledRuleIds = enabledRuleIds
        accountStore.save(persistedCache)
    }

    public func triggerSimulatedApproval(kind: ApprovalKind = .twoFactor) {
        let demoLedger = ledgers.first { $0.transportKind == .demo } ?? Self.defaultDemoLedger()
        if !ledgers.contains(where: { $0.id == demoLedger.id }) {
            ledgers.append(demoLedger)
            persistedCache.ledgers = ledgers
            accountStore.save(persistedCache)
        }
        let created = demoTransport.enqueueSimulatedApproval(demoLedger, kind: kind)
        pendingApprovals.insert(created, at: 0)
        statusBanner = kind == .blockAlert ? "Simulated audit alert queued" : "Simulated approval request queued"
    }

    public func triggerSimulatedPolicyGate(for repo: WatchedRepo) {
        guard let snapshot = repo.latestSnapshot else { return }
        let demoLedger = ledgers.first { $0.transportKind == .demo } ?? Self.defaultDemoLedger()
        if !ledgers.contains(where: { $0.id == demoLedger.id }) {
            ledgers.append(demoLedger)
            persistedCache.ledgers = ledgers
            accountStore.save(persistedCache)
        }
        demoTransport.seedDemoChainIfEmpty(demoLedger)
        let created = demoTransport.enqueueSimulatedPolicyGate(demoLedger, repoSlug: repo.slug, snapshot: snapshot)
        pendingApprovals.insert(created, at: 0)
        selectedTab = 1
        statusBanner = "Policy gate blocked \(repo.slug) — review in Approvals"
    }

    public func triggerSimulatedMultiKeyUnlock() {
        let demoLedger = ledgers.first { $0.transportKind == .demo } ?? Self.defaultDemoLedger()
        if !ledgers.contains(where: { $0.id == demoLedger.id }) {
            ledgers.append(demoLedger)
            persistedCache.ledgers = ledgers
            accountStore.save(persistedCache)
        }
        demoTransport.enqueueSimulatedMultiKeyUnlock(demoLedger)
        let blocks = chainStore.readBlocks(demoLedger.id)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        selectedLedgerId = demoLedger.id
        chainBlocks = blocks
        chainVerification = chainStore.verify(demoLedger.id)
        multiKeyEvents = Self.activeMultiKeyEvents(blocks, nowMs: nowMs)
        statusBanner = "Simulated 2-of-2 timed unlock queued (1 of 2 ready)"
    }

    public func ignoreApproval(_ approval: PendingApproval) {
        let expiresAt = Int64(Date().timeIntervalSince1970) + 600
        persistedCache.ignoredFingerprints[Self.ignoreKey(approval)] = expiresAt
        accountStore.save(persistedCache)
        pendingApprovals.removeAll { $0.requestId == approval.requestId }
        statusBanner = "Ignored for 10 min (fails closed without audit log entry)"
    }

    public func submitDecision(_ approval: PendingApproval, decision: ApprovalDecision) {
        guard let ledger = ledgers.first(where: { $0.id == approval.ledgerId }) else { return }
        let id = identity ?? keyManager.getIdentity()
        let payload = "\(approval.requestId):\(decision.wireValue):\(ledger.id):\(Int64(Date().timeIntervalSince1970))"
        let sig = keyManager.signEd25519Base64(message: payload)

        Task {
            isBusy = true
            let result = await transport(for: ledger).submitDecision(
                ledger: ledger,
                approval: approval,
                decision: decision,
                signerPubkey: id.ed25519PublicKeyLabel,
                signatureBase64: sig
            )
            if result.accepted {
                if let raw = result.updatedChainYaml {
                    chainStore.writeRaw(ledger.id, rawYaml: raw)
                }
                let sid = selectedLedgerId ?? ledger.id
                let blocks = chainStore.readBlocks(sid)
                let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                pendingApprovals.removeAll { $0.requestId == approval.requestId }
                chainBlocks = blocks
                chainVerification = chainStore.verify(sid)
                multiKeyEvents = Self.activeMultiKeyEvents(blocks, nowMs: nowMs)
                statusBanner = "Recorded \(decision.wireValue.replacingOccurrences(of: "_", with: " ")) in verified log"
            } else {
                statusBanner = result.errorMessage ?? "Decision rejected (failed closed)"
            }
            isBusy = false
        }
    }

    public func submitMultiKeyTurn(_ event: MultiKeyEventState, choice: String) {
        guard let ledger = currentLedger() else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if event.expiresAtMs > 0 && nowMs > event.expiresAtMs {
            statusBanner = "Timed lock expired before turn could be submitted"
            return
        }
        let id = identity ?? keyManager.getIdentity()
        let clientId = "mobile-\(id.nostrPubkeyHex.prefix(8))"
        let otpStep = (nowMs / 1000) / 30
        let otpCode: String
        if let first = accounts.first,
           let secret = try? TotpEngine.decodeBase32(first.secretBase32) {
            otpCode = TotpEngine.totpCode(secret: secret, step: otpStep, digits: first.digits, algorithm: first.algorithm)
        } else {
            otpCode = "000000"
        }
        let proof = MultiKeyReducer.computeProofSha256(
            topic: event.topic,
            eventId: event.eventId,
            clientId: clientId,
            choice: choice,
            otpStep: otpStep,
            otpCode: otpCode
        )

        Task {
            isBusy = true
            let result = await transport(for: ledger).submitMultiKeyTurn(
                ledger: ledger,
                topic: event.topic,
                eventId: event.eventId,
                clientId: clientId,
                choice: choice,
                proofSha256: proof
            )
            if result.accepted {
                if let raw = result.updatedChainYaml {
                    chainStore.writeRaw(ledger.id, rawYaml: raw)
                }
                let blocks = chainStore.readBlocks(ledger.id)
                let verification = chainStore.verify(ledger.id)
                let matched = verification.valid ? evaluateRules(for: ledger, blocks: blocks) : []
                chainBlocks = blocks
                chainVerification = verification
                multiKeyEvents = Self.activeMultiKeyEvents(blocks, nowMs: Int64(Date().timeIntervalSince1970 * 1000))
                if !matched.isEmpty {
                    recentRuleAlerts = Array((matched + recentRuleAlerts).prefix(20))
                }
                statusBanner = result.committed
                    ? "Quorum committed: \(event.topic) (\(choice))"
                    : "Key turn recorded for \(event.topic)"
            } else {
                statusBanner = result.errorMessage ?? "Multi-key turn rejected (failed closed)"
            }
            isBusy = false
        }
    }

    public func ingestQrPayload(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            connectKeyturnWebServer(trimmed)
            return
        }
        do {
            let parsed = try OtpUriParser.parse(trimmed)
            switch parsed {
            case .standardTotp(let issuer, let accountName, let secret, let digits, let period, let algo):
                let account = OtpAccount(
                    issuer: issuer,
                    label: accountName,
                    secretBase32: secret,
                    kind: .standardTotp,
                    digits: digits,
                    periodSeconds: period,
                    algorithm: algo
                )
                addAccount(account)
                statusBanner = "Added \(issuer) (\(accountName))"

            case .keyturnRotating(let label, let issuer, let secret, let epochKey, let slot, let period):
                let account = OtpAccount(
                    issuer: issuer,
                    label: label,
                    secretBase32: secret,
                    kind: .keyturnRotating,
                    periodSeconds: period,
                    epochKey: epochKey,
                    slot: slot
                )
                addAccount(account)
                statusBanner = "Added rotating gate \(label)"

            case .nodePairing(let label, let nodePubkey, let relayWssUrl, _, let genesisHash, let directUrl, let certSha256):
                let ledger = PairedLedger(
                    id: "node_\(genesisHash.prefix(12))",
                    label: label,
                    transportKind: .aicomputerBunker,
                    nodePubkey: nodePubkey,
                    relayWssUrl: relayWssUrl,
                    directUrl: directUrl,
                    certSha256: certSha256,
                    genesisBlockHash: genesisHash
                )
                ledgers.removeAll { $0.id == ledger.id }
                ledgers.append(ledger)
                persistedCache.ledgers = ledgers
                accountStore.save(persistedCache)
                selectLedger(ledger.id)
                requestNotificationPermissionIfNotDetermined()
                statusBanner = "Paired node \(label)"
            }
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    public func addManualAccount(issuer: String, label: String, secret: String) {
        let cleanSecret = secret.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard !cleanSecret.isEmpty, (try? TotpEngine.decodeBase32(cleanSecret)) != nil else {
            statusBanner = "Invalid Base32 setup key"
            return
        }
        let resolvedIssuer = issuer.trimmingCharacters(in: .whitespaces).isEmpty ? "Account" : issuer.trimmingCharacters(in: .whitespaces)
        let resolvedLabel = label.trimmingCharacters(in: .whitespaces).isEmpty ? resolvedIssuer : label.trimmingCharacters(in: .whitespaces)
        let account = OtpAccount(
            issuer: resolvedIssuer,
            label: resolvedLabel,
            secretBase32: cleanSecret,
            kind: .standardTotp
        )
        addAccount(account)
        statusBanner = "Added \(resolvedIssuer)"
    }

    private func addAccount(_ account: OtpAccount) {
        accounts.append(account)
        persistedCache.accounts = accounts
        accountStore.save(persistedCache)
    }

    public func deleteAccount(_ id: String) {
        accounts.removeAll { $0.id == id }
        persistedCache.accounts = accounts
        accountStore.save(persistedCache)
    }

    public func deleteLedger(_ id: String) {
        ledgers.removeAll { $0.id == id }
        chainStore.delete(id)
        if ledgers.isEmpty {
            let demo = Self.defaultDemoLedger()
            demoTransport.seedDemoChainIfEmpty(demo)
            ledgers = [demo]
        }
        persistedCache.ledgers = ledgers
        accountStore.save(persistedCache)
        if selectedLedgerId == id, let next = ledgers.first?.id {
            selectLedger(next)
        }
    }

    public func connectKeyturnWebServer(_ rawUrl: String) {
        let clean = rawUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let host = URL(string: clean)?.host ?? "Keyturn Web"
        let id = "web_\(YamlChainParser.sha256Hex(clean).prefix(10))"
        let ledger = PairedLedger(
            id: id,
            label: host,
            transportKind: .keyturnWeb,
            directUrl: clean
        )
        ledgers.removeAll { $0.id == id }
        ledgers.append(ledger)
        persistedCache.ledgers = ledgers
        accountStore.save(persistedCache)
        selectLedger(id)
        requestNotificationPermissionIfNotDetermined()
        Task { await syncLedger(ledger, showStatusBanner: true) }
    }

    public func clearIgnoredCooldowns() {
        persistedCache.ignoredFingerprints = [:]
        accountStore.save(persistedCache)
        statusBanner = "Cleared ignored approval cooldowns"
    }

    public func resetAllData() {
        accountStore.clear()
        chainStore.clearAll()
        let demo = Self.defaultDemoLedger()
        demoTransport.seedDemoChainIfEmpty(demo)
        accounts = []
        ledgers = [demo]
        pendingApprovals = []
        recentRuleAlerts = []
        watchedRepos = []
        hasCompletedWelcome = false
        repoNotificationMode = .off
        persistedCache = PersistedAppState(accounts: [], ledgers: [demo])
        accountStore.save(persistedCache)
        selectLedger(demo.id)
        statusBanner = "Reset all local data"
    }

    // MARK: - SBOM Repo Watcher

    public func completeWelcome(selectedSlugs: [String]) {
        let resolved = selectedSlugs.isEmpty ? sbomCatalog.defaultFavorites : selectedSlugs
        var updated = watchedRepos
        let nowSec = Int64(Date().timeIntervalSince1970)
        for slug in resolved {
            guard !updated.contains(where: { $0.slug.caseInsensitiveCompare(slug) == .orderedSame }) else {
                continue
            }
            let title = sbomCatalog.repoEntry(for: slug)?.title ?? slug.split(separator: "/").last.map(String.init) ?? slug
            let bundled = sbomCatalog.bundledSnapshots[slug]
            updated.append(WatchedRepo(
                slug: slug,
                title: title,
                addedAtEpochSec: nowSec,
                lastCheckedEpochSec: bundled != nil ? nowSec : nil,
                etag: nil,
                latestSnapshot: bundled,
                lastError: nil,
                hasUnreadRelease: false
            ))
        }
        watchedRepos = updated
        hasCompletedWelcome = true
        selectedTab = 2
        persistedCache.watchedRepos = watchedRepos
        persistedCache.hasCompletedWelcome = true
        accountStore.save(persistedCache)
        Task { await refreshWatchedRepos(force: true) }
    }

    public func skipWelcome() {
        completeWelcome(selectedSlugs: sbomCatalog.defaultFavorites)
    }

    public func watchRepo(_ rawInput: String) async -> String? {
        guard let slug = GitHubSbomClient.normalizeRepoSlug(rawInput) else {
            return "Enter a valid GitHub repository (owner/repo)."
        }
        if watchedRepos.contains(where: { $0.slug.caseInsensitiveCompare(slug) == .orderedSame }) {
            return "Already watching \(slug)."
        }

        let title = sbomCatalog.repoEntry(for: slug)?.title ?? slug.split(separator: "/").last.map(String.init) ?? slug
        let bundled = sbomCatalog.bundledSnapshots[slug]
        refreshingRepoSlugs.insert(slug)
        defer { refreshingRepoSlugs.remove(slug) }

        let result = await GitHubSbomClient.fetchLatestDiff(repoSlug: slug, etag: nil)
        let nowSec = Int64(Date().timeIntervalSince1970)

        switch result {
        case .updated(let snapshot, let etag):
            let repo = WatchedRepo(
                slug: slug,
                title: title,
                addedAtEpochSec: nowSec,
                lastCheckedEpochSec: nowSec,
                etag: etag,
                latestSnapshot: snapshot,
                lastError: nil,
                hasUnreadRelease: false
            )
            watchedRepos.insert(repo, at: 0)
            persistedCache.watchedRepos = watchedRepos
            accountStore.save(persistedCache)
            statusBanner = "Watching \(slug)"
            return nil

        case .noSbomsPublished:
            return "\(slug) doesn't publish release SBOMs yet."

        case .repoNotFound:
            return "Repository \(slug) was not found on GitHub."

        case .rateLimited:
            if let bundled {
                let repo = WatchedRepo(
                    slug: slug,
                    title: title,
                    addedAtEpochSec: nowSec,
                    lastCheckedEpochSec: nowSec,
                    etag: nil,
                    latestSnapshot: bundled,
                    lastError: nil,
                    hasUnreadRelease: false
                )
                watchedRepos.insert(repo, at: 0)
                persistedCache.watchedRepos = watchedRepos
                accountStore.save(persistedCache)
                statusBanner = "Watching \(slug) (cached snapshot)"
                return nil
            }
            return "GitHub API rate limit reached. Try again later."

        case .networkError(let msg):
            if let bundled {
                let repo = WatchedRepo(
                    slug: slug,
                    title: title,
                    addedAtEpochSec: nowSec,
                    lastCheckedEpochSec: nowSec,
                    etag: nil,
                    latestSnapshot: bundled,
                    lastError: nil,
                    hasUnreadRelease: false
                )
                watchedRepos.insert(repo, at: 0)
                persistedCache.watchedRepos = watchedRepos
                accountStore.save(persistedCache)
                statusBanner = "Watching \(slug) (offline snapshot)"
                return nil
            }
            return msg

        case .notModified:
            return nil
        }
    }

    public func unwatchRepo(_ slug: String) {
        watchedRepos.removeAll { $0.slug.caseInsensitiveCompare(slug) == .orderedSame }
        persistedCache.watchedRepos = watchedRepos
        accountStore.save(persistedCache)
        statusBanner = "Stopped watching \(slug)"
    }

    public func markRepoRead(_ slug: String) {
        guard let idx = watchedRepos.firstIndex(where: { $0.slug.caseInsensitiveCompare(slug) == .orderedSame }),
              watchedRepos[idx].hasUnreadRelease else { return }
        watchedRepos[idx].hasUnreadRelease = false
        persistedCache.watchedRepos = watchedRepos
        accountStore.save(persistedCache)
    }

    public func setRepoNotificationMode(_ mode: RepoNotificationMode) {
        repoNotificationMode = mode
        persistedCache.repoNotificationMode = mode
        accountStore.save(persistedCache)
        if mode != .off {
            requestNotificationPermissionIfNotDetermined()
        }
    }

    public func refreshWatchedRepos(force: Bool = false) async {
        guard !watchedRepos.isEmpty else { return }
        let nowSec = Int64(Date().timeIntervalSince1970)
        let throttleSeconds: Int64 = 15 * 60

        for idx in watchedRepos.indices {
            let repo = watchedRepos[idx]
            if !force,
               let last = repo.lastCheckedEpochSec,
               repo.latestSnapshot != nil,
               (nowSec - last) < throttleSeconds {
                continue
            }
            refreshingRepoSlugs.insert(repo.slug)
            let result = await GitHubSbomClient.fetchLatestDiff(repoSlug: repo.slug, etag: repo.etag)
            refreshingRepoSlugs.remove(repo.slug)

            guard let currentIdx = watchedRepos.firstIndex(where: { $0.slug == repo.slug }) else { continue }
            let checkedAt = Int64(Date().timeIntervalSince1970)

            switch result {
            case .updated(let snapshot, let etag):
                let prevLatestTag = watchedRepos[currentIdx].latestSnapshot?.latestTag
                let isNewRelease = prevLatestTag != nil && prevLatestTag != snapshot.latestTag
                watchedRepos[currentIdx].etag = etag
                watchedRepos[currentIdx].lastCheckedEpochSec = checkedAt
                watchedRepos[currentIdx].latestSnapshot = snapshot
                watchedRepos[currentIdx].lastError = nil
                if isNewRelease {
                    watchedRepos[currentIdx].hasUnreadRelease = true
                    if repoNotificationMode == .allReleases ||
                        (repoNotificationMode == .majorOnly && snapshot.counts.hasHighSeverity) {
                        KeyturnNotificationManager.shared.showRepoReleaseNotification(
                            repoSlug: repo.slug,
                            diff: snapshot
                        )
                    }
                }
            case .notModified(let etag):
                watchedRepos[currentIdx].etag = etag
                watchedRepos[currentIdx].lastCheckedEpochSec = checkedAt
                watchedRepos[currentIdx].lastError = nil
            case .noSbomsPublished:
                watchedRepos[currentIdx].lastCheckedEpochSec = checkedAt
                watchedRepos[currentIdx].lastError = "No release SBOMs found"
            case .repoNotFound:
                watchedRepos[currentIdx].lastCheckedEpochSec = checkedAt
                watchedRepos[currentIdx].lastError = "Repository not found"
            case .rateLimited:
                watchedRepos[currentIdx].lastError = watchedRepos[currentIdx].latestSnapshot == nil
                    ? "GitHub rate limit reached — try again later"
                    : nil
            case .networkError(let msg):
                watchedRepos[currentIdx].lastError = watchedRepos[currentIdx].latestSnapshot == nil
                    ? msg
                    : nil
            }
        }
        persistedCache.watchedRepos = watchedRepos
        accountStore.save(persistedCache)
    }

    public func rawChainForSelectedLedger() -> String? {
        guard let sid = selectedLedgerId else { return nil }
        return chainStore.readRaw(sid)
    }

    public func refreshNotificationPermission() {
        KeyturnNotificationManager.shared.checkAuthorizationStatus { [weak self] granted in
            Task { @MainActor in
                self?.needsNotificationPermission = !granted
            }
        }
    }

    public func requestNotificationPermission() {
        KeyturnNotificationManager.shared.requestPermissionOrOpenSettings { [weak self] granted in
            Task { @MainActor in
                self?.needsNotificationPermission = !granted
            }
        }
    }

    public func requestNotificationPermissionIfNotDetermined() {
        KeyturnNotificationManager.shared.requestPermissionIfNotDetermined { [weak self] granted in
            Task { @MainActor in
                self?.needsNotificationPermission = !granted
            }
        }
    }

    private static func defaultDemoLedger() -> PairedLedger {
        PairedLedger(id: "demo_local", label: "Demo Node", transportKind: .demo)
    }

    private static func ignoreKey(_ ap: PendingApproval) -> String {
        "\(ap.ledgerId)|\(ap.policyScope)|\(ap.title)"
    }

    private static func activeMultiKeyEvents(_ blocks: [YamlChainBlock], nowMs: Int64) -> [MultiKeyEventState] {
        guard !blocks.isEmpty else { return [] }
        guard let result = try? MultiKeyReducer.reduceBlocks(blocks, options: ReduceOptions(nowMs: nowMs)) else {
            return []
        }
        return result.events.values
            .filter { $0.status == "open" || $0.status == "awaiting_keys" }
            .sorted { $0.eventId < $1.eventId }
    }
}
