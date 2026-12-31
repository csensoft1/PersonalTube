//
//  MainAppView.swift
//  Personal Tube
//
//  Created by Senthil Kumar Chandrasekaran on 1/16/26.
//
import SwiftUI
import LocalAuthentication

struct MainAppView: View {
    @Environment(AuthManager.self) private var auth
    @Environment(ProfileSession.self) private var profileSession

    @State private var vm = ProfileFeedVM()
    @State private var showProfilePicker = false
    @State private var showAddProfile = false
    @State private var showEditProfile = false
    @State private var profilesVM = ProfilesVM()
    @AppStorage("profileLocked") private var isLocked = false
    @State private var preferences = ViewingPreferences()
    @AppStorage("parentPINEnabled") private var pinEnabled = false
    @State private var privacy = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var showPIN = false
    @State private var lockUnavailable = false
    @State private var showSettings = false
    @State private var ready = false
    private var id: String { profileSession.selectedProfileId }
    private var currentName: String {
        profilesVM.profiles.first { $0.id == id }?.name ?? String(localized: "Profile")
    }
    @State private var showDeleteConfirm = false
    @State private var isDeleting = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("ChannelNest")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: { if !isLocked { showProfilePicker = true } }) {
                            Label { Text(currentName) } icon: { ProfileIcon(preferences: preferences) }
                                .labelStyle(.titleAndIcon)
                                .font(.headline)
                                .fontWeight(.semibold)
                                .foregroundStyle(preferences.color)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(.ultraThinMaterial)
                                )
                        }
                        .disabled(isLocked)
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: {
                            if isLocked {
                                if pinEnabled { showPIN = true }
                                else { Task { await attemptUnlockWithBiometrics() } }
                            } else if pinEnabled || LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) {
                                isLocked = true
                            } else {
                                lockUnavailable = true
                            }
                        }) {
                            Image(systemName: isLocked ? "lock.fill" : "lock.open")
                        }
                        .disabled(id.isEmpty && !isLocked)
                        .accessibilityLabel(isLocked ? "Unlock" : "Lock")
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            // Refresh action
                            Button {
                                Task { await refreshNow() }
                            } label: {
                                if vm.isRefreshing {
                                    Label("Refreshing…", systemImage: "arrow.clockwise")
                                } else {
                                    Label("Refresh", systemImage: "arrow.clockwise")
                                }
                            }
                            .disabled(isLocked || vm.isRefreshing || profileSession.selectedProfileId.isEmpty)

                            // Add profile action
                            Button {
                                showAddProfile = true
                            } label: {
                                Label("Add Profile", systemImage: "person.badge.plus")
                            }
                            .disabled(isLocked)

                            // Edit profile action
                            Button {
                                showSettings = true
                            } label: {
                                Label("Settings", systemImage: "gearshape")
                            }
                            .disabled(id.isEmpty || !ready)
                            Button {
                                showEditProfile = true
                            } label: {
                                Label("Edit Profile", systemImage: "pencil")
                            }
                            .disabled(isLocked || profileSession.selectedProfileId.isEmpty)

                            // Delete profile action
                            Button(role: .destructive) {
                                showDeleteConfirm = true
                            } label: {
                                if isDeleting {
                                    Label("Deleting…", systemImage: "trash")
                                } else {
                                    Label("Delete Profile", systemImage: "trash")
                                }
                            }
                            .disabled(isLocked || profileSession.selectedProfileId.isEmpty || isDeleting)

                            Divider()
                            if !auth.email.isEmpty { Text(auth.email) }
                            Button("Privacy and data", systemImage: "hand.raised") { privacy = true }
                            Button("Switch Google account", systemImage: "person.2") { auth.signOut() }
                            Button(role: .destructive) {
                                profileSession.clear()
                                auth.signOut()
                            } label: {
                                Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                            }
                            .disabled(isLocked)
                        } label: {
                            if vm.isRefreshing {
                                // Show spinner in the menu trigger to mirror iMessage behavior during activity
                                ProgressView()
                            } else {
                                HStack(spacing: 2) {
                                    Image(systemName: "line.3.horizontal.circle.fill")
                                }
                                .accessibilityLabel("More")
                            }
                        }
                        .disabled(isLocked)
                    }
                }
                .preferredColorScheme(preferences.library.theme == 1 ? .light : preferences.library.theme == 2 ? .dark : nil)
                .sheet(isPresented: $showProfilePicker) {
                    SelectProfilesSheet(onSelect: { selected in
                        profileSession.selectedProfileId = selected.id
                        showProfilePicker = false


                    })
                }
                .sheet(isPresented: $showAddProfile) {
                    AddProfileLoaderView(onSaved: {
                        Task { await profilesVM.load() }
                        showAddProfile = false
                    })
                }
                .sheet(isPresented: $showEditProfile) {
                    let currentName = profilesVM.profiles.first(where: { $0.id == profileSession.selectedProfileId })?.name ?? ""
                    EditProfileView(profileId: profileSession.selectedProfileId, initialName: currentName) { newName in
                        // TODO: Persist the rename via ProfilesVM if supported
                        Task {
                            await profilesVM.load()
                            await vm.load(id, force: true)
                        }
                        showEditProfile = false
                    }
                }
                .sheet(isPresented: $privacy, onDismiss: {
                    if ready && !id.isEmpty {
                        Task {
                            await profilesVM.load()
                            if profilesVM.loadError == nil && !profilesVM.profiles.contains(where: { $0.id == id }) {
                                profileSession.clear()
                            }
                        }
                    }
                }) { PrivacyView() }
                .sheet(isPresented: $showPIN) {
                    NavigationStack { ParentPIN(setup: false) { isLocked = false } }
                }
                .sheet(isPresented: $showSettings) {
                    ChannelNestSettings(preferences: $preferences, videos: vm.feed, profileID: id) {
                        showSettings = false
                        Task {
                            preferences.updateSavedVideos([:])
                            await profilesVM.load()
                            await vm.load(id, force: true)
                            await refreshSavedVideos()
                        }
                    }
                }
                .task {
                    preferences = ViewingPreferences.read(id)
                    preferences.updateSavedVideos([:])
                    ready = true
                    await profilesVM.load()
                    await vm.load(id)
                    await refreshSavedVideos()
                }
                .onChange(of: vm.feed) {
                    if !vm.feed.isEmpty {
                        preferences.updateSavedVideos(Dictionary(vm.feed.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }))
                    }
                }
                .onDisappear { vm.invalidate() }
                .onChange(of: scenePhase) {
                    if scenePhase == .active && ready && !id.isEmpty && !auth.erasing {
                        preferences.updateSavedVideos([:])
                        if vm.feed.contains(where: { $0.needsRefresh(at: .now) }) {
                            Task { await vm.load(id) }
                        }
                    }
                }
                .onChange(of: auth.erasing) {
                    if auth.erasing { vm.invalidate() }
                }
                .onChange(of: preferences) { old, new in
                    guard ready, !auth.erasing, !id.isEmpty else { return }
                    // Only batch playback ticks. Save edits, pauses and video changes immediately.
                    if new.seconds != old.seconds && new.seconds % 10 != 0 &&
                        new.history.first?.id == old.history.first?.id && new.remaining(on: .now) > 0 { return }
                    new.save(id)
                }
                .onChange(of: scenePhase) {
                    if scenePhase != .active && ready && !auth.erasing && !id.isEmpty { preferences.save(id) }
                }
                .alert("Set a device passcode before locking a profile.", isPresented: $lockUnavailable) {
                    Button("OK", role: .cancel) {}
                }
                .alert("Delete Profile?", isPresented: $showDeleteConfirm) {
                    Button("Cancel", role: .cancel) { }
                    Button("Delete", role: .destructive) {
                        Task { await deleteSelectedProfile() }
                    }
                } message: {
                    Text("This will permanently delete \(currentName) profile and its cached feed.")
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if auth.erasing {
            ProgressView()
        } else if profileSession.selectedProfileId.isEmpty {
            VStack(spacing: 12) {
                Text("No profile selected")
                    .font(.headline)
                Button("Select Profile") { if !isLocked { showProfilePicker = true } }
                    .buttonStyle(.borderedProminent)
            }
            .padding()
        } else {
            VStack(spacing: 0) {
                if let error = vm.error {
                    HStack {
                        Text(error).font(.callout)
                        Spacer()
                        Button("Retry") { Task { await refreshNow() } }
                            .disabled(vm.isRefreshing || isLocked)
                    }.padding()
                }
                if !vm.feed.isEmpty || !preferences.history.isEmpty || !preferences.library.later.isEmpty || !preferences.library.favorites.isEmpty || !preferences.library.queue.isEmpty {
                    VideoPlayerWithListView(videos: vm.feed, preferences: $preferences, locked: isLocked) { showProfilePicker = true }
                        .refreshable { if !isLocked { await refreshNow() } }
                } else if vm.isRefreshing || !ready {
                    VStack {
                        ProgressView("Loading videos…")
                        ForEach(0..<4, id: \.self) { _ in
                            HStack {
                                RoundedRectangle(cornerRadius: 10).frame(width: 120, height: 68)
                                Text("Video title and channel name").redacted(reason: .placeholder)
                                Spacer()
                            }.foregroundStyle(.quaternary)
                        }
                    }.padding()
                } else if vm.error == nil {
                    ContentUnavailableView("No videos", systemImage: "play.rectangle", description: Text("Check your sources and video length filters."))
                    Button("Refresh") { Task { await refreshNow() } }.disabled(isLocked)
                }
            }
        }
    }

    private func refreshSavedVideos() async {
        let database = AppDB.shared
        let profile = id
        let ids = Array(Set(preferences.savedVideos.filter { $0.needsRefresh(at: .now) }.map(\.id)))
        for start in stride(from: 0, to: ids.count, by: 50) {
            guard !Task.isCancelled, !auth.erasing, database === AppDB.shared, profile == id else { return }
            do {
                let batch = Array(ids[start..<min(start + 50, ids.count)])
                let rows = try await YouTubeAPI.shared.hydrateVideos(ids: batch)
                guard !Task.isCancelled, !auth.erasing, database === AppDB.shared, profile == id else { return }
                preferences.updateSavedVideos(Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }))
            } catch {
                if !Task.isCancelled && profile == id { vm.error = error.localizedDescription }
                return
            }
        }
    }

    private func refreshNow() async {
        await vm.refresh(profileId: id)
        await refreshSavedVideos()
    }

    @MainActor
    private func deleteSelectedProfile() async {
        guard !isDeleting else { return }
        let pid = profileSession.selectedProfileId
        guard !pid.isEmpty else { return }
        isDeleting = true
        defer { isDeleting = false }

        // Reuse the biometric approach similar to attemptUnlockWithBiometrics()
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        context.localizedFallbackTitle = "Use Passcode"

        var authError: NSError?
        var authenticated = false

        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &authError) {
            do {
                authenticated = try await context.evaluatePolicy(
                    .deviceOwnerAuthenticationWithBiometrics,
                    localizedReason: "Confirm deletion with Face ID"
                )
            } catch {
                authenticated = false
            }
        }

        // Fallback to passcode if available
        if !authenticated {
            var passcodeError: NSError?
            if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &passcodeError) {
                do {
                    authenticated = try await context.evaluatePolicy(
                        .deviceOwnerAuthentication,
                        localizedReason: "Confirm deletion"
                    )
                } catch {
                    authenticated = false
                }
            }
        }

        guard authenticated else { return }

        // Perform deletion
        do {
            try await AppDB.shared.open()
            try await AppDB.shared.deleteProfile(id: pid)
            AppDB.clearPreferences(pid)
            profileSession.clear()
            vm.feed = []
            vm.error = nil
        } catch {
            // Optionally surface an error via vm.error
            vm.error = error.localizedDescription
        }
    }

    @MainActor
    func attemptUnlockWithBiometrics() async {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        context.localizedFallbackTitle = "Use Passcode" // shown on Face ID prompt

        var error: NSError?

        // 1) Try Face ID / Touch ID first
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            do {
                let ok = try await context.evaluatePolicy(
                    .deviceOwnerAuthenticationWithBiometrics,
                    localizedReason: "Unlock with Face ID"
                )
                if ok { isLocked = false }
                return
            } catch {
                // If user taps "Use Passcode" or biometrics unavailable mid-flight, we can fall back below
            }
        }

        // 2) Optional fallback to passcode (if you want)
        var error2: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error2) {
            do {
                let ok = try await context.evaluatePolicy(
                    .deviceOwnerAuthentication,
                    localizedReason: "Unlock to continue"
                )
                if ok { isLocked = false }
            } catch {
                // keep locked
            }
        }
    }
}

