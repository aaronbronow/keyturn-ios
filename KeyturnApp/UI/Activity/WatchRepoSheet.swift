import SwiftUI

public struct WatchRepoSheet: View {
    let catalog: SbomWatchlistCatalog
    let watchedSlugs: Set<String>
    let onWatch: (String) async -> String?
    let onDismiss: () -> Void

    @State private var repoInput = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    public var body: some View {
        NavigationStack {
            ZunePrismBackground(scrollProgress: 2) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Watch a GitHub repository")
                                .font(.system(size: 22, weight: .light))
                                .foregroundStyle(ZunePalette.inkPrimary)
                            Text("Keyturn compares the last two stable releases that publish SPDX or CycloneDX SBOMs.")
                                .font(.system(size: 13))
                                .foregroundStyle(ZunePalette.inkMuted)

                            HStack(spacing: 8) {
                                TextField(
                                    "",
                                    text: $repoInput,
                                    prompt: Text("owner/repo or GitHub URL").foregroundStyle(ZunePalette.inkMuted)
                                )
                                .font(.system(size: 14))
                                .foregroundStyle(ZunePalette.inkPrimary)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(.horizontal, 12)
                                .padding(.vertical, 11)
                                .background(ZunePalette.black)
                                .overlay(Rectangle().stroke(ZunePalette.hairline, lineWidth: 1))
                                .accessibilityIdentifier("watch_repo_field")

                                Button(isSubmitting ? "…" : "Watch") {
                                    Task { await submit(repoInput) }
                                }
                                .disabled(isSubmitting || repoInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .buttonStyle(ZuneSolidButtonStyle(background: ZunePalette.magenta))
                                .frame(width: 86)
                            }

                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.system(size: 12))
                                    .foregroundStyle(ZunePalette.denyRed)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 16)

                        Rectangle().fill(ZunePalette.hairline).frame(height: 1)

                        ForEach(catalog.categories) { category in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(category.title)
                                    .font(.system(size: 13))
                                    .foregroundStyle(ZunePalette.orange)

                                ForEach(category.repos) { repo in
                                    let already = watchedSlugs.contains(repo.slug.lowercased())
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(repo.title)
                                                .font(.system(size: 16, weight: .light))
                                                .foregroundStyle(ZunePalette.inkPrimary)
                                            Text("\(repo.slug) · \(repo.summary)")
                                                .font(.system(size: 12))
                                                .foregroundStyle(ZunePalette.inkMuted)
                                        }
                                        Spacer()
                                        if already {
                                            Text("Watching")
                                                .font(.system(size: 12))
                                                .foregroundStyle(ZunePalette.allowGreen)
                                        } else {
                                            Button("Watch") {
                                                Task { await submit(repo.slug) }
                                            }
                                            .disabled(isSubmitting)
                                            .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.hairline, foreground: ZunePalette.inkPrimary))
                                            .frame(width: 82)
                                        }
                                    }
                                    .padding(.vertical, 6)
                                    Rectangle().fill(ZunePalette.hairline).frame(height: 1)
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                    }
                    .padding(.bottom, 32)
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

    private func submit(_ raw: String) async {
        errorMessage = nil
        isSubmitting = true
        let err = await onWatch(raw)
        isSubmitting = false
        if let err {
            errorMessage = err
        } else {
            repoInput = ""
            onDismiss()
        }
    }
}
