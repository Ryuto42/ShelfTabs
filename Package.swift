// swift-tools-version: 6.2

import PackageDescription

// ShelfTabsKit は単体アプリ（ShelfTabs）と統合アプリ（Shoji）の両方から使う
let package = Package(
    name: "ShelfTabs",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "ShelfTabsKit", targets: ["ShelfTabsKit"]),
        .executable(name: "ShelfTabs", targets: ["ShelfTabs"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0")
    ],
    targets: [
        .target(
            name: "ShelfTabsKit",
            path: "Sources/ShelfTabs"
        ),
        .executableTarget(
            name: "ShelfTabs",
            dependencies: [
                "ShelfTabsKit",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/ShelfTabsApp",
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .testTarget(name: "ShelfTabsTests", dependencies: ["ShelfTabsKit"])
    ],
    swiftLanguageModes: [.v5]
)
