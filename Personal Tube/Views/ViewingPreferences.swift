import SwiftUI

extension ViewingPreferences {
    static let colors: [Color] = [.blue, .purple, .orange, .green, .pink]
    var color: Color { Self.colors.indices.contains(tint) ? Self.colors[tint] : .blue }
}

struct ViewingSettings: View {
    @Binding var preferences: ViewingPreferences
    let videos: [FeedVideo]
    let profileID: String
    let reload: () -> Void

    var body: some View {
        Form {
                Section("Appearance") {
                    Picker("Avatar", selection: $preferences.avatar) {
                        ForEach(["person.fill", "star.fill", "cat.fill", "dog.fill", "leaf.fill", "moon.fill"], id: \.self) { symbol in
                            Image(systemName: symbol).tag(symbol)
                        }
                    }
                    Picker("Color", selection: $preferences.tint) {
                        Text("Blue").tag(0)
                        Text("Purple").tag(1)
                        Text("Orange").tag(2)
                        Text("Green").tag(3)
                        Text("Pink").tag(4)
                    }.tint(preferences.color)
                }
                Section {
                    Stepper(value: $preferences.minutes, in: 0...720, step: 5) {
                        if preferences.minutes == 0 { Text("Daily limit off") }
                        else { Text("Daily limit · \(preferences.minutes) min") }
                    }
                    Toggle("Hide videos up to 3 minutes", isOn: $preferences.strict)
                } footer: {
                    Text("The feed skips videos up to 1 minute. A stricter cutoff can hide regular videos too. Older cached videos need a refresh.")
                }
                LibrarySettings(preferences: $preferences, videos: videos, sample: profileID.isEmpty)
                if !profileID.isEmpty { ProfileTransfer(id: profileID, preferences: $preferences, reload: reload) }
                Section("Blocked channels") {
                    ForEach(preferences.blockedChannels.keys.sorted(), id: \.self) { key in
                        Button("Unblock \(preferences.blockedChannels[key] ?? key)") { preferences.blockedChannels[key] = nil }
                    }
                }
                Section("Blocked videos") {
                    ForEach(preferences.blockedVideos.keys.sorted(), id: \.self) { key in
                        Button("Unblock \(preferences.blockedVideos[key] ?? key)") { preferences.blockedVideos[key] = nil }
                    }
                }
                Button("Clear watch history", role: .destructive) {
                    preferences.library.completed = []
                    preferences.history = []
                    preferences.positions = [:]
                }
            }
            .navigationTitle("Viewing settings")

    }
}
