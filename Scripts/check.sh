#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Usage: sh Scripts/check.sh
# Validate, test, and rebuild dist/RateCue.app (or RATECUE_BUILD_DIR/RateCue.app).
# Version and build come from Packaging/Info.plist.
set -eu

cd "$(dirname "$0")/.."
if [ "$(uname -s)" != Darwin ]; then
    printf '%s\n' 'RateCue checks require macOS.' >&2
    exit 1
fi

plutil -lint Packaging/Info.plist Packaging/RateCue.entitlements
swift test
python3 -m unittest discover -s Tests -p 'test_local_agent.py'
sh Packaging/build-app.sh
bundle="${RATECUE_BUILD_DIR:-dist}/RateCue.app/Contents"
test -x "$bundle/MacOS/RateCueMCP"
help=$("$bundle/MacOS/RateCue" --help)
# `--help` behind a command shows the same list, and the command is not carried out.
for words in 'help' '-h' 'devices --help' 'config show -h' 'playback pause --help' '--diagnose --help'; do
    # shellcheck disable=SC2086
    test "$("$bundle/MacOS/RateCue" $words)" = "$help"
done
name=$(plutil -extract CFBundleName raw -o - "$bundle/Info.plist")
version=$(plutil -extract CFBundleShortVersionString raw -o - "$bundle/Info.plist")
build=$(plutil -extract CFBundleVersion raw -o - "$bundle/Info.plist")
# Started by their own path and through a link, as StreamWatch's installer makes one to RateCue.
links=$(mktemp -d)
trap 'rm -rf "$links"' EXIT
programs=$(cd "$bundle/MacOS" && pwd)
ln -s "$programs/RateCue" "$links/ratecue"
ln -s "$programs/RateCueMCP" "$links/ratecue-mcp"
for program in "$bundle/MacOS/RateCue" "$links/ratecue"; do
    test "$("$program" --version)" = "$name $version (build $build)"
    test "$("$program" credits)" = "$(cat NOTICE)"
done
# The MCP helper tells a client the same version when it connects.
for program in "$bundle/MacOS/RateCueMCP" "$links/ratecue-mcp"; do
    mcp_version=$(printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"check","version":"1"}}}' \
        | "$program" \
        | python3 -c 'import json, sys; print(json.loads(sys.stdin.readline())["result"]["serverInfo"]["version"])')
    test "$mcp_version" = "$version"
done
cmp LICENSE "$bundle/Resources/LICENSE"
cmp NOTICE "$bundle/Resources/NOTICE"
