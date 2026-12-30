// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// ProxyVariables.swift - the proxy of the environment the server was started in (http_proxy and the like),
// used on Linux for what its windows load.

#if os(Linux)
import Glibc
#endif

/// On a GNOME desktop, GIO (so libsoup, WebKitGTK and GStreamer) takes the proxy from GNOME's settings only and
/// ignores the variables that curl, git and the MCP client itself use. Where the network is reached through such
/// a proxy alone, as in a container or a virtual machine, every remote image and page would fail to load.
/// GIO's libproxy resolver reads the variables, no_proxy included; it comes with glib-networking, as the TLS
/// support does.
enum ProxyVariables {
    /// The variable that names GIO's proxy resolver.
    static let resolverVariable = "GIO_USE_PROXY_RESOLVER"

    /// The resolver to name in `environment`: libproxy when a proxy is set there, nil when none is or when
    /// the user chose a resolver.
    static func resolver(for environment: [String: String]) -> String? {
        guard environment[resolverVariable] == nil else { return nil }
        let names = ["http_proxy", "https_proxy", "all_proxy"]
        let isSet = names.contains { name in
            [name, name.uppercased()].contains { environment[$0]?.isEmpty == false }
        }
        return isSet ? "libproxy" : nil
    }

    #if os(Linux)
    /// Before GIO's first use of a proxy, and before the process has a second thread (setenv).
    static func apply(_ environment: [String: String]) {
        if let resolver = resolver(for: environment) { setenv(resolverVariable, resolver, 0) }
    }
    #endif
}
