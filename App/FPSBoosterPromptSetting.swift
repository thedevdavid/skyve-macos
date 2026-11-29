import Foundation

/// Whether the player answered No to excluding FPS Booster before a Debug Mono launch. Skyve
/// keeps the same answer (its FpsBoosterLogWarning setting) and then never asks again.
enum FPSBoosterPromptSetting: OnOffSetting {
    static let key = "FPSBoosterKeptForDebugMono"
}
