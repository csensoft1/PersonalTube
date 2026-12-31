//
//  YTLibraryVM.swift
//  Personal Tube
//
//  Created by Senthil Kumar Chandrasekaran on 1/16/26.
//

import Observation
import Foundation

@MainActor
@Observable
final class YTLibraryVM {
    var channels: [ChannelItem] = []
    var liked: [LikedVideoItem] = []
    var playlists: [PlaylistItem] = []

    func loadAll() async throws {
        async let c = YouTubeAPI.shared.fetchAllSubscriptions()
        async let l = YouTubeAPI.shared.fetchAllLikedVideos()
        async let p = YouTubeAPI.shared.fetchAllPlaylists()
        (channels, liked, playlists) = try await (c, l, p)
    }
}
