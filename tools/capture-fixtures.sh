#!/usr/bin/env bash
# Captures the whole fixture tree from this Mac's live folders into a new temporary folder.
# Live folders are only read.
#
# Usage: tools/capture-fixtures.sh
# The live item set is private and never committed: the script sources
# ${SKYVE_FIXTURE_SET:-~/Documents/skyve-macos-gate/fixture-set.sh}, which defines the bash
# arrays `items` (the shared item set), `steam_details` (ids whose Steam details are recorded
# besides the item set) and `keep_entries` (`<file>=<text>` entries kept on purpose), and
# `bottle` (the bottle whose Wine Skyve files are copied, renamed to Skyve).
#
# The output is sanitised but still real data. SkyveCore/Fixtures/ is the anonymized tree, so
# the output is a starting point: anonymize it with the private mapping (and recompute the
# .enabled keys for the mapped paths) and review it before anything is copied in. The test
# assemblies are built for the anonymized paths, so lay them over it with
# SkyveCore/FixtureAssemblies/build.sh only after that.
# Besides the item set it copies the Skyve folder, Steam's records, one bottle's Wine Skyve
# settings and Cupertino's report (GameData/Cupertino/report.json), all sanitised.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
set_file="${SKYVE_FIXTURE_SET:-$HOME/Documents/skyve-macos-gate/fixture-set.sh}"
if [[ ! -f "$set_file" ]]; then
    echo "No fixture item set at $set_file. It is private and never committed; set SKYVE_FIXTURE_SET to its path." >&2
    exit 1
fi
# shellcheck source=/dev/null
source "$set_file"
for name in items steam_details keep_entries bottle; do
    [[ -n "${!name+set}" ]] || { echo "$set_file doesn't define $name" >&2; exit 1; }
done

out="$(mktemp -d -t skyve-fixtures)"

arguments=(--out "$out" --placeholders)
for id in "${items[@]}"; do arguments+=(--workshop-id "$id" --steam-details "$id"); done
for id in "${steam_details[@]}"; do arguments+=(--steam-details "$id"); done
for entry in "${keep_entries[@]}"; do arguments+=(--keep-entry "$entry"); done
arguments+=(--bottle "$bottle")

swift run --package-path "$repo/SkyveCore" capture-fixtures "${arguments[@]}"

echo
echo "Captured into $out"
echo "This is real data: anonymize it with the private mapping before anything is copied into SkyveCore/Fixtures/,"
echo "then lay the test assemblies over it with SkyveCore/FixtureAssemblies/build.sh <folder>."
