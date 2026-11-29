#!/usr/bin/env bash
# The one verification gate: builds the core package and the app (Debug, and Release with
# warnings as errors), runs every package test, fails on any compiler warning, and runs
# SwiftLint (`.swiftlint.yml`): its style rules, and `swiftlint analyze` for unused code.
# Run it from anywhere in the repo. It never reads or writes the live game, Steam or bottle
# folders.
#
# The full log goes to `.build/check.log`. It ends with a short summary to read instead of the
# log; on failure the failing tests and errors are printed after it, so a `| tail` shows them.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
log="$repo/.build/check.log"

checks() {
    # It runs in the pipeline's own subshell, after `set +e` below, so it turns errexit back on.
    set -euo pipefail
    echo "==> Repo hygiene"
    # The live-suite folder must stay ignored, and no tracked file may hold this machine's home path.
    git -C "$repo" check-ignore -q SkyveCore/Tests/LiveFixtures/probe \
        || { echo "error: SkyveCore/Tests/LiveFixtures/ is not git-ignored"; exit 1; }
    if git -C "$repo" grep -n -I -F "/Users/$(id -un)/" -- . ':!tools/check.sh'; then
        echo "error: tracked files contain this machine's home path"; exit 1
    fi

    if git -C "$repo" grep -n -I -E '^(<<<<<<<|>>>>>>>|\|\|\|\|\|\|\|)( |$)'; then
        echo "error: tracked files contain merge conflict markers"; exit 1
    fi
    if grep -r -l -a -E 'pdx_acc|pdxLogin' "$repo/SkyveCore/Fixtures"; then
        echo "error: fixtures contain Paradox account tokens"; exit 1
    fi

    echo "==> AGENTS.md lists every core area"
    local missing=0
    for area in "$repo"/SkyveCore/Sources/SkyveCore/*/; do
        local name
        name="$(basename "$area")"
        if ! grep -q "^    - \`$name/\`" "$repo/AGENTS.md"; then
            echo "error: SkyveCore/Sources/SkyveCore/$name/ is not in the AGENTS.md area list"
            missing=1
        fi
    done
    [[ $missing -eq 0 ]] || exit 1

    echo "==> SkyveCore: build"
    swift build --package-path "$repo/SkyveCore"

    echo "==> SkyveCore: test"
    swift test --package-path "$repo/SkyveCore"

    echo "==> skyve-macos app: build"
    # Signing is turned off so the check passes on any machine; local runs from Xcode sign
    # with Apple Development.
    "$repo/tools/build-app.sh"

    echo "==> No compiler warnings"
    # Debug builds only warn, so a warning would otherwise pass unseen. Every warning so far,
    # from the package build, the tests and the app build, fails the check.
    local warnings
    warnings="$(sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E '^/.*: warning: ' | awk '!seen[$0]++' || true)"
    if [[ -n "$warnings" ]]; then
        printf '%s\n' "$warnings"
        echo "error: $(printf '%s\n' "$warnings" | wc -l | tr -d ' ') compiler warning(s)"
        exit 1
    fi

    echo "==> skyve-macos app: Release build"
    # Release builds the whole module at once, which warns where Debug doesn't. Warnings are
    # errors here, so a build that warned is never cached as done.
    "$repo/tools/build-app.sh" --release SWIFT_TREAT_WARNINGS_AS_ERRORS=YES >/dev/null

    command -v swiftlint >/dev/null || { echo "error: swiftlint isn't installed (brew install swiftlint)"; exit 1; }

    echo "==> SwiftLint: style"
    (cd "$repo" && swiftlint lint --quiet --strict)

    echo "==> SwiftLint: unused code"
    # `swiftlint analyze` reads every compiler invocation from a build log, so this is a clean
    # Debug build of the app and the core into its own folder.
    local lint="$repo/.build/lint"
    xcodebuild clean build \
        -project "$repo/skyve-macos.xcodeproj" -scheme skyve-macos -configuration Debug \
        -destination 'platform=macOS,arch=arm64' -derivedDataPath "$lint/derived" \
        CODE_SIGNING_ALLOWED=NO >"$lint.log" 2>&1 \
        || { tail -20 "$lint.log"; echo "error: the build for swiftlint analyze failed"; exit 1; }
    (cd "$repo" && swiftlint analyze --quiet --strict --compiler-log-path "$lint.log")

    echo "==> All checks passed"
}

# The summary: the test count, the warnings and the steps that ran, from the log.
summary() {
    local plain tests
    plain="$(sed 's/\x1b\[[0-9;]*m//g' "$log")"
    # `swift test` runs each test target separately, so the counts are added up.
    tests="$(grep -oE 'Test run with [0-9]+ tests' <<<"$plain" | grep -oE '[0-9]+' | paste -sd+ - | bc || true)"
    echo
    echo "==> Summary"
    echo "    tests:    ${tests:-not run}$(grep -q '✘' <<<"$plain" && echo ', some failed' || true)"
    echo "    warnings: $(grep -cE '^/.*: warning: ' <<<"$plain" || true)"
    echo "    steps:    $(grep -E '^==> ' <<<"$plain" | grep -v -E 'All checks passed' | sed 's/^==> //' | paste -sd ',' - | sed 's/,/, /g')"
}

mkdir -p "$(dirname "$log")"
set +e
checks 2>&1 | tee "$log"
status=${PIPESTATUS[0]}
set -e
summary

if [[ $status -ne 0 ]]; then
    echo
    echo "==> Check failed (exit $status). Full log: $log"
    # The failing tests (`✘`) and the errors, without colour codes, in order and once each.
    sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E '✘|error:' | awk '!seen[$0]++' || true
fi
exit "$status"
