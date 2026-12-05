#!/usr/bin/env bash
# Builds a double-clickable DailyWorkspace.app (macOS only). Usage: scripts/bundle.sh [debug|release]
#
# Signing:
#   DW_SIGN_IDENTITY=<name or SHA-1>  sign with that code-signing identity (Developer ID Application,
#                                     Apple Development or a self-signed certificate); "-" forces ad-hoc
#   unset                             the first valid "Developer ID Application" identity, else ad-hoc
#   DW_SIGN_DRY_RUN=1                 print the identity, version and exact stamping and codesign
#                                     commands, then stop: nothing is built, signed or written
# A real identity signs Contents/MacOS/daily and then the app, without --deep, with the hardened
# runtime and Resources/DailyWorkspace.entitlements. Only a Developer ID release build asks Apple's
# timestamp service for a secure timestamp; debug builds use --timestamp=none, so they build offline
# and never wait on the service.
# Ad-hoc signing has no hardened runtime, and macOS then resets Calendar permission on every install.
#
# Version: CFBundleShortVersionString lives only in Resources/Info.plist (Package.swift embeds the
# same file). CFBundleVersion is stamped here: the number of commits reachable from HEAD, or
# DW_BUILD_NUMBER when set. A release needs a full git history (or DW_BUILD_NUMBER); a debug build
# outside one (a shallow clone, an exported tree) warns and uses build number 1.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
    echo "usage: $0 [debug|release]" >&2
    exit 2
}
(($# <= 1)) || usage
CONFIG="${1:-release}"
case "$CONFIG" in
    debug | release) ;;
    *) usage ;;
esac
case "${DW_SIGN_DRY_RUN:-}" in
    "" | 0) DRY_RUN=0 ;;
    *) DRY_RUN=1 ;;
esac

APP="build/DailyWorkspace.app"
CLI="$APP/Contents/MacOS/daily"
ENTITLEMENTS="Resources/DailyWorkspace.entitlements"
PLISTBUDDY=/usr/libexec/PlistBuddy

die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}
warn() { printf 'warning: %s\n' "$*" >&2; }
show() {
    printf '+'
    printf ' %q' "$@"
    printf '\n'
}
# Prints the command; runs it unless this is a dry run.
run() {
    show "$@"
    if ((!DRY_RUN)); then "$@"; fi
}

