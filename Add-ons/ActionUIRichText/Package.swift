// swift-tools-version: 6.0
//
// ActionUIRichText - an optional ActionUI add-on, packaged as a Swift package.
//
// It adds a "RichText" element that renders the RichText package's rich-text DISPLAY view: a whole
// Markdown document (headings, code blocks, quotes, lists, GFM tables, inline styling, links) laid
// out into ONE native text view, selectable and copyable as a single unit.
//
// Two dependencies, with different linking stories:
//   - ActionUI: the add-on compiles against ActionUI's public API but does NOT embed it. A static
//     library never embeds its dependencies; SPM builds ActionUI once and the HOST app links it, so
//     this product only references ActionUI's symbols (resolved at the host's final link) - the same
//     "compile against, do not link" relationship the standalone xcodegen project expresses with
//     link: false.
//   - RichText: the first-party remote SPM dependency (github.com/abra-code/RichText) whose view the
//     element uses. SPM pulls it (and its own AsyncImageCache dependency) transitively into any host
//     that links this add-on, so the host links them too - no special handling needed here.
//
// The host links this product (+ ActionUI) and calls ActionUIRichText.register() at launch.
//
// On Linux the add-on is the GTK element (RichText+Adwaita.swift) over the same RichText package, and it links
// ActionUI's ActionUIStatic product: one process has one Swift runtime. It has no Documentation target there:
// Bundle.module needs full Foundation, and with it ICU's data, which the Linux build leaves out.
//
// On Windows the add-on is the WinUI element (RichText+WinUI.swift) over a view of its own target (RichTextWinUI),
// drawn through the shim's C functions (ActionUI's CWinUI product) from the RichText package's model. The view does not
// use ActionUI. The element links ActionUIStatic as on Linux. ActionUI.dll links the add-on (ActionUIWinUI/Library).
// No test or Documentation target there yet.

import PackageDescription

