#!/bin/bash
# EDP Mail Translator installer: builds the app on your Mac and installs it to ~/Applications.
# Usage:  curl -fsSL https://raw.githubusercontent.com/sizzlereal/edp-mail-translator/main/install.sh | bash
set -euo pipefail

REPO="sizzlereal/edp-mail-translator"      # GitHub owner/name
BRANCH="main"
NAME="EDP Mail Translator"
DEST="${INSTALL_DIR:-$HOME/Applications}"

say() { printf '\n==> %s\n' "$*"; }
die() { printf '\nError: %s\n' "$*" >&2; exit 1; }

[ "$(uname)" = "Darwin" ] || die "This app is for macOS."
MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
[ "$MAJOR" -ge 14 ] || die "macOS 14 or later is required (you have $(sw_vers -productVersion))."

# Apple's free command line tools provide the Swift compiler.
if ! xcode-select -p >/dev/null 2>&1 || ! command -v swiftc >/dev/null 2>&1; then
  say "Installing Apple's command line developer tools (a window will appear)..."
  xcode-select --install >/dev/null 2>&1 || true
  die "Finish the developer-tools installation, then run this command again."
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Use the local checkout if this script sits next to build.sh; otherwise download the source.
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
if [ -n "$SELF_DIR" ] && [ -f "$SELF_DIR/build.sh" ]; then
  SRC="$SELF_DIR"
else
  say "Downloading the source from github.com/$REPO..."
  curl -fsSL "https://github.com/$REPO/archive/refs/heads/$BRANCH.tar.gz" | tar -xz -C "$WORK"
  SRC="$(find "$WORK" -mindepth 1 -maxdepth 1 -type d | head -1)"
  [ -f "$SRC/build.sh" ] || die "Download looked wrong (no build.sh)."
fi

say "Building (about a minute)..."
( cd "$SRC" && bash ./build.sh )

say "Installing to $DEST..."
mkdir -p "$DEST"
pkill -x MailTranslator 2>/dev/null || true
sleep 1
rm -rf "$DEST/$NAME.app"
ditto "$SRC/build/$NAME.app" "$DEST/$NAME.app"

say "Done."
if [ -z "${INSTALL_DIR:-}" ]; then open "$DEST/$NAME.app"; fi
cat <<MSG

$NAME is installed in $DEST.
Next:
  1. Paste your DeepL API key in the window that opens (DeepL offers a free API plan: https://www.deepl.com/pro-api).
  2. When macOS asks if the app may control Mail, choose Allow.
  3. Open Apple Mail and click an email that isn't in English.
MSG
