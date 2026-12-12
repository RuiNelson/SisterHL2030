// swift-tools-version: 6.4
// SPDX-License-Identifier: GPL-2.0-or-later

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ApproachableConcurrency"),
]

let package = Package(
    name: "SisterHL2030",
    // macOS 12.3, not 12.0: its WebKit is the first of macOS 12 with <dialog>, which the page uses.
    platforms: [.macOS("12.3")],
    dependencies: [
        .package(url: "https://github.com/SwiftDuet/SwiftDuet.git", from: "0.6.0"),
        // The driver's encoder, linked statically: the app dithers its samples with the code the driver prints with.
        // Its package is the folder src, so SwiftPM knows it as "src".
        .package(path: "../src"),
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
        // The application's identity, which sd-cli bundle writes into AppIdentity.swift as Distribute.yaml's profile says.
        .target(name: "SDBundlerMailbox"),
        .executableTarget(
            name: "SisterHL2030",
            dependencies: [
                "SDBundlerMailbox",
                .product(name: "SwiftDuet", package: "SwiftDuet"),
                .product(name: "Cassette", package: "SwiftDuet"),
                "FrontendCassette",
                .product(name: "SisterEncoder", package: "src"),
            ],
            // The image the dithering samples are made of, which Scripts/BuildFrontend.py scales from the
            // repository's test target on every build. Not committed.
            resources: [
                .copy("Resources/test_target.png"),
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
