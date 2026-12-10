#!/usr/bin/env bash
# Builds the test assemblies from the C# sources here and copies each one into a fixture
# tree under the file name a real package uses. Only their metadata is read by the tests.
# mcs builds them byte for byte the same each time.
#
# Usage: build.sh [<fixture tree>]
# Writes only inside the given tree, SkyveCore/Fixtures/ by default. Needs Mono's mcs.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
fixtures="${1:-$here/../Fixtures}"
workshop="Steam/steamapps/workshop/content/255710"
mcs="${MCS:-/opt/homebrew/bin/mcs}"
[[ -x "$mcs" ]] || { echo "build.sh: Mono's mcs not found at $mcs (install mono, or set MCS)" >&2; exit 1; }
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT

cd "$here"
"$mcs" -nologo -target:library -out:"$out/ICities.dll" ICities.cs

# source, assembly name, destination in the fixture tree
while read -r source assembly destination; do
    "$mcs" -nologo -target:library -reference:"$out/ICities.dll" -out:"$out/$assembly.dll" "$source.cs"
    cp "$out/$assembly.dll" "$fixtures/$destination"
done <<LIST
CitiesHarmony CitiesHarmony $workshop/2040656402/CitiesHarmony.dll
PatchLoaderMod PatchLoaderMod $workshop/2041457644/PatchLoaderMod.dll
SkyveMod SkyveMod $workshop/2881031511/SkyveMod.dll
CitiesHarmony.API CitiesHarmony.API $workshop/2881031511/CitiesHarmony.API.dll
SampleErrorMod SampleErrorMod $workshop/2060000000/SampleErrorMod.dll
SampleMapMod SampleMapMod $workshop/841000000/SampleMapMod.dll
SampleTransferMod SampleTransferMod $workshop/2810000000/SampleTransferMod.dll
LocalLights LocalLights0 GameData/Addons/Mods/LocalLights/LocalLights.dll
LIST

# Cupertino also embeds its fix catalog, a resource of our own synthetic fixes.
"$mcs" -nologo -target:library -reference:"$out/ICities.dll" \
    -resource:Cupertino.fixcatalog.json,Cupertino.fixcatalog.json -out:"$out/Cupertino.dll" Cupertino.cs
cp "$out/Cupertino.dll" "$fixtures/GameData/Addons/Mods/Cupertino/Cupertino.dll"
