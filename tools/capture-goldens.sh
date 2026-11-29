#!/usr/bin/env bash
# Captures the golden files of the user's own Wine Skyve run into a new temporary folder.
# Snapshots and live folders are only read.
#
# Usage: tools/capture-goldens.sh [<gate folder>]
#        tools/capture-goldens.sh --run <name> <snapshots folder> [<gate folder>]
#
# The first form captures the run of 2026-11-26. Its gate folder (default
# ~/Documents/skyve-macos-gate) holds snapshots/<label>/ from snap.sh and transfer/<file>.xml.
#
# The second form captures a later run, named after its date, from a folder holding one
# <operation>/before/ and <operation>/after/ snapshot per operation, into <out>/<name>/, the
# layout of
# SkyveCore/Fixtures/Goldens/<name>/. Each snapshot is a copy (or symbolic link) of one of
# snap.sh's snapshots/<label>/ folders, holding the Game data folder as Cities_Skylines/; one
# holding GameData/ and appworkshop_255710.acf instead is taken as it is. snap.sh keeps no
# Workshop record, so the live one is copied for those. The operations the tests expect are
# dlc-exclude, simple-mode-launch and lom-convert.
#
# The goldens' item set is private and never committed: the script sources
# ${SKYVE_GOLDENS_SET:-<gate folder>/goldens-set.sh}, which defines the bash array `items`
# (the Workshop items the goldens are trimmed to) and, for the first form, `transfer` (the
# queue golden's SubscriptionTransfer.xml; `$gate` is set when it is sourced).
#
# Each snapshot is captured with `capture-fixtures --snapshot`, trimmed to that item set. The
# package tree is the same for every snapshot of a run, so it is kept once, in the run's
# Packages/; each snapshot keeps its Game data folder and Workshop record.
#
# The output is sanitised but still real data. SkyveCore/Fixtures/Goldens/ is anonymized, so
# the output is a starting point: transform it with the private mapping (and recompute the
# .enabled keys for the mapped paths), never with this app's writer, and review it before
# anything is copied in.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
run=""
if [[ "${1:-}" == --run ]]; then
    [[ $# -ge 3 ]] || { echo "Usage: tools/capture-goldens.sh --run <name> <snapshots folder> [<gate folder>]" >&2; exit 2; }
    run="$2"
    run_snapshots="$(cd "$3" && pwd)"
    shift 3
fi
gate="${1:-$HOME/Documents/skyve-macos-gate}"

set_file="${SKYVE_GOLDENS_SET:-$gate/goldens-set.sh}"
if [[ ! -f "$set_file" ]]; then
    echo "No goldens item set at $set_file. It is private and never committed; set SKYVE_GOLDENS_SET to its path." >&2
    exit 1
fi
# shellcheck source=/dev/null
source "$set_file"
required=(items)
[[ -z "$run" ]] && required+=(transfer)
for name in "${required[@]}"; do
    [[ -n "${!name+set}" ]] || { echo "$set_file doesn't define $name" >&2; exit 1; }
done

out="$(mktemp -d -t skyve-goldens)"
work="$(mktemp -d -t skyve-goldens-work)"
trap 'rm -rf "$work"' EXIT

# Each snapshot to capture, as "<label>=<source folder>". A label may hold a slash.
captures=()
if [[ -n "$run" ]]; then
    for operation in "$run_snapshots"/*/; do
        operation="$(basename "$operation")"
        for side in before after; do
            snapshot="$run_snapshots/$operation/$side"
            [[ -d "$snapshot" ]] || { echo "$operation has no $side snapshot" >&2; exit 1; }
            if [[ -d "$snapshot/Cities_Skylines" && ! -d "$snapshot/GameData" ]]; then
                # snap.sh's layout: staged as a clone, with the live Workshop record.
                staged="$work/snapshot-$operation-$side"
                mkdir -p "$staged"
                cp -R -c "$snapshot/Cities_Skylines/" "$staged/GameData"
                cp -c "$HOME/Library/Application Support/Steam/steamapps/workshop/appworkshop_255710.acf" "$staged/"
                snapshot="$staged"
            fi
            captures+=("$operation/$side=$snapshot")
        done
    done
    [[ ${#captures[@]} -gt 0 ]] || { echo "No <operation>/before and <operation>/after snapshots in $run_snapshots" >&2; exit 1; }
    destination="$out/$run"
else
    # The snapshots of each operation's before and after.
    for label in 20-before-apply-yo-test 21-after-apply-yo-test 22-after-apply-yo 15-093855 16-093926 \
        17-093936 18-094000 19-094033 20-094041; do
        captures+=("$label=$gate/snapshots/$label")
    done

    # The queue golden: Skyve's SubscriptionTransfer.xml after unsubscribing one throwaway item
    # with no earlier file, laid into a copy of the snapshot it was written over.
    queue="$work/22-unsubscribe-queued"
    cp -R -c "$gate/snapshots/22-after-apply-yo" "$queue"
    cp -c "$transfer" "$queue/GameData/Skyve/SubscriptionTransfer.xml"
    captures+=("22-unsubscribe-queued=$queue")
    destination="$out"
fi

arguments=(--placeholders)
for id in "${items[@]}"; do arguments+=(--workshop-id "$id"); done

swift build --package-path "$repo/SkyveCore" --product capture-fixtures >/dev/null
tool="$(swift build --package-path "$repo/SkyveCore" --show-bin-path)/capture-fixtures"

status=0
for capture in "${captures[@]}"; do
    label="${capture%%=*}"
    source="${capture#*=}"
    scratch="$work/capture-${label//\//-}"
    echo "==> $label"
    "$tool" "${arguments[@]}" --snapshot "$source" --out "$scratch" || status=$?
    [[ $status -eq 0 ]] || { echo "capture of $label failed or found a leak"; exit 1; }
    mkdir -p "$destination/$label/Steam/steamapps/workshop"
    mv "$scratch/GameData" "$destination/$label/GameData"
    mv "$scratch/Steam/steamapps/workshop/appworkshop_255710.acf" "$destination/$label/Steam/steamapps/workshop/"
    if [[ ! -d "$destination/Packages" ]]; then
        mkdir -p "$destination/Packages"
        mv "$scratch/Steam" "$destination/Packages/Steam"
    elif ! diff -r "$destination/Packages/Steam" "$scratch/Steam" >/dev/null; then
        echo "the package tree differs for $label"; exit 1
    fi
done

echo
echo "Captured into $out"
echo "This is real data: transform it with the private mapping before anything is copied into SkyveCore/Fixtures/Goldens/."
