# Coding standards

## Review step

Before a PR into `main` merges, a reviewer reads the diff against this file and `docs/DECISIONS.md`'s invariants.

## Review traps

Judgement calls a check can't make. A reviewer looks for these:
- The app compares paths or ids itself instead of asking the core. That is how the playset contents once showed "19 of 41" assets for "19 of 23".
- A fix moves work out of a `Mutex` so that a check ("is it running?") and its act ("register on it") take the lock separately. Ask what happens if the state changes between them.
- A new write is checked against `docs/DECISIONS.md`'s invariants: the **Companion mod** stays subscribed, a single writer, nothing deleted for good.
- `CONTEXT.md`'s _Avoid_ words apply to domain concepts, not to a tool's real flag names such as `--dry-run`.
- If a ticket's design appears to conflict with a rule in `AGENTS.md`, surface the conflict in the PR or ask before deviating rather than silently overriding the ticket.

## What earns a test

A test guards a contract or player-visible behaviour that is costly to regress or hard to rediscover once broken. The suite keeps:
- byte-for-byte round trips and the no-rewrite rule for every **Game-side file**, playset JSON and `SubscriptionTransfer.xml`;
- the `.enabled` key hash and the `.cgs` reader, **Phantom exclusions** and the **Required mods**;
- the write gate: in **Read-only mode** it refuses and writes nothing, the Skyve.exe refusal, atomic writes, and `SourceRulesTests`;
- decisions that delete, overwrite or apply the player's files, such as cleanup, **Apply** and the **Pending apply**, including the guards against a false positive;
- rules copied from Skyve's own behaviour that the player relies on: the **Compatibility report**'s rules, the **Load order**, the **Troubleshooting session**'s halving and the launch arguments;
- readers of formats other tools write (assemblies, `appinfo.vdf`, `libraryfolders.vdf`, Cupertino's report), and their tolerance of damage;
- the fixture leak checks and the capture's copy-only rule.

Avoid low-signal tests for trivial field mappings, static UI copy, SwiftUI view wiring, or values the fixtures already pin; keep error-path tests focused on real contract and recovery behaviour. Cases that differ only by input go in one parameterised `@Test`. When a new rule would add a test, the reviewer asks whether the test that already reaches that code should have taken an assertion or an argument instead.
