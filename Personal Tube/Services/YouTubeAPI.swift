//
//  YouTubeAPI.swift
//  Personal Tube
//
//  Created by Senthil Kumar Chandrasekaran on 1/16/26.
//

import Foundation

struct SubscriptionsResponse: Decodable {
    let nextPageToken: String?
    let items: [Item]

    struct Item: Decodable {
        let snippet: Snippet
        struct Snippet: Decodable {
            let title: String
            let resourceId: ResourceId
            struct ResourceId: Decodable {
                let channelId: String
            }
        }
    }
}

struct LikedVideosResponse: Decodable {
    let nextPageToken: String?
    let items: [Item]

    struct Item: Decodable {
        let id: String
        let snippet: Snippet
        struct Snippet: Decodable {
            let title: String
        }
    }
}

struct PlaylistsResponse: Decodable {
    let nextPageToken: String?
    let items: [Item]

    struct Item: Decodable {
        let id: String
        let snippet: Snippet
        struct Snippet: Decodable {
            let title: String
        }
    }
}

private struct UploadsResponse: Decodable {
    let items: [Item]
    struct Item: Decodable {
        let id: String
        let snippet: ChannelSnippet?
        struct ChannelSnippet: Decodable {
            let thumbnails: [String: Picture]?
            struct Picture: Decodable { let url: String }
        }
        let contentDetails: Details
        struct Details: Decodable {
            let relatedPlaylists: Lists
            struct Lists: Decodable { let uploads: String? }
        }
    }
}

struct LikedVideosIdsResponse: Decodable {
    let nextPageToken: String?
    let items: [Item]
    struct Item: Decodable { let id: String }
}

struct PlaylistItemsResponse: Decodable {
    let nextPageToken: String?
    let items: [Item]

    struct Item: Decodable {
        let snippet: Snippet
        struct Snippet: Decodable {
            let resourceId: ResourceId
            struct ResourceId: Decodable { let videoId: String? }
        }
    }
}

struct VideosHydrateResponse: Decodable {
    let items: [Item]

    struct Item: Decodable {
        let id: String
        let snippet: Snippet
        let contentDetails: ContentDetails
        let status: Status

        struct Status: Decodable {
            let embeddable: Bool?
            let madeForKids: Bool?
            let privacyStatus: String?
        }

        struct Snippet: Decodable {
            let title: String
            let channelTitle: String
            let channelId: String
            let publishedAt: String
            let description: String?
            let defaultAudioLanguage: String?
            let defaultLanguage: String?
            let categoryId: String?
            let thumbnails: Thumbnails?
            struct Thumbnails: Decodable {
                let medium: Thumb?
                let high: Thumb?
                struct Thumb: Decodable { let url: String }
            }
        }

        struct ContentDetails: Decodable {
            let duration: String
            let contentRating: Ratings?
            struct Ratings: Decodable { let ytRating: String? }
        }
    }
}

enum YTAPIError: Error {
    case noAccessToken
    case badStatus(Int, String)
    case decodeFailed
}

final class YouTubeAPI {
    static let shared = YouTubeAPI()
    private init() {}

    private func makeRequest(url: URL) async throws -> URLRequest {
        let token = try await AuthManager.freshToken()
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return req
    }

    private var session = URLSession(configuration: .ephemeral)
    private(set) var requestsThisSession = 0

    func resetSession() {
        Self.channelImages.removeAll()
        requestsThisSession = 0
        session.invalidateAndCancel()
        session = URLSession(configuration: .ephemeral)
    }

    private func response(for request: URLRequest) async throws -> (Data, URLResponse) {
        let activeSession = session
        for attempt in 0...2 {
            guard activeSession === session else { throw CancellationError() }
            try Task.checkCancellation()
            requestsThisSession += 1
            do {
                let result = try await session.data(for: request)
                guard let http = result.1 as? HTTPURLResponse,
                      [502, 503, 504].contains(http.statusCode), attempt < 2 else { return result }
                if let header = http.value(forHTTPHeaderField: "Retry-After") {
                    guard let delay = Int(header), (0...10).contains(delay) else { return result }
                    try await Task.sleep(for: .seconds(delay))
                    continue
                }
            } catch let error as URLError {
                guard attempt < 2, [.networkConnectionLost, .timedOut].contains(error.code) else { throw error }
            }
            try await Task.sleep(for: .milliseconds((attempt + 1) * 600 + Int.random(in: 0...200)))
        }
        throw URLError(.cannotLoadFromNetwork)
    }

