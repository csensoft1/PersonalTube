import SwiftUI

struct RootGateView: View {
    @Environment(AuthManager.self) private var auth

    var body: some View {
        switch auth.state {
        case .checking:
            ProgressView("Signing in…").task { await auth.bootstrap() }
        case .signedOut:
            LoginView()
        case .signedIn:
            AccountHome(account: auth.account).id(auth.account)
        case .error(let message):
            VStack(spacing: 12) {
                Text(message).font(.footnote)
                Button("Try again") { auth.signOut() }
            }.padding()
        }
    }
}

private struct AccountHome: View {
    @State private var session: ProfileSession
    @State private var picker = false

    init(account: String) {
        _session = State(initialValue: ProfileSession(account: account))
    }

    var body: some View {
        MainAppView()
            .id(session.selectedProfileId)
            .environment(session)
            .onAppear { picker = session.selectedProfileId.isEmpty }
            .sheet(isPresented: $picker) {
                SelectProfilesSheet { profile in
                    session.selectedProfileId = profile.id
                    picker = false
                }
            }
    }
}
