//
//  FeedVideo.swift
//  Personal Tube
//
//  Created by Senthil Kumar Chandrasekaran on 1/17/26.
//
import Foundation

nonisolated struct FeedVideo: Identifiable, Codable, Equatable {
    let id: String               // videoId
    let title: String
    let channelTitle: String
    let publishedAt: Date
    let thumbnailURL: String?
    var duration: Int?
    var channelId: String?
    var language: String?
    var summarySource: String?
    var category: String?
    var channelImage: String?

    var madeForKids: Bool?
    var checkedAt: Date?

    var permitsHistory: Bool { madeForKids == false }

    func needsRefresh(at now: Date) -> Bool {
        guard let checkedAt else { return true }
        return checkedAt > now || now.timeIntervalSince(checkedAt) >= 29 * 86400
    }

    // Retain the user's list membership while discarding expired API metadata.
    var reference: FeedVideo {
        FeedVideo(id: id, title: "", channelTitle: "", publishedAt: .distantPast, thumbnailURL: nil)
    }

    var creator: String { channelId ?? channelTitle }
    var durationLabel: String {
        guard let duration, duration > 0 else { return "" }
        let hours = duration / 3600
        let time = String(format: "%02d:%02d", duration / 60 % 60, duration % 60)
        return hours > 0 ? "\(hours):" + time : time
    }
}




nonisolated struct ViewingPreferences: Codable, Equatable {
    private var libraryData: VideoLibrary?
    var library: VideoLibrary {
        get { libraryData ?? VideoLibrary() }
        set { libraryData = newValue }
    }

    var avatar = "person.fill"
    var tint = 0
    var minutes = 0
    var strict = false
    var blockedVideos: [String: String] = [:]
    var blockedChannels: [String: String] = [:]
    var history: [FeedVideo] = []
    var positions: [String: Int] = [:]
    var day = Date()
    var seconds = 0

    func allows(_ video: FeedVideo) -> Bool {
        !video.title.isEmpty && library.permits(video) &&
        blockedVideos[video.id] == nil &&
        blockedChannels[video.channelTitle] == nil &&
        blockedChannels[video.channelId ?? video.channelTitle] == nil &&
        (!strict || (video.duration ?? 0) > 180)
    }

    func remaining(on date: Date) -> Int {
        guard library.inSchedule(date) else { return 0 }
        guard minutes > 0 else { return .max }
        return max(0, (minutes + library.bonus(on: date)) * 60 - (Calendar.current.isDate(day, inSameDayAs: date) ? seconds : 0))
    }

    mutating func record(_ video: FeedVideo, position: Int, elapsed: Int, now: Date = Date()) {
        accountForPlayback(seconds: elapsed, now: now)
        positions[video.id] = position
        if history.first?.id != video.id {
            history.removeAll { $0.id == video.id }
            history.insert(video, at: 0)
            if history.count > 200, let removed = history.popLast() {
                positions.removeValue(forKey: removed.id)
            }
        }
    }

    var savedVideos: [FeedVideo] {
        history + library.favorites + library.later + library.queue
    }

    mutating func updateSavedVideos(_ updates: [String: FeedVideo], now: Date = .now) {
        func updated(_ items: [FeedVideo]) -> [FeedVideo] {
            items.map { video in updates[video.id] ?? (video.needsRefresh(at: now) ? video.reference : video) }
        }
        history = updated(history).filter { $0.permitsHistory || $0.checkedAt == nil }
        library.later = updated(library.later)
        library.queue = updated(library.queue)
        library.favorites = updated(library.favorites)
        for video in updates.values where !video.permitsHistory {
            positions[video.id] = nil
            library.completed.remove(video.id)
        }
    }

    mutating func accountForPlayback(seconds elapsed: Int, now: Date = .now) {
        guard elapsed > 0 else { return }
        if !Calendar.current.isDate(day, inSameDayAs: now) { seconds = 0 }
        day = now
        seconds += elapsed
        library.usage[Calendar.current.startOfDay(for: now)] = seconds
    }

    static func read(_ id: String) -> Self {
        guard let data = UserDefaults.standard.data(forKey: "viewing." + id),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return saved
    }

    func save(_ id: String) {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: "viewing." + id)
        }
    }
}


nonisolated struct VideoLibrary: Codable, Equatable {
    var favorites: [FeedVideo] = []
    var later: [FeedVideo] = []
    var queue: [FeedVideo] = []
    var completed = Set<String>()
    var priority = Set<String>()
    var feeds: [String: String] = [:]
    var include = ""
    var exclude = ""
    var language = ""
    var maximum = 0
    var unwatched = false
    var grid = false
    var theme = 0
    var speed = 1.0
    var autoplay = false
    var approvedOnly = false
    var approvedChannels = Set<String>()
    var review = false
    var approvedVideos = Set<String>()
    var scheduled = false
    var startHour = 8
    var bedtime = 20
    var rewardDate = Date.distantPast
    var reward = 0
    var usage: [Date: Int] = [:]
    var notifications = false
    var photo: Data?

    func bonus(on date: Date) -> Int {
        Calendar.current.isDate(date, inSameDayAs: rewardDate) ? reward : 0
    }

    func inSchedule(_ date: Date) -> Bool {
        guard scheduled else { return true }
        let hour = Calendar.current.component(.hour, from: date)
        return startHour < bedtime ? (startHour..<bedtime).contains(hour) :
            startHour != bedtime && (hour >= startHour || hour < bedtime)
    }

    func matches(_ video: FeedVideo, terms: String, empty: Bool = true) -> Bool {
        let words = terms.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return words.isEmpty ? empty : words.contains { video.title.localizedCaseInsensitiveContains($0) }
    }

    func permits(_ video: FeedVideo) -> Bool {
        guard !approvedOnly || approvedChannels.contains(video.creator),
              !review || approvedVideos.contains(video.id),
              maximum == 0 || (video.duration.map { $0 <= maximum * 60 } ?? false),
              language.isEmpty || video.language?.lowercased().split(separator: "-").first.map(String.init) == language.lowercased()
        else { return false }
        return matches(video, terms: include) && !matches(video, terms: exclude, empty: false)
    }
}

extension Array where Element == FeedVideo {
    func containsVideo(_ video: FeedVideo) -> Bool { contains { $0.id == video.id } }

    mutating func toggle(_ video: FeedVideo) {
        if containsVideo(video) { removeAll { $0.id == video.id } }
        else { append(video) }
    }
}
