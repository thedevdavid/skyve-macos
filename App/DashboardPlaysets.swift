import SkyveCore
import SwiftUI

/// The dashboard's playsets as form rows: the **Current playset** with a launch button, and the
/// favourite playsets, each a step from its **Apply preview**.
struct DashboardPlaysets: View {
    let playsets: Playsets
    let isGameRunning: Bool
    @Environment(AppRouter.self) private var router

    var body: some View {
        LabeledContent {
            LaunchButton(isGameRunning: isGameRunning)
        } label: {
            Text("Current playset")
            Text(playsets.currentPlaysetName ?? "None")
        }
        if let current = playsets.current {
            LabeledContent("Contents", value: "\(current.modCount) mods, \(current.assetCount) assets")
        } else if playsets.currentPlaysetName != nil {
            Label("No playset file has this name", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
        ForEach(playsets.notices, id: \.self) { notice in
            PlaysetNoticeLabel(notice: notice)
        }
        ForEach(playsets.playsets.filter { $0.isFavorite && !$0.isCurrent }, id: \.name) { playset in
            LabeledContent {
                Button("Make Current…") { showApplyPreview(of: playset.name) }
                    .help("Show what applying \(playset.name) would change, to apply it there")
            } label: {
                Label(playset.name, systemImage: "star.fill")
                Text("\(playset.modCount) mods, \(playset.assetCount) assets")
            }
        }
    }

    /// Opens the playset's **Apply preview**, where the player applies it: making a playset
    /// current always shows what it changes first.
    private func showApplyPreview(of name: String) {
        router.playsetTab = .applyPreview
        router.showPlayset(named: name)
    }
}
