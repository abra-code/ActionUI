// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// ProxyVariablesTests.swift - when the server uses the proxy its environment names.

import Testing
@testable import ActionUIMCP

@Suite struct ProxyVariablesTests {
    @Test(arguments: ["http_proxy", "https_proxy", "all_proxy", "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY"])
    func usesAProxyVariable(name: String) {
        #expect(ProxyVariables.resolver(for: [name: "http://127.0.0.1:3128"]) == "libproxy")
    }

    @Test func leavesTheDesktopsProxyWithoutOne() {
        #expect(ProxyVariables.resolver(for: [:]) == nil)
        #expect(ProxyVariables.resolver(for: ["http_proxy": "", "no_proxy": "localhost"]) == nil)
    }

    @Test func leavesAResolverTheUserChose() {
        #expect(ProxyVariables.resolver(for: ["http_proxy": "http://127.0.0.1:3128", "GIO_USE_PROXY_RESOLVER": "gnome"]) == nil)
    }
}
