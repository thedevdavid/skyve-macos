#!/usr/bin/env bash
# Captures the golden files of the user's own Wine Skyve run into a new temporary folder.
# Snapshots and live folders are only read.
#
# Usage: tools/capture-goldens.sh [<gate folder>]
# The gate folder (default ~/Documents/skyve-macos-gate) holds snapshots/<label>/ from
# snap.sh and transfer/<file>.xml. The goldens' item set is private and never committed: the
# script sources ${SKYVE_GOLDENS_SET:-<gate folder>/goldens-set.sh}, which defines the bash
# array `items` (the Workshop items the goldens are trimmed to) and `transfer` (the queue
# golden's SubscriptionTransfer.xml; `$gate` is set when it is sourced).
#
# Each snapshot is captured with `capture-fixtures --snapshot`, trimmed to that item set. The
# package tree is the same for every snapshot, so it is kept once, in Packages/; each snapshot
# keeps its Game data folder and Workshop record.
#
# The output is sanitised but still real data. SkyveCore/Fixtures/Goldens/ is anonymized, so
# the output is a starting point: transform it with the private mapping (and recompute the
# .enabled keys for the mapped paths), never with this app's writer, and review it before
# anything is copied in.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
gate="${1:-$HOME/Documents/skyve-macos-gate}"

set_file="${SKYVE_GOLDENS_SET:-$gate/goldens-set.sh}"
if [[ ! -f "$set_file" ]]; then
    echo "No goldens item set at $set_file. It is private and never committed; set SKYVE_GOLDENS_SET to its path." >&2
    exit 1
fi
# shellcheck source=/dev/null
source "$set_file"
for name in items transfer; do
    [[ -n "${!name+set}" ]] || { echo "$set_file doesn't define $name" >&2; exit 1; }
done

out="$(mktemp -d -t skyve-goldens)"
work="$(mktemp -d -t skyve-goldens-work)"
trap 'rm -rf "$work"' EXIT

# The snapshots of each operation's before and after.
snapshots=(20-before-apply-yo-test 21-after-apply-yo-test 22-after-apply-yo 15-093855 16-093926
    17-093936 18-094000 19-094033 20-094041)

# The queue golden: Skyve's SubscriptionTransfer.xml after unsubscribing one throwaway item
# with no earlier file, laid into a copy of the snapshot it was written over.
queue="$work/22-unsubscribe-queued"
cp -R -c "$gate/snapshots/22-after-apply-yo" "$queue"
cp -c "$transfer" "$queue/GameData/Skyve/SubscriptionTransfer.xml"

arguments=(--placeholders)
for id in "${items[@]}"; do arguments+=(--workshop-id "$id"); done

swift build --package-path "$repo/SkyveCore" --product capture-fixtures >/dev/null
tool="$(swift build --package-path "$repo/SkyveCore" --show-bin-path)/capture-fixtures"

status=0
for label in "${snapshots[@]}" 22-unsubscribe-queued; do
    source="$gate/snapshots/$label"
    [[ "$label" == 22-unsubscribe-queued ]] && source="$queue"
    echo "==> $label"
    "$tool" "${arguments[@]}" --snapshot "$source" --out "$work/$label-capture" || status=$?
    [[ $status -eq 0 ]] || { echo "capture of $label failed or found a leak"; exit 1; }
    mkdir -p "$out/$label/Steam/steamapps/workshop"
    mv "$work/$label-capture/GameData" "$out/$label/GameData"
    mv "$work/$label-capture/Steam/steamapps/workshop/appworkshop_255710.acf" "$out/$label/Steam/steamapps/workshop/"
    if [[ ! -d "$out/Packages" ]]; then
        mkdir -p "$out/Packages"
        mv "$work/$label-capture/Steam" "$out/Packages/Steam"
    elif ! diff -r "$out/Packages/Steam" "$work/$label-capture/Steam" >/dev/null; then
        echo "the package tree differs for $label"; exit 1
    fi
done

echo
echo "Captured into $out"
echo "This is real data: transform it with the private mapping before anything is copied into SkyveCore/Fixtures/Goldens/."
