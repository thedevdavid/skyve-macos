import SkyveCore
import SwiftUI

/// The install paths and the problems discovery found as form rows: each location's name with
/// its path, cut in the middle, under it.
struct DiscoverySection: View {
    let discovery: Discovery
    @Environment(\.shownPath) private var shownPath

    var body: some View {
        ForEach(discovery.locations, id: \.location) { status in
            let path = shownPath(status.url)
            LabeledContent {
                if !status.isFound {
                    Label("Not found", systemImage: "xmark.octagon.fill")
                        .symbolRenderingMode(.multicolor)
                }
            } label: {
                Text(status.location.name)
                Text(path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(path)
            }
        }
        ForEach(discovery.problems, id: \.self) { problem in
            Label(problem.message, systemImage: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
        }
    }
}
