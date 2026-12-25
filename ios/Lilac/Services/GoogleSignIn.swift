import AuthenticationServices
import Foundation
import LilacCore
import SwiftUI

/// Signs in to Google with Nuven's own client id. Google's page opens in the system's sign-in window, which hands the
/// answer straight back, so the return address is never registered with iOS.
enum GoogleSignIn {
    private static var clientID: String? { Bundle.main.object(forInfoDictionaryKey: "LilacNuvenGoogleClient") as? String }

    /// False in a build made without the client id.
    static var isAvailable: Bool { GoogleOAuth(clientID: clientID) != nil }

    /// Nil when the person closed the window.
    @MainActor
    static func account(using session: WebAuthenticationSession) async throws -> GoogleOAuth.Account? {
        guard let google = GoogleOAuth(clientID: clientID) else { throw ServiceError.rejected("This build of Lilac can't sign in with Google.") }
        let callback: URL
        do {
            callback = try await session.authenticate(using: google.signInURL, callback: .customScheme(google.callbackScheme), additionalHeaderFields: [:])
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin { return nil }
        let code = try google.code(from: callback)
        // Once only: a code that was sent can't be used again.
        let (data, status) = try await HTTP.send(HTTP.request("POST", GoogleOAuth.tokenURL, headers: ["Content-Type": "application/x-www-form-urlencoded"], json: google.tokenBody(code: code)))
        guard status == 200 else { throw ServiceError.server("Google", status) }
        return try google.account(from: data)
    }
}
