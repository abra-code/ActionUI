// Sources/Runtime/ShownFolder.swift
/*
 The folder of a page that an add-on's element shows in a WebView (RenderNode.showContent). At its file: address a page could
 load every file on the computer. So it gets an address of ActionUI's own scheme, under which there are the files of its folder
 and the folders in it, and nothing else. Each web view has a folder of its own: the same address in another web view is another
 file, or none. Every file comes with a content security policy that allows nothing from the web (WebViewTrust.shownFilePolicy).
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import Glibc
import CAdwaita

@MainActor
final class ShownFolder {
    static let scheme = "actionui-file"
    private static let key = AttachKey<ShownFolder>("actionui-shown-folder")
    private static var isRegistered = false

    /// With its links resolved; nil when it is not there.
    let folder: String?
    /// The page's address, which a web view with this folder shows.
    let pageAddress: String

    /// The page can be a link: its folder is then the one of the file that it leads to, as that file is the page.
    init(page: String) {
        let page = Self.resolved(page) ?? page
        let end = page.lastIndex(of: "/")
        folder = Self.resolved(end.map { String(page[...$0]) } ?? ".")
        let name = end.map { String(page[page.index(after: $0)...]) } ?? page
        let escaped = g_uri_escape_string(name, nil, 0)
        defer { g_free(escaped) }
        pageAddress = "\(Self.scheme)://page/" + (escaped.map { String(cString: $0) } ?? "")
    }

    /// Makes `view` show the folder's files under the scheme.
    static func attach(_ folder: ShownFolder, to view: WidgetPointer, _ webKit: WebKitLibrary) {
        ActionUI.attach(folder, to: UnsafeMutableRawPointer(view), key: key)
        guard !isRegistered else { return }
        isRegistered = true
        // For every web view, for good: one without a folder has no file there.
        webKit.registerScheme(webKit.defaultContext(), scheme, { request, _ in
            MainActor.assumeIsolated { ShownFolder.answer(request) }
        }, nil, nil)
    }

    static func attached(to view: WidgetPointer) -> ShownFolder? {
        ActionUI.attached(on: UnsafeMutableRawPointer(view), key: key)
    }

    /// The regular file that `path`, the escaped path of an address, names in the folder; nil for anything else, and for a
    /// link that leads out of the folder.
    func file(_ path: String) -> String? {
        guard let folder, let text = g_uri_unescape_string(path, nil) else { return nil }
        defer { g_free(text) }
        let inside = folder == "/" ? folder : folder + "/"
        // Compared by bytes, as the file system compares names: hasPrefix would take a folder "cafe" with a combining accent
        // for "caf\u{e9}", which is another folder.
        guard let file = Self.resolved(inside + String(cString: text)), file.utf8.starts(with: inside.utf8) else { return nil }
        var information = stat()
        guard stat(file, &information) == 0, information.st_mode & S_IFMT == S_IFREG else { return nil }
        return file
    }

    private static func resolved(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    private static func answer(_ request: OpaquePointer?) {
        guard let webKit = WebKitLibrary.shared, let request else { return }
        let path = webKit.requestPath(request).map { String(cString: $0) } ?? ""
        guard let view = webKit.requestView(request), let file = attached(to: view)?.file(path), let source = g_file_new_for_path(file) else {
            return fail(request, webKit)
        }
        defer { g_object_unref(UnsafeMutableRawPointer(source)) }
        guard let stream = g_file_read(source, nil, nil) else { return fail(request, webKit) }
        // The response takes a reference of its own.
        defer { g_object_unref(UnsafeMutableRawPointer(stream)) }
        guard let response = webKit.newResponse(UnsafeMutableRawPointer(stream), -1) else { return fail(request, webKit) }
        // By the name, as a web server does it.
        let type = g_content_type_guess(file, nil, 0, nil)
        let mimeType = type.flatMap { g_content_type_get_mime_type($0) }
        webKit.setContentType(response, mimeType)
        g_free(mimeType)
        g_free(type)
        let headers = webKit.newHeaders(WebKitLibrary.responseHeaders)
        webKit.addHeader(headers, "Content-Security-Policy", WebViewTrust.shownFilePolicy)
        webKit.setHeaders(response, headers)
        webKit.finishRequest(request, response)
        g_object_unref(UnsafeMutableRawPointer(response))
    }

    private static func fail(_ request: OpaquePointer, _ webKit: WebKitLibrary) {
        let error = g_error_new_literal(g_quark_from_string("actionui-shown-folder"), 1, "There is no such file in the page's folder")
        webKit.failRequest(request, error)
        g_error_free(error)
    }
}
