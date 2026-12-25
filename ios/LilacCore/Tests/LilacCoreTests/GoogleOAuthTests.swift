import Foundation
import Testing
@testable import LilacCore

private let client = "123-abc.apps.googleusercontent.com"
private func oauth() -> GoogleOAuth { GoogleOAuth(clientID: client, state: "S1", nonce: "N1", verifier: "V1")! }

private func reply(_ claims: String) -> Data {
    Data(#"{"access_token":"x","id_token":"e30.\#(GoogleOAuth.encode(Data(claims.utf8))).sig"}"#.utf8)
}
private func claims(aud: String = client, nonce: String = "N1", iss: String = "https://accounts.google.com", email: String = #","email":"a@example.com","email_verified":true"#) -> Data {
    reply(#"{"iss":"\#(iss)","aud":"\#(aud)","nonce":"\#(nonce)"\#(email)}"#)
}

@Suite struct GoogleOAuthTests {
    @Test func pkceKnownVector() {
        // RFC 7636, appendix B.
        #expect(GoogleOAuth.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func needsARealClientID() {
        for bad in [nil, "", " ", "$(NUVEN_GOOGLE_CLIENT_ID)", ".apps.googleusercontent.com", "a b.apps.googleusercontent.com", "123"] { #expect(GoogleOAuth(clientID: bad) == nil) }
        #expect(GoogleOAuth(clientID: client)?.callbackScheme == "com.googleusercontent.apps.123-abc")
        // The build may keep the id without Google's ending.
        #expect(GoogleOAuth(clientID: "123-abc")?.clientID == client)
        #expect(GoogleOAuth(clientID: "123-abc")?.callbackScheme == "com.googleusercontent.apps.123-abc")
    }

    @Test func everyTryHasItsOwnSecrets() throws {
        let a = try #require(GoogleOAuth(clientID: client)), b = try #require(GoogleOAuth(clientID: client))
        #expect(Set([a.state, a.nonce, a.verifier, b.state, b.nonce, b.verifier]).count == 6)
        #expect((43...128).contains(a.verifier.count))
    }

    @Test func signInAddressCarriesTheChallengeNotTheVerifier() throws {
        let url = oauth().signInURL
        let items = Dictionary(uniqueKeysWithValues: try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems).map { ($0.name, $0.value) })
        #expect(url.host == "accounts.google.com" && items["code_challenge"] == GoogleOAuth.challenge("V1") && items["code_challenge_method"] == "S256")
        #expect(items["state"] == "S1" && items["nonce"] == "N1" && items["redirect_uri"] == "com.googleusercontent.apps.123-abc:/oauth2redirect")
        #expect(!url.absoluteString.contains("V1"))
    }

    @Test func callbackMustAnswerThisSignIn() throws {
        let base = "com.googleusercontent.apps.123-abc:/oauth2redirect"
        #expect(try oauth().code(from: URL(string: base + "?state=S1&code=4%2Fxyz")!) == "4/xyz")
        for (query, failure) in [("?state=other&code=c", GoogleOAuth.Failure.mismatch), ("?code=c", .mismatch), ("?state=S1&error=access_denied", .declined), ("?state=S1", .declined)] {
            #expect(throws: failure) { try oauth().code(from: URL(string: base + query)!) }
        }
        #expect(throws: GoogleOAuth.Failure.mismatch) { try oauth().code(from: URL(string: "lilac:/oauth2redirect?state=S1&code=c")!) }
    }

    @Test func tokenBodyIsFormEncoded() {
        let body = String(decoding: oauth().tokenBody(code: "4/a+b&c=d"), as: UTF8.self)
        #expect(body.contains("code=4%2Fa%2Bb%26c%3Dd&code_verifier=V1&grant_type=authorization_code"))
        #expect(body.contains("redirect_uri=com.googleusercontent.apps.123-abc%3A%2Foauth2redirect"))
    }

    @Test func tokenMustBeForThisAppAndThisTry() throws {
        #expect(try oauth().account(from: claims()).email == "a@example.com")
        for bad in [claims(aud: "someone-else"), claims(nonce: "old"), claims(iss: "https://example.com")] {
            #expect(throws: GoogleOAuth.Failure.mismatch) { try oauth().account(from: bad) }
        }
        for email in ["", #","email":"a@example.com""#, #","email":"a@example.com","email_verified":false"#] {
            #expect(throws: GoogleOAuth.Failure.noEmail) { try oauth().account(from: claims(email: email)) }
        }
        #expect(try oauth().account(from: claims(email: #","email":"a@example.com","email_verified":"true""#)).email == "a@example.com")
        for junk in [Data(), Data("{}".utf8), Data(#"{"id_token":"abc"}"#.utf8), reply("not json")] {
            #expect(throws: GoogleOAuth.Failure.unreadable) { try oauth().account(from: junk) }
        }
    }

    @Test func aNewNuvenAccountIsNeverAConnection() {
        func read(_ s: String, _ code: Int = 200) -> NuvenGoogleReply { NuvenGoogleReply(Data(s.utf8), code: code) }
        #expect(read(#"{"token":"t","is_new_user":false}"#) == .connected(token: "t"))
        #expect(read(#"{"token":"t","is_new_user":true,"profile":{"email":"a@example.com"}}"#) == .newAccount)
        #expect(read(#"{"token":"t"}"#) == .unreadable && read(#"{"is_new_user":false}"#) == .unreadable && read("<html>") == .unreadable)
        #expect(read(#"{"message":"Invalid token or verification failed"}"#, 401) == .refused(message: "Invalid token or verification failed"))
        #expect(read("oops", 500) == .refused(message: nil))
    }
}