    private func fetch<T: Decodable>(_ url: URL, as type: T.Type) async throws -> T {
        let activeSession = session
        try Task.checkCancellation()
        let req = try await makeRequest(url: url)
        guard activeSession === session else { throw CancellationError() }
        let (data, resp) = try await response(for: req)
        guard activeSession === session else { throw CancellationError() }

        guard let http = resp as? HTTPURLResponse else {
            throw YTAPIError.badStatus(-1, "No HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw YTAPIError.badStatus(http.statusCode, body)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw YTAPIError.decodeFailed
        }
    }
}

extension YouTubeAPI {

    func fetchAllSubscriptions(maxPerPage: Int = 50) async throws -> [ChannelItem] {
        var out: [ChannelItem] = []
        var pageToken: String? = nil

        repeat {
            guard var comps = URLComponents(string: "https://www.googleapis.com/youtube/v3/subscriptions") else { throw URLError(.badURL) }
            comps.queryItems = [
                .init(name: "part", value: "snippet"),
                .init(name: "mine", value: "true"),
                .init(name: "maxResults", value: "\(min(maxPerPage, 50))")
            ]
            if let pageToken { comps.queryItems?.append(.init(name: "pageToken", value: pageToken)) }

            guard let url = comps.url else { throw URLError(.badURL) }
            let res: SubscriptionsResponse = try await fetch(url, as: SubscriptionsResponse.self)
            out += res.items.map { ChannelItem(id: $0.snippet.resourceId.channelId, title: $0.snippet.title) }
            pageToken = res.nextPageToken
        } while pageToken != nil

        return out
    }
}

extension YouTubeAPI {

    func fetchAllLikedVideos(maxPerPage: Int = 50) async throws -> [LikedVideoItem] {
        var out: [LikedVideoItem] = []
        var pageToken: String? = nil

        repeat {
            guard var comps = URLComponents(string: "https://www.googleapis.com/youtube/v3/videos") else { throw URLError(.badURL) }
            comps.queryItems = [
                .init(name: "part", value: "snippet"),
                .init(name: "myRating", value: "like"),
                .init(name: "maxResults", value: "\(min(maxPerPage, 50))")
            ]
            if let pageToken { comps.queryItems?.append(.init(name: "pageToken", value: pageToken)) }

            guard let url = comps.url else { throw URLError(.badURL) }
            let res: LikedVideosResponse = try await fetch(url, as: LikedVideosResponse.self)
            out += res.items.map { LikedVideoItem(id: $0.id, title: $0.snippet.title) }
            pageToken = res.nextPageToken
        } while pageToken != nil

        return out
    }
}

extension YouTubeAPI {

    func fetchAllPlaylists(maxPerPage: Int = 50) async throws -> [PlaylistItem] {
        var out: [PlaylistItem] = []
        var pageToken: String? = nil

        repeat {
            guard var comps = URLComponents(string: "https://www.googleapis.com/youtube/v3/playlists") else { throw URLError(.badURL) }
            comps.queryItems = [
                .init(name: "part", value: "snippet"),
                .init(name: "mine", value: "true"),
                .init(name: "maxResults", value: "\(min(maxPerPage, 50))")
            ]
            if let pageToken { comps.queryItems?.append(.init(name: "pageToken", value: pageToken)) }

            guard let url = comps.url else { throw URLError(.badURL) }
            let res: PlaylistsResponse = try await fetch(url, as: PlaylistsResponse.self)
            out += res.items.map { PlaylistItem(id: $0.id, title: $0.snippet.title) }
            pageToken = res.nextPageToken
        } while pageToken != nil

        return out
    }
}

extension YouTubeAPI {
    private(set) static var channelImages: [String: String] = [:]

