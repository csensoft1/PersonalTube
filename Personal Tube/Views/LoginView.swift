//
//  LoginView.swift
//  Personal Tube
//
//  Created by Senthil Kumar Chandrasekaran on 1/16/26.
//

import SwiftUI
import GoogleSignInSwift

struct LoginView: View {
    @Environment(AuthManager.self) private var auth
    @AppStorage("profileLocked") private var locked = false
    @State private var demo = false
    @State private var privacy = false
    @State private var presentingVC: UIViewController?

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Text("ChannelNest").font(.largeTitle.bold())
                Text("Watch what matters.").font(.headline).foregroundStyle(.secondary)
            }
            Text("Sign in to personalize your YouTube profiles")
                .multilineTextAlignment(.center)

            GoogleSignInButton {
                guard let vc = presentingVC else { return }
                auth.signIn(presentingVC: vc)
            }
            .frame(maxWidth: 300)
            .disabled(presentingVC == nil || auth.signingIn)
            if !locked {
                Button("Try a sample feed") { demo = true }
                    .accessibilityIdentifier("sampleFeed")
                    .fullScreenCover(isPresented: $demo) { SampleFeed() }
            }
            Button("Privacy and YouTube terms") { privacy = true }
                .accessibilityIdentifier("privacyPolicy")
                .sheet(isPresented: $privacy) { PrivacyView() }
            Text("Signing in grants read-only access to your YouTube library. By using this app, you agree to YouTube’s Terms of Service.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding()
        .background(
            ViewControllerResolver { vc in
                presentingVC = vc
            }
        )
    }
}
