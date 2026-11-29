/// The core's one entry point.
///
/// Open it on a set of ``Roots`` and a ``ProcessProbe``. Each area lives in its own folder
/// as an extension of `Core`, so separate slices can work on separate areas without editing
/// this file.
public struct Core: Sendable {
    public let roots: Roots
    let processProbe: any ProcessProbe
    let writeGate: WriteGate

    public static func open(roots: Roots, processProbe: some ProcessProbe) -> Core {
        Core(roots: roots, processProbe: processProbe, writeGate: WriteGate())
    }
}
