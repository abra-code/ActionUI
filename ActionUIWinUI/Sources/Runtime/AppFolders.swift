// Sources/Runtime/AppFolders.swift
/*
 Where an app's own files are on Windows, as AppBundle is on Linux. A Windows app, installed from an
 installer or as an MSIX package, is rooted at the folder of its program (the .exe): its DLLs and its
 data files are there or in folders under it. Windows has no app bundle and no asset catalog.

 - Resources (Image resourceName, a LoadableView's name, a WebView user script's resourceName): the
   folder the host names (ActionUIResourceFolder: actionUIAppSetResourceFolder, WinUIApplication's
   resourceFolder, a Python host's resource_folder) alone, as on Linux; a Python or Node host's program
   is the interpreter, whose folder is never looked in. With none named: the program's Resources
   folder when it has one, then the program's folder.
 - Assets (Image assetName, the Mac's asset catalog): an image file named after the asset (Orb.png,
   Orb.svg...) in the Assets folder at the top level of the app's root, the host's folder or else the
   program's, whether or not there is a Resources folder (Visual Studio's and MSIX's place for an
   app's images).
 - The resource folders are the app's own files for the trust policy (LinkTrust.resourceFolders): its
   JSON there is trusted, and less-trusted content may read files there. The Assets folder is inside
   the app's root, which is one of them.
 - The program's Resources folder is looked for once, at the first lookup, and the Assets folder listed
   once (an asset added while the app runs is not seen).
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import CWinUI

@MainActor
package enum AppFolders {
    /// The name of the program's resource folder, and of the assets folder at the app's root.
    static let resourcesName = "Resources"
    static let assetsName = "Assets"

    /// The image file extensions an asset is looked for with, in this order.
    static let assetExtensions = ["png", "svg", "jpg", "jpeg", "gif", "bmp", "tif", "tiff", "ico", "webp", "heic", "heif",
                                  "avif", "jxr", "wdp"]

    /// The folders resources are looked up in, in order (see the header); empty when none is known.
    package static func resourceFolders() -> [String] {
        if let host = ActionUIResourceFolder.path {
            return [host]
        }
        return programFolders()
    }

    /// The program's own folders, in order: its Resources folder when it has one, then its folder. A window
    /// opened by name is looked for there after the host's folder (the app layer's actionUIAppLoadAndPresentWindow).
    package static func programFolders() -> [String] {
        [programResources, programFolder].compactMap { $0 }
    }

    /// The app's root, which holds the Assets folder: the host's folder, else the program's.
    static var root: String? { ActionUIResourceFolder.path ?? programFolder }

    /// The path of the regular file `name` (with its extension) in the first resource folder that has
    /// one; nil for a name that is not a plain file name (isPlainName: it has "/", "\" or ":", or is a
    /// device's) or that none has.
    package static func resource(_ name: String) -> String? {
        guard isPlainName(name) else { return nil }
        for folder in resourceFolders() {
            if let path = file(name, in: folder) {
                return path
            }
        }
        return nil
    }

    /// The paths `name` would have in each resource folder, from the text alone (nothing touches the
    /// file system): for a check that must come before any file is opened (LoadableView's shares).
    static func resourceCandidates(_ name: String) -> [String] {
        guard isPlainName(name) else { return [] }
        return resourceFolders().map { join($0, name) }
    }

    /// The image file of the asset `name` in the Assets folder at the app's root: `name` as it is when it
    /// has an image's extension, else `name` with each of assetExtensions; nil when there is none. From
    /// the folder's listing (assetFiles), in any case, as Windows matches names.
    package static func asset(_ name: String) -> String? {
        guard isPlainName(name), let root else { return nil }
        let files = assetFiles(in: root)
        if let dot = name.lastIndex(of: "."), assetExtensions.contains(name[name.index(after: dot)...].lowercased()) {
            return files[name.lowercased()]
        }
        for ext in assetExtensions {
            if let path = files[(name + "." + ext).lowercased()] {
                return path
            }
        }
        return nil
    }

    /// The regular files in each app root's Assets folder, by their names in lower case, listed at the first
    /// asset lookup: a List or a Canvas asks for an asset for every row and every drawing (a symbol name
    /// is asked about as an asset first), so the folder is not looked in each time. An asset added while
    /// the app runs is not seen.
    private static var assetIndex: [String: [String: String]] = [:]

    private static func assetFiles(in root: String) -> [String: String] {
        if let index = assetIndex[root] {
            return index
        }
        let folder = join(root, assetsName)
        var index: [String: String] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where isPlainName(name) {
            if let path = file(name, in: folder) {
                index[name.lowercased()] = path
            }
        }
        assetIndex[root] = index
        return index
    }

    // MARK: The program's folder

    /// The folder of the running program (nil only when Windows cannot tell it).
    package static let programFolder: String? = {
        guard let copy = actionUIWinUICopyProgramFolder() else {
            ActionUIModel.shared.logger.log("AppFolders: \(WinUIError.last("finding the program's folder")); only the host's resource folder is used", .warning)
            return nil
        }
        defer { actionUIWinUIFreeString(copy) }
        return String(cString: copy)
    }()

    /// The program's Resources folder, when it has one (looked for once).
    private static let programResources: String? = {
        guard let programFolder else { return nil }
        let path = join(programFolder, resourcesName)
        var isFolder = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder ? path : nil
    }()

    /// resourceFolders(), from any thread: the host's folder, else the program's Resources folder when it has
    /// one, then the program's folder. Logs nothing (the main-actor lookups log a missing program folder).
    nonisolated static func resourceFoldersFromAnyThread() -> [String] {
        if let host = ActionUIResourceFolder.path {
            return [host]
        }
        guard let copy = actionUIWinUICopyProgramFolder() else { return [] }
        defer { actionUIWinUIFreeString(copy) }
        let program = String(cString: copy)
        // resourcesName, written out: that constant is the main actor's.
        let resources = join(program, "Resources")
        var isFolder = false
        return FileManager.default.fileExists(atPath: resources, isDirectory: &isFolder) && isFolder ? [resources, program] : [program]
    }

    /// The first of resourceFolders(), from any thread. The app layer's actionUIAppGetResourceFolder reads it.
    package nonisolated static func firstResourceFolder() -> String? {
        resourceFoldersFromAnyThread().first
    }

    /// resource(_:), from any thread. The app layer's actionUIAppReadResource reads it.
    package nonisolated static func resourceFromAnyThread(_ name: String) -> String? {
        guard isPlainName(name) else { return nil }
        for folder in resourceFoldersFromAnyThread() {
            if let path = file(name, in: folder) {
                return path
            }
        }
        return nil
    }

    // MARK: Paths

    /// A name that stays in its folder: not empty, no separator, no drive or stream (":"), not "." or "..",
    /// and no device's name (isDeviceName).
    nonisolated static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\") && !name.contains(":")
            && !isDeviceName(name)
    }

    /// The names Windows may read as a device even inside a folder, depending on its version
    /// ("C:\app\NUL.png" can be the NUL device, "C:\app\COM1.png" a serial port): judged by the part
    /// before the first dot, without trailing spaces, in any case.
    nonisolated static let deviceNames: Set<String> = {
        var names: Set<String> = ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"]
        // COM and LPT with a digit, or a superscript one, two or three.
        let digits = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "\u{B9}", "\u{B2}", "\u{B3}"]
        for prefix in ["COM", "LPT"] {
            for digit in digits {
                names.insert(prefix + digit)
            }
        }
        return names
    }()

    nonisolated static func isDeviceName(_ name: String) -> Bool {
        var base = name.prefix { $0 != "." }
        while base.hasSuffix(" ") {
            base = base.dropLast()
        }
        return deviceNames.contains(base.uppercased())
    }

    nonisolated static func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("\\") || folder.hasSuffix("/") ? folder + name : folder + "\\" + name
    }

    /// The path of `name` in `folder` when a regular file is there.
    nonisolated static func file(_ name: String, in folder: String) -> String? {
        let path = join(folder, name)
        var isFolder = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && !isFolder ? path : nil
    }
}
