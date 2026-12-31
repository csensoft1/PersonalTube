import Foundation

@MainActor
struct FeedService {
    private let api = YouTubeAPI.shared

    func build(_ sources: ProfileSources, minimum: Int) async throws -> (videos: [FeedVideo], partial: Bool) {
        var playlists = Set(sources.playlistIds)
        var failure: Error?
        var missing = false
        for batch in Array(Set(sources.channelIds)).batches {
            do {
                let uploads = try await api.uploads(for: batch)
                if uploads.count < batch.count { missing = true }
                playlists.formUnion(uploads)
            } catch { failure = error }
        }

        var ids = Set<String>()
        var succeeded = false
        var queue = playlists.map(Optional.some)
        if sources.includeLikes { queue.append(nil) }
        // A nil source represents the signed-in user's likes.
        await withTaskGroup(of: Result<[String], Error>.self) { group in
            while !queue.isEmpty || !group.isEmpty {
                for _ in 0..<(group.isEmpty ? 4 : 1) {
                    guard let source = queue.popLast() else { break }
                    group.addTask {
                        do {
                            if let source {
                                return .success(try await YouTubeAPI.shared.fetchRecentPlaylistVideoIds(playlistId: source))
                            }
                            return .success(try await YouTubeAPI.shared.fetchRecentLikedVideoIds())
                        } catch { return .failure(error) }
                    }
                }
                switch await group.next() {
                case .success(let videos):
                    succeeded = true
                    ids.formUnion(videos)
                case .failure(let error): failure = error
                case nil: break
                }
            }
        }
        try Task.checkCancellation()
        if !succeeded, let failure { throw failure }
        if !succeeded && missing { throw YTAPIError.badStatus(404, "") }
        var videos: [FeedVideo] = []
        var hydrated = false
        for batch in Array(ids).batches {
            try Task.checkCancellation()
            do {
                videos += try await api.hydrateVideos(ids: batch, minVideoLengthSeconds: minimum)
                hydrated = true
            } catch { failure = error }
        }
        if !ids.isEmpty && !hydrated, let failure { throw failure }
        return (videos.sorted { $0.publishedAt > $1.publishedAt }, missing || failure != nil)
    }
}

private extension Array where Element == String {
    var batches: [[String]] {
        stride(from: 0, to: count, by: 50).map { Array(self[$0..<Swift.min($0 + 50, count)]) }
    }
}
