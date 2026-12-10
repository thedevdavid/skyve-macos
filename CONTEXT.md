# skyve-macos

A native macOS mod manager for Cities: Skylines 1. It drives the game through the same files and companion mod that Skyve uses, so it can replace Skyve under Wine while staying compatible with it.

## Language

### Game and Steam

**Game data folder**:
The game's per-user folder, `~/Library/Application Support/Colossal Order/Cities_Skylines/`. It holds `userGameState.cgs` and the **Skyve folder**.
_Avoid_: AppData, local app data, CO folder

**Skyve folder**:
The `Skyve/` subfolder of the **Game data folder**, shared by Skyve and this app: the playset files, `CurrentPlayset`, `ModConfig.xml`, `AssetConfig.xml`, `DlcConfig.xml` and the transfer files.
_Avoid_: config folder, Skyve data

**Workshop folder**:
Steam's download folder for the game's Workshop items, `steamapps/workshop/content/255710/`, with one subfolder per **Workshop id**.
_Avoid_: content folder, subscriptions folder

**Workshop id**:
The numeric Steam id of a Workshop item. It is the identity of a Workshop **Package**, never its folder path.
_Avoid_: Steam id (ambiguous with user and DLC ids), item id

**Companion mod**:
Skyve's in-game mod, shipped in Workshop item 2881031511. It applies the **Game-side files** at game start and processes the **Subscription queue**. This app relies on it and never ships its own.
_Avoid_: Skyve mod, loader mod

### Content

**Package**:
One installed folder of content: a Workshop item or a local folder. It contains a **Mod**, one or more **Assets**, or both.
_Avoid_: item (when installed), content

**Mod**:
A **Package**'s code plugin, identified by its folder path. It can be **Included** and **Enabled**.
_Avoid_: plugin, DLL

**Asset**:
A single `.crp` file inside a **Package**, identified by its file path. It can only be **Included**.
_Avoid_: crp, custom content

**Included**:
Loaded by the game at all. An excluded **Mod** or **Asset** is skipped by the **Companion mod**.
_Avoid_: active, installed

**Enabled**:
A **Mod**'s on/off flag in `userGameState.cgs`. It only matters for an **Included** **Mod**.
_Avoid_: active, checked

**Required mod**:
A **Mod** that must stay **Included** and **Enabled** for the **Companion mod** to work, whatever the **Playset** says.
_Avoid_: core mod, dependency

**Phantom exclusion**:
An `AssetConfig.xml` entry whose path has a doubled separator (`255710//<id>`). The game never matches it, so it excludes nothing.
_Avoid_: broken exclusion, duplicate

### Playsets

