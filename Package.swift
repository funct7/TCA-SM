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
    // Minimums are no newer than Kakao T's versions. Package.resolved pins Kakao T's actual
    // versions so this package builds and tests against them, with one exception:
    // xctest-dynamic-overlay is 1.13.1 (which forwards to swift-issue-reporting 2.1.2) instead of
    // 1.5.2, because 1.5.2 crashes TCA's TestStore on Xcode 27. The library itself only uses
    // IssueReporting API that 1.5.2 also has.
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", from: "1.26.1"),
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
