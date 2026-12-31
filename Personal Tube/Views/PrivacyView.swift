import SwiftUI
import LocalAuthentication

struct PrivacyView: View {
    @Environment(AuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var removal: Removal?
    @State private var error: String?
    @State private var busy = false

    private enum Removal: Identifiable {
        case local, disconnect, device
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Google and YouTube") {
                    Text("ChannelNest uses Google Sign-In and YouTube API Services. Read-only access lets the app load your subscriptions, playlists, liked videos and video details. Loading thumbnails and the embedded player sends network requests to Google or YouTube, including your IP address and device information. YouTube may use cookies and receives playback activity when a video starts, including autoplay.")
                    Text("By using ChannelNest you agree to YouTube’s Terms of Service.")
                    link("YouTube Terms of Service", "https://www.youtube.com/t/terms")
                    link("Google Privacy Policy", "https://policies.google.com/privacy")
                    link("Manage Google account connections", "https://myaccount.google.com/connections")
                }
                Section("On this device") {
                    Text("Profiles, selected sources, photos, viewing history, playback positions, limits and saved videos are saved locally. Signing out keeps these records. Feed caches expire after 29 days when the database is opened or read. Saved lists and history are separate. The parent PIN is stored in Keychain. Face ID and device authentication are handled by the system.")
                    Text("Optional smart features use on-device models. Notifications can show video counts on the Lock Screen. Embedded playback and external YouTube links have separate controls.")
                }
                Section("Sharing and backups") {
                    Text("Exports and Drive sync create readable files containing profile settings, viewing history and sources. Use a private folder. Remove copies separately in Files and on other devices. With your permission the camera scans a one-time QR code. TV sharing encrypts the selected video IDs, titles and channel names for the paired TV.")
                }
                if auth.state == .signedIn {
                    Section {
                        Text(auth.email)
                        LabeledContent("YouTube requests this session", value: YouTubeAPI.shared.requestsThisSession.formatted())
                        Button("Delete this account’s local data", role: .destructive) { removal = .local }
                        Button("Disconnect Google and delete local data", role: .destructive) { removal = .disconnect }
                        Button("Erase all accounts on this device", role: .destructive) { removal = .device }
                        if busy { ProgressView("Working…") }
                        if let error { Text(error).foregroundStyle(.red) }
                    } header: { Text("Data controls") } footer: {
                        Text("Signing out keeps your profiles. Deletion signs you out and clears shared playback caches. Only Disconnect revokes Google access. No action deletes your Google account or YouTube content.")
                    }.disabled(busy)
                }
            }
            .navigationTitle("Privacy policy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.disabled(busy) }
            .interactiveDismissDisabled(busy)
            .confirmationDialog("Permanently remove data?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { action in
                Button("Continue and authenticate", role: .destructive) { remove(action) }
                Button("Cancel", role: .cancel) {}
            } message: { action in
                switch action {
                case .device: Text("All local profiles for every account and the parent PIN will be erased. Exported files and Google permissions remain.")
                case .disconnect: Text("All profiles for this Google account will be erased locally before access is revoked. If offline, revoke access later in Google account connections.")
                case .local: Text("All local profiles for the current account will be erased. Google permissions remain.")
                }
            }
        }
    }

    @ViewBuilder private func link(_ title: LocalizedStringKey, _ path: String) -> some View {
        if let url = URL(string: path) { Link(title, destination: url) }
    }

    private func remove(_ action: Removal) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let context = LAContext()
                guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Confirm permanent data deletion")) else { return }
                try await auth.erase(allAccounts: action == .device, revoke: action == .disconnect)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
