import SwiftUI

struct ChannelNestSettings: View {
    @Binding var preferences: ViewingPreferences
    let videos: [FeedVideo]
    let profileID: String
    let reload: () -> Void
    @State private var clear = false
    @State private var result = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Profile") {
                    NavigationLink {
                        ViewingSettings(preferences: $preferences, videos: videos, profileID: profileID, reload: reload)
                    } label: { Label("Viewing settings", systemImage: "slider.horizontal.3") }
                    NavigationLink {
                        ParentDashboard(preferences: $preferences, videos: videos)
                    } label: { Label("Parent dashboard", systemImage: "chart.bar") }
                    NavigationLink {
                        ParentPIN(setup: true) {}
                    } label: { Label("Parent PIN", systemImage: "lock.shield") }
                }
                Section {
                    Button("Clear cached feed and images", systemImage: "trash") { clear = true }
                    if !result.isEmpty { Text(result).font(.footnote) }
                } footer: {
                    Text("Clears this profile’s saved feed and shared image caches. Favorites, history and profile settings stay on the device.")
                }
                Section("Help") {
                    NavigationLink { AboutChannelNest() } label: { Label("About ChannelNest", systemImage: "info.circle") }
                    if let url = URL(string: "https://csensoft1.github.io/PersonalTube/support.html") {
                        Link("Support and feedback", destination: url)
                    }
                }
            }
            .navigationTitle("Settings")
            .toolbar { Button("Done") { dismiss() } }
            .confirmationDialog("Clear cached data?", isPresented: $clear) {
                Button("Clear cache", role: .destructive) {
                    Task {
                        do {
                            try await AppDB.shared.clearFeedCache(profileID: profileID)
                            VideoThumbnail.clearCache()
                            URLCache.shared.removeAllCachedResponses()
                            result = String(localized: "Cache cleared. The current feed stays visible until you leave.")
                        } catch { result = error.localizedDescription }
                    }
                }
            }
        }
    }
}

struct AboutChannelNest: View {
    var body: some View {
        List {
            Section {
                Label("ChannelNest", systemImage: "play.rectangle.fill").font(.title.bold())
                Text("Watch what matters.")
                let info = Bundle.main.infoDictionary
                let version = info?["CFBundleShortVersionString"] as? String ?? ""
                let build = info?["CFBundleVersion"] as? String ?? ""
                LabeledContent("Version", value: "\(version) (\(build))")
            }
            Section("Getting started") {
                Text("Create a profile, select channels or playlists, then pull down to refresh. Tap a video to play it.")
                Text("Use the video menu to save, block or report it. Use Settings to approve channels and set viewing hours. Lock the profile to protect those settings.")
                Text("Viewing limits apply only inside ChannelNest. Embedded videos and links may lead to YouTube.")
                Text("Videos marked Made for Kids or with unknown audience status do not contribute to video history. Time still counts toward the daily limit.")
            }
            Section("Privacy and terms") {
                Text("ChannelNest is an independent app using YouTube API Services.")
                if let url = URL(string: "https://csensoft1.github.io/PersonalTube/privacy.html") { Link("Privacy policy", destination: url) }
                if let url = URL(string: "https://www.youtube.com/t/terms") { Link("YouTube Terms of Service", destination: url) }
                if let url = URL(string: "https://policies.google.com/privacy") { Link("Google Privacy Policy", destination: url) }
            }
        }.navigationTitle("About").navigationBarTitleDisplayMode(.inline)
    }
}
