#!/usr/bin/env bash
# Builds a release of skyve-macos: archive, Developer ID export, notarization, stapling, a zip
# and a DMG, with the zip's release notes. See docs/RELEASING.md.
#
#   tools/release.sh [--dry-run] [--publish] [--updates-dir <dir>] [--download-url-prefix <url>]
#                    [--notary-profile <name>]
#
# Signing and notarization go through the Apple account signed in to Xcode (Settings ▸
# Accounts), with Xcode-managed Developer ID signing for the team in DEVELOPMENT_TEAM. No
# certificate file, notary profile or password is needed for the app, and none is stored.
#
# `--dry-run` archives with an ad-hoc signature and runs every check that needs no Apple
# account; it skips the Developer ID export, notarization and stapling, and records nothing.
#
# The DMG holds the notarized, stapled app. It is signed when a Developer ID Application
# identity for the team is in the keychain, and notarized and stapled when `--notary-profile`
# names a `notarytool` keychain profile; otherwise it ships unsigned around the notarized app.
#
# The Sparkle appcast is updated only when SPARKLE_FEED_URL and SPARKLE_PUBLIC_ED_KEY are set in
# Config/App.xcconfig; until then the zip and DMG are the release. The zip is the enclosure.
#
# `--publish` checks first, before archiving, that the feed is set, `gh` is signed in, the repo
# is reachable, HEAD is origin/main and the tag v<version>-<build> is unused. Once the archive,
# dSYMs, zip, DMG and notes are kept and Config/LastRelease is written, it pushes the appcast,
# the zips and their notes to the gh-pages branch, which GitHub Pages serves at the feed URL,
# then creates the GitHub release with the zip and DMG, tagged on the built commit. A publish
# that failed part way is finished by running `--publish` again with the same build number: it
# builds nothing and publishes the kept files, skipping what is already published.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
project="$repo/skyve-macos.xcodeproj"
scheme="skyve-macos"
base_bundle_id="com.thedevdavid.skyve-macos"
out="$repo/.build/release"
derived="$out/DerivedData"
archive="$out/skyve-macos.xcarchive"
export_dir="$out/export"
sparkle_bin="$derived/SourcePackages/artifacts/sparkle/Sparkle/bin"
# The build number of the last real release, which every release must exceed.
last_release_file="$repo/Config/LastRelease"
# Each release's archive and dSYMs are kept here, by version and build. It is git-ignored.
archives_dir="$repo/dist/archives"

dry_run=false
updates_dir="$repo/dist/updates"
publish=false
publish_repo="thedevdavid/skyve-macos"
publish_remote="https://github.com/$publish_repo.git"
download_url_prefix=""
notary_profile=""

usage() {
    sed -n '2,28p' "$0" | sed 's/^# \{0,1\}//'
}

while (($#)); do
    case "$1" in
        --dry-run) dry_run=true ;;
        --publish) publish=true ;;
        --updates-dir) updates_dir="${2:?--updates-dir needs a folder}"; shift ;;
        --download-url-prefix) download_url_prefix="${2:?--download-url-prefix needs a URL}"; shift ;;
        --notary-profile) notary_profile="${2:?--notary-profile needs a keychain profile name}"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

