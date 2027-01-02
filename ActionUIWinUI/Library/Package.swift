// swift-tools-version: 6.3
//
// ActionUI.dll and its import library ActionUI.lib, the library for programs in other languages: Python, Node.js,
// Rust and C load it and call its C functions. It holds ActionUI, the C adapter, the application functions and the
// add-ons (Sources/ActionUILinkedAddOns/LinkedAddOns.swift). Scripts/ci-windows.py builds it and puts it in the
// Windows library package, and renders the previews of add-on elements (the test files in ../Apps/Preview/TestFiles/AddOns) with
// ActionUIWinUIAddOnPreview.
//
// It is a package of its own because the add-ons depend on ActionUI, so ActionUI cannot depend on them (as
// ActionUIAdwaita/Library on Linux). Its product must be named ActionUI, which names the DLL, so ActionUI's package
// has no product of that name on Windows: a product's name is unique across a build, whatever its type.
//
// The DLL must export the C functions of ActionUIC.h and ActionUIApp.h. On Windows SwiftPM exports the public
// symbols of only the modules the dynamic product lists, and those functions are in ActionUI's package, so the
// linker takes their names from a module-definition file, ActionUI.def. A new C function is a line there;
// Scripts/ci-windows.py checks the file against the headers as MSVC's preprocessor reads them for Windows.
//
// Windows only. Swift programs do not use this library: they depend on the ActionUI package's ActionUIStatic product
// and on the add-ons they want.

import PackageDescription

let package = Package(
    name: "ActionUILibrary",
    products: [
        .library(name: "ActionUI", type: .dynamic, targets: ["ActionUILibrary"]),
        // The preview tool (ActionUI's ActionUIWinUIPreviewSupport) with the add-ons ActionUI.dll links, for
        // previews of add-on elements (../Apps/Preview/TestFiles/AddOns, rendered by Scripts/ci-windows.py).
        .executable(name: "ActionUIWinUIAddOnPreview", targets: ["ActionUIWinUIAddOnPreview"]),
        // Checks of the add-ons' views without ActionUI, run by Scripts/ci-windows.py.
        .executable(name: "ActionUIWinUIViewCheck", targets: ["ActionUIWinUIViewCheck"]),
    ],
    dependencies: [
        .package(path: "../.."),   // the ActionUI package at the repo root
        .package(path: "../../Add-ons/ActionUIDiff"),
        .package(path: "../../Add-ons/ActionUIQuickLook"),
        .package(path: "../../Add-ons/ActionUICachedImage"),
        .package(path: "../../Add-ons/ActionUIRichText"),
        .package(path: "../../Add-ons/ActionUIHostSurface"),
        .package(path: "../../Add-ons/ActionUIChat"),
        // For the checks, which make documents and conversations. The versions are the add-ons' to say.
        .package(url: "https://github.com/abra-code/ChatView", from: "0.8.11"),
        .package(url: "https://github.com/abra-code/RichText", from: "0.7.1"),
    ],
    targets: [
        // ActionUI.dll: ActionUI with the add-ons, the C adapter and the application functions, exporting the C
        // functions ActionUI.def names. ActionUILibrary.swift holds nothing: the DLL is its dependencies.
        .target(
            name: "ActionUILibrary",
            dependencies: [
                "ActionUILinkedAddOns",
                .product(name: "ActionUICAdapter", package: "ActionUI"),
                .product(name: "ActionUIWinUIApplication", package: "ActionUI"),
            ],
            // Allowed here: this package is only ever built as the root package. A target's linker settings
            // reach every program that links it, so only the DLL links this target.
            linkerSettings: [.unsafeFlags(["-Xlinker", "/DEF:" + Context.packageDirectory + "/ActionUI.def"])]
        ),
        // The add-ons, registered through ActionUILinkedAddOns_register (LinkedAddOns.swift).
        .target(
            name: "ActionUILinkedAddOns",
            dependencies: [
                .product(name: "ActionUIStatic", package: "ActionUI"),
                .product(name: "ActionUIDiff", package: "ActionUIDiff"),
                .product(name: "ActionUIQuickLook", package: "ActionUIQuickLook"),
                .product(name: "ActionUICachedImage", package: "ActionUICachedImage"),
                .product(name: "ActionUIRichText", package: "ActionUIRichText"),
                .product(name: "ActionUIHostSurface", package: "ActionUIHostSurface"),
                .product(name: "ActionUIChat", package: "ActionUIChat"),
            ]
        ),
        // The preview tool with the same add-ons as ActionUI.dll.
        .executableTarget(
            name: "ActionUIWinUIAddOnPreview",
            dependencies: [
                "ActionUILinkedAddOns",
                .product(name: "ActionUIQuickLook", package: "ActionUIQuickLook"),
                .product(name: "ActionUIWinUIPreviewSupport", package: "ActionUI"),
            ]
        ),
        .executableTarget(
            name: "ActionUIWinUIViewCheck",
            dependencies: [
                .product(name: "CWinUI", package: "ActionUI"),
                .product(name: "WinUISupport", package: "ActionUI"),
                .product(name: "RichTextWinUI", package: "ActionUIRichText"),
                .product(name: "RichText", package: "RichText"),
                .product(name: "ChatViewWinUI", package: "ActionUIChat"),
                .product(name: "ChatView", package: "ChatView"),
            ]
        ),
    ]
)
