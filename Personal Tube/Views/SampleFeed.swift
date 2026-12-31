import SwiftUI

private struct SampleProfile: Identifiable {
    let id = UUID()
    var name: String
    var channels: Set<String>
    var playlists: Set<String> = []
    var preferences = ViewingPreferences()

    var feed: [FeedVideo] {
        SampleCatalog.all.filter { video in
            channels.contains(video.channelTitle) || playlists.contains { SampleCatalog.collections[$0]?.contains(video.id) == true }
        }
    }
}

enum SampleCatalog {
    static let channels = ["Orbit Lab", "Field Notes", "Form Studio"]
    static let collections = ["After dark": ["demo0", "demo4", "demo6"], "Weekend picks": ["demo1", "demo2", "demo3", "demo5"]]
    static let all: [FeedVideo] = {
        let titles = ["Saturn’s rings", "Last light in the valley", "A spiral in motion", "The ice giants", "Midnight in the mountains", "Patterns in a sunflower", "A moon in orbit", "Morning on the ridge", "Drawing with circles"]
        return titles.enumerated().map { i, title in
            FeedVideo(id: "demo\(i)", title: title, channelTitle: channels[i % 3],
                      publishedAt: Date.now.addingTimeInterval(Double(-i) * 86400), thumbnailURL: nil,
                      duration: 75 + 17 * i, channelId: channels[i % 3], language: "en",
                      summarySource: "A silent animated study of " + title, category: "27", madeForKids: false, checkedAt: .now)
        }
    }()

    fileprivate static func profiles() -> [SampleProfile] {
        var main = SampleProfile(name: "Explorer", channels: Set(channels))
        main.preferences.library.grid = true
        main.preferences.library.later = [all[1], all[3], all[5]]
        main.preferences.library.favorites = [all[2], all[4]]
        main.preferences.library.queue = [all[3], all[5]]
        main.preferences.library.feeds = ["Nature": "valley, ridge, mountains", "Space": "rings, giants, orbit"]
        main.preferences.minutes = 60
        for (i, minutes) in [18, 34, 22, 42, 27, 36, 14].enumerated() {
            let day = Calendar.current.date(byAdding: .day, value: i - 6, to: .now) ?? .now
            main.preferences.accountForPlayback(seconds: minutes * 60, now: day)
        }
        main.preferences.record(all[4], position: 50, elapsed: 0)
        main.preferences.record(all[0], position: 24, elapsed: 0)
        var family = SampleProfile(name: "Family", channels: ["Field Notes"], playlists: ["After dark"])
        family.preferences.avatar = "leaf.fill"
        family.preferences.tint = 3
        family.preferences.minutes = 30
        return [main, family]
    }
}

struct SampleFeed: View {
    @Environment(\.dismiss) private var dismiss
    @State private var profiles = SampleCatalog.profiles()
    @State private var index = 0
    @State private var manage = false
    @State private var dashboard = false
    @State private var locked = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("Preview · Local animations and sample data reset on exit")
                    .font(.caption).foregroundStyle(.secondary)
                VideoPlayerWithListView(videos: profiles[index].feed, preferences: $profiles[index].preferences,
                                        locked: locked, sample: true) { manage = true }
                    .id(profiles[index].id)
            }
            .navigationTitle(profiles[index].name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Exit preview") { dismiss() }.accessibilityIdentifier("exitPreview")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Parent dashboard", systemImage: "chart.bar") { dashboard = true }
                        .disabled(locked).accessibilityIdentifier("demoDashboard")
                    Button(locked ? "Unlock preview" : "Lock preview", systemImage: locked ? "lock.fill" : "lock.open") {
                        locked.toggle()
                    }
                }
            }
            .sheet(isPresented: $manage) {
                SampleProfiles(profiles: $profiles, index: $index)
            }
            .sheet(isPresented: $dashboard) {
                NavigationStack {
                    ParentDashboard(preferences: $profiles[index].preferences, videos: profiles[index].feed)
                        .toolbar { Button("Done") { dashboard = false } }
                }
            }
        }
    }
}

private struct SampleProfiles: View {
    @Binding var profiles: [SampleProfile]
    @Binding var index: Int
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Switch profile") {
                    ForEach(profiles.indices, id: \.self) { i in
                        Button {
                            index = i
                        } label: {
                            HStack {
                                ProfileIcon(preferences: profiles[i].preferences)
                                Text(profiles[i].name)
                                Spacer()
                                if index == i { Image(systemName: "checkmark") }
                            }
                        }
                    }
                    TextField("New profile name", text: $name)
                    Button("Create profile") {
                        profiles.append(SampleProfile(name: name, channels: Set(SampleCatalog.channels)))
                        index = profiles.count - 1
                        name = ""
                    }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Section("Edit selected profile") {
                    TextField("Profile name", text: $profiles[index].name)
                    NavigationLink("Viewing settings") {
                        ViewingSettings(preferences: $profiles[index].preferences, videos: profiles[index].feed, profileID: "") {}
                    }
                }
                Section("Subscriptions") {
                    ForEach(SampleCatalog.channels, id: \.self) { channel in
                        Toggle(channel, isOn: membership(channel, $profiles[index].channels))
                    }
                }
                Section("Playlists") {
                    ForEach(SampleCatalog.collections.keys.sorted(), id: \.self) { title in
                        Toggle(title, isOn: membership(title, $profiles[index].playlists))
                    }
                }
            }
            .navigationTitle("Sample profiles")
            .toolbar { Button("Done") { dismiss() }.disabled(profiles[index].name.isEmpty) }
        }
    }

    private func membership(_ item: String, _ values: Binding<Set<String>>) -> Binding<Bool> {
        Binding(get: { values.wrappedValue.contains(item) }, set: { selected in
            if selected { values.wrappedValue.insert(item) } else { values.wrappedValue.remove(item) }
        })
    }
}
