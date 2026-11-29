extension Core {
    /// Opens the core with a chosen ``WritePolicy``: the app passes what its **Read-only mode**
    /// setting gives, and tests pass ``WritePolicy/allowing`` on temporary or cloned roots.
    public static func open(roots: Roots, processProbe: some ProcessProbe, writePolicy: WritePolicy) -> Core {
        Core(roots: roots, processProbe: processProbe, writeGate: WriteGate(policy: writePolicy))
    }

    /// Turns **Read-only mode** on (``WritePolicy/refusing``) or off for every copy of this
    /// core. A write already past the gate's last look finishes; every later look refuses.
    /// Every ``coexistenceUpdates()`` stream yields the new state.
    public func setWritePolicy(_ policy: WritePolicy) {
        writeGate.policySwitch.set(policy)
    }
}
