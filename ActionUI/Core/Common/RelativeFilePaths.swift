// Core/Common/RelativeFilePaths.swift
/*
 Relative file paths in ActionUI JSON start from the folder of the JSON file, not from the working
 directory of the process: "filePath": "photo.png" is the photo.png beside the JSON. They are made
 absolute once, when the JSON is loaded (WindowModel), so the renderers and add-ons only see absolute
 ones, and the trust policy judges the file that is read.

 JSON that is no local file (a string the host passes, a server's) has no such folder: its paths stay
 as written, and so do the values and properties the host sets later.
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

enum RelativeFilePaths {
    /// The properties that hold a file path, in any element.
    static let pathProperties = ["filePath", "oldFile", "newFile"]
    /// The properties whose items (Canvas operations, WebView scripts) have such properties themselves.
    static let itemProperties = ["operations", "userScripts"]

    /// The folder relative paths of content of `origin` start from: its JSON file's (symbolic links
    /// followed, as in the origin); nil when it came from no local file.
    static func folder(of origin: JSONContentOrigin?) -> String? {
        switch origin?.source {
        case .file(let path), .resource(let path): return folder(ofFile: path)
        case .host, .remote, nil: return nil
        }
    }

    /// The folder of the file at `path`; nil on Windows for a file that is not on a drive: the path of a network
    /// share's file (URL.path) has lost the server's name, so a path in its folder would name another place.
    static func folder(ofFile path: String) -> String? {
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent().path
#if os(Windows)
        guard folder.prefix(3).contains(":") else { return nil }
#endif
        return folder
    }

    /// `json` (parsed ActionUI JSON, or a part of it) with the relative paths of its elements starting from `folder`.
    static func resolved(_ json: Any, in folder: String) -> Any {
        if let array = json as? [Any] { return array.map { resolved($0, in: folder) } }
        guard let object = json as? [String: Any] else { return json }
        var result = object.mapValues { resolved($0, in: folder) }
        if let type = object["type"] as? String, let properties = result["properties"] as? [String: Any] {
            result["properties"] = resolvedProperties(properties, type: type, in: folder)
        }
        return result
    }

    private static func resolvedProperties(_ properties: [String: Any], type: String, in folder: String) -> [String: Any] {
        var result = withItems(properties, in: folder)
        switch type {
        case "RichText":
            result = withPaths(result, ["baseURL"], in: folder)
        case "LoadableView":
            // Its url and name are paths when they have a "/" (ActionUIContentLoader.source); a name without one is a
            // bundled resource's.
            for key in ["url", "name"] where (result[key] as? String).map(namesPath) == true {
                result = withPaths(result, [key], in: folder)
            }
        default:
            break
        }
        return result
    }

    /// Whether a LoadableView's url or name is a path: it has a "/", or on Windows a backslash, as the WinUI renderer
    /// reads it ("views\b.json").
    private static func namesPath(_ text: String) -> Bool {
#if os(Windows)
        text.contains("/") || text.contains("\\")
#else
        text.contains("/")
#endif
    }

    /// The path properties of `properties` and of its items, which may have items too (a Canvas layer's operations).
    private static func withItems(_ properties: [String: Any], in folder: String) -> [String: Any] {
        var result = withPaths(properties, pathProperties, in: folder)
        for key in itemProperties {
            guard let items = result[key] as? [Any] else { continue }
            result[key] = items.map { item in (item as? [String: Any]).map { withItems($0, in: folder) } ?? item }
        }
        return result
    }

    private static func withPaths(_ properties: [String: Any], _ keys: [String], in folder: String) -> [String: Any] {
        var result = properties
        for key in keys {
            if let path = result[key] as? String { result[key] = absolute(path, in: folder) }
        }
        return result
    }

    /// `path` in `folder` when it is relative; else as it is: an absolute path, an address or a Windows drive (a ":"
    /// before any separator), "~", and a template's "$1", which the row fills in later.
    static func absolute(_ path: String, in folder: String) -> String {
        guard let first = path.first, !["/", "\\", "~", "$"].contains(first) else { return path }
        let head = path.prefix { $0 != "/" && $0 != "\\" }
        guard !head.contains(":") else { return path }
        return (folder.hasSuffix("/") ? folder : folder + "/") + path
    }
}
