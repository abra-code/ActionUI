// swift-tools-version: 6.0
//
// ActionUIQuickLook - an optional ActionUI add-on, packaged as a Swift package.
//
// The product is a static library that compiles against ActionUI's public API. It does NOT
// embed ActionUI: SPM builds ActionUI once and the host app links it, so the add-on only
// references ActionUI's symbols (resolved at the host's final link) - the same "compile
// against, do not link" relationship the standalone xcodegen project expresses with
// link: false. The host links this product + ActionUI and calls ActionUIQuickLook.register().

// The product FilePreviews says how a file is shown. It is plain Swift without ActionUI, for the element where the system
// has no Quick Look, and for actionui-mcp. Linux and Windows have only that product yet.

import PackageDescription

let filePreviews: [Target] = [
    .target(name: "FilePreviews", path: "FilePreviews"),
    .testTarget(name: "FilePreviewsTests", dependencies: ["FilePreviews"], path: "Tests"),
]

#if os(Linux) || os(Windows)
let package = Package(
    name: "ActionUIQuickLook",
    products: [
        .library(name: "FilePreviews", targets: ["FilePreviews"]),
    ],
    targets: filePreviews
)
#else
let package = Package(
    name: "ActionUIQuickLook",
    platforms: [
        .macOS("14.6"),
        .iOS("17.6"),
        .visionOS("2.6"),
    ],
    products: [
        .library(name: "ActionUIQuickLook", targets: ["ActionUIQuickLook"]),
        // Resource-only docs product, mirroring core ActionUIDocumentation. A client that links
        // this gets the add-on's schema doc + insert template copied into its bundle.
        .library(name: "ActionUIQuickLookDocumentation", targets: ["ActionUIQuickLookDocumentation"]),
        .library(name: "FilePreviews", targets: ["FilePreviews"]),
    ],
    dependencies: [
        .package(path: "../.."),   // the ActionUI package at the repo root
    ],
    targets: [
        .target(
            name: "ActionUIQuickLook",
            dependencies: [
                .product(name: "ActionUI", package: "ActionUI"),
            ],
            path: "Sources"
        ),
        // Bundles this add-on's Documentation/ (the per-element .md schema doc and .json insert
        // template) as SPM resources, the same way the core ActionUIDocumentation target bundles
        // Documentation/Schemas + Documentation/Elements. Not linked into the add-on library.
        .target(
            name: "ActionUIQuickLookDocumentation",
            path: "Documentation",
            sources: ["ActionUIQuickLookDocumentation.swift"],
            resources: [
                .copy("Schemas"),
                .copy("Elements"),
            ]
        ),
    ] + filePreviews
)
#endif
