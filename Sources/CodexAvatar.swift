import Foundation

/// Account pictures only. Agent, repository and workspace images are unrelated to a user's identity.
enum CodexAvatar {
    // Identity claims are decoded locally without a signature check. Never use them as arbitrary
    // download targets, and never persist links containing credentials or signed query parameters.
    private static let imageHosts: Set<String> = [
        "lh3.googleusercontent.com", "lh4.googleusercontent.com",
        "lh5.googleusercontent.com", "lh6.googleusercontent.com",
        "cdn.openai.com", "images.openai.com", "cdn.oaistatic.com",
        "persistent.oaistatic.com", "avatars.githubusercontent.com"
    ]

    static func trustedURL(_ raw: String?) -> String? {
        guard let value = Formatters.sanitizedHTTPSURLString(raw), value.utf8.count <= 2048,
              let url = URLComponents(string: value),
              let host = url.host?.lowercased(), imageHosts.contains(host),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              url.query == nil, url.fragment == nil, url.path.count > 1 else { return nil }
        return value
    }

    static func picture(in claims: [String: Any]) -> String? {
        let profile = claims["https://api.openai.com/profile"] as? [String: Any]
        for source in [claims, profile ?? [:]] {
            for field in ["picture", "avatar_url", "profile_picture_url"] {
                if let picture = trustedURL(source[field] as? String) { return picture }
            }
        }
        return nil
    }

    /// Keep this match transient. A local picture for the same email is never an OpenAI claim.
    static func cachedPeerURL(for account: AccountRecord, among accounts: [AccountRecord]) -> String? {
        guard account.provider == .codex else { return nil }
        let email = account.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }),
              !email.contains(where: { $0.isWhitespace }) else { return nil }
        let peers = accounts.filter {
            $0.provider == .antigravity &&
            $0.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == email
        }
        guard peers.count == 1 else { return nil }
        return Formatters.sanitizedHTTPSURLString(peers[0].avatarURL)
    }

    /// The picture is public. A redirect or auth challenge must never reuse account credentials.
    final class ImageDelegate: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let serverTrust = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
            completionHandler(serverTrust ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
        }
    }
}
