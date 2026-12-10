// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "WacomCompanion",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "WacomCompanion", targets: ["WacomCompanion"]),
    ],
    targets: [
        // Saf mantık: eğri, filtre, profil — test edilebilir, AppKit bağımlılığı yok.
        .target(name: "CompanionCore"),
        .executableTarget(
            name: "WacomCompanion",
            dependencies: ["CompanionCore"],
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .testTarget(name: "CompanionCoreTests", dependencies: ["CompanionCore"]),
    ]
)