step() { printf '\n==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
fail() { printf '\nerror: %s\n' "$*" >&2; exit 1; }
# A check a real run fails on, and a dry run only reports.
refuse() {
    $dry_run || fail "$*"
    note "A real run refuses: $*"
}

# The gh-pages clone, removed however the script ends.
pages=""
cleanup() {
    if [[ -n "$pages" ]]; then rm -rf "$pages"; fi
}
trap cleanup EXIT

# A Sparkle EdDSA public key: 32 bytes in base64.
public_key_pattern='^[A-Za-z0-9+/]{43}=$'

# MARK: Settings

step "Reading the Release build settings"
mkdir -p "$out"
settings="$(xcodebuild -showBuildSettings \
    -project "$project" -scheme "$scheme" -configuration Release \
    -derivedDataPath "$derived" 2>"$out/show-build-settings.log")" ||
    fail "xcodebuild couldn't read the build settings; see $out/show-build-settings.log."
setting() {
    # `    KEY = value` lines; an empty value prints nothing.
    awk -v key="$1" '$1 == key && $2 == "=" { sub(/^[^=]*= ?/, ""); print; exit }' <<<"$settings"
}
bundle_id="$(setting PRODUCT_BUNDLE_IDENTIFIER)"
version="$(setting MARKETING_VERSION)"
build="$(setting CURRENT_PROJECT_VERSION)"
team="$(setting DEVELOPMENT_TEAM)"
sandbox="$(setting ENABLE_APP_SANDBOX)"
hardened="$(setting ENABLE_HARDENED_RUNTIME)"
entitlements="$(setting CODE_SIGN_ENTITLEMENTS)"
feed_url="$(setting SPARKLE_FEED_URL)"
public_key="$(setting SPARKLE_PUBLIC_ED_KEY)"
note "version $version ($build), bundle id $bundle_id, team $team"

[[ "$bundle_id" == "$base_bundle_id" ]] || fail "Release bundle id is '$bundle_id', not $base_bundle_id."
[[ "$sandbox" != "YES" ]] || fail "Release builds must not use the App Sandbox (ENABLE_APP_SANDBOX = YES)."
[[ "$hardened" == "YES" ]] || fail "Release builds need the Hardened Runtime (ENABLE_HARDENED_RUNTIME = YES)."
if [[ -n "$entitlements" ]] && grep -q 'com.apple.security.app-sandbox' "$repo/$entitlements"; then
    fail "$entitlements turns on the App Sandbox."
fi
[[ "$build" =~ ^[0-9]+$ ]] || fail "CURRENT_PROJECT_VERSION '$build' must be a whole number."
[[ -n "$team" ]] || fail "No DEVELOPMENT_TEAM in the Release settings."

kept="$archives_dir/$version-$build"
tag="v$version-$build"
release_name="skyve-macos-$version-$build"

# Sparkle offers an update only when its build number is higher than the installed one. The
# one exception is finishing the publish of the last release from the files it kept.
[[ -f "$last_release_file" ]] || fail "$last_release_file is missing; it holds the last released build number."
last_build="$(tr -d '[:space:]' <"$last_release_file")"
[[ "$last_build" =~ ^[0-9]+$ ]] || fail "$last_release_file holds '$last_build', not a build number."
resume=false
if ((build > last_build)); then
    note "build $build follows the last release, build $last_build"
elif ((build == last_build)) && [[ -f "$kept/commit" ]]; then
    $publish || fail "Build $build was already released. Raise CURRENT_PROJECT_VERSION in Config/App.xcconfig, or run with --publish to finish publishing it."
    resume=true
    note "build $build was released; publishing the files $kept holds"
else
    fail "CURRENT_PROJECT_VERSION is $build, but build $last_build was already released. Raise it in Config/App.xcconfig."
fi

# The release notes: this build's CHANGELOG.md section ("## <version> (<build>)"), as HTML that
# follows the reader's light or dark appearance, so Sparkle's update dialog shows it legibly.
release_notes_html="$(python3 -I - "$repo/CHANGELOG.md" "$version" "$build" <<'PY'
import html, re, sys
text = open(sys.argv[1], encoding="utf-8").read()
heading = f"## {sys.argv[2]} ({sys.argv[3]})"
start = text.find(heading)
if start < 0:
    sys.exit(0)
body = text[start + len(heading):]
body = body.split("\n## ", 1)[0]
items = [html.escape(line[2:].strip()) for line in body.splitlines() if line.startswith("- ")]
if items:
    print('<meta name="color-scheme" content="light dark"><style>:root { color-scheme: light dark; } body { font: -apple-system-body; }</style>')
    print("<ul>" + "".join(f"<li>{item}</li>" for item in items) + "</ul>")
PY
)"
[[ -n "$release_notes_html" ]] || fail "CHANGELOG.md has no '## $version ($build)' section with notes."

