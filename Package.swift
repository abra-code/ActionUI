// swift-tools-version: 6.3
// The swift-tools-version declares the minimum version of Swift required to build this package.
// Tools-version 6.3: the C functions use the @c attribute (Swift 6.3, Xcode 26.4), and the Swift 6
// language mode is the default for every target in this package.
//
// ActionUI SPM Package
// Source distribution for https://github.com/abra-code/ActionUI
//
// Products:
//   • ActionUI                       – Core library (Swift)
//   • ActionUISwiftAdapter           – Swift-friendly static wrapper over ActionUI
//   • ActionUICAdapter               – C adapter (header + Swift glue)
//   • ActionUIObjCAdapter            – Objective-C adapter
//   • ActionUIJavaScriptCoreAdapter  – JavaScriptCore adapter
//   • ActionUIWebKitJSAdapter        – WebKit / WKWebView JS bridge adapter
//   • ActionUIRemote                 – Out-of-process binding: Unix socket + JSON-RPC 2.0 server (macOS; on Linux in libActionUI.so)
//   • ActionUIDocumentation          – Resource-only bundle (schemas, templates, index)
//   • ActionUIVerifier               – Document verifier against the element schemas, Foundation only (FoundationEssentials on Linux, no GTK)
//
// The ActionUIViewer preview tool moved to its own aggregator package at Apps/ActionUIViewer so it
// can link the optional add-ons and register their element types (a core target cannot depend on the
// add-ons, which depend on core - that would be circular).
//
// Excluded adapters:
//   • ActionUICppAdapter             – not included in this distribution

import Foundation
import PackageDescription

// Four packages, one chosen at the end. applePackage() is the full package for Apple platforms,
// linuxPackage() the one for Linux: the same module ActionUI, made of the portable code in
// ActionUI/Core, the toolkit-free renderer code in ActionUIRendererShared (layout solvers and
// helpers any non-Apple renderer can use) and the GTK renderer in ActionUIAdwaita.
// windowsPackage() is the same for Windows, with the WinUI renderer in ActionUIWinUI.
// coreCheckPackage() builds only the portable code (ActionUI/Core and ActionUIRendererShared), as
// the module ActionUI; set ACTIONUI_CORE_ONLY=1 to select it on either host, which
// Scripts/check-core.sh does on a Mac to cross-build it for Linux.
let coreOnly = Context.environment["ACTIONUI_CORE_ONLY"] == "1"

// Every path in a target's folder (`target`, relative to the repository; "" for the root) that is
// neither one of `kept` nor a folder on the way to one, for the target's `exclude`: that leaves
// the target holding only the kept folders. Paths are relative to the target's folder, as
// `exclude` and `sources` are. Without it SwiftPM scans the whole folder of a target with
// `sources`: for path "." it takes every app's asset catalog as one of its resources, and in a
// test folder it warns about every other test file. SwiftPM caches a manifest's result by its
// text, not by the folder listing, so a build of such a package passes --manifest-cache none.
func excludingAllBut(_ kept: [String], in target: String = "") -> [String] {
    let root = target.isEmpty ? Context.packageDirectory : Context.packageDirectory + "/" + target
    func walk(_ relative: String) -> [String] {
        let folder = relative.isEmpty ? root : root + "/" + relative
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        var excluded: [String] = []
        for entry in entries.sorted() {
            let path = relative.isEmpty ? entry : relative + "/" + entry
            if kept.contains(path) {
                continue
            }
            if kept.contains(where: { $0.hasPrefix(path + "/") }) {
                excluded += walk(path)
            } else {
                excluded.append(path)
            }
        }
        return excluded
    }
    return walk("")
}

