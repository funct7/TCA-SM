// swift-tools-version: 5.9
import PackageDescription
import CompilerPluginSupport

// Mirrors Kakao T module settings: SWIFT_VERSION 5.x + SWIFT_STRICT_CONCURRENCY = complete.
let kakaoTSwiftSettings: [SwiftSetting] = [
    .enableExperimentalFeature("StrictConcurrency"),
]

let package = Package(
    name: "StateMachine",
    platforms: [
        .iOS(.v17),
        .macOS(.v13),
        .tvOS(.v16),
        .watchOS(.v9),
    ],
    products: [
        .library(name: "StateMachine", targets: ["StateMachine"])
    ],
    // TCA 1.25.0 is the lowest version: NestedStateMachine calls Reducer._reduce, added in 1.25.
    // TCA 1.25.x itself does not compile with Xcode 27 (Swift 6.4); 1.26.0+ does.
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", from: "1.25.0"),
        .package(url: "https://github.com/pointfreeco/swift-case-paths", from: "1.7.1"),
        .package(url: "https://github.com/swiftlang/swift-syntax", "601.0.1"..<"605.0.0"),
    ],
    targets: [
        .macro(
            name: "StateMachineMacros",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            ],
            swiftSettings: kakaoTSwiftSettings
        ),
        .target(
            name: "StateMachine",
            dependencies: [
                "StateMachineMacros",
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
                .product(name: "CasePaths", package: "swift-case-paths"),
            ],
            swiftSettings: kakaoTSwiftSettings
        ),
        .testTarget(
            name: "StateMachineTests",
            dependencies: [
                "StateMachine",
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ],
            swiftSettings: kakaoTSwiftSettings
        ),
        .testTarget(
            name: "StateMachineMacrosTests",
            dependencies: [
                "StateMachineMacros",
                .product(name: "SwiftSyntaxMacrosTestSupport", package: "swift-syntax"),
            ]
        )
    ]
)
