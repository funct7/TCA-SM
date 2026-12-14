// swift-tools-version: 6.1
import PackageDescription
import CompilerPluginSupport

let package = Package(
    name: "StateMachine",
    platforms: [
        .iOS(.v16),
        .macOS(.v13),
        .tvOS(.v16),
        .watchOS(.v9),
    ],
    products: [
        .library(name: "StateMachine", targets: ["StateMachine"])
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", from: "1.26.1"),
        .package(url: "https://github.com/pointfreeco/swift-case-paths", from: "1.7.1"),
        // StateMachine calls `reportIssue`, which is `@_transparent`: its body is inlined, so StateMachine links
        // IssueReporting symbols directly and must declare it. Xcode builds StateMachine as its own framework when
        // several app targets link it, and links only what is declared here.
        // Take IssueReporting from the same package as TCA and the other Point-Free packages, or Xcode makes two
        // frameworks named IssueReporting and the build fails. Package.swift (tools 6.4, Xcode 27) uses
        // swift-issue-reporting; this manifest, for older tools (Xcode 26), uses xctest-dynamic-overlay.
        // Keep the two manifests the same in everything else.
        .package(url: "https://github.com/pointfreeco/xctest-dynamic-overlay", from: "1.13.0"),
        // 600.0.0 is the first release with `MacroExpansionContext.lexicalContext`, which the macros use.
        .package(url: "https://github.com/swiftlang/swift-syntax", "600.0.0"..<"605.0.0"),
    ],
    targets: [
        .macro(
            name: "StateMachineMacros",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            ]
        ),
        .target(
            name: "StateMachine",
            dependencies: [
                "StateMachineMacros",
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
                .product(name: "CasePaths", package: "swift-case-paths"),
                .product(name: "IssueReporting", package: "xctest-dynamic-overlay"),
            ]
        ),
        .testTarget(
            name: "StateMachineTests",
            dependencies: [
                "StateMachine",
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ]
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