func applePackage() -> Package {
Package(
    name: "ActionUI",
    platforms: [
        .macOS("14.6"),    // macOS 14.6+
        .iOS("17.6"),        // iOS 17.6+
        .tvOS("17.6"),       // tvOS 17.6+
        .watchOS("10.6"),    // watchOS 10.6+
        .visionOS("2.6"),    // visionOS 2.6+
    ],
    products: [
        // MARK: - Core library
        .library(
            name: "ActionUI",
            targets: ["ActionUI"]
        ),

        // MARK: - Menu bar
        // Lifecycle-free JSON->NSMenu builder (default macOS menu bar plus
        // CommandMenu / CommandGroup items).  Shared by ActionUIAppKitApplication
        // and external hosts.  Depends only on ActionUI core.
        .library(
            name: "ActionUIMenuBar",
            targets: ["ActionUIMenuBar"]
        ),

        // MARK: - Swift adapter
        // Provides the @MainActor ActionUISwift struct with a simplified static API.
        // Depends on ActionUI. Suitable for Swift-only clients.
        .library(
            name: "ActionUISwiftAdapter",
            targets: ["ActionUISwiftAdapter"]
        ),

        // MARK: - C adapter
        // Exposes a pure-C API surface for embedding ActionUI in C projects or
        // for use as a stable ABI boundary from other languages.
        .library(
            name: "ActionUICAdapter",
            targets: ["ActionUICAdapter"]
        ),

        // MARK: - SwiftUI application shell
        // A SwiftUI App for app logic in another language (Rust, C, C++): the guest is a library the app
        // starts from its init and that calls ActionUIC.h and ActionUIApp.h. iOS, iPadOS, visionOS and macOS.
        .library(
            name: "ActionUISwiftUIApplication",
            targets: ["ActionUISwiftUIApplication"]
        ),

        // MARK: - Objective-C adapter
        // Wraps ActionUI in Objective-C for integration with ObjC or mixed codebases.
        .library(
            name: "ActionUIObjCAdapter",
            targets: ["ActionUIObjCAdapter"]
        ),

        // MARK: - JavaScriptCore adapter
        // Bridges ActionUI to JavaScriptCore for scripting environments.
        .library(
            name: "ActionUIJavaScriptCoreAdapter",
            targets: ["ActionUIJavaScriptCoreAdapter"]
        ),

        // MARK: - WebKit JS adapter
        // Bridges ActionUI to WKWebView / WebKit JavaScript for hybrid web apps.
        .library(
            name: "ActionUIWebKitJSAdapter",
            targets: ["ActionUIWebKitJSAdapter"]
        ),

        // MARK: - Remote binding
        // Out-of-process access to ActionUI windows: a Unix domain socket server speaking
        // newline-delimited JSON-RPC 2.0, mirroring the C adapter's verb set. Hosts that
        // embed ActionUI start it so that child processes (Python scripts, tools, tests)
        // can read and mutate window state. macOS here; on Linux it is part of libActionUI.so
        // (linuxPackage). See ActionUIRemote/PROTOCOL.md.
        .library(
            name: "ActionUIRemote",
            targets: ["ActionUIRemote"]
        ),

        // MARK: - Documentation bundle
        // Resource-only bundle containing element schemas (.md), JSON templates,
        // and the element index. No code dependencies — consumers access the
        // bundle at runtime via ActionUIDocumentation.bundle.
        .library(
            name: "ActionUIDocumentation",
            targets: ["ActionUIDocumentation"]
        ),

        // MARK: - Document verifier
        // Checks ActionUI JSON documents against the element schemas: unknown property names,
        // wrong value types, unknown enum values, missing required properties, platform issues.
        // Swift twin of the Python verifier in Tools/verifier (both read ActionUIVerifier/Schemas),
        // Foundation only; it does not depend on ActionUI. The command-line tool is in
        // Apps/ActionUIVerifier.
        .library(
            name: "ActionUIVerifier",
            targets: ["ActionUIVerifier"]
        ),
    ],
    targets: [
        // MARK: - ActionUI (core)
        // Pure Swift target. Contains all view types, ActionUIModel, ActionUIRegistry,
        // ActionUIView, and related infrastructure.
        .target(
            name: "ActionUI",
            path: "ActionUI",
            // The privacy manifest (required-reason APIs: fstat in AsyncImage), which Apple requires an SDK
            // to ship itself: an app's own manifest cannot declare a library's use.
            resources: [.copy("PrivacyInfo.xcprivacy")],
            // VideoPlayer.swift imports AVKit, but the code only references the SwiftUI overlay
            // (_AVKit_SwiftUI), so the linker records no dependency on AVKit.framework itself and
            // the overlay's VideoPlayerView then fails at runtime: "failed to demangle superclass of
            // VideoPlayerView from mangled name 'So12AVPlayerViewC'" (AVPlayerView is not loaded).
            // The Xcode project links AVKit.framework explicitly for the same reason (de12140);
            // this is the SwiftPM equivalent, so the viewer and any other package client get it.
            // Unconditional: AVKit exists on every platform this package declares.
            linkerSettings: [
                .linkedFramework("AVKit"),
                .linkedFramework("Charts"),
            ],
        ),

        // MARK: - ActionUIMenuBar
        // Lifecycle-free menu-bar construction.
        .target(
            name: "ActionUIMenuBar",
            dependencies: ["ActionUI"],
            path: "ActionUIMenuBar",
        ),

        // MARK: - ActionUISwiftAdapter
        // Thin Swift wrapper. Public entry point for Swift clients.
        .target(
            name: "ActionUISwiftAdapter",
            dependencies: ["ActionUI"],
            path: "ActionUISwiftAdapter",
        ),

        // MARK: - ActionUICAdapterHeaders
        // Headers-only C target. Owns the public C headers so SPM can build them
        // as a standalone Clang module that ActionUICAdapter (Swift) can import.
        //
        // SPM cannot mix C and Swift in one target Splitting into a dedicated C target
        // sidesteps all bridging-header and module-map issues.
        //
        // Not listed in `products` — internal implementation detail only.
        //
        // Required file layout (no changes to existing files):
        //   ActionUICAdapter/
        //     dummy.c
        //     include/
        //       ActionUICAdapter.h   - umbrella (may keep <ActionUICAdapter/ActionUIC.h>)
        //       ActionUIC.h          - typedefs and public C API
        //     ActionUIC.swift, ActionUIC+Apple.swift - compiled by ActionUICAdapter target below
        //     ActionUIC+POSIX.swift                   - compiled by both ActionUICAdapter targets
        //     ActionUIC+Linux.swift                   - compiled by linuxPackage's ActionUICAdapter
        //     ActionUIC+Windows.swift                 - compiled by windowsPackage's ActionUICAdapter
        //     HeaderCheck/                            - compiled by the Xcode framework target, and
        //                                               by Scripts/check-c-prototypes.sh
        .target(
            name: "ActionUICAdapterHeaders",
            path: "ActionUICAdapter",
            exclude: [
                "ActionUIC.swift",
                "ActionUIC+Apple.swift",
                "ActionUIC+POSIX.swift",
                "ActionUIC+Linux.swift",
                "ActionUIC+Windows.swift",
                "HeaderCheck",
            ],
            publicHeadersPath: "include"
        ),

        // MARK: - ActionUICAdapter (Swift)
        // Swift glue layer over the C API.  Depends on ActionUICAdapterHeaders so that
        // all C typedefs (ActionUILoggerCallback, ActionUILogLevel, ...) are visible
        // to ActionUIC.swift via `import ActionUICAdapterHeaders` — no bridging header
        // or unsafe flags required.
        //
        .target(
            name: "ActionUICAdapter",
            dependencies: ["ActionUI", "ActionUICAdapterHeaders"],
            path: "ActionUICAdapter",
            exclude: [
                // Exclude C sources and headers — owned by ActionUICAdapterHeaders
                "dummy.c",
                "include",
                "HeaderCheck",
                "ActionUIC+Linux.swift",
                "ActionUIC+Windows.swift",
            ],
            sources: ["ActionUIC.swift", "ActionUIC+Apple.swift", "ActionUIC+POSIX.swift"],
        ),


        // MARK: - Unit tests for the C interface
        .testTarget(
            name: "ActionUICAdapterTests",
            dependencies: ["ActionUICAdapter", "ActionUICAdapterHeaders", "ActionUI"],
            path: "ActionUICAdapterTests"
        ),

        // MARK: - ActionUIObjCAdapter (Swift)
        // Pure Swift target containing the @objc implementation.
        //
        // Consumers (ObjC/C++) import via:
        //   @import ActionUIObjCAdapter;
        .target(
            name: "ActionUIObjCAdapter",
            dependencies: ["ActionUI"],
            path: "ActionUIObjCAdapter",
            sources: ["ActionUIObjC.swift"],
        ),

        // MARK: - ActionUIJavaScriptCoreAdapter
        // Swift + JSC target. Bridges JSContext calls to ActionUIModel.
        // JavaScriptCore is a system framework on Apple platforms — no extra dep needed.
        .target(
            name: "ActionUIJavaScriptCoreAdapter",
            dependencies: ["ActionUI"],
            path: "ActionUIJavaScriptCoreAdapter",
        ),

        // MARK: - ActionUIWebKitJSAdapter
        // Swift target bridging WKWebView <-> ActionUI.
        // WebKit is a system framework — available on macOS, iOS, iPadOS, visionOS.
        // Not available on watchOS or tvOS; guard at the call site if needed.
        //
        // ActionUIWebKitJSBridge.js is loaded at runtime via Bundle.module and must
        // be declared as a bundled resource so SPM copies it into the product bundle.
        .target(
            name: "ActionUIWebKitJSAdapter",
            dependencies: ["ActionUI"],
            path: "ActionUIWebKitJSAdapter",
            resources: [
                .process("ActionUIWebKitJSBridge.js"),
            ],
        ),

        // MARK: - ActionUIViewer (moved out of core)
        // The viewer now lives in its own aggregator package at Apps/ActionUIViewer so it can link
        // the optional add-on packages and register their element types - a core target cannot,
        // because the add-ons depend on core (that would be a circular package dependency). Build it
        // with: swift build --package-path Apps/ActionUIViewer --product ActionUIViewer.

        // MARK: - ActionUIDocumentation
        // Resource-only target. Bundles the Documentation/ folder so consumers
        // can access schemas, JSON templates, and the element index at runtime.
        // Not linked into any framework — meant to be copied into app bundles.
        .target(
            name: "ActionUIDocumentation",
            path: "Documentation",
            exclude: [
            	"Comparison-vs-ReactNative.md",
            	"Comparison-vs-tkinter.md",
            	"Architecture.md"
            ],
            sources: ["ActionUIDocumentation.swift"],
            resources: [
                .copy("ActionUI-JSON-Guide.md"),
                .copy("ActionUI-MenuBar-JSON-Guide.md"),
                .copy("ActionUI-Elements.md"),
                .copy("Schemas"),
                .copy("Elements"),
            ]
        ),

        // MARK: - ActionUISwiftUIApplication
        // ActionUIApp.h as the module ActionUIAppHeaders (as on Linux and Windows), and the SwiftUI App
        // shell that defines its functions (ActionUISwiftUIApplication/ActionUIGuestApp.swift).
        .systemLibrary(
            name: "ActionUIAppHeaders",
            path: "ActionUISwiftUIApplication/AppHeaders"
        ),
        .target(
            name: "ActionUISwiftUIApplication",
            dependencies: ["ActionUI", "ActionUIAppHeaders"],
            path: "ActionUISwiftUIApplication",
            exclude: ["AppHeaders"],
            // The privacy manifest (UserDefaults for actionUIAppGetPreference and actionUIAppSetPreference).
            resources: [.copy("PrivacyInfo.xcprivacy")]
        ),
        .testTarget(
            name: "ActionUISwiftUIApplicationTests",
            dependencies: ["ActionUISwiftUIApplication", "ActionUI"],
            path: "ActionUISwiftUIApplicationTests"
        ),

        // MARK: - Unit tests for ActionUI core
        .testTarget(
            name: "ActionUITests",
            dependencies: ["ActionUI"],
            path: "ActionUITests"
        ),

        // MARK: - Unit tests for the menu-bar builder (macOS)
        .testTarget(
            name: "ActionUIMenuBarTests",
            dependencies: ["ActionUIMenuBar", "ActionUI"],
            path: "ActionUIMenuBarTests"
        ),

        // MARK: - ActionUIRemote
        // Remote binding: JSON-RPC 2.0 codec, Unix domain socket server, and the method table
        // over ActionUIModel. Swift over FoundationEssentials (Foundation on Apple), Dispatch and
        // the C library, shared with the Linux build; the sources are guarded with
        // #if os(macOS) || os(Linux) rather than through platform conditions here.
        // Non-Swift files under ActionUIRemote/ (Python client, protocol docs) are listed in
        // `exclude` as they are added, so SPM does not warn about unhandled files.
        .target(
            name: "ActionUIRemote",
            dependencies: ["ActionUI"],
            path: "ActionUIRemote",
            exclude: [
                "Node",
                "PROTOCOL.md",
                "Python",
                "README.md",
                "Shell",
            ],
            // The privacy manifest (lstat on its own socket), which Apple requires an SDK to ship.
            resources: [.copy("PrivacyInfo.xcprivacy")],
        ),

        // MARK: - ActionUIVerifier
        // Swift sources in ActionUIVerifier/, and ActionUIVerifier/Schemas - the element schemas,
        // shared with the Python verifier in Tools/verifier - bundled as a resource (reached
        // through Bundle.module).
        .target(
            name: "ActionUIVerifier",
            path: "ActionUIVerifier",
            resources: [
                .copy("Schemas"),
            ]
        ),

        // MARK: - Unit tests for ActionUIVerifier
        // Parity/ holds the script that compares this verifier with the Python one; it is run
        // with python3, not by `swift test`.
        .testTarget(
            name: "ActionUIVerifierTests",
            dependencies: ["ActionUIVerifier"],
            path: "ActionUIVerifierTests",
            exclude: [
                "Parity",
            ]
        ),

        // MARK: - Unit tests for ActionUIRemote
        .testTarget(
            name: "ActionUIRemoteTests",
            dependencies: ["ActionUIRemote", "ActionUI"],
            path: "ActionUIRemoteTests"
        ),
    ]
)
}

