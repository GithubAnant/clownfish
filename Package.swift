// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Clownfish",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "Clownfish", targets: ["Clownfish"])
    ],
    targets: [
        .executableTarget(
            name: "Clownfish"
        )
    ]
)
