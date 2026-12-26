// swift-tools-version: 6.3
//
// The Windows and the Linux app. windows/build.py and linux/build.py build it, each on its system, and put the app's
// files together; the Apple apps are built by apple/ArtGallery.xcodeproj.
//
// The package is here, not beside them, because a package's sources must be inside its folder and swift/ is shared.

import PackageDescription

#if os(Windows)
let host = "windows", otherHost = "linux", application = "ActionUIWinUIApplication"
#else
let host = "linux", otherHost = "windows", application = "ActionUIAdwaitaApplication"
#endif

let package = Package(
    name: "ArtGallery",
    dependencies: [
        .package(path: "../.."),   // the ActionUI package at the repo root
    ],
    targets: [
        .executableTarget(
            name: "ArtGallery",
            dependencies: [
                .product(name: "ActionUIStatic", package: "ActionUI"),
                .product(name: "ActionUISwiftAdapter", package: "ActionUI"),
                .product(name: application, package: "ActionUI"),
            ],
            path: ".",
            // out/ holds the finished app; build.py makes it before the build.
            exclude: ["README.md", "apple", "out", "shared", otherHost, "\(host)/build.py"],
            sources: ["swift", host]
        ),
    ]
)
