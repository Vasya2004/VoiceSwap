#!/bin/bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MOLVY_LIBRARY_ONLY=1 source "$ROOT_DIR/install-molvy.sh"
APP_PATH="$(molvy_app_path)"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/molvy-local.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT
identity="${MOLVY_SIGN_IDENTITY:-}"
if [[ -z "$identity" && -d "$APP_PATH" ]]; then
    identity="$(codesign -dv --verbose=4 "$APP_PATH" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
fi
identity="${identity:--}"
if [[ "$identity" == '-' ]]; then
    printf 'Molvy: ad-hoc local build; macOS may require permissions again.\n'
fi
SIGN_IDENTITY="$identity" "$ROOT_DIR/scripts/build-app.sh" "$WORK_DIR/Molvy.app"
if [[ -d "$APP_PATH" ]] && codesign -dv --verbose=4 "$APP_PATH" 2>&1 | grep -q '^Authority='; then
    old="$(codesign -d -r- "$APP_PATH" 2>&1 | tail -1)"
    new="$(codesign -d -r- "$WORK_DIR/Molvy.app" 2>&1 | tail -1)"
    [[ "$old" == "$new" ]] || { molvy_fail 'Refusing to change the installed signing identity.'; exit 1; }
fi
export MOLVY_BACKUP_DIR="$ROOT_DIR/backups"
molvy_install_bundle "$WORK_DIR/Molvy.app" "$APP_PATH"
molvy_retire_legacy
