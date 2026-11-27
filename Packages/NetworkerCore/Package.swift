// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NetworkerCore",
    defaultLocalization: "cs",
    platforms: [
        .macOS(.v15),
        .iOS(.v18),
    ],
    products: [
        .library(name: "NetworkerCore", targets: ["NetworkerCore"]),
    ],
    targets: [
        .target(
            name: "NetworkerCore",
            resources: [
                .copy("Resources/oui.tsv"),
                .copy("Resources/apple-models.tsv"),
                .copy("Resources/matter-vendors.tsv"),
                .copy("Resources/matter-products.tsv"),
            ]
        ),
        .testTarget(
            name: "NetworkerCoreTests",
            dependencies: ["NetworkerCore"]
        ),
    ]
)
