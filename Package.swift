// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "CodexInspector",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "CodexInspector", targets: ["CodexInspector"])
    ],
    targets: [
        .executableTarget(
            name: "CodexInspector",
            exclude: ["Info.plist"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Sources/CodexInspector/Info.plist"
                ])
            ]
        )
    ]
)