func coreCheckPackage() -> Package {
let package = Package(
    name: "ActionUI",
    products: [
        .library(name: "ActionUI", targets: ["ActionUI"]),
    ],
    targets: [
        // The portable code, and a renderer half with no renderers (ActionUICoreCheck).
        .target(
            name: "ActionUI",
            path: ".",
            exclude: excludingAllBut(["ActionUI/Core", "ActionUIRendererShared/Sources", "ActionUICoreCheck"]),
            sources: ["ActionUI/Core", "ActionUIRendererShared/Sources", "ActionUICoreCheck"]
        ),
        // The portable tests: ActionUITests/Core and ActionUIRendererShared/Tests, portable like
        // the code they test.
        .testTarget(
            name: "ActionUITests",
            dependencies: ["ActionUI"],
            path: ".",
            exclude: excludingAllBut(["ActionUITests/Core", "ActionUIRendererShared/Tests"]),
            sources: ["ActionUITests/Core", "ActionUIRendererShared/Tests"]
        ),
    ]
)
#if os(Windows)
// On Windows the core job also checks the document verifier, as portable as the core (no
// resources, as on Linux: SchemaSet.swift says why), and the remote server over a named pipe
// (ActionUIRemote/NamedPipeServer.swift), which needs no renderer, and the app layer's preferences and folders
// (ActionUIAppServices), which need nothing of ActionUI: their tests run here, as the WinUI job runs none.
package.products.append(.library(name: "ActionUIVerifier", targets: ["ActionUIVerifier"]))
package.targets += [
    .target(name: "ActionUIVerifier", path: "ActionUIVerifier", exclude: ["Schemas"]),
    .testTarget(name: "ActionUIVerifierTests", dependencies: ["ActionUIVerifier"], path: "ActionUIVerifierTests",
                exclude: ["Parity"]),
    .target(name: "ActionUIRemote", dependencies: ["ActionUI"], path: "ActionUIRemote",
            exclude: ["Node", "PROTOCOL.md", "PrivacyInfo.xcprivacy", "Python", "README.md", "Shell"]),
    .testTarget(name: "ActionUIRemoteTests", dependencies: ["ActionUIRemote", "ActionUI"], path: "ActionUIRemoteTests"),
    .target(name: "ActionUIAppServices", path: "ActionUIAppServices/Sources", exclude: ["Linux"]),
    .testTarget(name: "ActionUIAppServicesTests", dependencies: ["ActionUIAppServices"], path: "ActionUIAppServices/Tests",
                exclude: ["Linux"]),
]
#endif
return package
}

