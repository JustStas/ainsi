import XCTest
@testable import Ainsi

final class AuthTests: XCTestCase {
    func testPKCE() {
        XCTAssertEqual(OAuthAttempt.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
                       "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testCallbackRequiresStateAndIssuedClient() throws {
        let auth = OAuthAttempt(port: 1234, hostID: "abc", previous: nil)
        let base = "/auth/callback?code=code&state=" + auth.state
        XCTAssertThrowsError(try auth.callback(base))
        XCTAssertThrowsError(try auth.callback(base + "&client_id=dynamic_agent_client"))
        XCTAssertThrowsError(try auth.callback(base + "&client_id=new&state=a"))
        XCTAssertThrowsError(try auth.callback(base + "a&client_id=new"))
        XCTAssertThrowsError(try auth.callback("https://invalid.com" + base + "&client_id=new"))
        XCTAssertEqual(try auth.callback(base + "&client_id=new").client, "new")
    }

    func testFirstRegistrationUsesCurrentAppNameAndPreservesAppIdentity() throws {
        let name = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
        XCTAssertEqual(name, "Ainsi")
        XCTAssertEqual(Bundle.main.bundleIdentifier, "local.ration.Ritm")
        let auth = OAuthAttempt(port: 1234, hostID: "abc", previous: nil)
        let query = URLComponents(url: auth.url, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(query?.first { $0.name == "agent_name_hint" }?.value, name)
    }

    func testReturningClient() throws {
        let old = Registration(client: "registered", subject: "user", email: nil)
        let auth = OAuthAttempt(port: 3344, hostID: "abc", previous: old)
        let base = "/auth/callback?code=code&state=" + auth.state
        XCTAssertEqual(try auth.callback(base).client, "registered")
        XCTAssertThrowsError(try auth.callback(base + "&client_id=new"))
        XCTAssertThrowsError(try auth.callback(base + "&error=access_denied"))
        XCTAssertFalse(auth.url.absoluteString.contains("agent_name_hint"))
    }
}

import Security

extension AuthTests {
    func testChecksSignatureNonceAudienceIssuerAndExpiration() throws {
        let attributes: [String:Any] = [kSecAttrKeyType as String:kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String:2048]
        let privateKey = try XCTUnwrap(SecKeyCreateRandomKey(attributes as CFDictionary, nil))
        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(privateKey))
        let publicBytes = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, nil)) as Data
        // PKCS #1 RSA 2048 public key, with nine bytes of DER framing before the modulus.
        XCTAssertEqual(Array(publicBytes.prefix(9)), [0x30,0x82,0x01,0x0a,0x02,0x82,0x01,0x01,0x00])
        func b64(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let jwks = try JSONSerialization.data(withJSONObject: ["keys":[[
            "kty":"RSA", "kid":"demo", "n":b64(publicBytes.subdata(in: 9..<265)), "e":"AQAB"
        ]]])
        let claims: [String:Any] = [
            "sub":"user", "aud":"issued", "nonce":"nonce", "exp":Date().timeIntervalSince1970 + 500,
            "iss":"https://auth.openai.com"
        ]
        func testToken(_ changed: [String:Any], tamper: Bool = false) throws -> Registration {
            let header = try b64(JSONSerialization.data(withJSONObject: ["alg":"RS256", "kid":"demo"]))
            let payload = try b64(JSONSerialization.data(withJSONObject: claims.merging(changed) { _, newer in newer }))
            let content = header + "." + payload
            var sig = try XCTUnwrap(SecKeyCreateSignature(privateKey, .rsaSignatureMessagePKCS1v15SHA256,
                                                          Data(content.utf8) as CFData, nil)) as Data
            if tamper { sig[0] ^= 0xff }
            return try IdentityToken.verify(content + "." + b64(sig), jwks: jwks, client: "issued", nonce: "nonce")
        }
        XCTAssertEqual(try testToken([:]).subject, "user")
        XCTAssertThrowsError(try testToken([:], tamper: true))
        XCTAssertThrowsError(try testToken(["nonce":"different"]))
        XCTAssertThrowsError(try testToken(["aud":"other"]))
        XCTAssertThrowsError(try testToken(["iss":"other"]))
        XCTAssertThrowsError(try testToken(["exp":0]))
    }
}

extension AuthTests {
    func testInterruptedFirstSignInRetriesUsingIssuedClientButNoIdentity() throws {
        let old = Registration(client: "existing", subject: "user", email: nil)
        var records = Vault()
        records.accounts = [old]
        records.selected = old.client
        let first = OAuthAttempt(port: 3321, hostID: records.host, previous: nil)
        let grant = try first.callback("/auth/callback?state=" + first.state + "&client_id=issued&code=unused")
        records.remember(grant)
        let restored = try JSONDecoder().decode(Vault.self, from: JSONEncoder().encode(records))
        XCTAssertEqual(restored.selected, "existing")
        XCTAssertEqual(restored.accounts.count, 1)
        XCTAssertEqual(restored.pendingClient, "issued")
        let retry = OAuthAttempt(port: 3145, hostID: restored.host, previous: nil, pendingClient: restored.pendingClient)
        let query = try XCTUnwrap(URLComponents(url: retry.url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.first(where: { $0.name == "client_id" })?.value, "issued")
        XCTAssertFalse(query.contains(where: { ["agent_name_hint", "id_token_hint", "login_hint"].contains($0.name) }))
        XCTAssertNotEqual(retry.state, first.state)
        let path = "/auth/callback?state=" + retry.state + "&code=fresh"
        XCTAssertThrowsError(try retry.callback(path + "&client_id=different"))
        XCTAssertEqual(try retry.callback(path).client, "issued")
    }
}

extension AuthTests {
    func testSharedBrowserLinkContainsNoIdentityOrVerifier() throws {
        let credentials = Credentials(access: "privateAccess", refresh: "privateRefresh", identity: "privateID", expires: Date(), scope: "")
        let old = Registration(client: "existing", subject: "privateSubject", email: "privateEmail", credentials: credentials)
        let attempt = OAuthAttempt(port: 3321, hostID: "host", previous: old)
        XCTAssertTrue(attempt.url.absoluteString.contains("id_token_hint="))
        let macURL = attempt.authorizeURL(includeHints: false)
        let values = try XCTUnwrap(URLComponents(url: macURL, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertFalse(macURL.absoluteString.contains("private"))
        XCTAssertFalse(macURL.absoluteString.contains(attempt.verifier))
        XCTAssertEqual(values.first { $0.name == "client_id" }?.value, "existing")
        XCTAssertEqual(values.first { $0.name == "redirect_uri" }?.value, "http://127.0.0.1:3321/auth/callback")
        XCTAssertEqual(values.first { $0.name == "state" }?.value, attempt.state)
    }
}
