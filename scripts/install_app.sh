#!/usr/bin/env bash
# Build a release DailyWorkspace.app and install or update it in /Applications.
#   scripts/install_app.sh [--skip-checks] [--no-launch]
# Runs the baseline recipes, quits the running app gracefully, backs up any
# installed copy to ~/.config/daily-workspace/backups/, installs, verifies the
# signature, links ~/.local/bin/daily, installs ~/.local/bin/agentctl, launches, and enables Start
# at Login.
# Never touches the vault, dotfiles, skhd, Luuna or tasks.json.
set -euo pipefail
cd "$(dirname "$0")/.."
CHECKS=1 LAUNCH=1
for arg in "$@"; do
  case "$arg" in
    --skip-checks) CHECKS=0 ;;
    --no-launch) LAUNCH=0 ;;
    *) echo "usage: $0 [--skip-checks] [--no-launch]" >&2; exit 2 ;;
  esac
done
DEST=/Applications/DailyWorkspace.app
CLI="$HOME/.local/bin/daily"
step() { printf '\n==> %s\n' "$*"; }

LOCK="${DEST%/*}/.daily-workspace-install.lock"
if ! mkdir "$LOCK"; then
  echo "Could not acquire the install lock at $LOCK." >&2
  exit 1
fi
STAGING=""
cleanup() {
  if [[ -n "$STAGING" ]]; then
    if [[ -e "$STAGING/previous.app" || -L "$STAGING/previous.app" ]]; then
      if [[ ! -e "$DEST" && ! -L "$DEST" ]] && mv "$STAGING/previous.app" "$DEST"; then
        echo "Restored the previous install." >&2
      else
        echo "Previous install retained at $STAGING/previous.app." >&2
      fi
    fi
    rm -rf "$STAGING/new.app"
    rmdir "$STAGING" 2>/dev/null || true
  fi
  rmdir "$LOCK"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if (( CHECKS )); then
  step "Baseline: build, test, lint"
  swift build
  swift test
  swift format lint --strict --recursive Sources Tests Package.swift
  swiftlint --strict
fi

step "Bundle release"
bash scripts/bundle.sh release

STAGING="$(mktemp -d "${DEST%/*}/.daily-workspace-install.XXXXXX")"
step "Stage and verify the release"
ditto build/DailyWorkspace.app "$STAGING/new.app"
codesign --verify --deep --strict "$STAGING/new.app"

if pgrep -x DailyWorkspace >/dev/null; then
  step "Quit running app"
  osascript -e 'tell application id "app.dailyworkspace.mac" to quit' || true
  for _ in {1..50}; do pgrep -x DailyWorkspace >/dev/null || break; sleep 0.1; done
  if pgrep -x DailyWorkspace >/dev/null; then
    echo "App is still open (unsaved note?). Resolve it, then rerun." >&2
    exit 1
  fi
fi

BACKUP=""
if [[ -e "$DEST" || -L "$DEST" ]]; then
  BACKUP_DIR="$HOME/.config/daily-workspace/backups"
  mkdir -p "$BACKUP_DIR"
  BACKUP_STEM="$BACKUP_DIR/DailyWorkspace-$(date +%Y%m%d-%H%M%S)"
  BACKUP="$BACKUP_STEM.app"
  suffix=1
  while [[ -e "$BACKUP" || -L "$BACKUP" ]]; do
    BACKUP="$BACKUP_STEM-$suffix.app"
    suffix=$((suffix + 1))
  done
  mv "$DEST" "$STAGING/previous.app"
fi

step "Install $DEST"
mv "$STAGING/new.app" "$DEST"
if [[ -n "$BACKUP" ]]; then
  step "Back up previous install -> $BACKUP"
  mv "$STAGING/previous.app" "$BACKUP"
fi
echo "signature OK"

step "Link daily CLI"
# Replace only a dangling symlink; install_daily_cli.sh refuses anything unexpected.
if [[ -L "$CLI" && ! -e "$CLI" ]]; then rm "$CLI"; fi
if [[ "$(readlink "$CLI" 2>/dev/null)" != "$DEST/Contents/MacOS/daily" ]]; then
  scripts/install_daily_cli.sh "$DEST"
else
  echo "already linked"
fi

step "Install agentctl (standalone, versioned; hooks never call into the app bundle)"
scripts/install_agentctl.sh --no-scan

if (( LAUNCH )); then
  step "Launch and verify"
  /usr/bin/open "$DEST"
  for _ in {1..30}; do pgrep -x DailyWorkspace >/dev/null && break; sleep 0.2; done
  "$CLI" status
  "$CLI" login enable
  "$CLI" login status
fi
SIGNATURE="$(codesign -dvv "$DEST" 2>&1 || true)"
if grep -q '^Signature=adhoc' <<<"$SIGNATURE"; then
  step "Done. Note: ad-hoc re-signing may reset Calendar permission; re-grant in the app if asked; scripts/bundle.sh explains signing."
else
  step "Done. Signed by $(sed -n 's/^Authority=//p' <<<"$SIGNATURE" | head -n 1)."
fi