#if os(Linux)
let package = Package(
    name: "ActionUIRichText",
    products: [
        .library(name: "ActionUIRichText", targets: ["ActionUIRichText"]),
    ],
    dependencies: [
        .package(path: "../.."),   // the ActionUI package at the repo root
        // 0.4.0 is its first version with the Linux port.
        .package(url: "https://github.com/abra-code/RichText", from: "0.7.6"),
    ],
    targets: [
        .target(
            name: "ActionUIRichText",
            dependencies: [
                .product(name: "ActionUIStatic", package: "ActionUI"),
                .product(name: "CAdwaita", package: "ActionUI"),
                .product(name: "RichText", package: "RichText"),
            ],
            path: "Sources",
            // The SwiftUI element.
            exclude: ["RichText.swift", "RichTextElementView.swift"]
        ),
        .testTarget(
            name: "RichTextTests",
            dependencies: [
                "ActionUIRichText",
                .product(name: "ActionUIAdwaitaApplication", package: "ActionUI"),
                .product(name: "CAdwaita", package: "ActionUI"),
                .product(name: "RichText", package: "RichText"),
            ],
            path: "Tests"
        ),
    ]
)
#elseif os(Windows)
let package = Package(
    name: "ActionUIRichText",
    products: [
        .library(name: "ActionUIRichText", targets: ["ActionUIRichText"]),
        // The view alone, for another view that shows rich text.
        .library(name: "RichTextWinUI", targets: ["RichTextWinUI"]),
    ],
    dependencies: [
        .package(path: "../.."),   // the ActionUI package at the repo root
        // 0.4.3 is the first version that builds on Windows (the model, with no renderer) and makes public the
        // syntax tokenizer and the image placeholder text this element uses; 0.4.4 the first with the find engine
        // on Windows (RichTextSearch, over Windows' ICU), which find in the element uses.
        // With 0.7.1 an image that is a file on another computer counts as remote.
        // 0.7.6 has the rule for single remote images.
        .package(url: "https://github.com/abra-code/RichText", from: "0.7.6"),
        // The images in the Markdown load through it, as RichText's GTK view loads them on Linux (RichText itself
        // has no renderer and no dependency on Windows). 0.2.7 is its first version with the Windows engine.
        // 0.2.8 is the latest tag, the version every ActionUI package pins.
        .package(url: "https://github.com/abra-code/AsyncImageCache", from: "0.2.8"),
    ],
    targets: [
        // The RichText package's WinUI view, without ActionUI: it must not depend on ActionUIStatic.
        .target(
            name: "RichTextWinUI",
            dependencies: [
                .product(name: "CWinUI", package: "ActionUI"),
                .product(name: "WinUISupport", package: "ActionUI"),
                .product(name: "RichText", package: "RichText"),
                .product(name: "AsyncImageCache", package: "AsyncImageCache"),
            ],
            path: "RichTextWinUI"
        ),
        .target(
            name: "ActionUIRichText",
            dependencies: [
                "RichTextWinUI",
                .product(name: "ActionUIStatic", package: "ActionUI"),
                .product(name: "CWinUI", package: "ActionUI"),
                .product(name: "RichText", package: "RichText"),
            ],
            path: "Sources",
            // The SwiftUI element and the GTK one.
            exclude: ["RichText.swift", "RichTextElementView.swift", "RichText+Adwaita.swift"]
        ),
    ]
)
#else
let package = Package(
    name: "ActionUIRichText",
    platforms: [
        .macOS("14.6"),
        .iOS("17.6"),
        .visionOS("2.6"),
    ],
    products: [
        .library(name: "ActionUIRichText", targets: ["ActionUIRichText"]),
        // Resource-only docs product, mirroring core ActionUIDocumentation. A client that links
        // this gets the add-on's schema doc + insert template copied into its bundle.
        .library(name: "ActionUIRichTextDocumentation", targets: ["ActionUIRichTextDocumentation"]),
    ],
    dependencies: [
        .package(path: "../.."),   // the ActionUI package at the repo root
        // RichText is consumed as a versioned release. (RichText itself pulls AsyncImageCache;
        // SPM resolves it transitively.)
        // 0.2 adds the find engine, highlights and bar behind the "showFindBar" property and the "search" state.
        // 0.2.4 adds remoteImages, behind the "remoteImages" property; 0.2.5 fixes several documents
        // showing the same image at once (all but one kept the placeholder).
        // 0.5.0 opens links through SwiftUI's openURL, so the trust policy decides for less-trusted content
        // (ActionUI's LessTrustedLinks), and a disabled element's links do nothing.
        .package(url: "https://github.com/abra-code/RichText", from: "0.7.6"),
        // DO NOT COMMIT: local path dependency so an unreleased RichText can be built
        // .package(path: "../../../RichText"),   // 0.2: the find engine, highlights and bar
    ],
    targets: [
        .target(
            name: "ActionUIRichText",
            dependencies: [
                .product(name: "ActionUI", package: "ActionUI"),
                .product(name: "RichText", package: "RichText"),
            ],
            path: "Sources"
        ),
        // Bundles this add-on's Documentation/ (the per-element .md schema doc and .json insert
        // template) as SPM resources, the same way the core ActionUIDocumentation target bundles
        // Documentation/Schemas + Documentation/Elements. Not linked into the add-on library.
        .target(
            name: "ActionUIRichTextDocumentation",
            path: "Documentation",
            sources: ["ActionUIRichTextDocumentation.swift"],
            resources: [
                .copy("Schemas"),
                .copy("Elements"),
            ]
        ),
        // Element-level tests (ActionUIRichText); the view's own tests live in the RichText repo.
        .testTarget(
            name: "RichTextTests",
            dependencies: [
                "ActionUIRichText",
                .product(name: "RichText", package: "RichText"),
            ],
            path: "Tests"
        ),
    ]
)
#endif
