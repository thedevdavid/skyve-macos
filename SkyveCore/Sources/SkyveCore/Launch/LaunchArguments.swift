import Foundation

/// A playset's launch options as game arguments, in the order Skyve's launcher adds them.
struct LaunchArguments {
    var arguments: [String] = []

    init(_ options: LaunchOptions, refreshWorkshop: Bool = false) {
        if !options.useCitiesExe { arguments += ["-applaunch", "255710"] }
        if options.noWorkshop { arguments.append("-noWorkshop") }
        if options.resetAssets { arguments.append("-reset-assets") }
        if options.noAssets { arguments.append("-noAssets") }
        if options.noMods { arguments.append("-disableMods") }
        if options.leftHandTraffic { arguments.append("-LHT") }
        if options.developerUI { arguments.append("-enable-dev-ui") }
        if refreshWorkshop { arguments.append("-refreshWorkshop") }
        if options.newAsset { arguments.append("-newAsset") }
        if options.loadAsset { arguments.append("-loadAsset") }
        // Loading a save wins over starting a new game. Skyve quotes the path inside one
        // command string; here the argument is its own element, so it needs no quotes.
        if options.loadSaveGame {
            arguments.append(Self.existingFile(options.saveToLoad).map { "--loadSave=\($0)" } ?? "-continuelastsave")
        } else if options.startNewGame {
            arguments.append(Self.existingFile(options.mapToLoad).map { "--newGame=\($0)" } ?? "-newGame")
        }
        arguments += Self.split(options.customArguments)
    }

    private static func existingFile(_ path: String?) -> String? {
        guard let path, !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }

    /// Splits custom arguments the way a command line is split: on whitespace, with double
    /// quotes grouping words and removed.
    static func split(_ text: String) -> [String] {
        var arguments: [String] = []
        var current = ""
        var inArgument = false
        var quoted = false
        for character in text {
            if character == "\"" {
                quoted.toggle()
                inArgument = true
            } else if character.isWhitespace, !quoted {
                if inArgument { arguments.append(current) }
                current = ""
                inArgument = false
            } else {
                current.append(character)
                inArgument = true
            }
        }
        if inArgument { arguments.append(current) }
        return arguments
    }
}