    func uploads(for channels: [String]) async throws -> [String] {
        var parts = URLComponents(string: "https://www.googleapis.com/youtube/v3/channels")
        parts?.queryItems = [
            .init(name: "part", value: "contentDetails,snippet"),
            .init(name: "id", value: channels.joined(separator: ",")),
            .init(name: "maxResults", value: "50")
        ]
        guard let url = parts?.url else { throw URLError(.badURL) }
        let channels = try await fetch(url, as: UploadsResponse.self).items
        for channel in channels {
            Self.channelImages[channel.id] = channel.snippet?.thumbnails?["default"]?.url
        }
        return channels.compactMap {
            $0.contentDetails.relatedPlaylists.uploads
        }
    }
}

extension YouTubeAPI {
    func fetchRecentLikedVideoIds(limit: Int = 50) async throws -> [String] {
        // videos.list supports maxResults (50 max)
        guard var comps = URLComponents(string: "https://www.googleapis.com/youtube/v3/videos") else { throw URLError(.badURL) }
        comps.queryItems = [
            .init(name: "part", value: "id"),
            .init(name: "myRating", value: "like"),
            .init(name: "maxResults", value: "\(min(limit, 50))")
        ]
        guard let url = comps.url else { throw URLError(.badURL) }
        let res: LikedVideosIdsResponse = try await fetch(url, as: LikedVideosIdsResponse.self)
        return res.items.map { $0.id }
    }
}

extension YouTubeAPI {
    func fetchRecentPlaylistVideoIds(playlistId: String, maxResults: Int = 50) async throws -> [String] {
        guard var comps = URLComponents(string: "https://www.googleapis.com/youtube/v3/playlistItems") else { throw URLError(.badURL) }
        comps.queryItems = [
            .init(name: "part", value: "snippet"),
            .init(name: "playlistId", value: playlistId),
            .init(name: "maxResults", value: "\(min(maxResults, 50))")
        ]
        guard let url = comps.url else { throw URLError(.badURL) }
        let res: PlaylistItemsResponse = try await fetch(url, as: PlaylistItemsResponse.self)
        return res.items.compactMap { $0.snippet.resourceId.videoId }
    }
}

extension YouTubeAPI {
    
    private static let durationPattern = try? NSRegularExpression(pattern: #"PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?"#)

    private func isoDurationSeconds(_ iso: String) -> Int {
        // Examples: PT45S, PT2M13S, PT1H3M5S
        var seconds = 0
        guard let regex = Self.durationPattern else { return 0 }

        if let match = regex.firstMatch(in: iso, range: NSRange(iso.startIndex..., in: iso)) {
            if let r = Range(match.range(at: 1), in: iso), let h = Int(iso[r]) { seconds += h * 3600 }
            if let r = Range(match.range(at: 2), in: iso), let m = Int(iso[r]) { seconds += m * 60 }
            if let r = Range(match.range(at: 3), in: iso), let s = Int(iso[r]) { seconds += s }
        }
        return seconds
    }

    func hydrateVideos(ids: [String], excludeShorts: Bool = true, minVideoLengthSeconds: Int = 0) async throws -> [FeedVideo] {
        guard !ids.isEmpty else { return [] }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        func parseDate(_ s: String) -> Date? {
            if let d = iso.date(from: s) { return d }
            let iso2 = ISO8601DateFormatter()
            iso2.formatOptions = [.withInternetDateTime]
            return iso2.date(from: s)
        }

        guard var comps = URLComponents(string: "https://www.googleapis.com/youtube/v3/videos") else { throw URLError(.badURL) }
        comps.queryItems = [
            .init(name: "part", value: "snippet,contentDetails,status"),
            .init(name: "id", value: ids.joined(separator: ","))
        ]

        guard let url = comps.url else { throw URLError(.badURL) }
        let res: VideosHydrateResponse = try await self.fetch(url, as: VideosHydrateResponse.self)

        return res.items.compactMap { item in
            guard item.status.embeddable == true,
                  item.status.privacyStatus != "private",
                  item.contentDetails.contentRating?.ytRating != "ytAgeRestricted" else { return nil }
            let secs = self.isoDurationSeconds(item.contentDetails.duration)
            if excludeShorts {
                if secs <= 60 { return nil }  // treat <= 60s as Shorts
            }
            if secs < minVideoLengthSeconds { return nil }

            guard let published = parseDate(item.snippet.publishedAt) else { return nil }
            let thumb = item.snippet.thumbnails?.high?.url ?? item.snippet.thumbnails?.medium?.url

            return FeedVideo(
                id: item.id,
                title: item.snippet.title,
                channelTitle: item.snippet.channelTitle,
                publishedAt: published,
                thumbnailURL: thumb,
                duration: secs,
                channelId: item.snippet.channelId,
                language: item.snippet.defaultAudioLanguage ?? item.snippet.defaultLanguage,
                summarySource: item.snippet.description.map { String($0.prefix(750)) },
                category: item.snippet.categoryId,
                channelImage: Self.channelImages[item.snippet.channelId],
                madeForKids: item.status.madeForKids,
                checkedAt: .now
            )
        }
    }
}

extension YTAPIError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .noAccessToken, .badStatus(401, _):
            String(localized: "Your session expired. Sign out and sign back in.")
        case .badStatus(403, let body) where body.contains("quotaExceeded"):
            String(localized: "YouTube’s daily request limit was reached. Try again later.")
        case .badStatus(403, _):
            String(localized: "YouTube denied access. Check your account permissions.")
        case .badStatus(let code, _):
            String(localized: "YouTube request failed (\(code)). Try again later.")
        case .decodeFailed:
            String(localized: "Couldn’t read the response from YouTube.")
        }
    }
}
