import Foundation

/// Unity 5.6.7f1's `PlayerConnectionConfigFile`, which the development player reads from its
/// data folder as `listen <editor id> <debugging> <wait on startup>`. With debugging 1 the
/// player starts Mono's debugger agent on port 56000 plus its random player id modulo 1000,
/// listening on every network interface, and announces itself with `[Debug] 1` so Rider's and
/// VS Code's Unity debuggers find it. The editor id is the one the player uses with no file,
/// and with debugging 0 the file changes nothing from no file at all.
enum PlayerConnectionConfig {
    static let debugging = Data("listen 4294967295 1 0".utf8)
    static let notDebugging = Data("listen 4294967295 0 0".utf8)
}
