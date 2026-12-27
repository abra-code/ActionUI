// swift-tools-version: 6.0
//
// ActionUIDiff - an optional ActionUI add-on, packaged as a Swift package.
//
// The ActionUIDiff product is a static library that compiles against ActionUI's public API. It does
// NOT embed ActionUI: SPM builds ActionUI once and the host app links it, so the add-on only
// references ActionUI's symbols (resolved at the host's final link) - the same "compile against, do
// not link" relationship the standalone xcodegen project expresses with link: false. The host links
// this product + ActionUI and calls ActionUIDiff.register().
//
// The pure diff-viewer component (module DiffView: SwiftUI / Foundation only, no ActionUI) lives in
// its own repo (github.com/abra-code/DiffView) - the same relationship RichText has to the
// ActionUIRichText add-on. This package ships the `Diff` element wrapper on top of it for JSON
// documents; the chat component consumes the DiffView package directly.
//
// On Linux the add-on is the GTK element (Diff+Adwaita.swift) over the same DiffView package, whose GTK view draws
// the diff, and it links ActionUI's ActionUIStatic product: one process has one Swift runtime. It has no
// Documentation target there: Bundle.module needs full Foundation, and with it ICU's data, which the Linux build
// leaves out.
//
// On Windows the add-on is the WinUI element (Diff+WinUI.swift) over a view of its own target (DiffViewWinUI), drawn
// through the shim's C functions (ActionUI's CWinUI product) from DiffView's model and presentation (DiffView 0.3.2
// builds them alone there). The view does not use ActionUI. The element links ActionUIStatic as on Linux.
// ActionUI.dll links the add-on (ActionUIWinUI/Library). No test or Documentation target there yet.

import PackageDescription

#if os(Linux)
let package = Package(
    name: "ActionUIDiff",
    products: [
        .library(name: "ActionUIDiff", targets: ["ActionUIDiff"]),
    ],
    dependencies: [
        .package(path: "../.."),   // the ActionUI package at the repo root
        // 0.2.0 is its first version with the GTK view.
        // 0.5.0 is the version every ActionUI package pins. It adds the Android and web views; the Swift code is that of 0.3.2.
        .package(url: "https://github.com/abra-code/DiffView", from: "0.5.0"),
    ],
    targets: [
        .target(
            name: "ActionUIDiff",
            dependencies: [
                .product(name: "ActionUIStatic", package: "ActionUI"),
                .product(name: "CAdwaita", package: "ActionUI"),
                .product(name: "DiffView", package: "DiffView"),
            ],
            path: "Sources/ActionUIDiff",
            // The SwiftUI element.
            exclude: ["Diff.swift", "PrivacyInfo.xcprivacy"]
        ),
        .testTarget(
            name: "DiffTests",
            dependencies: [
                "ActionUIDiff",
                .product(name: "ActionUIAdwaitaApplication", package: "ActionUI"),
                .product(name: "CAdwaita", package: "ActionUI"),
                .product(name: "DiffView", package: "DiffView"),
            ],
            path: "Tests"
        ),
    ]
)
#elseif os(Windows)
let package = Package(
    name: "ActionUIDiff",
    products: [
        .library(name: "ActionUIDiff", targets: ["ActionUIDiff"]),
        // The view alone, for another view that shows a diff.
        .library(name: "DiffViewWinUI", targets: ["DiffViewWinUI"]),
    ],
    dependencies: [
        .package(path: "../.."),   // the ActionUI package at the repo root
        // 0.3.1 is its first version that builds on Windows with DiffPresentation public, which this element draws from;
        // 0.3.2 splits a text with Windows line endings (CRLF) into its lines there.
        .package(url: "https://github.com/abra-code/DiffView", from: "0.5.0"),
    ],
    targets: [
        // DiffView's WinUI view, without ActionUI: it must not depend on ActionUIStatic.
        .target(
            name: "DiffViewWinUI",
            dependencies: [
                .product(name: "CWinUI", package: "ActionUI"),
                .product(name: "WinUISupport", package: "ActionUI"),
                .product(name: "DiffView", package: "DiffView"),
            ]
        ),
        .target(
            name: "ActionUIDiff",
            dependencies: [
                "DiffViewWinUI",
                .product(name: "ActionUIStatic", package: "ActionUI"),
                .product(name: "CWinUI", package: "ActionUI"),
            ],
            path: "Sources/ActionUIDiff",
            // The SwiftUI element and the GTK one.
            exclude: ["Diff.swift", "Diff+Adwaita.swift", "PrivacyInfo.xcprivacy"]
        ),
    ]
)
#else
let package = Package(
    name: "ActionUIDiff",
    platforms: [
        .macOS("14.6"),
        .iOS("17.6"),
        .visionOS("2.6"),
    ],
    products: [
        .library(name: "ActionUIDiff", targets: ["ActionUIDiff"]),
        // Resource-only docs product, mirroring core ActionUIDocumentation. A client that links
        // this gets the add-on's schema doc + insert template copied into its bundle.
        .library(name: "ActionUIDiffDocumentation", targets: ["ActionUIDiffDocumentation"]),
    ],
    dependencies: [
        .package(path: "../.."),   // the ActionUI package at the repo root
        // The standalone diff-viewer component in its own repo (github.com/abra-code),
        // consumed as a versioned release.
        // 0.5.0 is the version every ActionUI package pins. It adds the Android and web views; the Swift code is that of 0.3.2.
        .package(url: "https://github.com/abra-code/DiffView", from: "0.5.0"),
    ],
    targets: [
        .target(
            name: "ActionUIDiff",
            dependencies: [
                .product(name: "DiffView", package: "DiffView"),
                .product(name: "ActionUI", package: "ActionUI"),
            ],
            path: "Sources/ActionUIDiff",
            // The privacy manifest (stat on the files it reads), which Apple requires an SDK to ship.
            resources: [.copy("PrivacyInfo.xcprivacy")]
        ),
        // Bundles this add-on's Documentation/ (the per-element .md schema doc and .json insert
        // template) as SPM resources, the same way the core ActionUIDocumentation target bundles
        // Documentation/Schemas + Documentation/Elements. Not linked into the add-on library.
        .target(
            name: "ActionUIDiffDocumentation",
            path: "Documentation",
            sources: ["ActionUIDiffDocumentation.swift"],
            resources: [
                .copy("Schemas"),
                .copy("Elements"),
            ]
        ),
        // Element-level tests (ActionUIDiff); the component's own tests live in the DiffView repo.
        .testTarget(
            name: "DiffTests",
            dependencies: [
                "ActionUIDiff",
                .product(name: "DiffView", package: "DiffView"),
            ],
            path: "Tests"
        ),
    ]
)
#endif
