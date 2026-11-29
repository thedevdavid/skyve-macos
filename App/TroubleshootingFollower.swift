import SkyveCore

/// Moves a **Troubleshooting session**'s round on as the game starts and quits, for as long
/// as the app runs, as Skyve's troubleshooting follows the game. When the game quits after
/// playing the round, the window opens on Troubleshooting to ask for the answer, as Skyve
/// asks. The first state is only caught up on, so a start never opens the window.
enum TroubleshootingFollower {
    static func run(core: Core, router: AppRouter) async {
        var caughtUp = false
        for await _ in core.coexistenceUpdates() {
            let following = await core.followTroubleshootingGame()
            if caughtUp, following?.asksForAnswer == true {
                router.show(.troubleshooting)
            }
            caughtUp = true
        }
    }
}