# --- Version: one source of truth -------------------------------------------------------------
MARKETING_VERSION="$("$PLISTBUDDY" -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
[[ "$MARKETING_VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] ||
    die "CFBundleShortVersionString in Resources/Info.plist must look like 1.2.3 (found '$MARKETING_VERSION')"
if "$PLISTBUDDY" -c 'Print :CFBundleVersion' Resources/Info.plist >/dev/null 2>&1; then
    die "Resources/Info.plist must not hold CFBundleVersion: this script stamps the build number"
fi
build_number() {
    if [[ -n "${DW_BUILD_NUMBER:-}" ]]; then
        [[ "$DW_BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]] || die "DW_BUILD_NUMBER must be a positive integer"
        echo "$DW_BUILD_NUMBER"
        return
    fi
    local problem="" fix=""
    if ! git rev-parse --git-dir >/dev/null 2>&1; then
        problem="not a git checkout" fix="set DW_BUILD_NUMBER"
    elif [[ "$(git rev-parse --is-shallow-repository)" != false ]]; then
        problem="shallow clone, so the commit count would be wrong" fix="run git fetch --unshallow, or set DW_BUILD_NUMBER"
    fi
    if [[ -z "$problem" ]]; then
        git rev-list --count HEAD
    elif [[ "$CONFIG" == debug ]]; then
        # A debug build is never notarized or shipped; it only needs some build number.
        warn "$problem: this debug build is stamped build 1. For a real build number, $fix."
        echo 1
    else
        die "$problem: $fix"
    fi
}
BUILD_NUMBER="$(build_number)"
plutil -lint -s "$ENTITLEMENTS" || die "$ENTITLEMENTS is not a valid property list"

# --- Signing identity ---------------------------------------------------------------------------
# Prints "SHA1<TAB>NAME<TAB>PROBLEM" per code-signing identity; PROBLEM is empty for valid ones.
# $1 is "valid" (security find-identity -v) or "all" (also lists untrusted or expired identities).
identities() {
    local line re='^[[:space:]]*[0-9]+\) ([0-9A-F]{40}) "(.*)"( \((.*)\))?$'
    local args=(-p codesigning)
    if [[ "$1" == valid ]]; then args=(-v -p codesigning); fi
    { security find-identity "${args[@]}" 2>/dev/null || true; } | while IFS= read -r line; do
        if [[ "$line" =~ $re ]]; then
            printf '%s\t%s\t%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[4]}"
        fi
    done | awk -F'\t' '!seen[$1]++'
}
# Finds DW_SIGN_IDENTITY by SHA-1, exact name, or a unique name substring (as codesign does).
find_identity() {
    local scope="$1" want="$2" rows hit upper
    rows="$(identities "$scope")"
    [[ -n "$rows" ]] || return 0
    upper="$(printf '%s' "$want" | tr '[:lower:]' '[:upper:]')"
    if [[ "$upper" =~ ^[0-9A-F]{40}$ ]]; then
        hit="$(awk -F'\t' -v h="$upper" '$1 == h' <<<"$rows")"
    else
        hit="$(awk -F'\t' -v n="$want" '$2 == n' <<<"$rows" | head -n 1)"
        [[ -n "$hit" ]] || hit="$(awk -F'\t' -v n="$want" 'index($2, n) > 0' <<<"$rows")"
    fi
    if [[ "$(grep -c . <<<"$hit")" -gt 1 ]]; then
        die "DW_SIGN_IDENTITY '$want' matches more than one identity; set it to the full name or SHA-1:
$(cut -f1,2 <<<"$hit")"
    fi
    if [[ -n "$hit" ]]; then printf '%s\n' "$hit"; fi
}

SIGN_ARG="-" SIGN_NAME="" SIGN_PROBLEM="" ADHOC_REASON=""
REQUESTED="${DW_SIGN_IDENTITY:-}"
if [[ "$REQUESTED" == "-" ]]; then
    ADHOC_REASON="DW_SIGN_IDENTITY=- asks for ad-hoc signing"
elif [[ -n "$REQUESTED" ]]; then
    MATCH="$(find_identity valid "$REQUESTED")"
    [[ -n "$MATCH" ]] || MATCH="$(find_identity all "$REQUESTED")"
    if [[ -n "$MATCH" ]]; then
        SIGN_ARG="$(cut -f1 <<<"$MATCH")"
        SIGN_NAME="$(cut -f2 <<<"$MATCH")"
        SIGN_PROBLEM="$(cut -f3 <<<"$MATCH")"
    elif ((DRY_RUN)); then
        warn "DW_SIGN_IDENTITY '$REQUESTED' is not in your keychains; a real run would stop here"
        SIGN_ARG="$REQUESTED" SIGN_NAME="$REQUESTED"
    else
        die "DW_SIGN_IDENTITY '$REQUESTED' matches no code-signing identity in your keychains.
List them with: security find-identity -p codesigning (see Signing at the top of scripts/bundle.sh)"
    fi
else
    MATCH="$(identities valid | awk -F'\t' 'index($2, "Developer ID Application:") == 1' | head -n 1)"
    if [[ -n "$MATCH" ]]; then
        SIGN_ARG="$(cut -f1 <<<"$MATCH")"
        SIGN_NAME="$(cut -f2 <<<"$MATCH")"
    else
        ADHOC_REASON="DW_SIGN_IDENTITY is unset and no valid Developer ID Application identity was found"
    fi
fi
if [[ -n "$SIGN_PROBLEM" ]]; then
    warn "'$SIGN_NAME' is not a valid signing identity ($SIGN_PROBLEM); codesign may still use it, see Signing at the top of scripts/bundle.sh"
fi

if [[ "$SIGN_ARG" == "-" ]]; then
    SIGN_KIND="ad-hoc"
elif [[ "$SIGN_NAME" == "Developer ID Application:"* ]]; then
    SIGN_KIND="Developer ID" TIMESTAMP="--timestamp"
    # A debug build is never notarized: no round trip to Apple's timestamp service, so it builds offline and
    # never waits on it.
    if [[ "$CONFIG" == debug ]]; then TIMESTAMP="--timestamp=none"; fi
else
    # Apple's timestamp service is for Developer ID; a self-signed identity cannot get a secure timestamp.
    SIGN_KIND="local (not Developer ID)" TIMESTAMP="--timestamp=none"
fi

adhoc_warning() {
    local verb="is"
    if ((DRY_RUN)); then verb="would be"; fi
    warn "$APP $verb signed ad-hoc ($ADHOC_REASON).
  An ad-hoc signature changes whenever the code changes, so macOS will reset Calendar permission
  (and Reminders, microphone and Automation) on each install, and the hardened runtime is off.
  To keep permissions, sign with a Developer ID or a self-signed code-signing certificate:
  see Signing at the top of scripts/bundle.sh."
}

if ((DRY_RUN)); then
    echo "Dry run (DW_SIGN_DRY_RUN): nothing is built, signed or written."
    echo "Version: $MARKETING_VERSION (build $BUILD_NUMBER)"
    if [[ "$SIGN_ARG" == "-" ]]; then
        echo "Identity: ad-hoc"
    else
        echo "Identity: $SIGN_NAME [$SIGN_KIND, codesign --sign $SIGN_ARG]"
    fi
    echo "After swift build -c $CONFIG and assembling $APP, it would run:"
else
    swift build -c "$CONFIG"
    BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
    rm -rf "$APP"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
    cp "$BIN_DIR/DailyWorkspace" "$APP/Contents/MacOS/DailyWorkspace"
    cp "$BIN_DIR/daily" "$APP/Contents/MacOS/daily"
    cp Resources/Info.plist "$APP/Contents/Info.plist"
    # Playground faces (Bricolage Grotesque, DM Sans, DM Mono) and Outfit, all SIL OFL 1.1;
    # Info.plist ATSApplicationFontsPath points here.
    cp -R Resources/Fonts "$APP/Contents/Resources/Fonts"
    # Keep the source font as portable text; decode and verify its original TrueType bytes
    # in the generated bundle. Attribution and the CC BY-SA 4.0 license ship in Fonts/.
    /usr/bin/base64 -D -i Resources/VGA.ttf.base64 -o "$APP/Contents/Resources/VGA.ttf"
    echo "9feedbe215015cc22a74dfdf58b773beccd34ad5aedb1903de815173420c6ba1  $APP/Contents/Resources/VGA.ttf" | shasum -a 256 -c -
    cp Resources/music.js "$APP/Contents/Resources/music.js"
    if [ -d Resources/Shortcuts ]; then
        cp -R Resources/Shortcuts "$APP/Contents/Resources/Shortcuts"
    fi
fi

# The marketing version is already in the copied Info.plist; add the build number.
run "$PLISTBUDDY" -c "Add :CFBundleVersion string $BUILD_NUMBER" "$APP/Contents/Info.plist"

if [[ "$SIGN_ARG" == "-" ]]; then
    run codesign --force --sign - "$APP"
else
    SIGN_ENTITLEMENTS="$ENTITLEMENTS"
    if [[ "$CONFIG" == debug ]]; then
        # lldb cannot attach to a hardened-runtime process without get-task-allow. Debug builds only:
        # notarization rejects it, and scripts/notarize.sh refuses such a bundle.
        SIGN_ENTITLEMENTS="build/DailyWorkspace-debug.entitlements"
        run cp "$ENTITLEMENTS" "$SIGN_ENTITLEMENTS"
        run "$PLISTBUDDY" -c "Add :com.apple.security.get-task-allow bool true" "$SIGN_ENTITLEMENTS"
    fi
    # Inside out, never --deep: the nested CLI first (it needs no entitlements), then the app.
    run codesign --force --sign "$SIGN_ARG" --identifier app.dailyworkspace.mac.daily \
        --options runtime "$TIMESTAMP" "$CLI"
    run codesign --force --sign "$SIGN_ARG" --options runtime "$TIMESTAMP" \
        --entitlements "$SIGN_ENTITLEMENTS" "$APP"
fi
run codesign --verify --deep --strict --verbose=2 "$APP"

if ((DRY_RUN)); then
    if [[ "$SIGN_ARG" == "-" ]]; then adhoc_warning; fi
    exit 0
fi

SIGNATURE="$(codesign -dvv "$APP" 2>&1)"
AUTHORITY="$(sed -n 's/^Authority=//p' <<<"$SIGNATURE" | head -n 1)"
if grep -q '^CodeDirectory .*flags=0x[0-9a-f]*([^)]*runtime' <<<"$SIGNATURE"; then RUNTIME=on; else RUNTIME=off; fi
if [[ "$SIGN_ARG" == "-" && "$RUNTIME" == on ]] || [[ "$SIGN_ARG" != "-" && "$RUNTIME" == off ]]; then
    die "unexpected hardened runtime state ($RUNTIME) for a $SIGN_KIND signature"
fi
if grep -q '^Timestamp=' <<<"$SIGNATURE"; then STAMP="secure (Apple timestamp service)"; else STAMP="none"; fi
REQUIREMENT="$(codesign -d -r- "$APP" 2>&1 | sed -nE 's/^(# )?designated => //p')"

echo "Built $APP"
echo "  version:          $MARKETING_VERSION (build $BUILD_NUMBER)"
echo "  signed by:        ${AUTHORITY:-ad-hoc} [$SIGN_KIND]"
echo "  hardened runtime: $RUNTIME"
echo "  timestamp:        $STAMP"
echo "  designated req:   $REQUIREMENT"
if [[ "$SIGN_ARG" == "-" ]]; then adhoc_warning; fi
