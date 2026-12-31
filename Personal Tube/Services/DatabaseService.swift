//
//  DatabaseService.swift
//  Personal Tube
//
//  Created by Senthil Kumar Chandrasekaran on 1/16/26.
//
import Foundation
import SQLite3

struct ProfileSources {
    let channelIds: [String]
    let playlistIds: [String]
    let includeLikes: Bool
}

actor AppDB {
    @MainActor private(set) static var shared = AppDB()

    @MainActor static func selectAccount(_ account: String) async {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: "legacyOwner") == nil {
            defaults.set(account, forKey: "legacyOwner")
        }
        let file = defaults.string(forKey: "legacyOwner") == account ? "app.sqlite" : "profiles-\(account).sqlite"
        let old = shared
        shared = AppDB(path: URL.documentsDirectory.appendingPathComponent(file).path)
        await old.retire()
    }

    // Close the active connection before deleting its database and sidecars.
    func eraseAccount() throws -> [String] {
        try open()
        let ids = try fetchProfiles().map(\.id)
        try exec("PRAGMA secure_delete = ON;")
        try exec("DELETE FROM Profiles;")
        for id in ids { Self.clearPreferences(id) }
        retire()
        try Self.removeDatabase(at: URL(fileURLWithPath: path))
        return ids
    }

    nonisolated static func clearPreferences(_ id: String) {
        for prefix in ["viewing.", "lastFeed.", "syncFolder.", "syncBase."] {
            UserDefaults.standard.removeObject(forKey: prefix + id)
        }
    }

    private static func removeDatabase(at url: URL) throws {
        for suffix in ["-shm", "-wal", "-journal", ""] {
            let file = URL(fileURLWithPath: url.path + suffix)
            if FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    func eraseOtherAccounts() throws {
        for url in try FileManager.default.contentsOfDirectory(at: .documentsDirectory, includingPropertiesForKeys: nil) {
            if url.lastPathComponent == "app.sqlite" || url.lastPathComponent.wholeMatch(of: /profiles-[a-f0-9]{64}\.sqlite/) != nil {
                try Self.removeDatabase(at: url)
            }
        }
    }

    private var retired = false

    private func retire() {
        retired = true
        sqlite3_close(db)
        db = nil
    }

    private var db: OpaquePointer?

    private let path: String

    init(path: String = URL.documentsDirectory.appendingPathComponent("app.sqlite").path) {
        self.path = path
    }

    func open() throws {
        if retired { throw CancellationError() }
        if db != nil { return }

        if sqlite3_open(path, &db) != SQLITE_OK {
            sqlite3_close(db)
            db = nil
            throw NSError(domain: "DB", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unable to open DB"])
        }

        do {
            try exec("PRAGMA foreign_keys = ON;")
            try migrate()
            try purgeExpiredFeeds()
        } catch {
            sqlite3_close(db)
            db = nil
            throw error
        }
    }

    private func migrate() throws {
        let sql = """
        PRAGMA foreign_keys = ON;

        CREATE TABLE IF NOT EXISTS Profiles (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          isKid INTEGER NOT NULL DEFAULT 0,
          minVideoLength INTEGER NOT NULL DEFAULT 0,
          createdAt TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS ProfileSubscriptions (
          id TEXT PRIMARY KEY,
          profileId TEXT NOT NULL,
          channelId TEXT NOT NULL,
          createdAt TEXT NOT NULL,
          FOREIGN KEY(profileId) REFERENCES Profiles(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS ProfileLikedVideos (
          id TEXT PRIMARY KEY,
          profileId TEXT NOT NULL,
          videoId TEXT NOT NULL,
          createdAt TEXT NOT NULL,
          FOREIGN KEY(profileId) REFERENCES Profiles(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS ProfilePlaylists (
          id TEXT PRIMARY KEY,
          profileId TEXT NOT NULL,
          playlistId TEXT NOT NULL,
          createdAt TEXT NOT NULL,
          FOREIGN KEY(profileId) REFERENCES Profiles(id) ON DELETE CASCADE
        );
        
        CREATE TABLE IF NOT EXISTS ProfileFeedCache (
          profileId TEXT PRIMARY KEY,
          fetchedAt TEXT NOT NULL,
          json TEXT NOT NULL
        );

        CREATE UNIQUE INDEX IF NOT EXISTS IX_ProfileSubscriptions_UQ ON ProfileSubscriptions(profileId, channelId);
        CREATE UNIQUE INDEX IF NOT EXISTS IX_ProfileLikedVideos_UQ ON ProfileLikedVideos(profileId, videoId);
        CREATE UNIQUE INDEX IF NOT EXISTS IX_ProfilePlaylists_UQ ON ProfilePlaylists(profileId, playlistId);

        CREATE INDEX IF NOT EXISTS IX_ProfileSubscriptions_profileId ON ProfileSubscriptions(profileId);
        CREATE INDEX IF NOT EXISTS IX_ProfileLikedVideos_profileId ON ProfileLikedVideos(profileId);
        CREATE INDEX IF NOT EXISTS IX_ProfilePlaylists_profileId ON ProfilePlaylists(profileId);
        """
        try exec(sql)
    }

    private func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<Int8>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "Unknown SQLite error"
            sqlite3_free(err)
            throw NSError(domain: "DB", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    func fetchProfiles() throws -> [Profile] {
        let sql = "SELECT id, name, isKid, minVideoLength FROM Profiles ORDER BY name COLLATE NOCASE;"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw NSError(domain: "DB", code: 3, userInfo: [NSLocalizedDescriptionKey: "prepare failed"])
        }

        var out: [Profile] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = String(cString: sqlite3_column_text(stmt, 0))
            let name = String(cString: sqlite3_column_text(stmt, 1))
            let isKid = sqlite3_column_int(stmt, 2) == 1
            let minLen = Int(sqlite3_column_int(stmt, 3))
            out.append(Profile(id: id, name: name, isKid: isKid, minVideoLength: minLen))
        }
        return out
    }

    @discardableResult
    func createProfile(
        name: String,
        isKid: Bool,
        minVideoLength: Int,
        channelIds: [String],
        videoIds: [String],
        playlistIds: [String]
    ) throws -> String {
        let profileId = UUID().uuidString
        let now = ISO8601DateFormatter().string(from: Date())

        try exec("BEGIN;")
        do {
            // Profiles
            try run(
                "INSERT INTO Profiles (id, name, isKid, minVideoLength, createdAt) VALUES (?, ?, ?, ?, ?);",
                binds: { stmt in
                    bindText(stmt, 1, profileId)
                    bindText(stmt, 2, name)
                    sqlite3_bind_int(stmt, 3, isKid ? 1 : 0)
                    sqlite3_bind_int(stmt, 4, Int32(minVideoLength))
                    bindText(stmt, 5, now)
                }
            )

            // Subscriptions
            for cid in Set(channelIds) {
                try run(
                    "INSERT OR IGNORE INTO ProfileSubscriptions (id, profileId, channelId, createdAt) VALUES (?, ?, ?, ?);",
                    binds: { stmt in
                        bindText(stmt, 1, UUID().uuidString)
                        bindText(stmt, 2, profileId)
                        bindText(stmt, 3, cid)
                        bindText(stmt, 4, now)
                    }
                )
            }

            // Liked videos
            for vid in Set(videoIds) {
                try run(
                    "INSERT OR IGNORE INTO ProfileLikedVideos (id, profileId, videoId, createdAt) VALUES (?, ?, ?, ?);",
                    binds: { stmt in
                        bindText(stmt, 1, UUID().uuidString)
                        bindText(stmt, 2, profileId)
                        bindText(stmt, 3, vid)
                        bindText(stmt, 4, now)
                    }
                )
            }

            // Playlists
            for pid in Set(playlistIds) {
                try run(
                    "INSERT OR IGNORE INTO ProfilePlaylists (id, profileId, playlistId, createdAt) VALUES (?, ?, ?, ?);",
                    binds: { stmt in
                        bindText(stmt, 1, UUID().uuidString)
                        bindText(stmt, 2, profileId)
                        bindText(stmt, 3, pid)
                        bindText(stmt, 4, now)
                    }
                )
            }

            try exec("COMMIT;")
            return profileId
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    private func run(_ sql: String, binds: (OpaquePointer?) -> Void) throws {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw NSError(domain: "DB", code: 4, userInfo: [NSLocalizedDescriptionKey: "prepare failed"])
        }
        binds(stmt)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            let msg = String(cString: sqlite3_errmsg(db))
            throw NSError(domain: "DB", code: 5, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT)
    }
}

nonisolated private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

extension AppDB {
    func clearFeedCache(profileID: String) throws {
        try open()
        try run("DELETE FROM ProfileFeedCache WHERE profileId = ?;") { bindText($0, 1, profileID) }
        UserDefaults.standard.removeObject(forKey: "lastFeed." + profileID)
    }

    func purgeExpiredFeeds(now: Date = .now) throws {
        let cutoff = ISO8601DateFormatter().string(from: now.addingTimeInterval(-29 * 86400))
        try run("DELETE FROM ProfileFeedCache WHERE fetchedAt <= ?;") { bindText($0, 1, cutoff) }
    }

    func loadFeedCache(profileId: String) throws -> [FeedVideo]? {
        try purgeExpiredFeeds()
        let sql = "SELECT json FROM ProfileFeedCache WHERE profileId = ?;"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        bindText(stmt, 1, profileId)

        guard sqlite3_step(stmt) == SQLITE_ROW,
              let cstr = sqlite3_column_text(stmt, 0)
        else { return nil }

        let json = String(cString: cstr)
        let data = Data(json.utf8)
        return try JSONDecoder().decode([FeedVideo].self, from: data)
    }

    func saveFeedCache(profileId: String, feed: [FeedVideo]) throws {
        let now = ISO8601DateFormatter().string(from: Date())
        let data = try JSONEncoder().encode(feed)
        let json = String(data: data, encoding: .utf8) ?? "[]"

        try exec("BEGIN;")
        do {
            try run(
                """
                INSERT INTO ProfileFeedCache (profileId, fetchedAt, json)
                VALUES (?, ?, ?)
                ON CONFLICT(profileId) DO UPDATE SET fetchedAt=excluded.fetchedAt, json=excluded.json;
                """,
                binds: { stmt in
                    bindText(stmt, 1, profileId)
                    bindText(stmt, 2, now)
                    bindText(stmt, 3, json)
                }
            )
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }
}

extension AppDB {

    func loadProfileSources(profileId: String) throws -> ProfileSources {
        // Channels
        let channelIds = try querySingleColumn(
            sql: "SELECT channelId FROM ProfileSubscriptions WHERE profileId = ?;",
            profileId: profileId
        )

        // Playlists
        let playlistIds = try querySingleColumn(
            sql: "SELECT playlistId FROM ProfilePlaylists WHERE profileId = ?;",
            profileId: profileId
        )

        // Include likes if user has configured at least one liked video OR
        // (If you want likes always, just set to true)
        let includeLikes = try exists(
            sql: "SELECT 1 FROM ProfileLikedVideos WHERE profileId = ? LIMIT 1;",
            profileId: profileId
        )

        return ProfileSources(channelIds: channelIds, playlistIds: playlistIds, includeLikes: includeLikes)
    }

    private func querySingleColumn(sql: String, profileId: String) throws -> [String] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw NSError(domain: "DB", code: 10, userInfo: [NSLocalizedDescriptionKey: "prepare failed"])
        }
        bindText(stmt, 1, profileId)

        var results: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cstr = sqlite3_column_text(stmt, 0) {
                results.append(String(cString: cstr))
            }
        }
        return results
    }

    private func exists(sql: String, profileId: String) throws -> Bool {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw NSError(domain: "DB", code: 11, userInfo: [NSLocalizedDescriptionKey: "prepare failed"])
        }
        bindText(stmt, 1, profileId)

        return sqlite3_step(stmt) == SQLITE_ROW
    }
}
extension AppDB {
    func updateProfile(profileId: String, name: String, isKid: Bool, minVideoLength: Int) throws {
        try open()
        try run(
            "UPDATE Profiles SET name = ?, isKid = ?, minVideoLength = ? WHERE id = ?;",
            binds: { stmt in
                bindText(stmt, 1, name)
                sqlite3_bind_int(stmt, 2, isKid ? 1 : 0)
                sqlite3_bind_int(stmt, 3, Int32(minVideoLength))
                bindText(stmt, 4, profileId)
            }
        )
    }

