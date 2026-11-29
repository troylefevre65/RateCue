#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Usage: sh Packaging/package-release.sh
# Build dist/RateCue.app (see build-app.sh), then write dist/RateCue-<version>.zip and its SHA-256 checksum.
# The archive holds the signed app bundle with LICENSE and NOTICE inside it. It is not notarized.
set -eu

cd "$(dirname "$0")/.."
sh Packaging/build-app.sh
dist_dir=${RATECUE_BUILD_DIR:-dist}
app="$dist_dir/RateCue.app"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
archive="$dist_dir/RateCue-$version.zip"
rm -f "$archive" "$archive.sha256"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
(cd "$dist_dir" && /usr/bin/shasum -a 256 "RateCue-$version.zip" > "RateCue-$version.zip.sha256")
codesign --verify --strict "$app"
printf 'Packaged %s\n' "$archive"
cat "$archive.sha256"
