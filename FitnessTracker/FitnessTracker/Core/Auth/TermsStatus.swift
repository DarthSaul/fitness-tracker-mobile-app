import Foundation

/// The caller's Terms of Use acceptance: `terms` on `GET`/`PATCH /api/auth/me`,
/// and the `200` body of `POST /api/terms/accept`. Server contract:
/// `docs/API_CONTRACT_TERMS_OF_USE.md` in the server repo.
///
/// Decide with `accepted` alone. `currentVersion` is an opaque string (an ISO
/// date today): compare it for equality, never parse or order it.
nonisolated struct TermsStatus: Codable, Sendable, Equatable {
    /// The version to show and accept. Also the `/terms` page's "Last updated".
    let currentVersion: String
    /// The version last accepted, or nil if never.
    let acceptedVersion: String?
    /// ISO 8601 time of that acceptance. Informational only.
    let acceptedAt: String?
    /// `acceptedVersion == currentVersion`.
    let accepted: Bool
}
