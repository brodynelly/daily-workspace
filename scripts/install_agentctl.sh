#!/usr/bin/env bash
# Install agentctl as a standalone, versioned copy that agent hooks can rely on.
#   scripts/install_agentctl.sh [--no-scan]            build release, install, run a first scan
#   scripts/install_agentctl.sh --rollback             point agentctl back at the previous version
#   scripts/install_agentctl.sh --remove               remove the symlink (keeps versions and the store)
#
# Layout:
#   ~/.local/libexec/agentctl/<version>-<commit>/agentctl   one directory per installed build
#   ~/.local/bin/agentctl -> that file                     swapped atomically with rename(2)
#   ~/.local/state/agent-sessions/                         the store, created by agentctl itself
#
# Hooks call ~/.local/bin/agentctl, never a binary inside /Applications/DailyWorkspace.app, so
# reinstalling the app can't leave a running agent's hook pointing at a missing file. The two most
# recent versions are kept for rollback. Never edits any agent's configuration.
set -euo pipefail
cd "$(dirname "$0")/.."
ACTION=install SCAN=1
for arg in "$@"; do
  case "$arg" in
    --no-scan) SCAN=0 ;;
    --rollback) ACTION=rollback ;;
    --remove) ACTION=remove ;;
    *) echo "usage: $0 [--no-scan | --rollback | --remove]" >&2; exit 2 ;;
  esac
done
LIBEXEC="$HOME/.local/libexec/agentctl"
BIN_DIR="$HOME/.local/bin"
LINK="$BIN_DIR/agentctl"

# Never follow a replaced directory to an unexpected location.
for dir in "$HOME/.local" "$HOME/.local/libexec" "$LIBEXEC" "$BIN_DIR"; do
  if [[ -L "$dir" ]]; then echo "Refusing symlinked $dir" >&2; exit 1; fi
done
if [[ -e "$LINK" && ! -L "$LINK" ]]; then echo "Refusing to replace non-symlink $LINK" >&2; exit 1; fi
if [[ -L "$LINK" && "$(readlink "$LINK")" != "$LIBEXEC/"* ]]; then
  echo "Refusing to replace unrelated symlink $LINK -> $(readlink "$LINK")" >&2
  exit 1
fi

swap_link() {
  local target="$1" temporary="$BIN_DIR/.agentctl.$$"
  mkdir -p "$BIN_DIR"
  ln -s "$target" "$temporary"
  mv -f "$temporary" "$LINK"
  echo "$LINK -> $target"
}

if [[ "$ACTION" == remove ]]; then
  [[ -L "$LINK" ]] && rm "$LINK" && echo "Removed $LINK (versions and store kept)"
  exit 0
fi

if [[ "$ACTION" == rollback ]]; then
  current="$(readlink "$LINK" 2>/dev/null || true)"
  previous="$(ls -1dt "$LIBEXEC"/*/agentctl 2>/dev/null | grep -vxF "$current" | head -1 || true)"
  if [[ -z "$previous" ]]; then echo "No previous version to roll back to" >&2; exit 1; fi
  swap_link "$previous"
  exit 0
fi

swift build -c release --product agentctl
BUILT="$(swift build -c release --show-bin-path)/agentctl"
VERSION="$("$BUILT" version | awk '{print $2}')-$(git rev-parse --short HEAD)$(git diff --quiet HEAD || echo -dirty)"
# Always a new directory: the one the live symlink points at is never touched until the link has moved.
TARGET_DIR="$LIBEXEC/$VERSION-$(date +%Y%m%d%H%M%S)"
mkdir -p "$LIBEXEC"
chmod 700 "$LIBEXEC"
mkdir "$TARGET_DIR.partial"
install -m 0755 "$BUILT" "$TARGET_DIR.partial/agentctl"
mv "$TARGET_DIR.partial" "$TARGET_DIR"
"$TARGET_DIR/agentctl" version >/dev/null
swap_link "$TARGET_DIR/agentctl"

# Keep the two most recent versions (the one just installed and the previous one).
ls -1dt "$LIBEXEC"/*/ 2>/dev/null | tail -n +3 | while read -r old; do
  [[ "$LINK" -ef "$old/agentctl" ]] || rm -rf "$old"
done

if (( SCAN )); then
  echo "First scan (reads agent logs; may take a while the first time):"
  "$LINK" scan
fi
"$LINK" doctor
