import SwiftUI

struct VideoPlayerWithListView: View {
    let videos: [FeedVideo]
    @Binding var preferences: ViewingPreferences
    let locked: Bool
    var sample = false
    let showProfiles: () -> Void
    @State private var page = 0
    @State private var shelf = 0
    @State private var selection: FeedVideo?
    @State private var playRequest = UUID()
    @State private var query = ""
    @State private var topic = ""
    @State private var order = 0
    @State private var shuffle: [String: Int] = [:]
    @State private var sleepUntil: Date?
    @State private var expired = false
    @State private var expanded = false
    @State private var playerError = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var report: FeedVideo?
    @State private var details: FeedVideo?
    @State private var topics: [String: Set<String>] = [:]
    @State private var smartMatches: Set<String>?
    @State private var searching = false
    @State private var message: String?
    @AppStorage("libraryShortcut") private var libraryShortcut = false
    private var library: VideoLibrary { preferences.library }
    private var unfinished: [FeedVideo] {
        preferences.history.filter { preferences.allows($0) && (preferences.positions[$0.id] ?? 0) > 0 && !library.completed.contains($0.id) }
    }

    private var results: [FeedVideo] {
        var source = videos
        if page == 2 {
            switch shelf {
            case 0: source = library.later
            case 1: source = library.favorites
            case 2: source = library.queue
            default: source = preferences.history
            }
        }
        let filtered = source.filter { video in
            guard preferences.allows(video) else { return false }
            if page == 2 { return true }
            if library.unwatched && library.completed.contains(video.id) { return false }
            if page == 0 { return library.matches(video, terms: library.feeds[topic] ?? "") }
            if let smartMatches { return smartMatches.contains(video.id) }
            return query.isEmpty || video.title.localizedCaseInsensitiveContains(query) || video.channelTitle.localizedCaseInsensitiveContains(query)
        }
        if page == 2 { return filtered }
        switch order {
        case 1: return filtered.sorted { ($0.duration ?? 0) > ($1.duration ?? 0) }
        case 2: return filtered.sorted { $0.channelTitle.localizedStandardCompare($1.channelTitle) == .orderedAscending }
        case 3: return filtered.sorted { shuffle[$0.id, default: 0] < shuffle[$1.id, default: 0] }
        case 4:
            let seen = Set(preferences.history.map(\.creator))
            return filtered.sorted { seen.contains($0.creator) && !seen.contains($1.creator) }
        case 5: return filtered.filter { $0.category == "27" || $0.category == "28" }
        default: return filtered.sorted { library.priority.contains($0.creator) && !library.priority.contains($1.creator) }
        }
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height && selection != nil
            let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                if let video = selection, preferences.allows(video) {
                    let width = wide && !expanded ? geo.size.width * 0.55 : geo.size.width
                    let height = expanded ? geo.size.height - 44 : wide ? geo.size.height : max(200, min(width * 0.5625, geo.size.height * 0.43))
                    VStack(spacing: 0) {
                        if expanded {
                            Button("Exit full screen", systemImage: "arrow.down.right.and.arrow.up.left") {
                                expanded = false
                            }.frame(height: 44)
                        }
                        // Keep controls outside the YouTube viewport, including in landscape.
                        if width >= 200 && height >= 200 && geo.size.height >= 200 {
                            player(video).frame(width: width, height: height)
                        } else {
                            Text("Enlarge the window to play this video.").font(.callout)
                        }
                    }
                }
                if !expanded || selection == nil {
                VStack(spacing: 0) {
                    if selection != nil { controls }
                    browser
                    Divider()
                    HStack {
                        tab("Home", "house.fill", 0)
                        tab("Explore", "magnifyingglass", 1)
                        tab("Library", "books.vertical.fill", 2)
                        tab("Profiles", "person.2.fill", 3).disabled(locked)
                    }.padding(.vertical, 7)
                }
                }
            }
        }
        .toolbar(expanded && selection != nil ? .hidden : .visible, for: .navigationBar)
        .onChange(of: selection) { if selection == nil { expanded = false } }
        .onChange(of: libraryShortcut, initial: true) {
            if !sample && libraryShortcut { page = 2; shelf = 0; libraryShortcut = false }
        }
        .onChange(of: videos) { topics = [:]; smartMatches = nil }
        .onChange(of: query) { smartMatches = nil }
        .onChange(of: preferences.allowsSelection(selection)) {
            if !preferences.allowsSelection(selection) { selection = nil }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background { selection = nil }
        }
        .sheet(item: $report) { video in
            ReportVideoView(video: video, locked: locked || sample) {
                preferences.blockedVideos[video.id] = video.title
            }
        }
        .sheet(item: $details) { VideoInsights(video: $0) }
        .alert("Smart search", isPresented: Binding(get: { message != nil }, set: { _ in message = nil })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
        .task(id: sleepUntil) {
            guard let sleepUntil else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, sleepUntil.timeIntervalSinceNow)))
                selection = nil
                self.sleepUntil = nil
                expired = true
            } catch {}
        }
    }

    private func tab(_ title: LocalizedStringKey, _ symbol: String, _ index: Int) -> some View {
        Button {
            if index == 3 { showProfiles() } else { page = index }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                Text(title).font(.caption2)
            }.frame(maxWidth: .infinity, minHeight: 42)
        }.accessibilityIdentifier("tab-\(index)").foregroundStyle(page == index ? preferences.color : Color.secondary)
    }

    private func player(_ video: FeedVideo) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if preferences.remaining(on: context.date) == 0 {
                Text(library.inSchedule(context.date) ? "Daily limit reached" : "Outside viewing hours")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if sample {
                SampleClip(video: video, start: preferences.positions[video.id] ?? 0, speed: library.speed) { position in
                    preferences.record(video, position: position, elapsed: 1)
                } onEnd: { finish(video) }
                .id(playRequest)
            } else if playerError {
                Button("Playback unavailable. Retry") { playerError = false }
            } else {
                YouTubePlayerView(videoId: video.id, start: video.permitsHistory ? preferences.positions[video.id] ?? 0 : 0,
                                  speed: library.speed, playRequest: playRequest, onEnd: { finish(video) }) { position, elapsed in
                    guard selection?.id == video.id else { return }
                    if video.permitsHistory {
                        preferences.record(video, position: position, elapsed: elapsed)
                    } else {
                        preferences.accountForPlayback(seconds: elapsed)
                    }
                } onError: { playerError = true }
            }
        }
    }

    private func play(_ video: FeedVideo) {
        guard preferences.allows(video) else { return }
        expired = false
        playerError = false
        playRequest = UUID()
        selection = video
    }

    private func finish(_ video: FeedVideo) {
        guard selection?.id == video.id else { return }
        let next = results.drop { $0.id != video.id }.dropFirst().first { !library.completed.contains($0.id) }
        if video.permitsHistory {
            preferences.record(video, position: 0, elapsed: 0)
            preferences.library.completed.insert(video.id)
        }
        preferences.library.queue.removeAll { $0.id == video.id }
        selection = nil
        if library.autoplay, let candidate = library.queue.first(where: preferences.allows) ?? next { play(candidate) }
    }

    private var controls: some View {
        HStack {
            Button("Close", systemImage: "xmark") { selection = nil }.labelStyle(.iconOnly)
            Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") { expanded = true }.labelStyle(.iconOnly)
            Spacer()
            if let sleepUntil { Text(sleepUntil, style: .timer).font(.caption.monospacedDigit()) }
            Menu {
                Picker("Speed", selection: $preferences.library.speed) {
                    ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { rate in
                        Text("\(rate.formatted())×").tag(rate)
                    }
                }
                Toggle("Autoplay next", isOn: $preferences.library.autoplay)
                ForEach([15, 30, 60], id: \.self) { minutes in
                    Button("Sleep in \(minutes) min") { sleepUntil = Date.now.addingTimeInterval(Double(minutes * 60)) }
                }
                if sleepUntil != nil { Button("Cancel timer") { sleepUntil = nil } }
            } label: { Label("Playback", systemImage: "timer") }
        }.font(.subheadline).padding(.horizontal).frame(minHeight: 40)
    }

    private var browser: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if expired { Text("Sleep timer ended").foregroundStyle(.secondary) }
                if !sample { Text("Videos from YouTube").font(.caption).foregroundStyle(.secondary) }
                if page == 1 {
                    HStack {
                        TextField("Search videos or channels", text: $query).textFieldStyle(.roundedBorder)
                        Button("Smart search", systemImage: "sparkles") { smartSearch() }
                            .labelStyle(.iconOnly).disabled(query.isEmpty || searching)
                        if searching { ProgressView() }
                    }
                }
                if page == 1 {
                    Menu("On-device discovery", systemImage: "sparkles") {
                        Button("Group by topic") { discover(0) }
                        Button("Recommend from my history") { discover(1) }
                        Button("Suggest educational videos") { discover(2) }
                        Button("Clear suggestions") { topics = [:]; smartMatches = nil; query = "" }
                    }.disabled(searching)
                    if !topics.isEmpty {
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(topics.keys.sorted(), id: \.self) { key in
                                    Button(key) { smartMatches = topics[key] }.buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                    if smartMatches != nil || !topics.isEmpty {
                        Text("AI suggestions use the first 40 eligible videos.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if page == 0 && !unfinished.isEmpty && selection == nil {
                    Text("Continue watching").font(.headline)
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(unfinished) { video in
                                card(video, grid: true).frame(width: 178)
                            }
                        }
                    }.scrollIndicators(.hidden)
                }
                if page == 2 {
                    Picker("Library", selection: $shelf) {
                        Text("Later").tag(0)
                        Text("Favorites").tag(1)
                        Text("Queue").tag(2)
                        Text("History").tag(3)
                    }.pickerStyle(.segmented)
                }
                HStack {
                    if page == 0 {
                        Menu {
                            Button("All videos") { topic = "" }
                            ForEach(library.feeds.keys.sorted(), id: \.self) { name in
                                Button(name) { topic = name }
                            }
                        } label: {
                            HStack {
                                if topic.isEmpty { Text("For you") } else { Text(topic) }
                                Image(systemName: "chevron.down").font(.caption)
                            }.font(.title3.bold())
                        }
                    } else { Text(page == 1 ? "Explore" : "Library").font(.title3.bold()) }
                    Spacer()
                    if page != 2 {
                        Menu {
                            Toggle("Unwatched only", isOn: $preferences.library.unwatched)
                            Picker("Order", selection: $order) {
                                Text("Recent and priority").tag(0)
                                Text("Longest").tag(1)
                                Text("Channel").tag(2)
                                Text("For your interests").tag(4)
                                Text("Education and science").tag(5)
                            }
                            Button("Shuffle") {
                                shuffle = Dictionary(uniqueKeysWithValues: videos.shuffled().enumerated().map { ($1.id, $0) })
                                order = 3
                            }
                        } label: { Image(systemName: "line.3.horizontal.decrease.circle") }.accessibilityLabel("Filter and sort")
                    }
                    Button("Change layout", systemImage: library.grid ? "list.bullet" : "square.grid.2x2") {
                        preferences.library.grid.toggle()
                    }.labelStyle(.iconOnly)
                }
                let items = results
                if items.isEmpty { ContentUnavailableView("No matching videos", systemImage: "play.rectangle") }
                LazyVGrid(columns: [library.grid ? GridItem(.adaptive(minimum: 148), spacing: 14, alignment: .top) : GridItem(.flexible())], spacing: 16) {
                    ForEach(items) { video in card(video, grid: library.grid) }
                }
            }.padding()
        }.scrollDismissesKeyboard(.interactively)
    }

    private func card(_ video: FeedVideo, grid: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { play(video) } label: {
                VideoRow(video: video, grid: grid, watched: library.completed.contains(video.id))
            }.buttonStyle(.plain)
            HStack {
                if let position = preferences.positions[video.id], position > 0, let duration = video.duration {
                    ProgressView(value: Double(min(position, duration)), total: Double(max(duration, 1)))
                }
                Spacer()
                Menu { actions(video) } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 28)
                }.accessibilityLabel("Video options")
            }
        }.contextMenu { actions(video) }
    }

    @ViewBuilder private func actions(_ video: FeedVideo) -> some View {
        Button(library.later.containsVideo(video) ? "Remove from Watch Later" : "Watch Later") { preferences.library.later.toggle(video) }
        Button(library.favorites.containsVideo(video) ? "Remove favorite" : "Favorite") { preferences.library.favorites.toggle(video) }
        Button(library.queue.containsVideo(video) ? "Remove from queue" : "Add to queue") { preferences.library.queue.toggle(video) }
        if video.permitsHistory {
            Button(library.completed.contains(video.id) ? "Mark unwatched" : "Mark watched") {
                if library.completed.contains(video.id) { preferences.library.completed.remove(video.id) }
                else { preferences.library.completed.insert(video.id) }
                preferences.positions[video.id] = nil
            }
        }
        Button(library.priority.contains(video.creator) ? "Remove priority" : "Prioritize channel") {
            if !preferences.library.priority.insert(video.creator).inserted { preferences.library.priority.remove(video.creator) }
        }
        if !sample {
            Button("Report video", systemImage: "flag") {
                selection = nil
                report = video
            }
        }
        Button("Video insights") { details = video }
        if !locked {
            Button("Block video", role: .destructive) { preferences.blockedVideos[video.id] = video.title }
            Button("Block channel", role: .destructive) { preferences.blockedChannels[video.creator] = video.channelTitle }
        }
    }

    private func discover(_ mode: Int) {
        query = ""
        searching = true
        smartMatches = nil
        topics = [:]
        let eligible = videos.filter(preferences.allows)
        Task {
            defer { searching = false }
            do {
                if mode == 0 {
                    topics = try await Intelligence.topics(in: eligible)
                    if topics.isEmpty { message = String(localized: "No topics found. Try refreshing the feed.") }
                } else {
                    let recent = preferences.history.filter(preferences.allows).prefix(5).map { String($0.title.prefix(32)) }
                    if mode == 1 && recent.isEmpty {
                        message = String(localized: "Watch a video first to get personalized suggestions.")
                        return
                    }
                    let prompt = mode == 1 ? "Similar topics to: " + recent.joined(separator: ", ") : "Educational tutorials, science, history or learning"
                    smartMatches = try await Intelligence.search(prompt, in: eligible)
                }
            } catch { message = error.localizedDescription }
        }
    }

    private func smartSearch() {
        let prompt = query
        searching = true
        Task {
            defer { searching = false }
            do {
                let ids = try await Intelligence.search(prompt, in: videos.filter(preferences.allows))
                if query == prompt { smartMatches = ids }
            } catch { message = error.localizedDescription }
        }
    }
}

private extension ViewingPreferences {
    func allowsSelection(_ selection: FeedVideo?) -> Bool { selection.map(allows) ?? true }
}