    func replaceProfileSources(profileId: String, channelIds: [String], videoIds: [String], playlistIds: [String], profile: Profile? = nil) throws {
        try open()
        let now = ISO8601DateFormatter().string(from: Date())

        try exec("BEGIN;")
        do {
            if let profile {
                try updateProfile(profileId: profileId, name: profile.name, isKid: profile.isKid, minVideoLength: profile.minVideoLength)
            }
            // Clear existing
            try run("DELETE FROM ProfileSubscriptions WHERE profileId = ?;", binds: { stmt in bindText(stmt, 1, profileId) })
            try run("DELETE FROM ProfileLikedVideos WHERE profileId = ?;", binds: { stmt in bindText(stmt, 1, profileId) })
            try run("DELETE FROM ProfilePlaylists WHERE profileId = ?;", binds: { stmt in bindText(stmt, 1, profileId) })

            // Insert new
            for cid in Set(channelIds) {
                try run(
                    "INSERT INTO ProfileSubscriptions (id, profileId, channelId, createdAt) VALUES (?, ?, ?, ?);",
                    binds: { stmt in
                        bindText(stmt, 1, UUID().uuidString)
                        bindText(stmt, 2, profileId)
                        bindText(stmt, 3, cid)
                        bindText(stmt, 4, now)
                    }
                )
            }
            for vid in Set(videoIds) {
                try run(
                    "INSERT INTO ProfileLikedVideos (id, profileId, videoId, createdAt) VALUES (?, ?, ?, ?);",
                    binds: { stmt in
                        bindText(stmt, 1, UUID().uuidString)
                        bindText(stmt, 2, profileId)
                        bindText(stmt, 3, vid)
                        bindText(stmt, 4, now)
                    }
                )
            }
            for pid in Set(playlistIds) {
                try run(
                    "INSERT INTO ProfilePlaylists (id, profileId, playlistId, createdAt) VALUES (?, ?, ?, ?);",
                    binds: { stmt in
                        bindText(stmt, 1, UUID().uuidString)
                        bindText(stmt, 2, profileId)
                        bindText(stmt, 3, pid)
                        bindText(stmt, 4, now)
                    }
                )
            }

            try run("DELETE FROM ProfileFeedCache WHERE profileId = ?;") { bindText($0, 1, profileId) }
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }
}

extension AppDB {
    /// Deletes a profile and all of its related data via foreign key cascades.
    /// - Parameter id: The profile id to delete.
    func deleteProfile(id: String) throws {
        try open()
        try exec("BEGIN;")
        do {
            // Delete the profile row; related rows cascade via FK constraints.
            try run(
                "DELETE FROM Profiles WHERE id = ?;",
                binds: { stmt in
                    bindText(stmt, 1, id)
                }
            )
            // Also clear any cached feed for this profile (in case FK isn't set there)
            try run(
                "DELETE FROM ProfileFeedCache WHERE profileId = ?;",
                binds: { stmt in
                    bindText(stmt, 1, id)
                }
            )
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }
}

