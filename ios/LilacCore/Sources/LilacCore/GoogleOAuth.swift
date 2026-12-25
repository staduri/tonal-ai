import CryptoKit
import Foundation

/// One Google sign-in for a native app: authorization code with PKCE. Holds that try's secrets, so make a new one each time.
public struct GoogleOAuth: Sendable {
    public enum Failure: LocalizedError, Equatable {
        case declined, mismatch, noEmail, unreadable
        public var errorDescription: String? {
            switch self {
            case .declined: "Google didn't finish the sign-in. Try again."
            case .mismatch: "That Google sign-in didn't match the one Lilac started, so it wasn't used. Try again."
            case .noEmail: "Google didn't share a confirmed email address, and Nuven needs one."
            case .unreadable: "Google sent something Lilac didn't understand."
            }
        }
    }

    public struct Account: Hashable, Sendable {
        public var email: String
        public var idToken: String
    }

    public static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    private static let suffix = ".apps.googleusercontent.com"

    public let clientID: String
    public let callbackScheme: String
    let state: String
    let nonce: String
    let verifier: String

    /// Nil when the build has no usable client id.
    public init?(clientID raw: String?) {
        self.init(clientID: raw, state: Self.random(), nonce: Self.random(), verifier: Self.random())
    }

    init?(clientID raw: String?, state: String, nonce: String, verifier: String) {
        // Kept with or without Google's ending.
        guard let id = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let name = id.hasSuffix(Self.suffix) ? String(id.dropLast(Self.suffix.count)) : id
        guard name.contains("-"), name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        clientID = name + Self.suffix
        callbackScheme = "com.googleusercontent.apps.\(name)"
        (self.state, self.nonce, self.verifier) = (state, nonce, verifier)
    }

    private var redirect: String { "\(callbackScheme):/oauth2redirect" }

    /// Asks for the email address only, and always lets the person pick the account.
    public var signInURL: URL {
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            .init(name: "client_id", value: clientID), .init(name: "redirect_uri", value: redirect), .init(name: "response_type", value: "code"),
            .init(name: "scope", value: "openid email"), .init(name: "state", value: state), .init(name: "nonce", value: nonce),
            .init(name: "code_challenge", value: Self.challenge(verifier)), .init(name: "code_challenge_method", value: "S256"),
            .init(name: "prompt", value: "select_account"),
        ]
        return c.url!
    }

    /// The one-time code from the page Google returns to, only if it answers this sign-in.
    public func code(from callback: URL) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        guard callback.scheme?.lowercased() == callbackScheme.lowercased(), value("state") == state else { throw Failure.mismatch }
        guard value("error") == nil, let code = value("code"), !code.isEmpty else { throw Failure.declined }
        return code
    }

    /// Form body for `tokenURL`. A code works once, so never send it twice.
    public func tokenBody(code: String) -> Data {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let fields = [("client_id", clientID), ("code", code), ("code_verifier", verifier), ("grant_type", "authorization_code"), ("redirect_uri", redirect)]
        return Data(fields.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: safe) ?? "")" }.joined(separator: "&").utf8)
    }

    /// Reads Google's reply. The token came straight from Google over TLS and Nuven checks its signature; here it must be
    /// for this app and this sign-in.
    public func account(from reply: Data) throws -> Account {
        struct Reply: Decodable { var id_token: String }
        struct Claims: Decodable {
            var iss: String, aud: String
            var nonce: String?, email: String?
            var verified: Bool
            enum Key: String, CodingKey { case iss, aud, nonce, email, email_verified }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: Key.self)
                iss = try c.decode(String.self, forKey: .iss)
                aud = try c.decode(String.self, forKey: .aud)
                nonce = try c.decodeIfPresent(String.self, forKey: .nonce)
                email = try c.decodeIfPresent(String.self, forKey: .email)
                verified = (try? c.decode(Bool.self, forKey: .email_verified)) ?? ((try? c.decode(String.self, forKey: .email_verified)) == "true")
            }
        }
        guard let token = try? JSONDecoder().decode(Reply.self, from: reply).id_token else { throw Failure.unreadable }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let body = Self.decode(String(parts[1])), let claims = try? JSONDecoder().decode(Claims.self, from: body) else { throw Failure.unreadable }
        guard claims.aud == clientID, claims.nonce == nonce, ["accounts.google.com", "https://accounts.google.com"].contains(claims.iss) else { throw Failure.mismatch }
        guard claims.verified, let email = claims.email, email.contains("@") else { throw Failure.noEmail }
        return Account(email: email, idToken: token)
    }

    static func challenge(_ verifier: String) -> String { encode(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    /// 32 bytes from the system's secure generator.
    private static func random() -> String { encode(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })) }

    static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func decode(_ text: String) -> Data? {
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}

/// Nuven's answer to a Google sign-in. It makes an account when it doesn't know the address, which is never what connecting means.
public enum NuvenGoogleReply: Equatable, Sendable {
    case connected(token: String)
    case newAccount
    case refused(message: String?)
    case unreadable

    public init(_ data: Data, code: Int) {
        struct Reply: Decodable { var token: String?; var is_new_user: Bool?; var message: String? }
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        guard code == 200 else {
            self = .refused(message: reply?.message)
            return
        }
        if reply?.is_new_user == true { self = .newAccount }
        else if reply?.is_new_user == false, let token = reply?.token, !token.isEmpty { self = .connected(token: token) }
        else { self = .unreadable }
    }
}
