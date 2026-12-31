//
//  Personal_TubeApp.swift
//  Personal Tube
//
//  Created by Senthil Kumar Chandrasekaran on 1/16/26.
//

import SwiftUI
import GoogleSignIn

@main
struct Personal_TubeApp: App {
    @State private var auth = AuthManager()

    var body: some Scene {
        WindowGroup {
            RootGateView()
                .onOpenURL { url in
                    if url.scheme == "personaltube", url.host == "library" {
                        UserDefaults.standard.set(true, forKey: "libraryShortcut")
                    } else {
                        _ = GIDSignIn.sharedInstance.handle(url)
                    }
                }
                .environment(auth)
        }
    }
}
