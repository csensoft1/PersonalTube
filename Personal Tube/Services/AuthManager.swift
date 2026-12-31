import Foundation
import GoogleSignIn
import Observation
import CryptoKit
import WebKit
import UserNotifications

@MainActor @Observable
final class AuthManager {
    private(set) var state: AuthState = .checking
    private(set) var signingIn = false

    private(set) var account = ""
    private(set) var email = ""

    private func activate(_ user: GIDGoogleUser) async throws {
        guard let id = user.userID, !id.isEmpty else { throw YTAPIError.noAccessToken }
        let key = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        await AppDB.selectAccount(key)
        account = key
        email = user.profile?.email ?? ""
        state = .signedIn
    }

    func bootstrap() async {
        do {
            let user = try await GIDSignIn.sharedInstance.restorePreviousSignIn()
            guard AuthState.authorized(scopes: user.grantedScopes) else { signOut(); return }
            try await activate(user)
        } catch {
            state = .signedOut
        }
    }

    func signIn(presentingVC: UIViewController) {
        guard !signingIn else { return }
        guard let clientID = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String else {
            state = .error(String(localized: "Missing Google client configuration."))
            return
        }
        signingIn = true
        Task {
            defer { signingIn = false }
            let service = GIDSignIn.sharedInstance
            service.configuration = GIDConfiguration(clientID: clientID)
            do {
                let scope = AuthState.youtubeScope
                let result = try await service.signIn(withPresenting: presentingVC, hint: nil, additionalScopes: [scope])
                guard AuthState.authorized(scopes: result.user.grantedScopes) else {
                    signOut()
                    state = .error(String(localized: "Allow read access to YouTube to load your library."))
                    return
                }
                try await activate(result.user)
            } catch {
                state = .error(error.localizedDescription)
            }
        }
    }

    private(set) var erasing = false

    func erase(allAccounts: Bool, revoke: Bool) async throws {
        guard !erasing, !account.isEmpty, !UserDefaults.standard.bool(forKey: "profileLocked") else { return }
        erasing = true
        defer { erasing = false }
        let db = AppDB.shared
        let defaults = UserDefaults.standard
        let center = UNUserNotificationCenter.current()
        do {
            let ids = try await db.eraseAccount()
            center.removeDeliveredNotifications(withIdentifiers: ids)
            center.removePendingNotificationRequests(withIdentifiers: ids)
            defaults.removeObject(forKey: "selectedProfileId." + account)
            if allAccounts {
                try await db.eraseOtherAccounts()
                try KeychainStore().removePIN()
                let prefixes = ["viewing.", "lastFeed.", "syncFolder.", "syncBase.", "selectedProfileId."]
                let keys = ["legacyOwner", "selectedProfileId", "profileLocked", "parentPINEnabled", "pinAttempts", "pinDelay", "libraryShortcut"]
                for key in defaults.dictionaryRepresentation().keys where keys.contains(key) || prefixes.contains(where: key.hasPrefix) {
                    defaults.removeObject(forKey: key)
                }
                center.removeAllDeliveredNotifications()
                center.removeAllPendingNotificationRequests()
            }
            VideoThumbnail.clearCache()
            URLCache.shared.removeAllCachedResponses()
            await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            if revoke { try await GIDSignIn.sharedInstance.disconnect() }
            signOut()
        } catch {
            await AppDB.selectAccount(account)
            throw error
        }
    }

    func signOut() {
        YouTubeAPI.shared.resetSession()
        VideoThumbnail.clearCache()
        GIDSignIn.sharedInstance.signOut()
        account = ""
        email = ""
        state = .signedOut
    }

    static func freshToken() async throws -> String {
        guard let user = GIDSignIn.sharedInstance.currentUser else { throw YTAPIError.noAccessToken }
        let refreshed = try await user.refreshTokensIfNeeded()
        guard refreshed.userID == GIDSignIn.sharedInstance.currentUser?.userID else {
            throw YTAPIError.noAccessToken
        }
        return refreshed.accessToken.tokenString
    }
}
