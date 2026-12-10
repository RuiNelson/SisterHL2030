// swift-tools-version: 6.4
// SPDX-License-Identifier: GPL-2.0-or-later

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ApproachableConcurrency"),
]

let package = Package(
    name: "SisterHL2030",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/SwiftDuet/SwiftDuet.git", from: "0.3.1"),
    ],
    targets: [
        // The cassette target: Main.cassette, the pages of Sources/Frontend, which Scripts/Run.py packs, and
        // Main.cassette.c, which embeds it in the executable. Neither is committed: pack the cassette before building.
        .target(
            name: "FrontendCassette",
            dependencies: [
                .product(name: "Cassette", package: "SwiftDuet"),
            ]
        ),
        // The application's identity, which sdbundler writes into AppIdentity.swift as Distribute.yaml's profile says.
        .target(name: "SDBundlerMailbox"),
        .executableTarget(
            name: "SisterHL2030",
            dependencies: [
                "SDBundlerMailbox",
                .product(name: "SwiftDuet", package: "SwiftDuet"),
                .product(name: "Cassette", package: "SwiftDuet"),
                "FrontendCassette",
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "SisterHL2030Tests",
            dependencies: ["SisterHL2030"],
            swiftSettings: swiftSettings
        ),
    ]
)
