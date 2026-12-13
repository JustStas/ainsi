import Foundation
import CryptoKit
import Security

struct AuthFailure: LocalizedError {
    let message: String
    let httpStatus: Int?
    init(_ message: String, httpStatus: Int? = nil) {
        self.message = message
        self.httpStatus = httpStatus
    }
    var errorDescription: String? { message }
    static let validation = AuthFailure("Could not verify your ChatGPT account. Sign in again.")
    static let permission = AuthFailure("Access to your ChatGPT plan was denied. Check your feature access and permissions in ChatGPT.")
    static let grant = AuthFailure("Your session has expired or been revoked. Sign in again.")
}

struct Registration: Codable, Identifiable {
    let client: String
    let subject: String
    let email: String?
    var credentials: Credentials?
    var id: String { client }
}

struct Credentials: Codable {
    let access: String
    let refresh: String
    let identity: String
    let expires: Date
    let scope: String
}

private extension Data {
    var encodedURL: String {
        base64EncodedString().replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }

    init(urlEncoded value: String) throws {
        let base = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: base + String(repeating: "=", count: (4-base.count%4)%4)) else {
            throw AuthFailure.validation
        }
        self = data
    }
}

struct OAuthAttempt {
    static let issuer = "https://auth.openai.com"
    static let resource = "https://api.openai.com/v1"
    static let firstClient = "dynamic_agent_client"

    let port: UInt16
    let hostID: String
    let previous: Registration?
    var pendingClient: String? = nil
    private var expectedClient: String? { previous?.client ?? pendingClient }
    let state = random()
    let nonce = random()
    let verifier = random()

    private static func random() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.encodedURL
    }

    static func challenge(_ verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).encodedURL
    }

    static func encoded(_ values: [String:String]) -> String {
        var query = URLComponents()
        query.queryItems = values.map { URLQueryItem(name: $0.key, value: $0.value) }
        return (query.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
    }

    var redirect: String { "http://127.0.0.1:\(port)/auth/callback" }
    var url: URL { authorizeURL(includeHints: true) }

    func authorizeURL(includeHints: Bool) -> URL {
        var params = [
            "client_id":expectedClient ?? Self.firstClient, "ext_agent_host_id":hostID,
            "response_type":"code", "redirect_uri":redirect, "resource":Self.resource,
            "scope":"openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
            "state":state, "nonce":nonce, "code_challenge_method":"S256",
            "code_challenge":Self.challenge(verifier)
        ]
        if includeHints, let previous {
            params["login_hint"] = previous.email
            params["id_token_hint"] = previous.credentials?.identity
        } else if expectedClient == nil {
            params["agent_name_hint"] = "Ainsi"
        }
        return URL(string: Self.issuer + "/api/accounts/authorize?" + Self.encoded(params))!
    }

    struct Grant {
        let client: String
        let form: [String:String]
        let nonce: String
    }

    func callback(_ path: String) throws -> Grant {
        guard path.hasPrefix("/auth/callback?"), let values = URLComponents(string: path)?.queryItems,
              Set(values.map(\.name)).count == values.count else { throw AuthFailure.validation }
        let query = Dictionary(uniqueKeysWithValues: values.map { ($0.name, $0.value ?? "") })
        guard query["state"] == state else { throw AuthFailure.validation }
        if let error = query["error"] {
            if error == "access_denied" { throw AuthFailure.permission }
            throw AuthFailure("ChatGPT declined the request. Sign in again.")
        }
        guard let code = query["code"], !code.isEmpty,
              let client = query["client_id"] ?? expectedClient, !client.isEmpty,
              client != Self.firstClient, expectedClient == nil || client == expectedClient else {
            throw AuthFailure.validation
        }
        return Grant(client: client, form: [
            "grant_type":"authorization_code", "client_id":client, "code":code,
            "code_verifier":verifier, "redirect_uri":redirect, "resource":Self.resource
        ], nonce: nonce)
    }
}

// Verify RS256 using an RSA key from the issuer's pinned JWKS endpoint.
enum IdentityToken {
    static func verify(_ token: String, jwks: Data, client: String, nonce: String?) throws -> Registration {
        let parts = token.components(separatedBy: ".")
        guard parts.count == 3,
              let header = try JSONSerialization.jsonObject(with: Data(urlEncoded: parts[0])) as? [String:Any],
              header["alg"] as? String == "RS256",
              let kid = header["kid"] as? String,
              let doc = try JSONSerialization.jsonObject(with: jwks) as? [String:Any],
              let keys = doc["keys"] as? [[String:Any]],
              let key = keys.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }),
              let n = key["n"] as? String, let e = key["e"] as? String else { throw AuthFailure.validation }

        let derKey = try der(0x30, integer(n) + integer(e))
        let attrs = [kSecAttrKeyType as String:kSecAttrKeyTypeRSA, kSecAttrKeyClass as String:kSecAttrKeyClassPublic]
        guard let pub = SecKeyCreateWithData(derKey as CFData, attrs as CFDictionary, nil),
              SecKeyVerifySignature(pub, .rsaSignatureMessagePKCS1v15SHA256,
                                    Data((parts[0] + "." + parts[1]).utf8) as CFData,
                                    try Data(urlEncoded: parts[2]) as CFData, nil),
              let claims = try JSONSerialization.jsonObject(with: Data(urlEncoded: parts[1])) as? [String:Any],
              claims["iss"] as? String == OAuthAttempt.issuer,
              (claims["aud"] as? String == client || (claims["aud"] as? [String])?.contains(client) == true),
              (claims["azp"] as? String ?? client) == client,
              let expiration = claims["exp"] as? Double, expiration > Date().timeIntervalSince1970,
              (claims["nbf"] as? Double ?? 0) <= Date().timeIntervalSince1970 + 60,
              nonce == nil || claims["nonce"] as? String == nonce,
              let sub = claims["sub"] as? String, !sub.isEmpty else { throw AuthFailure.validation }

        return Registration(client: client, subject: sub, email: claims["email"] as? String)
    }

    private static func integer(_ value: String) throws -> Data {
        var data = try Data(urlEncoded: value)
        if (data.first ?? 0) >= 128 { data.insert(0, at: 0) }
        return der(2, data)
    }

    private static func der(_ tag: UInt8, _ data: Data) -> Data {
        if data.count < 128 { return Data([tag, UInt8(data.count)]) + data }
        let length = withUnsafeBytes(of: data.count.bigEndian) { Array($0.drop(while: { $0 == 0 })) }
        return Data([tag, 128 + UInt8(length.count)] + length) + data
    }
}
