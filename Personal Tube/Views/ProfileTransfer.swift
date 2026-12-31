import SwiftUI
import UniformTypeIdentifiers

nonisolated struct ProfileArchive: Codable, FileDocument, Equatable {
    static var readableContentTypes: [UTType] { [.json] }
    let name: String
    let kid: Bool
    let minimum: Int
    let subscriptions: [String]
    let playlists: [String]
    let likes: Bool
    let preferences: ViewingPreferences

    init(profile: Profile, sources: ProfileSources, preferences: ViewingPreferences) {
        name = profile.name
        kid = profile.isKid
        minimum = profile.minVideoLength
        subscriptions = sources.channelIds
        playlists = sources.playlistIds
        likes = sources.includeLikes
        self.preferences = preferences
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self = try Self.decode(data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try JSONEncoder().encode(self))
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 12_000_000 else { throw CocoaError(.fileReadTooLarge) }
        let value = try JSONDecoder().decode(Self.self, from: data)
        let prefs = value.preferences
        let library = prefs.library
        let lists = [prefs.history, library.later, library.favorites, library.queue]
        guard !value.name.isEmpty, (0...86400).contains(value.minimum),
              (0...720).contains(prefs.minutes), (0...720).contains(library.reward),
              (0...86400).contains(prefs.seconds), (0...600).contains(library.maximum),
              (0...23).contains(library.startHour), (0...23).contains(library.bedtime),
              (0.5...2).contains(library.speed), (library.photo?.count ?? 0) <= 250000,
              value.subscriptions.count + value.playlists.count <= 5000,
              lists.allSatisfy({ Set($0.map(\.id)).count == $0.count }),
              lists.joined().allSatisfy({ video in
                  video.id.wholeMatch(of: /[a-zA-Z0-9_-]{11}/) != nil &&
                  [video.thumbnailURL, video.channelImage].compactMap { $0 }.allSatisfy { path in
                      guard let url = URL(string: path), url.scheme == "https", let host = url.host else { return false }
                      return host.hasSuffix(".ytimg.com") || host.hasSuffix(".ggpht.com") || host.hasSuffix(".googleusercontent.com")
                  }
              })
        else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }

    @MainActor func createCopy() async throws {
        let db = AppDB.shared
        try await db.open()
        let id = try await db.createProfile(name: name, isKid: kid, minVideoLength: minimum,
                                            channelIds: subscriptions, videoIds: likes ? ["includeLikes"] : [], playlistIds: playlists)
        preferences.save(id)
    }

    static func read(_ url: URL) throws -> Self {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 12_000_000 else { throw CocoaError(.fileReadTooLarge) }
        return try decode(Data(contentsOf: url))
    }
}

struct ProfileTransfer: View {
    let id: String
    @Binding var preferences: ViewingPreferences
    let reload: () -> Void
    @State private var archive: ProfileArchive?
    @State private var exporting = false
    @State private var reading = false
    @State private var pending: ProfileArchive?
    @State private var message = ""
    @State private var choosingFolder = false
    @State private var linked = false
    @State private var syncing = false
    @State private var remote: ProfileArchive?
    private var linkKey: String { "syncFolder." + id }
    private var baseKey: String { "syncBase." + id }

