#!/bin/bash
# Legacy entry point kept for old links. Molvy has one installer:
# install-molvy.sh (bundle id app.molvy.mac, ~/Applications/Molvy.app).
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)"
if [[ -n "$ROOT_DIR" && -f "$ROOT_DIR/install-molvy.sh" ]]; then
    exec bash "$ROOT_DIR/install-molvy.sh" "$@"
fi
curl -fsSL https://raw.githubusercontent.com/Vasya2004/Molvy/main/install-molvy.sh | bash
