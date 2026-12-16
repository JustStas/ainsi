import Combine
import Foundation
import Security

struct Vault: Codable {
    var host = "urn:uuid:" + UUID().uuidString.lowercased()
    var accounts = [Registration]()
    var selected: String?
    var welcomed = false
    var pendingClient: String?

    /// Retain only the issued client identifier. No unverified subject, code,
    /// or token may become an account or replace the current selection.
    mutating func remember(_ grant: OAuthAttempt.Grant) {
        if !accounts.contains(where: { $0.client == grant.client }) {
            pendingClient = grant.client
        }
    }

    private static let query: [String:Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "Ritm.ChatGPT", kSecAttrAccount as String: "registrations"
    ]
    private static let failure = AuthFailure("Cannot access secure storage. Unlock your device and try again.")

    static func load() throws -> Vault {
        var value: CFTypeRef?
        var filter = query
        filter[kSecReturnData as String] = true
        let status = SecItemCopyMatching(filter as CFDictionary, &value)
        if status == errSecItemNotFound { return Vault() }
        guard status == errSecSuccess, let data = value as? Data else { throw failure }
        return try JSONDecoder().decode(Vault.self, from: data)
    }

    func save() throws {
        let fields: [String:Any] = [
            kSecValueData as String: try JSONEncoder().encode(self),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(Self.query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(Self.query.merging(fields) { _, newer in newer } as CFDictionary, nil)
        }
        if status != errSecSuccess { throw Self.failure }
    }
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class Auth: ObservableObject {
    static let shared = Auth()
    @Published private var vault: Vault?
    @Published private(set) var connected = false
    @Published private(set) var busy = false

    #if targetEnvironment(simulator)
    @Published private(set) var macSignInURL: URL?
    private var macBrowser: AuthBrowser?
    func cancelMacSignIn() { macBrowser?.cancel() }
    #endif

    private let http = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private var refresh: Task<String, Error>?
    var hasPendingRegistration: Bool { vault?.pendingClient != nil }
    var accounts: [Registration] { vault?.accounts ?? [] }
    var active: Registration? { accounts.first { $0.client == vault?.selected } }

    private init() {
        vault = try? Vault.load()
        connected = active?.credentials != nil
    }

    private func save(_ value: Vault) throws {
        try value.save()
        if let previous = vault?.selected, previous != value.selected ||
            (connected && value.accounts.first(where: { $0.client == previous })?.credentials == nil) {
            AnalysisConsent.shared.revoke()
        }
        vault = value
        connected = active?.credentials != nil
    }

    private func replace(_ record: Registration) throws {
        guard var value = vault else { throw AuthFailure.validation }
        if let idx = value.accounts.firstIndex(where: { $0.client == record.client }) {
            guard value.accounts[idx].subject == record.subject else { throw AuthFailure.validation }
            value.accounts[idx] = record
        } else {
            value.accounts.append(record)
        }
        if value.pendingClient == record.client { value.pendingClient = nil }
        value.selected = record.client
        if record.credentials != nil { value.welcomed = true }
        try save(value)
    }

    private func lock() throws {
        guard !busy else { throw AuthFailure("Wait for sign-in or session renewal to finish.") }
        busy = true
    }

    func signIn(previous: Registration? = nil, startNew: Bool = false, onMac: Bool = false) async throws -> Bool {
        try lock()
        defer { busy = false }
        var current = try vault ?? Vault.load()
        try save(current)
        let pending = previous == nil && !startNew ? current.pendingClient : nil
        let browser = AuthBrowser()
        #if targetEnvironment(simulator)
        if onMac {
            macBrowser = browser
            browser.showMacURL = { [weak self] url in self?.macSignInURL = url }
        }
        defer {
            macSignInURL = nil
            macBrowser = nil
        }
        #endif
        let grant = try await browser.authorize(hostID: current.host, previous: previous, pendingClient: pending)
        #if targetEnvironment(simulator)
        macSignInURL = nil
        #endif
        current.remember(grant)
        try save(current)
        let account = try await exchange(client: grant.client, form: grant.form, previous: previous, nonce: grant.nonce)
        try replace(account)
        return !current.welcomed
    }

    func token() async throws -> String {
        if let refresh { return try await refresh.value }
        guard connected, let user = active, let tokens = user.credentials else {
            throw AuthFailure("Connect ChatGPT to analyse food.")
        }
        try lock()
        defer { busy = false }
        if tokens.expires.timeIntervalSinceNow > 60 { return tokens.access }
        let job = Task {
            do {
                let next = try await self.exchange(client: user.client, form: [
                    "grant_type":"refresh_token", "client_id":user.client, "refresh_token":tokens.refresh,
                    "resource":OAuthAttempt.resource
                ], previous: user)
                try self.replace(next)
                return next.credentials!.access
            } catch let error as AuthFailure where error.message == AuthFailure.grant.message {
                var expired = user
                expired.credentials = nil
                try self.replace(expired)
                throw error
            }
        }
        refresh = job
        defer { refresh = nil }
        return try await job.value
    }

    private func request(_ path: String, form: [String:String]? = nil) async throws -> Data {
        var request = URLRequest(url: URL(string: OAuthAttempt.issuer + path)!, timeoutInterval: 25)
        if let form {
            request.httpMethod = "POST"
            request.httpBody = Data(OAuthAttempt.encoded(form).utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await http.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            if let payload = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
               payload["error"] as? String == "invalid_grant" {
                throw AuthFailure(AuthFailure.grant.message, httpStatus: code)
            }
            throw AuthFailure("OpenAI sign-in returned code \(code). Try again.", httpStatus: code)
        }
        return data
    }

    private func exchange(client: String, form: [String:String], previous: Registration?, nonce: String? = nil) async throws -> Registration {
        struct Tokens: Decodable {
            let access_token: String
            let refresh_token: String
            let id_token: String?
            let expires_in: Double
            let token_type: String
            let scope: String?
        }
        let keys = try await request("/.well-known/jwks.json")
        let data = try await request("/api/accounts/oauth/token", form: form)
        guard let result = try? JSONDecoder().decode(Tokens.self, from: data),
              !result.access_token.isEmpty, !result.refresh_token.isEmpty, result.expires_in > 0,
              result.token_type.lowercased() == "bearer" else { throw AuthFailure.validation }
        let retained = nonce == nil ? previous?.credentials : nil
        let scope = result.scope ?? retained?.scope ?? ""
        guard scope.split(separator: " ").contains("chatgpt.tokens.use.direct") else { throw AuthFailure.permission }
        var record: Registration
        let identity: String
        if let id = result.id_token {
            record = try IdentityToken.verify(id, jwks: keys, client: client, nonce: nonce)
            identity = id
        } else if let previous, let retained {
            record = previous
            identity = retained.identity
        } else { throw AuthFailure.validation }
        if let previous, previous.subject != record.subject { throw AuthFailure.validation }
        record.credentials = Credentials(access: result.access_token, refresh: result.refresh_token,
                                         identity: identity, expires: Date().addingTimeInterval(result.expires_in), scope: scope)
        return record
    }

    func signOut() async throws {
        guard var record = active, let tokens = record.credentials else { return }
        try lock()
        defer { busy = false }
        var revoked = false
        for attempt in 0..<2 {
            if attempt == 1 { try? await Task.sleep(for: .seconds(1)) }
            // Pinned revocation endpoint from OpenAI's OIDC discovery document.
            if (try? await request("/api/accounts/oauth/revoke", form: [
                "client_id":record.client, "token_type_hint":"refresh_token", "token":tokens.refresh
            ])) != nil { revoked = true; break }
        }
        record.credentials = nil
        try replace(record)
        if !revoked {
            throw AuthFailure("You’ve signed out on this device. We couldn’t confirm that access was revoked. Disconnect Ainsi in ChatGPT settings. Older connections may appear under a previous name.")
        }
    }
}
