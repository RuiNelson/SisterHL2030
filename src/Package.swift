// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-2.0-or-later

// The driver's encoder as a Swift package, so that the Sister HL2030 app (App/) links the very code the driver prints
// with, statically, through its C interface (encoder/include/sister_encoder.h). CMake builds the same sources into
// sisterhl2030_encoder for the driver; this manifest only lets SwiftPM do the same for the app. It is at src/, not in
// encoder/, because the sources include each other as "encoder/...".

import PackageDescription

let package = Package(
    name: "SisterEncoder",
    platforms: [.macOS(.v11)],
    products: [
        .library(name: "SisterEncoder", targets: ["SisterEncoder"]),
    ],
    targets: [
        .target(
            name: "SisterEncoder",
            path: "encoder",
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath(".."),
            ]
        ),
    ],
    cxxLanguageStandard: .cxx17
)
