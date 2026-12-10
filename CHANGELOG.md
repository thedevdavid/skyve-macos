# Changelog

All notable changes to skyve-macos. Versions follow the app's version and build number.

## 0.1.0 (6) – 2026-12-10

- The Dashboard's notifications list mods you subscribe to or Steam updates while the app is open, as soon as Steam finishes downloading them, instead of only after a restart.

## 0.1.0 (5) – 2026-12-10

- Cupertino shows each fix and mod advisory by its title, with the mods it is about, read from the installed Cupertino. Select a row for its description, severity, evidence link and a link to each mod.

## 0.1.0 (4) – 2026-11-29

- Toolbar items show their names next to their icons, and the Compatibility report has a right-click menu for its selection.
- Dashboard and Utilities use two columns on wide windows.
- ⌘R refreshes Logs and Utilities through View › Refresh.
- Playset names match without regard to case everywhere, as in Skyve.
- Releases publish the update feed and the GitHub release safely, and can finish a half-done publish.

## 0.1.0 (3) – 2026-11-29

The first public release.

- Dashboard: your playsets with Launch and favourites, a compatibility summary, disk usage, and a notification centre for new and updated packages.
- Mods and Assets: include, exclude and enable mods from the library, with filters, search operators, bulk actions, a right-click menu, and author, update and subscribe dates. Including a mod includes its package's assets too.
- Playsets: import from a file or a Skyve log zip, export, merge another playset in, include a package in other playsets, sort and search the list, and convert old Load Order Mod playsets.
- Workshop: subscribe or unsubscribe a list of items from a collection, a file or the clipboard, download every missing item, and spot items that are only partly downloaded or were removed from the Workshop.
- Compatibility report: Skyve's own rules and levels, fixes you can apply one by one or all at once, snoozes, a severity filter and search, and importing another player's report.
- DLCs: include and exclude them, search, and see which you own.
- Troubleshooting: look for a recent item or one the playset leaves out, offered after the compatibility report and a clean re-download.
- Logs: open a log or a zip and read its errors, and save a fuller log bundle.
- Utilities: reset the compatibility snapshot, snoozes and caches, reload all data, and clean up after a test run of the game.
- Launching: the Unity profiler and the Mono debugger on macOS, and command-line options to pick a playset, launch, or start without a window.
- Settings: choose the game, game data and Steam folders, reset every setting, switch mods back when the game changes them, relative dates, and Workshop pages in the browser.
- A first-run sheet that shows the folders the app found and what it imported from Wine Skyve, and What's New after each update.
- A native macOS interface: grouped forms, labelled toolbars, menu commands (⌘N, ⌘O, ⌘E, ⌘D, ⌘⌫, ⌘R) and right-click menus, with an amber glass cube icon.
- Coexists with Skyve under Wine or CrossOver: the same files and formats, one writer at a time, atomic writes, and nothing deleted for good (removals go to the Trash).
- Updates itself with Sparkle from this repository's GitHub Pages feed.

### Install

Download `skyve-macos-0.1.0-3.dmg` from the [release](https://github.com/thedevdavid/skyve-macos/releases/tag/v0.1.0-3), open it and drag skyve-macos to Applications. It needs macOS 27 and is signed and notarized. Later versions arrive through the app's own updater.
