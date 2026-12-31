//
//  ProfilesVM.swift
//  Personal Tube
//
//  Created by Senthil Kumar Chandrasekaran on 1/16/26.
//

import Foundation
import Observation

@MainActor
@Observable
final class ProfilesVM {
    var profiles: [Profile] = []
    var loadError: String?

    func load() async {
        loadError = nil
        do {
            try await AppDB.shared.open()
            profiles = try await AppDB.shared.fetchProfiles()
        } catch {
            loadError = error.localizedDescription
        }
    }
}
