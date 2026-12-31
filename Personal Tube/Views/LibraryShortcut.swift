import AppIntents
import Foundation

struct OpenLibraryIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Watch Later"
    static let supportedModes: IntentModes = .foreground

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(true, forKey: "libraryShortcut")
        return .result()
    }
}

struct TubeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenLibraryIntent(),
                    phrases: ["Open Watch Later in \(.applicationName)", "Show my library in \(.applicationName)"],
                    shortTitle: "Watch Later", systemImageName: "books.vertical")
    }
}
