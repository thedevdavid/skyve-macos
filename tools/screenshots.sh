#!/usr/bin/env bash
# Writes a PNG of every sidebar section: it builds the Debug app and runs its screenshot mode,
# which shows each section in the real window, captures it with `screencapture` and quits.
# It fails when a section shows a button, checkbox, radio button or switch without an
# accessibility label or title; the app lists them in `unlabeled-controls.txt` next to the PNGs.
# The capture needs Screen Recording permission for the app that runs this script.
#
#   tools/screenshots.sh [--live] [--section <sidebar title>] [--size <width>x<height>] [<output folder>]
#
# The window is 1530x961 points by default, the size the app opens at on a 1800x1130 screen;
# `--size 1000x640` shows the minimum. Runs take turns: a second run waits for the first,
# since each captures the real screen.
#
# By default the app opens a temporary copy of SkyveCore/Fixtures, with nothing running and
# Steam answered from the recorded response, so the PNGs are repeatable and never touch the
# committed fixtures or the network. `--live` opens the live folders instead, with every write
# refused whatever the Read-only mode setting; never commit those PNGs. The output folder defaults to `.build/screenshots`.
set -euo pipefail

if [[ -z "${SKYVE_SCREENSHOTS_LOCKED:-}" ]]; then
    SKYVE_SCREENSHOTS_LOCKED=1 exec lockf -k "${TMPDIR:-/tmp}/skyve-screenshots.lock" "$0" "$@"
fi

repo="$(cd "$(dirname "$0")/.." && pwd)"
live=0
section=""
size="1530x961"
output="$repo/.build/screenshots"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --live) live=1; shift ;;
        --section) section="$2"; shift 2 ;;
        --size) size="$2"; shift 2 ;;
        *) output="$1"; shift ;;
    esac
done
mkdir -p "$output"
output="$(cd "$output" && pwd)"

app="$("$repo/tools/build-app.sh" | tail -1)"
report="$output/unlabeled-controls.txt"
rm -f "$report"

arguments=(-SkyveScreenshots "$output" -SkyveScreenshotSize "$size")
if [[ $live -eq 0 ]]; then
    # A fixed path per worktree, so the Dashboard's folder paths are the same in every run.
    tmp="${TMPDIR:-/tmp}"
    fixtures="${tmp%/}/skyve-screenshot-fixtures-$(basename "$repo")"
    rm -rf "$fixtures"
    trap 'rm -rf "$fixtures"' EXIT
    cp -R "$repo/SkyveCore/Fixtures/" "$fixtures/"
    arguments+=(-SkyveFixtures "$fixtures")
fi
[[ -n "$section" ]] && arguments+=(-SkyveScreenshotSection "$section")

# Run the binary directly, so Launch Services never hands the run to another running copy.
"$app/Contents/MacOS/skyve-macos" "${arguments[@]}" || { echo "error: the screenshot run failed"; exit 1; }

# The app printed each PNG it wrote, and exits non-zero when one can't be drawn, the section
# is unknown or the run times out.
echo "==> Screenshots in $output"

if [[ ! -f "$report" ]]; then
    echo "error: the screenshot run wrote no $report"
    exit 1
fi
if [[ -s "$report" ]]; then
    echo "error: these controls have no accessibility label or title (section, role, frame in the window):"
    cat "$report"
    exit 1
fi
