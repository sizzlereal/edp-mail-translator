#!/bin/bash
# Uploads the project page (site/) to your web server with rsync.
# Dry run by default; add --go to really upload.
#   SSH_TARGET=user@host  REMOTE_DIR=/path/to/public_html/apps/mailtranslator  ./deploy.sh [--go]
# (Cyberduck instead? Upload the CONTENTS of site/ — index.html, fonts/, img/ — to that same folder.
#  Do not upload legal-additions.md or training-site-changes.md; they are your notes.)
set -euo pipefail
cd "$(dirname "$0")"
: "${SSH_TARGET:?Set SSH_TARGET, e.g. user@host}"
: "${REMOTE_DIR:?Set REMOTE_DIR, e.g. /home/user/public_html/apps/mailtranslator}"
OPTS=(-avz --delete --exclude '*.md' --exclude '.DS_Store')
if [ "${1:-}" != "--go" ]; then OPTS+=(-n); echo "DRY RUN (nothing uploaded). Add --go to upload."; fi
rsync "${OPTS[@]}" site/ "$SSH_TARGET:$REMOTE_DIR/"
