import SafariServices
import SwiftUI

/// The server's legal pages, served by the Nuxt app at the API base URL.
enum LegalPage: String, Identifiable {
    case termsOfUse = "terms"
    case privacyPolicy = "privacy"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .termsOfUse: "Terms of Use"
        case .privacyPolicy: "Privacy Policy"
        }
    }

    var url: URL { APIConfig.baseURL.appending(path: rawValue) }
}

/// A web page in an in-app Safari view. Present it in a `.sheet` with
/// `.ignoresSafeArea()`.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
