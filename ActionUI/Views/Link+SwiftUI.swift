// SwiftUI rendering of Link; its portable part is in Core/Elements/Link.swift.

import SwiftUI

extension Link: ActionUISwiftUIRenderer {
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        let props = Props(properties)
        guard let urlString = props.url, let url = URL(string: urlString) else {
            logger.log("Link missing valid URL, returning EmptyView", .warning)
            return SwiftUI.EmptyView()
        }
        let title = props.title
        
        return SwiftUI.Link(destination: url) {
            SwiftUI.Text(title)
        }
    }
}