    var body: some View {
        Section {
            Button("Export profile") {
                Task {
                    do {
                        let db = AppDB.shared
                        guard let profile = try await db.fetchProfiles().first(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
                        archive = ProfileArchive(profile: profile, sources: try await db.loadProfileSources(profileId: id), preferences: preferences)
                        exporting = true
                    } catch { message = error.localizedDescription }
                }
            }
            Button("Import or restore profile") { reading = true }
            if linked {
                Button("Sync with Drive folder") { synchronize() }.disabled(syncing)
                Button("Disconnect folder", role: .destructive) { unlink() }
            } else {
                Button("Link iCloud Drive folder") { choosingFolder = true }
            }
            Text("Choose a separate private folder per profile on both devices. Tap Sync on each device to exchange changes. If both copies changed, choose which to keep.").font(.footnote)
            if !message.isEmpty { Text(message).font(.footnote) }
        } header: { Text("Profile files") } footer: {
            Text("Save to iCloud Drive to transfer between devices. The JSON file includes your photo, sources, viewing rules and history. It excludes your PIN and Google credentials. Only restore trusted files.")
        }
        .onAppear { linked = UserDefaults.standard.data(forKey: linkKey) != nil }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            do {
                let folder = try result.get()
                let access = folder.startAccessingSecurityScopedResource()
                defer { if access { folder.stopAccessingSecurityScopedResource() } }
                UserDefaults.standard.set(try folder.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil), forKey: linkKey)
                linked = true
                synchronize()
            } catch { message = error.localizedDescription }
        }
        .confirmationDialog("Choose the profile copy to keep", isPresented: Binding(get: { remote != nil }, set: { if !$0 { remote = nil } }), presenting: remote) { file in
            Button("Use folder copy · \(file.name)", role: .destructive) { apply(file, replace: true, sync: true) }
            Button("Replace folder copy with this device", role: .destructive) { synchronize(overwrite: file) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("The copies differ. The selected copy will replace the other profile, including its viewing rules and history.") }
        .fileExporter(isPresented: $exporting, document: archive, contentType: .json, defaultFilename: "ChannelNest Profile") { result in
            if case .failure(let error) = result { message = error.localizedDescription }
        }
        .fileImporter(isPresented: $reading, allowedContentTypes: [.json]) { result in
            do { pending = try ProfileArchive.read(result.get()) }
            catch { message = error.localizedDescription }
        }
        .confirmationDialog("Import profile?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { file in
            Button("Create new profile") { apply(file, replace: false) }
            Button("Replace current profile", role: .destructive) { apply(file, replace: true) }
            Button("Cancel", role: .cancel) {}
        } message: { file in
            Text("Restoring \(file.name) replaces viewing rules, sources and history if you choose Replace.")
        }
    }

    private func unlink() {
        UserDefaults.standard.removeObject(forKey: linkKey)
        UserDefaults.standard.removeObject(forKey: baseKey)
        linked = false
    }

    private func synchronize(overwrite: ProfileArchive? = nil) {
        syncing = true
        Task {
            defer { syncing = false }
            do {
                let defaults = UserDefaults.standard
                guard let bookmark = defaults.data(forKey: linkKey) else { return }
                let db = AppDB.shared
                guard let profile = try await db.fetchProfiles().first(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
                let local = ProfileArchive(profile: profile, sources: try await db.loadProfileSources(profileId: id), preferences: preferences)
                let base = defaults.data(forKey: baseKey).flatMap { try? ProfileArchive.decode($0) }
                let result = try await FolderSync.exchange(bookmark: bookmark, local: local, base: base, overwrite: overwrite)
                switch result {
                case .conflict(let file): remote = file
                case .download(let file):
                    if local.preferences == preferences { apply(file, replace: true, sync: true) }
                    else { remote = file }
                case .saved:
                    defaults.set(try JSONEncoder().encode(local), forKey: baseKey)
                    message = String(localized: "Profile synced with the selected folder.")
                }
            } catch { message = error.localizedDescription }
        }
    }

    private func apply(_ file: ProfileArchive, replace: Bool, sync: Bool = false) {
        Task {
            do {
                let db = AppDB.shared
                let likes = file.likes ? ["includeLikes"] : []
                if replace {
                    try await db.replaceProfileSources(profileId: id, channelIds: file.subscriptions, videoIds: likes, playlistIds: file.playlists,
                                                       profile: Profile(id: id, name: file.name, isKid: file.kid, minVideoLength: file.minimum))
                    if sync { UserDefaults.standard.set(try JSONEncoder().encode(file), forKey: baseKey) }
                    preferences = file.preferences
                    file.preferences.save(id)
                    reload()
                } else {
                    try await file.createCopy()
                    message = String(localized: "Imported. Open Profiles to switch.")
                }
            } catch { message = error.localizedDescription }
        }
    }
}

nonisolated enum FolderSync {
    enum Outcome { case saved, download(ProfileArchive), conflict(ProfileArchive) }

    @concurrent static func exchange(bookmark: Data, local: ProfileArchive, base: ProfileArchive?, overwrite: ProfileArchive?) async throws -> Outcome {
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let url = folder.appendingPathComponent("PersonalTube.json")
        let data = try JSONEncoder().encode(local)
        _ = try ProfileArchive.decode(data)
        var coordinationError: NSError?
        var outcome: Result<Outcome, Error> = .failure(CocoaError(.fileWriteUnknown))
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { location in
            outcome = Result {
                if FileManager.default.fileExists(atPath: location.path) {
                    let other = try ProfileArchive.read(location)
                    if other == local { return .saved }
                    if other != base && other != overwrite {
                        return local == base ? .download(other) : .conflict(other)
                    }
                }
                try data.write(to: location, options: .atomic)
                return .saved
            }
        }
        if let coordinationError { throw coordinationError }
        return try outcome.get()
    }
}
