#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Usage: sh Packaging/notarize-release.sh
# Optional: RATECUE_NOTARY_PROFILE="keychain profile" sh Packaging/notarize-release.sh
# Optional: RATECUE_SIGN_IDENTITY="SHA-1 fingerprint" sh Packaging/notarize-release.sh
#
# Build dist/RateCue.app signed with a Developer ID (see build-app.sh), have Apple notarize it, staple
# Apple's ticket to the app, then write dist/RateCue-<version>.zip and its SHA-256 checksum.
#
# It takes two things that are on one Mac and in no repository:
# - A Developer ID Application certificate with its private key, in the keychain. The one found there is
#   used. With several, RATECUE_SIGN_IDENTITY gives the SHA-1 fingerprint of the one to use, or its name.
# - A notarytool keychain profile, made once with `xcrun notarytool store-credentials`. It is looked for
#   as "ratecue-notary", or under the name RATECUE_NOTARY_PROFILE gives.
#
# The certificate carries the signer's name and team, and so does every copy signed with it. This script
# prints neither and writes neither to a file. Apple's answer is kept beside the archive.
set -eu

cd "$(dirname "$0")/.."

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

profile=${RATECUE_NOTARY_PROFILE:-ratecue-notary}

xcrun --find notarytool > /dev/null 2>&1 || fail 'notarytool is not on this Mac. It comes with Xcode 13 and later.'
xcrun --find stapler > /dev/null 2>&1 || fail 'stapler is not on this Mac. It comes with Xcode.'

# The identity. It is handed on by its fingerprint, which names one certificate and no person.
identities=$(security find-identity -v -p codesigning 2>/dev/null | grep -F '"Developer ID Application: ' || true)
if [ -n "${RATECUE_SIGN_IDENTITY:-}" ]; then
    identities=$(printf '%s\n' "$identities" \
        | grep -F -e "\"$RATECUE_SIGN_IDENTITY\"" -e ") $RATECUE_SIGN_IDENTITY \"" || true)
    [ -n "$identities" ] || fail 'RATECUE_SIGN_IDENTITY names no Developer ID Application identity in this keychain. Apple notarizes nothing else.'
fi
count=$(printf '%s' "$identities" | grep -c . || true)
if [ "$count" -eq 0 ]; then
    fail 'This keychain has no Developer ID Application identity: the certificate, its private key, or both are missing. Apple notarizes nothing else.'
fi
if [ "$count" -ne 1 ]; then
    printf 'This keychain has %s Developer ID Application identities.\n' "$count" >&2
    fail 'Set RATECUE_SIGN_IDENTITY to the SHA-1 fingerprint of the one to use. `security find-identity -v -p codesigning` lists them.'
fi
RATECUE_SIGN_IDENTITY=$(printf '%s\n' "$identities" | sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) .*$/\1/p')
[ -n "$RATECUE_SIGN_IDENTITY" ] || fail 'The fingerprint of the identity could not be read from what `security find-identity` printed.'
export RATECUE_SIGN_IDENTITY

# The profile is tried before the build, which takes minutes. This asks Apple for the team's earlier
# submissions and throws the answer away.
if ! xcrun notarytool history --keychain-profile "$profile" > /dev/null 2>&1; then
    printf 'notarytool could not sign in with the keychain profile "%s".\n' "$profile" >&2
    fail "Make it with: xcrun notarytool store-credentials \"$profile\". If it is there, look at the network."
fi

sh Packaging/build-app.sh

dist_dir=${RATECUE_BUILD_DIR:-dist}
app="$dist_dir/RateCue.app"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
archive="$dist_dir/RateCue-$version.zip"
notary_log="$dist_dir/RateCue-$version-notary.log"
stage="$(mktemp -d "$dist_dir/.RateCue-notarize.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
# An archive of this version from an earlier run is not left to be taken for this run's.
rm -f "$archive" "$archive.sha256" "$notary_log"

# What Apple refuses is looked for here first: a signature with no hardened runtime or no timestamp.
# codesign's description names the signer, so it is read and not printed.
for code in "$app" "$app/Contents/MacOS/RateCueMCP"; do
    codesign --verify --strict "$code"
    described=$(codesign --display --verbose=2 "$code" 2>&1)
    flags=$(printf '%s\n' "$described" | sed -n 's/.*flags=[0-9a-fx]*(\([^)]*\)).*/\1/p' | head -n 1)
    case ",$flags," in
        *,runtime,*) ;;
        *) fail "$code is signed without the hardened runtime." ;;
    esac
    case "$described" in
        *'Timestamp='*) ;;
        *) fail "$code is signed without a secure timestamp." ;;
    esac
done

# Apple is sent an archive of the app. The ticket it gives back is for the app, so the archive that is
# released is made again once the ticket is stapled.
submission="$stage/RateCue-$version.zip"
answer="$stage/answer.json"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$submission"
printf 'Sending RateCue %s to Apple. An answer mostly comes within minutes.\n' "$version"
submitted=0
xcrun notarytool submit "$submission" --keychain-profile "$profile" --wait --output-format json > "$answer" || submitted=$?
submission_id=$(sed -n 's/.*"id" *: *"\([^"]*\)".*/\1/p' "$answer" | head -n 1)
status=$(sed -n 's/.*"status" *: *"\([^"]*\)".*/\1/p' "$answer" | head -n 1)
if [ -n "$submission_id" ]; then
    xcrun notarytool log "$submission_id" --keychain-profile "$profile" "$notary_log" > /dev/null 2>&1 || true
fi
if [ "$submitted" -ne 0 ] || [ "$status" != Accepted ]; then
    printf 'Apple did not notarize it. notarytool ended with %s and the status "%s".\n' "$submitted" "$status" >&2
    if [ -f "$notary_log" ]; then
        fail "Apple's reasons are in $notary_log"
    fi
    fail 'No log came from Apple. `xcrun notarytool history` lists the submissions.'
fi

xcrun stapler staple -q "$app"
xcrun stapler validate -q "$app"

# Gatekeeper's word on the stapled app. Its second line of detail names the signer, so one is asked for.
assessed=0
assessment=$(spctl --assess --type execute --verbose=1 "$app" 2>&1) || assessed=$?
case "$assessment" in
    *'source=Notarized Developer ID'*) ;;
    *) assessed=1 ;;
esac
if [ "$assessed" -ne 0 ]; then
    printf '%s\n' "$assessment" | grep -v '^origin=' >&2 || true
    fail 'Gatekeeper does not take the stapled app as notarized.'
fi

/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
(cd "$dist_dir" && /usr/bin/shasum -a 256 "RateCue-$version.zip" > "RateCue-$version.zip.sha256")

# A reader gets the archive, so the app is taken out of it and looked at once more.
mkdir "$stage/unpacked"
/usr/bin/ditto -x -k "$archive" "$stage/unpacked"
codesign --verify --deep --strict "$stage/unpacked/RateCue.app"
xcrun stapler validate -q "$stage/unpacked/RateCue.app"

printf 'Notarized and stapled %s\n' "$archive"
printf "Apple's log: %s\n" "$notary_log"
cat "$archive.sha256"
