#!/usr/bin/env bash
# Notarizes and staples build/DailyWorkspace.app; with --dmg, also a signed, notarized, stapled DMG.
#   DW_NOTARY_PROFILE=<profile> scripts/notarize.sh [--dmg] [--dry-run]
# Needs a release bundle signed with a Developer ID Application identity, the hardened runtime and a
# secure timestamp (scripts/bundle.sh release), and a notarytool keychain profile saved with
# `xcrun notarytool store-credentials` (docs/RELEASING.md). --dry-run checks the same preconditions
# and prints every step without submitting, signing or writing anything; it exits 1 if a real run
# would refuse. Outputs: build/DailyWorkspace-<version>-<build>.zip (and .dmg) of the stapled app.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
    echo "usage: DW_NOTARY_PROFILE=<profile> $0 [--dmg] [--dry-run]" >&2
    exit 2
}
WITH_DMG=0 DRY_RUN=0
for arg in "$@"; do
    case "$arg" in
        --dmg) WITH_DMG=1 ;;
        --dry-run) DRY_RUN=1 ;;
        *) usage ;;
    esac
done

APP="build/DailyWorkspace.app"
PLISTBUDDY=/usr/libexec/PlistBuddy
die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}
show() {
    printf '+'
    printf ' %q' "$@"
    printf '\n'
}
run() {
    show "$@"
    if ((!DRY_RUN)); then "$@"; fi
}

# --- Preconditions -----------------------------------------------------------------------------
PROBLEMS=()
refuse() { PROBLEMS+=("$*"); }
AUTHORITY="" VERSION="<version>" BUILD="<build>"
if [[ ! -d "$APP" ]]; then
    refuse "$APP is missing: build it with scripts/bundle.sh release and a Developer ID identity"
else
    VERSION="$("$PLISTBUDDY" -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null || echo '<version>')"
    BUILD="$("$PLISTBUDDY" -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist" 2>/dev/null || echo '<build>')"
    SIGNATURE="$(codesign -dvv "$APP" 2>&1 || true)"
    AUTHORITY="$(sed -n 's/^Authority=//p' <<<"$SIGNATURE" | head -n 1)"
    if ! codesign --verify --deep --strict "$APP" 2>/dev/null; then
        refuse "$APP fails codesign --verify --deep --strict: rebuild it with scripts/bundle.sh release"
    fi
    if [[ "$AUTHORITY" != "Developer ID Application:"* ]]; then
        refuse "$APP is signed by '${AUTHORITY:-ad-hoc}', not a Developer ID Application identity; only Developer ID builds can be notarized (docs/RELEASING.md)"
    fi
    if ! grep -q '^CodeDirectory .*flags=0x[0-9a-f]*([^)]*runtime' <<<"$SIGNATURE"; then
        refuse "$APP does not have the hardened runtime: sign it with scripts/bundle.sh release"
    fi
    if ! grep -q '^Timestamp=' <<<"$SIGNATURE"; then
        refuse "$APP has no secure timestamp: sign it with a Developer ID identity through scripts/bundle.sh release"
    fi
    if codesign -d --entitlements - --xml "$APP" 2>/dev/null | grep -q 'com.apple.security.get-task-allow'; then
        refuse "$APP is a debug build (get-task-allow): rebuild it with scripts/bundle.sh release"
    fi
fi
if [[ -z "${DW_NOTARY_PROFILE:-}" ]]; then
    refuse "DW_NOTARY_PROFILE is unset: save credentials once with xcrun notarytool store-credentials <profile>, then set DW_NOTARY_PROFILE=<profile> (docs/RELEASING.md)"
fi
for tool in notarytool stapler; do
    xcrun --find "$tool" >/dev/null 2>&1 || refuse "xcrun $tool is unavailable: install Xcode or its command line tools"
done

if ((${#PROBLEMS[@]})); then
    for problem in "${PROBLEMS[@]}"; do printf 'refused: %s\n' "$problem" >&2; done
    ((DRY_RUN)) || exit 1
    echo "Dry run: a real run would refuse for the reasons above. The steps it would take:"
elif ((DRY_RUN)); then
    echo "Dry run: preconditions pass. Nothing is submitted, signed or written. Steps:"
fi

PROFILE="${DW_NOTARY_PROFILE:-<DW_NOTARY_PROFILE>}"
SIGN_AS="${DW_SIGN_IDENTITY:-${AUTHORITY:-<Developer ID Application identity>}}"
BASENAME="build/DailyWorkspace-$VERSION-$BUILD"

# Submits one file, waits for the verdict, and prints Apple's log if it is not Accepted.
notarize() {
    local file="$1" result rc=0 id status
    show xcrun notarytool submit "$file" --keychain-profile "$PROFILE" --wait --output-format json
    if ((DRY_RUN)); then
        echo "  (if the status is not Accepted:)"
        show xcrun notarytool log "<submission id>" --keychain-profile "$PROFILE"
        return
    fi
    result="$file.notary.json"
    xcrun notarytool submit "$file" --keychain-profile "$PROFILE" --wait --output-format json >"$result" || rc=$?
    id="$(plutil -extract id raw -o - "$result" 2>/dev/null || true)"
    status="$(plutil -extract status raw -o - "$result" 2>/dev/null || true)"
    echo "notarytool: ${status:-no status} (submission ${id:-unknown}, exit $rc)"
    if [[ "$status" != Accepted ]]; then
        cat "$result" >&2
        if [[ -n "$id" ]]; then
            echo "Notarization log for $id:" >&2
            xcrun notarytool log "$id" --keychain-profile "$PROFILE" >&2 || true
        fi
        die "Apple did not accept $file; fix the issues in the log above, re-sign and rerun"
    fi
}

# --- App: zip, notarize, staple, validate, then zip the stapled app for distribution ----------
run rm -f "$BASENAME.zip"
run ditto -c -k --keepParent "$APP" "$BASENAME.zip"
notarize "$BASENAME.zip"
run xcrun stapler staple "$APP"
run xcrun stapler validate "$APP"
run spctl --assess --type execute --verbose=2 "$APP"
# A zip cannot carry a ticket; re-zip so the download holds the stapled app.
run rm -f "$BASENAME.zip"
run ditto -c -k --keepParent "$APP" "$BASENAME.zip"

# --- Optional DMG: build, sign, notarize, staple, validate -------------------------------------
if ((WITH_DMG)); then
    STAGE="build/dmg-root"
    run rm -rf "$STAGE" "$BASENAME.dmg"
    run mkdir -p "$STAGE"
    run ditto "$APP" "$STAGE/DailyWorkspace.app"
    run ln -s /Applications "$STAGE/Applications"
    run hdiutil create -volname "Daily Workspace" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$BASENAME.dmg"
    run rm -rf "$STAGE"
    run codesign --force --sign "$SIGN_AS" --timestamp "$BASENAME.dmg"
    notarize "$BASENAME.dmg"
    run xcrun stapler staple "$BASENAME.dmg"
    run xcrun stapler validate "$BASENAME.dmg"
    run spctl --assess --type open --context context:primary-signature --verbose=2 "$BASENAME.dmg"
fi

if ((DRY_RUN)); then
    ((${#PROBLEMS[@]} == 0)) || exit 1
    exit 0
fi
echo "Notarized and stapled $APP ($VERSION, build $BUILD)"
echo "  $BASENAME.zip"
if ((WITH_DMG)); then echo "  $BASENAME.dmg"; fi
