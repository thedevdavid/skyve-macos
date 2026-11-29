# Compatibility from an imported snapshot plus our own Steam rules

Skyve's compatibility catalogue is served only by `skyve-mod.com`, which needs the author's API key (it answers 401 without one). The repo has no catalogue file: `Skyve.Systems/Properties/Compatibility.json` holds UI text. The app must work with no Wine and no Skyve, so it imports Wine Skyve's `CompatibilityDataCache.json` once, read-only from the CrossOver bottle, into its own storage. On top of that it applies its own rules built on public Steam data. The key embedded in Skyve's binaries is never reused. Live catalogue updates wait until the author grants a key of our own.

## Consequences

- The snapshot freezes at its import date and ages from then on. The report must show that date.
- With no bottle and no earlier import, the report comes from the Steam rules alone.
- Steam's public, keyless endpoints don't list an item's required items: `GetPublishedFileDetails` has no such field, and `GetCollectionDetails` answers "not found" for anything but a collection. The required items come from Wine Skyve's `SteamModsCache.json`, imported with the snapshot. Steam's "incompatible" flag has the same source: Skyve reads it from `IPublishedFileService/GetDetails`, not the keyless endpoint. So with no snapshot, the Steam rules check titles and tags, but not required items or that flag.