appcast=false
if [[ "$feed_url" =~ ^https://[^/]+/.+ && "$public_key" =~ $public_key_pattern ]]; then
    appcast=true
    [[ -n "$download_url_prefix" ]] || download_url_prefix="${feed_url%/*}/"
    [[ "$download_url_prefix" == */ ]] || download_url_prefix="$download_url_prefix/"
    note "Sparkle feed: $feed_url"
else
    note "No Sparkle feed and key set: the release is the notarized zip and DMG, with no appcast."
fi

if ! $resume; then
    if [[ -n "$(git -C "$repo" status --porcelain)" ]]; then
        refuse "The working tree has uncommitted changes. Commit or set them aside, so the release matches a commit."
    fi
    if ! $dry_run && [[ -e "$kept" ]]; then
        fail "$kept already holds an archive of $version ($build)."
    fi
fi

# MARK: Publish checks

# Whether GitHub already has the release.
release_exists() {
    gh release view "$tag" --repo "$publish_repo" >/dev/null 2>&1
}

# The commit the tag points to on GitHub, or nothing when there is no such tag.
remote_tag_commit() {
    git -C "$repo" ls-remote --tags "$publish_remote" "refs/tags/$tag" "refs/tags/$tag^{}" |
        sort -k2 | awk 'END { print $1 }'
}

if $publish; then
    step "Checking that the release can be published"
    $appcast || refuse "--publish needs SPARKLE_FEED_URL and SPARKLE_PUBLIC_ED_KEY in Config/App.xcconfig."
    gh auth status >/dev/null 2>&1 || refuse "gh isn't signed in to GitHub; run gh auth login."
    gh repo view "$publish_repo" >/dev/null 2>&1 || refuse "gh can't reach the repo $publish_repo."
    git -C "$repo" ls-remote --heads "$publish_remote" main >/dev/null 2>&1 || refuse "git can't reach $publish_remote."
    if $resume; then
        built_commit="$(tr -d '[:space:]' <"$kept/commit")"
        tag_commit="$(remote_tag_commit)"
        if [[ -n "$tag_commit" && "$tag_commit" != "$built_commit" ]]; then
            fail "The tag $tag is on $tag_commit, not on the built commit $built_commit."
        fi
        note "finishing the publish of $tag, built from $built_commit"
    else
        main_commit="$(git -C "$repo" ls-remote --heads "$publish_remote" main 2>/dev/null | awk '{ print $1; exit }')"
        head_commit="$(git -C "$repo" rev-parse HEAD)"
        [[ "$head_commit" == "$main_commit" ]] ||
            refuse "HEAD ($head_commit) isn't origin/main (${main_commit:-unknown}); a release is built from main as GitHub has it."
        if git -C "$repo" rev-parse -q --verify "refs/tags/$tag" >/dev/null || [[ -n "$(remote_tag_commit)" ]]; then
            refuse "The tag $tag is already used."
        fi
        ! release_exists || refuse "GitHub already has a release $tag."
        note "checked the feed, gh's sign-in, $publish_repo, HEAD against origin/main and the tag $tag"
    fi
fi

# MARK: Publish

# Pushes the appcast, the zips and their notes to gh-pages, then creates the GitHub release
# tagged on the built commit. Each step skips what is already published, so a rerun finishes a
# publish that failed part way. A dry run publishes nothing.
publish_release() {
    local zip="$1" dmg="$2" notes="$3" commit="$4"

    step "Publishing the update feed to GitHub Pages"
    if $dry_run; then
        note "Dry run: would push appcast.xml, the zips and their notes in $updates_dir to the gh-pages branch of $publish_repo."
    else
        [[ -f "$zip" && -f "$dmg" && -f "$notes" ]] || fail "The zip, DMG or notes of $release_name are missing."
        [[ -f "$updates_dir/appcast.xml" && -f "$updates_dir/$release_name.zip" ]] ||
            fail "$updates_dir has no appcast.xml with $release_name.zip."
        pages="$(mktemp -d "${TMPDIR:-/tmp}/skyve-pages.XXXXXX")"
        local found=0
        git -C "$repo" ls-remote --exit-code --heads "$publish_remote" gh-pages >/dev/null 2>&1 || found=$?
        case "$found" in
            0)
                git clone --quiet --branch gh-pages --depth 1 "$publish_remote" "$pages" ||
                    fail "Couldn't clone the gh-pages branch of $publish_repo."
                ;;
            2)
                note "no gh-pages branch yet; starting one"
                git -C "$pages" init --quiet -b gh-pages
                git -C "$pages" remote add origin "$publish_remote"
                ;;
            *) fail "Couldn't look for the gh-pages branch of $publish_repo (git ls-remote exited $found)." ;;
        esac
        cp "$updates_dir"/appcast.xml "$updates_dir"/*.zip "$updates_dir"/*.html "$pages/"
        touch "$pages/.nojekyll"
        git -C "$pages" add -A
        if git -C "$pages" diff --cached --quiet; then
            note "gh-pages already holds this feed"
        else
            git -C "$pages" commit --quiet -m "Release $version ($build)"
            git -C "$pages" push --quiet origin gh-pages
        fi
        note "$feed_url"
    fi

    step "Publishing the GitHub release"
    if $dry_run; then
        note "Dry run: would create the release $tag of $publish_repo on $commit, with $(basename "$zip") and $(basename "$dmg")."
    elif release_exists; then
        gh release upload "$tag" "$zip" "$dmg" --repo "$publish_repo" --clobber
        # A create that stopped part way can leave a draft.
        gh release edit "$tag" --repo "$publish_repo" --draft=false >/dev/null
        note "the release $tag already existed; its zip and DMG are uploaded"
    else
        gh release create "$tag" "$zip" "$dmg" --repo "$publish_repo" --title "skyve-macos $version ($build)" \
            --notes-file "$notes" --target "$commit"
        note "the release $tag, tagged on $commit"
    fi
}

if $resume; then
    publish_release "$kept/$release_name.zip" "$kept/$release_name.dmg" "$kept/$release_name.html" "$built_commit"
    step "Done"
    note "Release $version ($build) is published."
    exit 0
fi

# MARK: Archive and export

rm -rf "$archive" "$export_dir"

step "Archiving the Release build"
if $dry_run; then
    signing=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=-" "DEVELOPMENT_TEAM=")
else
    signing=(CODE_SIGN_STYLE=Automatic "DEVELOPMENT_TEAM=$team" -allowProvisioningUpdates)
fi
xcodebuild archive \
    -project "$project" -scheme "$scheme" -configuration Release \
    -destination 'generic/platform=macOS' \
    -archivePath "$archive" -derivedDataPath "$derived" \
    -onlyUsePackageVersionsFromResolvedFile -quiet \
    "${signing[@]}"
note "$archive"

export_options() {
    cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>developer-id</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>$team</string>
	<key>destination</key>
	<string>$1</string>
</dict>
</plist>
PLIST
}

if $dry_run; then
    step "Exporting the app (ad-hoc, dry run)"
    mkdir -p "$export_dir"
    ditto "$archive/Products/Applications/skyve-macos.app" "$export_dir/skyve-macos.app"
else
    step "Submitting a Developer ID export for notarization"
    export_options upload >"$out/ExportOptions-upload.plist"
    xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out/upload" \
        -exportOptionsPlist "$out/ExportOptions-upload.plist" -allowProvisioningUpdates -quiet

    step "Waiting for notarization"
    exported=false
    for _ in $(seq 1 80); do
        if xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath "$export_dir" \
            >"$out/export-notarized.log" 2>&1; then
            exported=true
            break
        fi
        sleep 15
    done
    $exported || fail "Notarization didn't finish; see $out/export-notarized.log."
fi
app="$export_dir/skyve-macos.app"
[[ -d "$app" ]] || fail "The export produced no app at $app."
note "$app"

# MARK: Checks

step "Checking the app"
plist="$app/Contents/Info.plist"
info() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null || true; }
[[ "$(info CFBundleIdentifier)" == "$base_bundle_id" ]] || fail "The app's bundle id is $(info CFBundleIdentifier)."
[[ "$(info CFBundleShortVersionString)" == "$version" ]] || fail "The app's version isn't $version."
[[ "$(info CFBundleVersion)" == "$build" ]] || fail "The app's build number isn't $build."
[[ -n "$(info CFBundleIconName)" ]] || fail "The app has no CFBundleIconName; is App/AppIcon.icon in the build?"
[[ "$(lipo -archs "$app/Contents/MacOS/skyve-macos")" == "arm64" ]] || fail "The app isn't arm64 only."
codesign --verify --deep --strict "$app"
details="$(codesign -d --verbose=4 "$app" 2>&1)"
grep -Eq 'flags=.*runtime' <<<"$details" || fail "The app's signature lacks the Hardened Runtime."
app_entitlements="$(codesign -d --entitlements - --xml "$app" 2>/dev/null || true)"
! grep -q 'com.apple.security.app-sandbox' <<<"$app_entitlements" || fail "The app has the App Sandbox entitlement."
if $dry_run; then
    note "bundle id, version, icon, arm64, ad-hoc signature, Hardened Runtime, no sandbox: as expected"
else
    grep -q "Authority=Developer ID Application: .*($team)" <<<"$details" || fail "The app isn't signed with Developer ID for team $team."
    xcrun stapler validate "$app"
    spctl --assess --type execute --verbose=2 "$app"
    note "Developer ID signature, notarized and stapled, Hardened Runtime, no sandbox: as expected"
fi

# MARK: Package

zip="$out/$release_name.zip"
# Sparkle's generate_appcast takes release notes from a file named as the archive, with .html.
notes="$out/$release_name.html"
dmg="$out/$release_name.dmg"

step "Zipping the app"
rm -f "$zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
note "$zip"

step "Writing the release notes"
printf '%s\n' "$release_notes_html" >"$notes"
note "$notes"

step "Making the DMG"
rm -f "$dmg"
dmg_root="$out/dmg"
rm -rf "$dmg_root"
mkdir -p "$dmg_root"
ditto "$app" "$dmg_root/skyve-macos.app"
ln -s /Applications "$dmg_root/Applications"
hdiutil create -quiet -volname "skyve-macos $version" -srcfolder "$dmg_root" -fs APFS -format ULFO -ov "$dmg"
rm -rf "$dmg_root"
if $dry_run; then
    codesign --sign - "$dmg"
    note "$dmg (ad-hoc signed, dry run)"
else
    identity="$(security find-identity -v -p codesigning | awk -v team="($team)" 'index($0, "Developer ID Application:") && index($0, team) { print $2; exit }')"
    if [[ -n "$identity" ]]; then
        codesign --sign "$identity" --timestamp "$dmg"
        codesign --verify --strict "$dmg"
        note "signed with Developer ID"
        if [[ -n "$notary_profile" ]]; then
            xcrun notarytool submit "$dmg" --keychain-profile "$notary_profile" --wait
            xcrun stapler staple "$dmg"
            xcrun stapler validate "$dmg"
            spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
            note "notarized and stapled"
        else
            note "not notarized: no --notary-profile. The app inside is notarized and stapled."
        fi
    else
        note "not signed: no Developer ID Application identity for $team in the keychain. The app inside is notarized and stapled."
    fi
    note "$dmg"
fi

if $appcast && ! $dry_run; then
    step "Updating the appcast"
    [[ -x "$sparkle_bin/generate_appcast" ]] || fail "Sparkle's generate_appcast isn't at $sparkle_bin."
    mkdir -p "$updates_dir"
    # Only the zip and its notes: two archives of one build would confuse generate_appcast.
    cp "$zip" "$updates_dir/$release_name.zip"
    cp "$notes" "$updates_dir/$release_name.html"
    "$sparkle_bin/generate_appcast" --download-url-prefix "$download_url_prefix" "$updates_dir"
    note "$updates_dir/appcast.xml"
fi

# MARK: Record

# Everything is kept and recorded before anything is published, so a publish that fails loses
# nothing, and `--publish` with the same build number finishes it.
if ! $dry_run; then
    step "Keeping the archive, dSYMs, zip, DMG and notes"
    mkdir -p "$kept"
    ditto "$archive" "$kept/skyve-macos.xcarchive"
    ditto "$archive/dSYMs" "$kept/dSYMs"
    cp "$zip" "$dmg" "$notes" "$kept/"
    git -C "$repo" rev-parse HEAD >"$kept/commit"
    note "$kept"

    step "Recording the release"
    printf '%s\n' "$build" >"$last_release_file"
    note "Config/LastRelease is now $build; commit it."
fi

if $publish; then
    publish_release "$zip" "$dmg" "$notes" "$(git -C "$repo" rev-parse HEAD)"
fi

step "Done"
if $dry_run; then
    note "Dry run of $version ($build): ad-hoc signed app at $app, zip at $zip, DMG at $dmg, notes at $notes. Nothing was recorded or published."
else
    note "Release $version ($build) is signed, notarized and stapled: $zip and $dmg"
    $publish || note "Not published: run tools/release.sh --publish to publish it as $tag."
fi
