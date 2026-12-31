import Foundation
import Observation
import UserNotifications

@MainActor @Observable
final class ProfileFeedVM {
    var feed: [FeedVideo] = []
    var error: String?
    var isRefreshing = false
    private var generation = UUID()
    private var active = ""
    private var pending: Task<(videos: [FeedVideo], partial: Bool), Error>?

    func invalidate() {
        pending?.cancel()
        pending = nil
        generation = UUID()
        active = ""
        feed = []
        isRefreshing = false
    }

    func load(_ id: String, force: Bool = false) async {
        pending?.cancel()
        generation = UUID()
        let request = generation
        active = id
        feed = []
        error = nil
        isRefreshing = !id.isEmpty
        guard !id.isEmpty else { return }
        do {
            try await AppDB.shared.open()
            let cached = try await AppDB.shared.loadFeedCache(profileId: id)
            guard request == generation else { return }
            feed = (cached ?? []).filter { !$0.needsRefresh(at: .now) }
            isRefreshing = false
            let date = UserDefaults.standard.object(forKey: "lastFeed." + id) as? Date
            if force || cached == nil || feed.count != cached?.count || (date ?? .distantPast).timeIntervalSinceNow < -1800 {
                await refresh(profileId: id)
            }
        } catch {
            guard request == generation else { return }
            isRefreshing = false
            self.error = error.localizedDescription
        }
    }

    func refresh(profileId id: String) async {
        guard active == id, !isRefreshing, !id.isEmpty else { return }
        let request = generation
        isRefreshing = true
        error = nil
        defer {
            if generation == request { isRefreshing = false; pending = nil }
        }
        do {
            let database = AppDB.shared
            try await database.open()
            let sources = try await database.loadProfileSources(profileId: id)
            let profiles = try await database.fetchProfiles()
            guard let profile = profiles.first(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
            guard request == generation, database === AppDB.shared else { return }
            let work = Task { try await FeedService().build(sources, minimum: profile.minVideoLength) }
            pending = work
            let result = try await withTaskCancellationHandler {
                try await work.value
            } onCancel: {
                work.cancel()
            }
            try Task.checkCancellation()
            guard request == generation else { return }
            guard database === AppDB.shared else { return }
            if result.partial {
                if !result.videos.isEmpty { feed = result.videos }
                error = String(localized: "Some videos couldn’t load. Your saved feed is unchanged.")
            } else {
                let settings = ViewingPreferences.read(id)
                let existing = Set(feed.map(\.id))
                if settings.library.notifications && !existing.isEmpty {
                    let additions = result.videos.filter { !existing.contains($0.id) && settings.allows($0) }
                    if !additions.isEmpty {
                        let content = UNMutableNotificationContent()
                        content.title = String(localized: "New videos in ChannelNest")
                        content.body = String(localized: "\(additions.count) new videos are available.")
                        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
                    }
                }
                guard generation == request else { return }
                feed = result.videos
                try await database.saveFeedCache(profileId: id, feed: feed)
                guard request == generation else { return }
                UserDefaults.standard.set(Date(), forKey: "lastFeed." + id)
            }
        } catch {
            guard request == generation, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }
}