**Playset**:
A named selection of **Packages** with their **Included**/**Enabled** state, DLC exclusions and launch options, stored as one JSON file in the **Skyve folder**'s `Profiles/`.
_Avoid_: profile, preset, collection

**Current playset**:
The **Playset** named in the **Skyve folder**'s `CurrentPlayset` file.
_Avoid_: active profile, selected playset

**Temporary playset**:
Skyve's playset that is no file: in use when no **Playset** is the **Current playset**, so the **Game-side files** load whatever they hold. Switching to it removes `CurrentPlayset`. Not the same as a playset file marked temporary (its `Temporary` flag), which Skyve deletes when it next starts.
_Avoid_: no playset, default playset

**Make current**:
Making another **Playset** the **Current playset**. It is done by an **Apply** of that playset.
_Avoid_: switch, activate, select

**Apply**:
Writing a **Playset** into the **Game-side files**, so the game loads exactly that selection at its next start.
_Avoid_: activate, switch, load

**Apply preview**:
The exact change an **Apply** would make to each **Game-side file**, computed without writing anything.
_Avoid_: dry run, diff

**Pending apply**:
An **Apply** saved while the game or Skyve is running, held until both have quit.
_Avoid_: queued change, deferred write

**Game-side files**:
The files the game or **Companion mod** read at startup: `ModConfig.xml`, `AssetConfig.xml`, `DlcConfig.xml` and the **Enabled** flags in `userGameState.cgs`.
_Avoid_: game config, load files

### Workshop

**Subscription queue**:
The `SubscriptionTransfer.xml` file of **Workshop ids** to subscribe to or unsubscribe from. The **Companion mod** processes it the next time the game runs, then deletes it.
_Avoid_: transfer file, pending subscriptions

**Workshop record**:
Steam's local `appworkshop_255710.acf`, next to the **Workshop folder**'s `content` folder. It lists the subscribed items with their downloaded and latest manifests.
_Avoid_: acf, Steam cache

**Out of date**:
A Workshop **Package** for which Steam's local record says a newer version exists than the one downloaded. When the record says nothing, Steam's public item details are the second check: the item was updated on the Workshop after the newest file in its folder was written, or, failing that, its folder holds fewer bytes than the Workshop's files (partially downloaded). A package whose item Steam says is gone from the Workshop, as when its author removed it, is **Out of date** for that reason alone, and can't be downloaded again.
_Avoid_: stale, needs update

### Compatibility

**Compatibility snapshot**:
This app's own copy of Skyve's compatibility catalogue, imported once from Wine Skyve's cache.
_Avoid_: catalogue, compatibility data, cache

**Compatibility report**:
The list of problems found for the installed **Packages**, from the **Compatibility snapshot** plus this app's own rules over public Steam data.
_Avoid_: compat check, issues list

**Snooze**:
Setting a **Compatibility report** item aside: it stays in the report, listed apart, and no longer counts toward its **Package**'s severity. Snoozes are kept in Skyve's `CompatibilitySnoozed.json` format.
_Avoid_: mute, silence

### Troubleshooting

**Troubleshooting session**:
A search for the **Mod** or **Asset** that causes a problem, by its **Troubleshooting cause**. Each round is an **Apply** of the **Current playset** with half of the remaining suspects left out, or added when the item is one the playset leaves out; the player says whether the problem is still there, and the suspects narrow to the item at fault. The last round then applies the playset without that item, or with it added. Mods that need each other stay together as one suspect to the end, so the session can find them as a group. **Required mods** are never suspects. Each round waits for the game to start with it and quit, then for the answer, which the player can also give at any time. Stopping either keeps the round, by editing the playset to it, or applies the playset as it is again. The session is kept in the app's own storage, so it survives a restart.
_Avoid_: bisect, troubleshooter, safe mode

**Troubleshooting cause**:
What the player thinks is wrong, as Skyve's three choices put it: an **Included** item causes a problem; an **Included** item with a file changed since midnight seven days ago (a recent item) causes it; or the game lacks an item the playset leaves out (a left-out item).
_Avoid_: missing item (a playset entry with nothing installed at its path)

**Stand-in**:
An item that meets a need for another, by the **Compatibility snapshot**: its successor (the item the snapshot says to switch to), or its test or stable version. A required item is met, and moves up the **Load order**, through any of its stand-ins.
_Avoid_: alternative, replacement

**Load order**:
The order in which the game loads the installed **Mods**, as Skyve computes it from what the **Compatibility snapshot** says each mod requires or must load after. Skyve writes it into `ModConfig.xml`; this app only reads it.
_Avoid_: mod order, priority

### Cupertino

**Cupertino**:
The user's own in-game mod of Mac fixes for the game, installed as the local mod `Addons/Mods/Cupertino`. This app only reads what it writes.
_Avoid_: Cupertino mod, fixer

**Cupertino report**:
`Cupertino/report.json` in the **Game data folder**: the fixes Cupertino applied or skipped in its last game session, with its launch checks. Its warnings are the checks that warned or failed; its mod advisories are the other checks about one mod (`advisory.…`).
_Avoid_: handshake report, Cupertino log

**Fix catalog**:
What each of Cupertino's fixes and mod advisories is: its title, description, severity, evidence link and the Workshop mods it is about. Cupertino embeds it in `Cupertino.dll` as the resource `Cupertino.fixcatalog.json`; this app reads it from the installed DLL without loading it, and uses it only to describe the **Cupertino report**'s rows by id.
_Avoid_: fix list, fix descriptions

### Coexistence

**Single writer**:
The rule that this app writes nothing in the **Skyve folder** or `userGameState.cgs` while a `Skyve.exe` process is running.
_Avoid_: lock, exclusive mode

**Read-only mode**:
The state in which every write to the game's and Skyve's files is refused: because the **Single writer** rule applies, or because the player turned the Read-only mode setting on (it is off by default).
_Avoid_: safe mode, view mode
