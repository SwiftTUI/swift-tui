#!/usr/bin/env sh
# Both publication paths build the same modules from their symbol graphs.
set -eu
repo_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$repo_root"

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
sed '/^#/d; /^$/d' Scripts/lib/public_docc_targets.txt | LC_ALL=C sort >"$scratch/website"
sed -n 's/^        - \(.*\)$/\1/p' .spi.yml | LC_ALL=C sort >"$scratch/package-index"
test -s "$scratch/website"
diff -u "$scratch/website" "$scratch/package-index"
echo "[check_docc_coverage] Website and Swift Package Index documentation targets agree."
