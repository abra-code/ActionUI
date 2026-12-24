// swift-tools-version: 6.3
//
// The Windows app: ArtGallery.exe. windows/build.py builds it and puts its files together; the Apple apps are built by
// apple/ArtGallery.xcodeproj.
//
// The package is here, not in windows/, because a package's sources must be inside its folder and swift/ is shared.

import PackageDescription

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
                .product(name: "ActionUIWinUIApplication", package: "ActionUI"),
            ],
            path: ".",
            // out/ holds the finished app; build.py makes it before the build.
            exclude: ["README.md", "apple", "out", "shared", "windows/build.py"],
            sources: ["swift", "windows"]
        ),
    ]
)
