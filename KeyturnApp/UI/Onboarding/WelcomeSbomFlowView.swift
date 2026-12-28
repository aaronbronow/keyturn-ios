import SwiftUI

public struct WelcomeSbomFlowView: View {
    let catalog: SbomWatchlistCatalog
    let onComplete: ([String]) -> Void
    let onSkip: () -> Void

    @State private var activeCategory: SbomCatalogCategory?
    @State private var isForward = true
    @State private var selectedSlugs: Set<String> = []
    @State private var customInput = ""
    @State private var customError: String?
    @State private var isValidatingCustom = false

    private let tileColors: [Color] = [
        ZunePalette.magenta,
        ZunePalette.orange,
        ZunePalette.cobalt,
        ZunePalette.allowGreen,
    ]

    private let tileSymbols: [String] = [
        "checkmark.shield",
        "shippingbox",
        "globe",
        "wrench.and.screwdriver",
    ]

    public var body: some View {
        ZunePrismBackground(scrollProgress: activeCategory == nil ? 0 : 1) {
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
                        Text("supply chain")
                            .font(.system(size: 16, weight: .ultraLight))
                            .foregroundStyle(ZunePalette.inkMuted)
                            .tracking(0.5)
                    }
                    Spacer()
                    Button("skip", action: onSkip)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(ZunePalette.inkMuted)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 8)
                        .accessibilityIdentifier("welcome_skip_button")
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 12)

                Rectangle()
                    .fill(ZunePalette.hairline)
                    .frame(height: 1)

                Group {
                    if let category = activeCategory {
                        stepTwoReposView(category: category)
                    } else {
                        stepOneCategoriesView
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
    }

    private var stepOneCategoriesView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("watch release sboms")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(ZunePalette.inkPrimary)
                        .tracking(-0.5)
                    Text("Pick a category to follow public repos that publish release SBOMs and inspect semver diffs locally.")
                        .font(.system(size: 14, weight: .light))
                        .foregroundStyle(ZunePalette.inkMuted)
                }
                .padding(.top, 20)

                VStack(spacing: 14) {
                    ForEach(Array(catalog.categories.enumerated()), id: \.element.id) { idx, category in
                        Button {
                            isForward = true
                            withAnimation(.easeInOut(duration: 0.25)) {
                                activeCategory = category
                            }
                        } label: {
                            HStack(spacing: 16) {
                                ZStack {
                                    Rectangle()
                                        .fill(tileColors[idx % tileColors.count])
                                        .frame(width: 58, height: 58)
                                    Image(systemName: tileSymbols[idx % tileSymbols.count])
                                        .font(.system(size: 24, weight: .regular))
                                        .foregroundStyle(Color.white)
                                }

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(category.title)
                                        .font(.system(size: 20, weight: .light))
                                        .foregroundStyle(ZunePalette.inkPrimary)
                                    Text(category.subtitle)
                                        .font(.system(size: 12))
                                        .foregroundStyle(ZunePalette.inkMuted)
                                    Text("\(category.repos.count) verified SBOM repos")
                                        .font(.system(size: 11))
                                        .foregroundStyle(ZunePalette.orange)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 14))
                                    .foregroundStyle(ZunePalette.inkMuted)
                            }
                            .padding(12)
                            .background(ZunePalette.surface.opacity(0.92))
                            .overlay(Rectangle().stroke(ZunePalette.hairline, lineWidth: 1))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("welcome_cat_\(category.id)")
                    }
                }

                if !selectedSlugs.isEmpty {
                    Button("Continue with \(selectedSlugs.count) selected") {
                        onComplete(Array(selectedSlugs).sorted())
                    }
                    .buttonStyle(ZuneSolidButtonStyle(background: ZunePalette.magenta))
                    .padding(.top, 6)
                }

                Text("Skip to start with our 3 default favorites (cosign, syft, caddy). No GitHub login required.")
                    .font(.system(size: 12))
                    .foregroundStyle(ZunePalette.inkMuted)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
    }

    private func stepTwoReposView(category: SbomCatalogCategory) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Button {
                        isForward = false
                        withAnimation(.easeInOut(duration: 0.25)) {
                            activeCategory = nil
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.left")
                                .font(.system(size: 17))
                                .foregroundStyle(ZunePalette.inkPrimary)
                            Text(category.title.lowercased())
                                .font(.system(size: 24, weight: .light))
                                .foregroundStyle(ZunePalette.inkPrimary)
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("welcome_back_button")

                    VStack(spacing: 10) {
                        ForEach(category.repos) { repo in
                            let isSelected = selectedSlugs.contains(repo.slug)
                            Button {
                                if isSelected {
                                    selectedSlugs.remove(repo.slug)
                                } else {
                                    selectedSlugs.insert(repo.slug)
                                }
                            } label: {
                                HStack(spacing: 14) {
                                    ZStack {
                                        Rectangle()
                                            .fill(isSelected ? ZunePalette.magenta : Color.clear)
                                            .frame(width: 24, height: 24)
                                            .overlay(
                                                Rectangle().stroke(
                                                    isSelected ? ZunePalette.magenta : ZunePalette.inkMuted,
                                                    lineWidth: 1.5
                                                )
                                            )
                                        if isSelected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundStyle(Color.white)
                                        }
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(repo.title)
                                            .font(.system(size: 18, weight: .light))
                                            .foregroundStyle(ZunePalette.inkPrimary)
                                        Text("\(repo.slug) · \(repo.summary)")
                                            .font(.system(size: 12))
                                            .foregroundStyle(ZunePalette.inkMuted)
                                    }
                                    Spacer()
                                }
                                .padding(12)
                                .background(ZunePalette.surface.opacity(0.92))
                                .overlay(
                                    Rectangle().stroke(
                                        isSelected ? ZunePalette.magenta : ZunePalette.hairline,
                                        lineWidth: 1
                                    )
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("welcome_repo_\(repo.slug)")
                        }
                    }

                    Rectangle()
                        .fill(ZunePalette.hairline)
                        .frame(height: 1)
                        .padding(.vertical, 4)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Or add any public GitHub repo")
                            .font(.system(size: 13))
                            .foregroundStyle(ZunePalette.orange)

                        HStack(spacing: 8) {
                            TextField(
                                "",
                                text: $customInput,
                                prompt: Text("owner/repo").foregroundStyle(ZunePalette.inkMuted)
                            )
                            .font(.system(size: 14))
                            .foregroundStyle(ZunePalette.inkPrimary)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(ZunePalette.black)
                            .overlay(Rectangle().stroke(ZunePalette.hairline, lineWidth: 1))

                            Button(isValidatingCustom ? "…" : "Add") {
                                Task { await validateAndAddCustom() }
                            }
                            .disabled(isValidatingCustom || customInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.orange, foreground: ZunePalette.orange))
                            .frame(width: 78)
                        }

                        if let customError {
                            Text(customError)
                                .font(.system(size: 12))
                                .foregroundStyle(ZunePalette.denyRed)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }

            Rectangle().fill(ZunePalette.hairline).frame(height: 1)

            VStack(spacing: 8) {
                Button(selectedSlugs.isEmpty ? "Start with defaults" : "Watch \(selectedSlugs.count) \(selectedSlugs.count == 1 ? "repo" : "repos")") {
                    onComplete(Array(selectedSlugs).sorted())
                }
                .buttonStyle(ZuneSolidButtonStyle(background: ZunePalette.magenta))
                .accessibilityIdentifier("welcome_complete_button")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(ZunePalette.surface.opacity(0.95))
        }
    }

    private func validateAndAddCustom() async {
        customError = nil
        guard let slug = GitHubSbomClient.normalizeRepoSlug(customInput) else {
            customError = "Enter a valid GitHub repo (owner/repo)."
            return
        }
        isValidatingCustom = true
        let result = await GitHubSbomClient.fetchLatestDiff(repoSlug: slug, etag: nil)
        isValidatingCustom = false
        switch result {
        case .updated:
            selectedSlugs.insert(slug)
            customInput = ""
        case .noSbomsPublished:
            customError = "\(slug) doesn't publish release SBOMs yet."
        case .repoNotFound:
            customError = "Repository \(slug) not found."
        case .rateLimited:
            customError = "GitHub rate limit reached. Try again later."
        case .networkError(let msg):
            customError = msg
        case .notModified:
            selectedSlugs.insert(slug)
            customInput = ""
        }
    }
}
