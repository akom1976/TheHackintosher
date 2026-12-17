// swift-tools-version:5.9
// The Hackintosher — strumento di diagnostica e "Apple Parity" per sistemi Hackintosh.
//
// Il progetto è un Swift Package: si apre direttamente in Xcode (File ▸ Open… ▸ Package.swift)
// oppure si compila da terminale con `swift build`. Lo script `Scripts/build-app.sh`
// impacchetta l'eseguibile in un bundle `.app` firmato ad-hoc.

import PackageDescription

let package = Package(
    name: "TheHackintosher",
    platforms: [
        .macOS(.v13) // NavigationSplitView, Gauge e API VideoToolbox moderne.
    ],
    products: [
        .executable(name: "TheHackintosher", targets: ["TheHackintosher"])
    ],
    targets: [
        .executableTarget(
            name: "TheHackintosher",
            path: "Sources/TheHackintosher",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Metal"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreMedia")
            ]
        ),
        .testTarget(
            name: "TheHackintosherTests",
            dependencies: ["TheHackintosher"],
            path: "Tests/TheHackintosherTests"
        )
    ]
)
