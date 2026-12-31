// swift-tools-version: 6.2
import PackageDescription

// Exercise the app's data layer without Google credentials or a simulator.
let package = Package(
    name: "PersonalTubeCore",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "PersonalTubeCore",
            path: "Personal Tube",
            exclude: [
                "Views", "Assets.xcassets", "Services/AuthManager.swift",
                "Services/FeedService.swift", "Services/YouTubeAPI.swift",
                "Services/UIKitTopViewController.swift"
            ],
            sources: ["Models", "Services/AuthState.swift", "Services/DatabaseService.swift"]
        ),
        .testTarget(name: "CoreTests", dependencies: ["PersonalTubeCore"], path: "Tests")
    ]
)
