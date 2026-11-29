/// Joins the scanned packages with what the **Game-side files** say about them.
extension Library {
    func joined(with files: GameSideFiles) -> Library {
        var library = self
        for index in library.packages.indices {
            let package = library.packages[index]
            if package.mod != nil || files.namesMod(at: package.gamePath) {
                library.packages[index].modState = files.modState(at: package.gamePath)
            }
            for asset in package.assets.indices {
                library.packages[index].assets[asset].isIncluded = files.isAssetIncluded(at: package.assets[asset].gamePath)
            }
        }
        library.phantomExclusions = files.phantomExclusions
        library.gameSideProblems = files.problems
        return library
    }
}
