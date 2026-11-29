import Foundation

/// Collects elements of `sequence` up to and including the first that satisfies `condition`.
/// Returns `nil` after `timeout`, so a stream that never yields fails the test instead of
/// hanging it.
func elements<S: AsyncSequence & Sendable>(
    of sequence: S,
    within timeout: Duration = .seconds(30),
    until condition: @escaping @Sendable (S.Element) -> Bool
) async -> [S.Element]? where S.Element: Sendable {
    await withTaskGroup(of: [S.Element]?.self) { group in
        group.addTask {
            var collected: [S.Element] = []
            do {
                for try await element in sequence {
                    collected.append(element)
                    if condition(element) { return collected }
                }
            } catch {}
            return nil
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}

/// The first element of `sequence` that satisfies `condition`, or `nil` after `timeout`.
func firstElement<S: AsyncSequence & Sendable>(
    of sequence: S,
    within timeout: Duration = .seconds(30),
    where condition: @escaping @Sendable (S.Element) -> Bool
) async -> S.Element? where S.Element: Sendable {
    await elements(of: sequence, within: timeout, until: condition)?.last
}

/// The first element of `sequence` that satisfies `condition`, running `touch` now and again
/// every `interval` until one arrives, or `nil` after `timeout`. An FSEvents stream starts
/// listening a moment after it is asked for, later still while the whole suite runs, so a
/// test that writes only once can write before the stream listens and wait for nothing.
func firstElement<S: AsyncSequence & Sendable>(
    of sequence: S,
    within timeout: Duration = .seconds(30),
    touching touch: () throws -> Void,
    every interval: Duration = .milliseconds(500),
    where condition: @escaping @Sendable (S.Element) -> Bool
) async throws -> S.Element? where S.Element: Sendable {
    try await withThrowingTaskGroup(of: WaitEvent<S.Element>.self) { group in
        group.addTask { .found(await firstElement(of: sequence, within: timeout, where: condition)) }
        try touch()
        group.addTask { try await Task.sleep(for: interval); return .tick }
        while let event = try await group.next() {
            switch event {
            case .found(let element):
                group.cancelAll()
                return element
            case .tick:
                try touch()
                group.addTask { try await Task.sleep(for: interval); return .tick }
            }
        }
        return nil
    }
}

private enum WaitEvent<Element: Sendable>: Sendable {
    case found(Element?)
    case tick
}
