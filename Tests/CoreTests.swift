import Foundation
import Testing
@testable import PersonalTubeCore

@Test func expiredFeedsAreRemoved() async throws {
    let db = AppDB(path: ":memory:")
    try await db.open()
    try await db.createProfile(name: "Cache", isKid: false, minVideoLength: 0,
                               channelIds: [], videoIds: [], playlistIds: [])
    let id = try #require(try await db.fetchProfiles().first?.id)
    try await db.saveFeedCache(profileId: id, feed: [video])
    try await db.purgeExpiredFeeds(now: Date().addingTimeInterval(30 * 86400))
    #expect(try await db.loadFeedCache(profileId: id) == nil)
}

@Test func deletionRetiresDatabaseAndRemovesProfileData() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let db = AppDB(path: url.path)
    try await db.open()
    try await db.createProfile(name: "Test", isKid: true, minVideoLength: 60,
                               channelIds: ["c"], videoIds: [], playlistIds: [])
    let id = try #require(try await db.fetchProfiles().first?.id)
    let keys = ["viewing.", "lastFeed.", "syncFolder.", "syncBase."].map { $0 + id }
    for key in keys { UserDefaults.standard.set("test", forKey: key) }
    defer { for key in keys { UserDefaults.standard.removeObject(forKey: key) } }
    #expect(try await db.eraseAccount() == [id])
    #expect(!FileManager.default.fileExists(atPath: url.path))
    for key in keys { #expect(UserDefaults.standard.object(forKey: key) == nil) }
    await #expect(throws: CancellationError.self) { try await db.open() }
}

@Test func legacySettingsAndSavedLists() throws {
    var settings = ViewingPreferences()
    let original = try JSONEncoder().encode(settings)
    settings = try JSONDecoder().decode(ViewingPreferences.self, from: original)
    #expect(!settings.library.autoplay)
    settings.library.later.toggle(video)
    settings.library.queue.toggle(video)
    let copy = try JSONDecoder().decode(ViewingPreferences.self, from: JSONEncoder().encode(settings))
    #expect(copy.library.queue.containsVideo(video))
    settings.library.later.toggle(video)
    #expect(settings.library.later.isEmpty)
}

@Test func combinedApprovalAndFilters() {
    var settings = ViewingPreferences()
    settings.library.approvedOnly = true
    settings.library.review = true
    #expect(!settings.allows(video))
    settings.library.approvedChannels.insert(video.creator)
    #expect(!settings.allows(video))
    settings.library.approvedVideos.insert(video.id)
    settings.library.include = "unmatched, SAMPLE"
    #expect(settings.allows(video))
    settings.library.exclude = "sample"
    #expect(!settings.allows(video))
    settings.library.exclude = ""
    settings.library.language = "en"
    #expect(!settings.allows(video))
    var tagged = video
    tagged.language = "en-US"
    #expect(settings.allows(tagged))
    settings.library.maximum = 2
    #expect(!settings.allows(tagged))
}

@Test func bedtimeAndRewards() throws {
    let calendar = Calendar.current
    let now = try #require(calendar.date(bySettingHour: 20, minute: 0, second: 0, of: Date()))
    var p = ViewingPreferences()
    p.library.scheduled = true
    #expect(p.remaining(on: now) == 0)
    p.library.startHour = 19
    p.library.bedtime = 6
    p.minutes = 10
    p.library.rewardDate = now
    p.library.reward = 15
    #expect(p.remaining(on: now) == 1500)
    let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: now))
    #expect(p.remaining(on: tomorrow) == 600)
}

private let video = FeedVideo(id: "a", title: "Sample", channelTitle: "Channel",
                              publishedAt: .now, thumbnailURL: nil, duration: 180, channelId: "c")

@Test func authorizationRequiresYouTube() {
    #expect(!AuthState.authorized(scopes: nil))
    #expect(!AuthState.authorized(scopes: ["email"]))
    #expect(AuthState.authorized(scopes: ["https://www.googleapis.com/auth/youtube.readonly"]))
}

@Test func filters() {
    var settings = ViewingPreferences()
    #expect(settings.allows(video))
    settings.strict = true
    #expect(!settings.allows(video))
    var longer = video
    longer.duration = 181
    #expect(settings.allows(longer))
    settings.blockedChannels["c"] = "Channel"
    #expect(!settings.allows(longer))
    settings.blockedChannels = [:]
    settings.blockedVideos["a"] = "Sample"
    #expect(!settings.allows(longer))
}

@Test func playbackAndRollover() throws {
    var settings = ViewingPreferences()
    settings.minutes = 5
    let now = Date()
    settings.record(video, position: 800, elapsed: 299, now: now)
    settings.record(video, position: 801, elapsed: 1, now: now)
    #expect(settings.remaining(on: now) == 0)
    #expect(settings.history.count == 1)
    #expect(settings.positions["a"] == 801)
    let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: now))
    #expect(settings.remaining(on: tomorrow) == 300)
}

@Test func profileCacheIsolation() async throws {
    let db = AppDB(path: ":memory:")
    try await db.open()
    for name in ["One", "Two"] {
        try await db.createProfile(name: name, isKid: false, minVideoLength: 0,
                                   channelIds: ["c"], videoIds: [], playlistIds: [])
    }
    let profiles = try await db.fetchProfiles()
    try #require(profiles.count == 2)
    let id = profiles[0].id
    try await db.saveFeedCache(profileId: id, feed: [video])
    #expect(try await db.loadFeedCache(profileId: id)?.first?.id == "a")
    #expect(try await db.loadFeedCache(profileId: profiles[1].id) == nil)
    try await db.replaceProfileSources(profileId: id, channelIds: [], videoIds: [], playlistIds: [])
    #expect(try await db.loadFeedCache(profileId: id) == nil)
    try await db.deleteProfile(id: id)
    #expect(try await db.fetchProfiles().count == 1)
}

@Test func metadataExpirationAndHistoryEligibility() {
    let now = Date()
    var clip = video
    #expect(!clip.permitsHistory)
    #expect(clip.needsRefresh(at: now))
    clip.checkedAt = now
    clip.madeForKids = false
    #expect(clip.permitsHistory)
    #expect(!clip.needsRefresh(at: now))
    #expect(clip.needsRefresh(at: now.addingTimeInterval(29 * 86400)))
    var preferences = ViewingPreferences()
    preferences.library.later = [clip]
    preferences.history = [clip]
    preferences.positions[clip.id] = 24
    clip.madeForKids = true
    preferences.updateSavedVideos([clip.id: clip], now: now)
    #expect(preferences.positions.isEmpty)
    #expect(preferences.history.isEmpty)
    preferences.accountForPlayback(seconds: 10, now: now)
    #expect(preferences.seconds == 10)
    #expect(preferences.history.isEmpty)
    preferences.updateSavedVideos([:], now: now.addingTimeInterval(30 * 86400))
    #expect(preferences.library.later == [clip.reference])
}
