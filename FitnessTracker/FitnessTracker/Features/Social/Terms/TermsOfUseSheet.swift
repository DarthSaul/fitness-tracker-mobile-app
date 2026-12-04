import SafariServices
import SwiftUI

extension View {
    /// Presents `prompt`'s Terms of Use sheet over this view. Attach it to
    /// every screen whose view model gates an action with that prompt.
    func termsOfUseSheet(_ prompt: TermsPrompt) -> some View {
        modifier(TermsOfUseSheetModifier(prompt: prompt))
    }
}

private struct TermsOfUseSheetModifier: ViewModifier {
    @Bindable var prompt: TermsPrompt

    func body(content: Content) -> some View {
        content.sheet(isPresented: $prompt.isPresented, onDismiss: prompt.sheetDidDismiss) {
            TermsOfUseSheet(prompt: prompt)
        }
    }
}

/// The accept-the-terms popup: the community rules in brief, a link to the
/// full `/terms` page, and Agree / Not Now. Shown at the first gated action;
/// on Agree, that action carries on.
struct TermsOfUseSheet: View {
    let prompt: TermsPrompt
    @State private var showFullTerms = false

    static let termsURL = APIConfig.baseURL.appending(path: "terms")

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    rules
                    Button {
                        showFullTerms = true
                    } label: {
                        Label("Read the full Terms of Use", systemImage: "doc.text")
                    }
                    .font(.system(size: 15, weight: .semibold))
                    if let version = prompt.terms?.currentVersion {
                        Text("Last updated: \(version)")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if let error = prompt.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 32)
                .padding(.bottom, 16)
            }
            buttons
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(prompt.isAccepting)
        .task { await prompt.loadIfNeeded() }
        .sheet(isPresented: $showFullTerms) {
            SafariView(url: Self.termsURL).ignoresSafeArea()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 40))
                .foregroundStyle(.blue)
                .accessibilityHidden(true)
            Text("Terms of Use")
                .font(.system(size: 28, weight: .bold))
            Text("Please read and agree to the DR. DUMBBELL Terms of Use. You'll need to agree before you can post or add a bio.")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
        }
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("There is no tolerance for objectionable content or abusive users.")
                .font(.system(size: 16, weight: .semibold))
            rule("person.fill.xmark", "Don't harass, bully, threaten or attack anyone, or post hateful, sexually explicit or violent content.")
            rule("flag.fill", "You can report any post or user, and block anyone. Reports are reviewed within 24 hours.")
            rule("trash.fill", "Content that breaks the rules is removed, and the account that posted it can be removed.")
        }
        .padding(16)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func rule(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 15))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            Button {
                Task { await prompt.accept() }
            } label: {
                Group {
                    if prompt.isAccepting || prompt.isLoading {
                        ProgressView().tint(.white)
                    } else {
                        Text("Agree")
                    }
                }
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .disabled(prompt.terms == nil || prompt.isAccepting || prompt.isLoading)

            if prompt.terms == nil && !prompt.isLoading {
                Button("Try Again") { Task { await prompt.loadIfNeeded() } }
                    .font(.system(size: 17))
            }

            Button("Not Now") { prompt.decline() }
                .font(.system(size: 17))
                .disabled(prompt.isAccepting)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 16)
    }
}

/// `/terms` in an in-app Safari view.
private struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
