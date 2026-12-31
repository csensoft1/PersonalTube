import SwiftUI
import PhotosUI
import Charts
import UserNotifications

struct LibrarySettings: View {
    @Binding var preferences: ViewingPreferences
    let videos: [FeedVideo]
    var sample = false
    @State private var name = ""
    @State private var keywords = ""
    @State private var photo: PhotosPickerItem?
    @State private var warning = ""
    private var library: VideoLibrary { preferences.library }

    var body: some View {
        if !sample {
        Section("Personalization") {
            NavigationLink("Send Watch Later to Apple TV") {
                TVSharing(videos: library.later.filter(preferences.allows))
            }
            Picker("Theme", selection: $preferences.library.theme) {
                Text("System").tag(0)
                Text("Light").tag(1)
                Text("Dark").tag(2)
            }
            PhotosPicker("Choose profile photo", selection: $photo, matching: .images)
                .task(id: photo) {
                    guard let data = try? await photo?.loadTransferable(type: Data.self),
                          let image = UIImage(data: data),
                          let small = await image.byPreparingThumbnail(ofSize: CGSize(width: 180, height: 180)) else { return }
                    preferences.library.photo = small.jpegData(compressionQuality: 0.75)
                }
            if library.photo != nil { Button("Remove photo") { preferences.library.photo = nil } }
            Toggle("Notify me about new videos on refresh", isOn: Binding(get: { library.notifications }, set: { enabled in
                if enabled {
                    Task {
                        let granted = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                        preferences.library.notifications = granted == true
                        if granted != true { warning = String(localized: "Allow notifications in Settings to get alerts.") }
                    }
                } else { preferences.library.notifications = false }
            }))
            if !warning.isEmpty { Text(warning).font(.footnote) }
        }
        }
        Section {
            TextField("Include title keywords", text: $preferences.library.include)
            TextField("Exclude title keywords", text: $preferences.library.exclude)
            TextField("Audio language code, e.g. en", text: $preferences.library.language)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Stepper(value: $preferences.library.maximum, in: 0...600, step: 5) {
                if library.maximum == 0 { Text("No maximum length") }
                else { Text("Maximum · \(library.maximum) min") }
            }
        } header: { Text("Feed filters") } footer: {
            Text("Separate keywords with commas. A language filter hides videos with no language tag. Set the minimum length in Edit Profile.")
        }
        Section("Custom feeds") {
            ForEach(library.feeds.keys.sorted(), id: \.self) { key in
                LabeledContent(key, value: library.feeds[key] ?? "")
            }.onDelete { offsets in
                let keys = library.feeds.keys.sorted()
                for index in offsets { preferences.library.feeds[keys[index]] = nil }
            }
            TextField("Feed name", text: $name)
            TextField("Title keywords, separated by commas", text: $keywords)
            Button("Save feed") {
                preferences.library.feeds[name] = keywords
                name = ""
                keywords = ""
            }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || keywords.isEmpty)
        }
        Section("Parental controls") {
            NavigationLink("Parent dashboard") { ParentDashboard(preferences: $preferences, videos: videos) }
            if !sample { NavigationLink("Parent PIN") { ParentPIN(setup: true) {} } }
            Toggle("Viewing schedule", isOn: $preferences.library.scheduled)
            if library.scheduled {
                Stepper("Start hour · \(library.startHour):00", value: $preferences.library.startHour, in: 0...23)
                Stepper("Bedtime · \(library.bedtime):00", value: $preferences.library.bedtime, in: 0...23)
                Text("Local time, 24-hour clock. Equal hours block the whole day.").font(.footnote)
            }
            Text("Lock the profile after setup. Rules cover playback in this app. YouTube links can open outside it.").font(.footnote)
        }
    }
}

struct ParentDashboard: View {
    @Binding var preferences: ViewingPreferences
    let videos: [FeedVideo]
    @State private var days = 7
    @State private var insight: FeedVideo?
    private var library: VideoLibrary { preferences.library }
    private var dates: [Date] {
        let calendar = Calendar.current
        return (0..<days).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: calendar.startOfDay(for: .now)) }
    }
    private var catalog: [FeedVideo] {
        var seen = Set<String>()
        return (videos + library.later + library.favorites + library.queue + preferences.history).filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        List {
            Section("Viewing time") {
                Picker("Period", selection: $days) {
                    Text("Week").tag(7)
                    Text("4 weeks").tag(28)
                }.pickerStyle(.segmented)
                Chart(dates, id: \.self) { date in
                    BarMark(x: .value("Day", date, unit: .day), y: .value("Minutes", Double(library.usage[date] ?? 0) / 60))
                }.frame(height: 150)
                Text("Today · \((library.usage[dates.last ?? .now] ?? 0) / 60) min")
                Text("Bonus today · \(library.bonus(on: .now)) min")
                Button("Reward 15 extra minutes") {
                    preferences.library.reward = min(720, library.bonus(on: .now) + 15)
                    preferences.library.rewardDate = .now
                }.disabled(preferences.minutes == 0)
                Button("Reset bonus") { preferences.library.reward = 0 }
            }
            Section("Channel approval") {
                Toggle("Approved channels only", isOn: $preferences.library.approvedOnly)
                if library.approvedOnly {
                    let channels = Dictionary(grouping: catalog, by: \.creator)
                    ForEach(channels.keys.sorted(), id: \.self) { key in
                        Toggle(channels[key]?.first?.channelTitle ?? key, isOn: membership(key, in: $preferences.library.approvedChannels))
                    }
                }
            }
            Section("Video approval") {
                Toggle("Require individual approval", isOn: $preferences.library.review)
                if library.review {
                    ForEach(catalog) { video in
                        HStack {
                            Button { insight = video } label: { Image(systemName: "info.circle") }
                                .buttonStyle(.borderless).accessibilityLabel("Review metadata")
                            Toggle(video.title, isOn: membership(video.id, in: $preferences.library.approvedVideos))
                        }
                    }
                }
            }
            Section("Recent history") {
                ForEach(preferences.history) { video in
                    LabeledContent(video.title, value: video.channelTitle)
                }
            }
        }.navigationTitle("Parent dashboard").sheet(item: $insight) { VideoInsights(video: $0) }
    }

    private func membership(_ id: String, in values: Binding<Set<String>>) -> Binding<Bool> {
        Binding(get: { values.wrappedValue.contains(id) }, set: { enabled in
            if enabled { values.wrappedValue.insert(id) } else { values.wrappedValue.remove(id) }
        })
    }
}

struct ProfileIcon: View {
    let preferences: ViewingPreferences

    var body: some View {
        if let data = preferences.library.photo, let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFill().frame(width: 28, height: 28).clipShape(Circle())
        } else {
            Image(systemName: preferences.avatar).foregroundStyle(preferences.color)
        }
    }
}