// Linux: GTK 4, libadwaita and libsoup 3 from the system (libgtk-4-dev, libadwaita-1-dev,
// libsoup-3.0-dev and pkg-config to build), never bundled; the version floors are in
// ActionUIAdwaita/CAdwaita/CAdwaita.h and ActionUIAdwaita/CSoup/CSoup.h. At run time https URLs
// also need glib-networking (installed with GNOME). WebView needs WebKitGTK 6.0 (libwebkitgtk-6.0-4),
// loaded at run time only when a WebView is shown, so it is an app's dependency, not ActionUI's; Map
// likewise needs libshumate (libshumate-1.0-1), loaded when a Map is made.
func linuxPackage() -> Package {
Package(
    name: "ActionUI",
    products: [
        // The ActionUI module linked into what uses it, for add-ons and Swift programs: one process has
        // one Swift runtime, and an add-on links no ActionUI of its own. libActionUI.so, for programs
        // in other languages, is a package of its own: ActionUIAdwaita/Library.
        .library(name: "ActionUIStatic", targets: ["ActionUI"]),
        // The C adapter, the remote server and the application functions, for libActionUI.so
        // (ActionUIAdwaita/Library) and for a host that runs its own application (as an AppKit host
        // does on macOS) and takes the C adapter and the remote server without ActionUI's application.
        .library(name: "ActionUICAdapter", targets: ["ActionUICAdapter"]),
        .library(name: "ActionUIRemote", targets: ["ActionUIRemote"]),
        .library(name: "ActionUIAdwaitaApplication", targets: ["ActionUIAdwaitaApplication"]),
        // libadwaita's and GTK's C API, so an add-on sees GtkWidget as ActionUI's module does.
        .library(name: "CAdwaita", targets: ["CAdwaita"]),
        // The Swift adapter, for Swift programs.
        .library(name: "ActionUISwiftAdapter", targets: ["ActionUISwiftAdapter"]),
        // The test app's action handlers, for the Linux demo in ActionUIAdwaita/Apps.
        .library(name: "ActionUIDemoHandlers", targets: ["ActionUIDemoHandlers"]),
        // The document verifier, which needs no GTK. The command-line tool is in Apps/ActionUIVerifier.
        .library(name: "ActionUIVerifier", targets: ["ActionUIVerifier"]),
    ],
    targets: [
        // libadwaita's C API (and GTK's, which it includes), found through pkg-config.
        .systemLibrary(
            name: "CAdwaita",
            path: "ActionUIAdwaita/CAdwaita",
            pkgConfig: "libadwaita-1"
        ),
        // libsoup 3's C API, for http and https URLs (AsyncImage).
        .systemLibrary(
            name: "CSoup",
            path: "ActionUIAdwaita/CSoup",
            pkgConfig: "libsoup-3.0"
        ),
        // The portable code, the shared renderer code and the GTK renderer: one module, as ActionUI is on Apple platforms.
        // The symbol icons come from CSymbolResource; ActionUISymbolResourceCheck warns when they
        // were not generated (Scripts/prepare-linux-symbols.sh).
        .target(
            name: "ActionUI",
            dependencies: ["CAdwaita", "CSoup", "CSymbolResource", "CLinkedAddOns"],
            path: ".",
            exclude: excludingAllBut(["ActionUI/Core", "ActionUIRendererShared/Sources", "ActionUIAdwaita/Sources"]),
            sources: ["ActionUI/Core", "ActionUIRendererShared/Sources", "ActionUIAdwaita/Sources"],
            plugins: ["ActionUISymbolResourceCheck"]
        ),
        // Reaches the add-ons linked into libActionUI.so, in a package ActionUI cannot depend on.
        .target(
            name: "CLinkedAddOns",
            path: "ActionUIAdwaita/CLinkedAddOns"
        ),
        // The Material Symbols icons that stand in for SF Symbols, a GResource in a section of its
        // own, generated before the build by Scripts/prepare-linux-symbols.sh (empty without it).
        .target(
            name: "CSymbolResource",
            dependencies: ["CAdwaita"],
            path: "ActionUIAdwaita/CSymbolResource"
        ),
        // Warns on every build while the icons are missing or older than their map or font.
        .plugin(
            name: "ActionUISymbolResourceCheck",
            capability: .buildTool(),
            path: "ActionUIAdwaita/Plugins/SymbolResourceCheck"
        ),
        // The C interface: its C header as a module (only ActionUIC.h: the folder's umbrella
        // header declares version symbols that only the Xcode framework build defines), and the
        // functions that work with values and JSON text (ActionUIC.swift; the Apple-only ones,
        // which hand out native views, are not built).
        .systemLibrary(
            name: "ActionUICAdapterHeaders",
            path: "ActionUIAdwaita/CAdapterHeaders"
        ),
        .target(
            name: "ActionUICAdapter",
            dependencies: ["ActionUI", "ActionUICAdapterHeaders"],
            path: "ActionUICAdapter",
            exclude: [
                "dummy.c",
                "include",
                "HeaderCheck",
                "ActionUIC+Apple.swift",
                "ActionUIC+Windows.swift",
            ],
            sources: ["ActionUIC.swift", "ActionUIC+Linux.swift", "ActionUIC+POSIX.swift"]
        ),
        // The application functions (actionUIApp*), over AdwaitaApplication; their C header's
        // handler types come from ActionUIApp.h as a module (only that header: its folder's
        // umbrella header declares version symbols that only the Xcode framework build defines).
        .systemLibrary(
            name: "ActionUIAppHeaders",
            path: "ActionUIAdwaita/AppHeaders"
        ),
        // accept4, which the remote server uses and Swift's Glibc module does not import.
        .systemLibrary(
            name: "CLinuxSocket",
            path: "ActionUIAdwaita/CLinuxSocket"
        ),
        // The remote server (ActionUIRemote/PROTOCOL.md): JSON-RPC over a Unix socket, so other
        // processes of the user read and change the application's windows. The same sources as on
        // macOS; the clients and the protocol text are not compiled.
        .target(
            name: "ActionUIRemote",
            dependencies: ["ActionUI", "CLinuxSocket"],
            path: "ActionUIRemote",
            exclude: [
                "PrivacyInfo.xcprivacy",
                "Node",
                "PROTOCOL.md",
                "Python",
                "README.md",
                "Shell",
            ]
        ),
        // The app's services that Linux and Windows share (its preferences and its folders), for the
        // application layer. A module of its own, with no dependency on ActionUI: app services stay out
        // of the UI library. Common/ holds what both systems share, Linux/ and Windows/ each system's own
        // part: Linux here.
        .target(
            name: "ActionUIAppServices",
            path: "ActionUIAppServices/Sources",
            exclude: ["Windows"]
        ),
        .testTarget(
            name: "ActionUIAppServicesTests",
            dependencies: ["ActionUIAppServices"],
            path: "ActionUIAppServices/Tests",
            exclude: ["Windows"]
        ),
        .target(
            name: "ActionUIAdwaitaApplication",
            dependencies: ["ActionUI", "CAdwaita", "ActionUIAppHeaders", "ActionUIRemote", "ActionUIAppServices"],
            path: "ActionUIAdwaitaApplication"
        ),
        // The Swift adapter without its SwiftUI views (ActionUISwift+SwiftUI.swift), for Swift programs.
        .target(
            name: "ActionUISwiftAdapter",
            dependencies: ["ActionUI"],
            path: "ActionUISwiftAdapter",
            exclude: ["ActionUISwift+SwiftUI.swift", "ActionUISwiftAdapter.docc"]
        ),
        // The test app's action handlers, which the Mac and iOS app compiles itself.
        .target(
            name: "ActionUIDemoHandlers",
            dependencies: ["ActionUI", "ActionUISwiftAdapter"],
            path: ".",
            exclude: excludingAllBut(["ActionUISwiftTestApp/DemoHandlers.swift"]),
            sources: ["ActionUISwiftTestApp/DemoHandlers.swift"]
        ),
        // The same sources as on Apple, without the schemas as a resource (SchemaSet.swift says why).
        .target(
            name: "ActionUIVerifier",
            path: "ActionUIVerifier",
            exclude: ["Schemas"]
        ),
        .testTarget(
            name: "ActionUIVerifierTests",
            dependencies: ["ActionUIVerifier"],
            path: "ActionUIVerifierTests",
            exclude: ["Parity"]
        ),
        // The portable tests, as in coreCheckPackage.
        .testTarget(
            name: "ActionUITests",
            dependencies: ["ActionUI"],
            path: ".",
            exclude: excludingAllBut(["ActionUITests/Core", "ActionUIRendererShared/Tests"]),
            sources: ["ActionUITests/Core", "ActionUIRendererShared/Tests"]
        ),
        // An element written as an add-on writes one, for the renderer tests: a module of its own,
        // so what it uses is ActionUI's public contract.
        .target(
            name: "ActionUIAdwaitaAddOnFixture",
            dependencies: ["ActionUI", "CAdwaita"],
            path: "ActionUIAdwaita/Tests/AddOnFixture"
        ),
        // The renderer tests. They need a display and skip themselves without one.
        .testTarget(
            name: "ActionUIAdwaitaTests",
            dependencies: ["ActionUI", "CAdwaita", "CSoup", "ActionUIAdwaitaApplication", "ActionUIAdwaitaAddOnFixture", "ActionUIAppServices"],
            path: "ActionUIAdwaita/Tests",
            // The video VideoPlayer plays, and the add-on fixture, a target of its own.
            exclude: ["AddOnFixture", "Media"]
        ),
        // The remote server's tests: the codec, the socket server, the shared server and the Python
        // client against it.
        .testTarget(
            name: "ActionUIRemoteTests",
            dependencies: ["ActionUIRemote", "ActionUI"],
            path: "ActionUIRemoteTests"
        ),
    ]
)
}

