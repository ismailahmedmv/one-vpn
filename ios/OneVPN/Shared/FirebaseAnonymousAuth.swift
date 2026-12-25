import Foundation

/// Optional, zero-SDK Firebase Anonymous Auth client backed strictly by
/// `ProfileSecretStore` (device-only Apple Keychain).
///
/// Works with zero Analytics/Crashlytics dependencies: when
/// `GoogleService-Info.plist` is bundled locally, it calls Firebase Identity
/// Toolkit directly to mint an anonymous UID/refresh token. When absent (e.g.,
/// public CI or offline builds), it returns `.notConfigured` cleanly while the
/// local 16-digit Anonymous ID continues working.
struct FirebaseAnonymousSession: Codable, Equatable, Sendable {
    let uid: String
    let refreshToken: String
}

enum FirebaseAnonymousAuthError: Error, Equatable, Sendable {
    case notConfigured
    case invalidResponse
    case serverError(statusCode: Int)
}

protocol FirebaseHTTPClient: Sendable {
    func postJSON(url: URL, body: Data) async throws -> (Data, Int)
}

struct URLSessionFirebaseHTTPClient: FirebaseHTTPClient {
    func postJSON(url: URL, body: Data) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = 15

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw FirebaseAnonymousAuthError.invalidResponse
        }
        return (data, http.statusCode)
    }
}

final class FirebaseAnonymousAuthService: @unchecked Sendable {
    private let secretStore: any ProfileSecretStore
    private let httpClient: any FirebaseHTTPClient
    private let apiKeyProvider: () -> String?

    static let uidSecretKey = "firebase.anonymous.uid"
    static let refreshTokenSecretKey = "firebase.anonymous.refreshToken"

    init(
        secretStore: any ProfileSecretStore = KeychainProfileSecretStore(),
        httpClient: any FirebaseHTTPClient = URLSessionFirebaseHTTPClient(),
        apiKeyProvider: @escaping () -> String? = { FirebaseAnonymousAuthService.loadBundledAPIKey() }
    ) {
        self.secretStore = secretStore
        self.httpClient = httpClient
        self.apiKeyProvider = apiKeyProvider
    }

    var isConfigured: Bool {
        guard let key = apiKeyProvider() else { return false }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var currentSession: FirebaseAnonymousSession? {
        guard let uid = secretStore.loadSecret(for: Self.uidSecretKey),
              let token = secretStore.loadSecret(for: Self.refreshTokenSecretKey),
              !uid.isEmpty,
              !token.isEmpty else {
            return nil
        }
        return FirebaseAnonymousSession(uid: uid, refreshToken: token)
    }

    func signInAnonymously() async throws -> FirebaseAnonymousSession {
        guard let apiKey = apiKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty,
              let url = Self.signUpURL(apiKey: apiKey) else {
            throw FirebaseAnonymousAuthError.notConfigured
        }

        let (data, statusCode) = try await httpClient.postJSON(url: url, body: Data("{}".utf8))
        guard (200...299).contains(statusCode) else {
            throw FirebaseAnonymousAuthError.serverError(statusCode: statusCode)
        }

        let session = try Self.parseSignUpResponse(data)
        secretStore.saveSecret(session.uid, for: Self.uidSecretKey)
        secretStore.saveSecret(session.refreshToken, for: Self.refreshTokenSecretKey)
        return session
    }

    func signOut() {
        secretStore.deleteSecret(for: Self.uidSecretKey)
        secretStore.deleteSecret(for: Self.refreshTokenSecretKey)
    }

    static func signUpURL(apiKey: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "identitytoolkit.googleapis.com"
        components.path = "/v1/accounts:signUp"
        components.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        return components.url
    }

    static func parseSignUpResponse(_ data: Data) throws -> FirebaseAnonymousSession {
        struct Payload: Decodable {
            let localId: String
            let refreshToken: String
        }
        guard let decoded = try? JSONDecoder().decode(Payload.self, from: data),
              !decoded.localId.isEmpty,
              !decoded.refreshToken.isEmpty else {
            throw FirebaseAnonymousAuthError.invalidResponse
        }
        return FirebaseAnonymousSession(uid: decoded.localId, refreshToken: decoded.refreshToken)
    }

    static func loadBundledAPIKey(bundle: Bundle = .main) -> String? {
        guard let url = bundle.url(forResource: "GoogleService-Info", withExtension: "plist"),
              let dict = NSDictionary(contentsOf: url) as? [String: Any],
              let key = dict["API_KEY"] as? String,
              !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return key
    }
}