// The package for Windows: the module ActionUI, made of the portable code (ActionUI/Core and
// ActionUIRendererShared) and the WinUI 3 renderer in ActionUIWinUI. The renderer calls WinUI
// through ActionUI's own C++/WinRT shim (ActionUIWinUI/Shim), a DLL that SwiftPM does not build:
// Scripts/ci-windows.py builds it with MSVC first and passes its folder to the linker
// (-Xswiftc -L<folder>).
func windowsPackage() -> Package {
Package(
    name: "ActionUI",
    products: [
        // The ActionUI module linked into what uses it, for add-ons and Swift programs (as Linux's
        // ActionUIStatic). ActionUI.dll, for programs in other languages, is a package of its own,
        // ActionUIWinUI/Library, which links the add-ons too; so this package has no product named
        // ActionUI on Windows (a product's name is unique across a build).
        .library(name: "ActionUIStatic", targets: ["ActionUI"]),
        // The C adapter, for ActionUI.dll (ActionUIWinUI/Library).
        .library(name: "ActionUICAdapter", targets: ["ActionUICAdapter"]),
        // The Swift adapter (ActionUISwift) without its SwiftUI views, for Swift programs (the MCP server), as on
        // Linux.
        .library(name: "ActionUISwiftAdapter", targets: ["ActionUISwiftAdapter"]),
        // The test app's action handlers, for the Windows demo in ActionUIWinUI/Apps/Demo, as on Linux.
        .library(name: "ActionUIDemoHandlers", targets: ["ActionUIDemoHandlers"]),
        // The remote server over a named pipe (ActionUIRemote/PROTOCOL.md), in ActionUI.dll through the
        // application layer, as in libActionUI.so on Linux.
        .library(name: "ActionUIRemote", targets: ["ActionUIRemote"]),
        .executable(name: "ActionUIWinUISmoke", targets: ["ActionUIWinUISmoke"]),
        .executable(name: "ActionUIWinUIPreview", targets: ["ActionUIWinUIPreview"]),
        // The preview tool, for ActionUIWinUI/Library's ActionUIWinUIAddOnPreview.
        .library(name: "ActionUIWinUIPreviewSupport", targets: ["ActionUIWinUIPreviewSupport"]),
        // The document verifier (Foundation only), for Apps/ActionUIVerifier's actionui-verify.
        .library(name: "ActionUIVerifier", targets: ["ActionUIVerifier"]),
        // ActionUI's application layer, for Swift programs that run ActionUI's own application
        // (Apps/ActionUIViewer), with ActionUIStatic, as Linux's ActionUIAdwaitaApplication.
        .library(name: "ActionUIWinUIApplication", targets: ["ActionUIWinUIApplication"]),
        // The shim's C interface, so an add-on package makes and updates its elements' WinUI objects
        // as ActionUI's module does (an ActionUIWinUIElement's makeView and update), as Linux's CAdwaita.
        .library(name: "CWinUI", targets: ["CWinUI"]),
        // The Swift an add-on's view needs over it, without ActionUI.
        .library(name: "WinUISupport", targets: ["WinUISupport"]),
    ],
    targets: [
        // The shim's C interface and libdispatch's main-queue hooks.
        .systemLibrary(
            name: "CWinUI",
            path: "ActionUIWinUI/CWinUI"
        ),
        .target(
            name: "WinUISupport",
            dependencies: ["CWinUI"],
            path: "ActionUIWinUI/WinUISupport"
        ),
        // The portable code and the WinUI renderer: one module, as ActionUI is on Apple platforms.
        .target(
            name: "ActionUI",
            dependencies: ["CWinUI", "CLinkedAddOns"],
            path: ".",
            exclude: excludingAllBut(["ActionUI/Core", "ActionUIRendererShared/Sources", "ActionUIWinUI/Sources"]),
            sources: ["ActionUI/Core", "ActionUIRendererShared/Sources", "ActionUIWinUI/Sources"]
        ),
        // Reaches the add-ons linked into the same program or library, which ActionUI cannot depend on
        // (ActionUILinkedAddOns_register), as on Linux.
        .target(
            name: "CLinkedAddOns",
            path: "ActionUIWinUI/CLinkedAddOns"
        ),
        // The C adapter (ActionUIC.h): the same functions as on Apple and Linux, with the Windows
        // side of hostNative (ActionUIC+Windows.swift).
        .systemLibrary(
            name: "ActionUICAdapterHeaders",
            path: "ActionUIWinUI/CAdapterHeaders"
        ),
        .target(
            name: "ActionUICAdapter",
            dependencies: ["ActionUI", "ActionUICAdapterHeaders"],
            path: "ActionUICAdapter",
            exclude: [
                "dummy.c",
                "include",
                "HeaderCheck",
                "ActionUIC+Apple.swift",
                "ActionUIC+POSIX.swift",
                "ActionUIC+Linux.swift",
            ],
            sources: ["ActionUIC.swift", "ActionUIC+Windows.swift"]
        ),
        // The application functions (actionUIApp*, ActionUIApp.h) over WinUIApplication, as Linux's
        // ActionUIAdwaitaApplication; the header as a module for the handler types.
        .systemLibrary(
            name: "ActionUIAppHeaders",
            path: "ActionUIWinUI/AppHeaders"
        ),
        // The remote server (ActionUIRemote/PROTOCOL.md): JSON-RPC over a named pipe, so other
        // processes of the user read and change the application's windows. The same sources as on
        // macOS and Linux, with NamedPipeServer.swift as the transport; the clients and the protocol
        // text are not compiled.
        .target(
            name: "ActionUIRemote",
            dependencies: ["ActionUI"],
            path: "ActionUIRemote",
            exclude: ["Node", "PROTOCOL.md", "PrivacyInfo.xcprivacy", "Python", "README.md", "Shell"]
        ),
        // The app's services that Linux and Windows share (its preferences and its folders), for the
        // application layer. A module of its own, with no dependency on ActionUI: app services stay out
        // of the UI library. Common/ holds what both systems share, Linux/ and Windows/ each system's own
        // part: Windows here.
        .target(
            name: "ActionUIAppServices",
            path: "ActionUIAppServices/Sources",
            exclude: ["Linux"]
        ),
        .testTarget(
            name: "ActionUIAppServicesTests",
            dependencies: ["ActionUIAppServices"],
            path: "ActionUIAppServices/Tests",
            exclude: ["Linux"]
        ),
        .target(
            name: "ActionUIWinUIApplication",
            dependencies: ["ActionUI", "ActionUIAppHeaders", "CWinUI", "ActionUIRemote", "ActionUIAppServices"],
            path: "ActionUIWinUIApplication"
        ),
        .target(
            name: "ActionUISwiftAdapter",
            dependencies: ["ActionUI"],
            path: "ActionUISwiftAdapter",
            exclude: ["ActionUISwift+SwiftUI.swift", "ActionUISwiftAdapter.docc"]
        ),
        // The test app's action handlers, which the Mac and iOS app compiles itself, as on Linux.
        .target(
            name: "ActionUIDemoHandlers",
            dependencies: ["ActionUI", "ActionUISwiftAdapter"],
            path: ".",
            exclude: excludingAllBut(["ActionUISwiftTestApp/DemoHandlers.swift"]),
            sources: ["ActionUISwiftTestApp/DemoHandlers.swift"]
        ),
        // The renderer's smoke test from Swift: WinUI through the shim, the main-queue bridge, a
        // PNG of a window.
        .executableTarget(
            name: "ActionUIWinUISmoke",
            dependencies: ["ActionUI", "CWinUI"],
            path: "ActionUIWinUI/Apps/Smoke",
            // Placed beside the program by Scripts/ci-windows.py.
            exclude: ["ActionUIWinUISmoke.exe.manifest"]
        ),
        // The preview tool: renders an ActionUI document with the WinUI renderer into a PNG and prints
        // where each element was placed. A library, so a program in ActionUIWinUI/Library can run it
        // with the add-ons linked (ActionUIWinUIAddOnPreview).
        .target(
            name: "ActionUIWinUIPreviewSupport",
            dependencies: ["ActionUI", "CWinUI"],
            path: "ActionUIWinUI/Apps/PreviewSupport"
        ),
        // The preview tool with the add-on probe. TestFiles holds what Scripts/ci-windows.py renders, Bundled what
        // it copies beside the program (the app's own resources in some test files).
        .executableTarget(
            name: "ActionUIWinUIPreview",
            dependencies: ["ActionUI", "CWinUI", "ActionUIWinUIPreviewSupport"],
            path: "ActionUIWinUI/Apps/Preview",
            exclude: ["TestFiles", "Bundled"]
        ),
        // The same sources as on Apple, without the schemas as a resource (SchemaSet.swift says why).
        .target(
            name: "ActionUIVerifier",
            path: "ActionUIVerifier",
            exclude: ["Schemas"]
        ),
        // The portable tests, as in coreCheckPackage.
        .testTarget(
            name: "ActionUITests",
            dependencies: ["ActionUI"],
            path: ".",
            exclude: excludingAllBut(["ActionUITests/Core", "ActionUIRendererShared/Tests"]),
            sources: ["ActionUITests/Core", "ActionUIRendererShared/Tests"]
        ),
    ]
)
}

// Only the chosen package may be constructed: PackageDescription takes the last Package created as
// the manifest.
#if os(Linux)
let package = coreOnly ? coreCheckPackage() : linuxPackage()
#elseif os(Windows)
let package = coreOnly ? coreCheckPackage() : windowsPackage()
#else
let package = coreOnly ? coreCheckPackage() : applePackage()
#endif
