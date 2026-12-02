#!/bin/bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MOLVY_LIBRARY_ONLY=1 source "$ROOT_DIR/install-molvy.sh"
purge=0
case "${1:-}" in
    '') ;;
    --purge-data) purge=1 ;;
    *) printf 'Usage: %s [--purge-data]\n' "$0"; exit 1 ;;
esac
app="$(molvy_app_path)"
molvy_validate_path "$app"
if [[ -e "$app" ]]; then molvy_verify_bundle "$app"; fi
molvy_stop "$app"
rm -f "$HOME/Library/LaunchAgents/app.molvy.mac.agent.plist"
rm -rf "$app"
if [[ "$purge" == 1 ]]; then
    support="$HOME/Library/Application Support/Molvy"
    # Keep backups even when purging user data. Shared FluidAudio models are not owned exclusively by this app.
    if [[ -d "$support" ]]; then
        find "$support" -mindepth 1 -maxdepth 1 ! -name Backups -exec rm -rf {} +
    fi
    defaults delete app.molvy.mac >/dev/null 2>&1 || true
    rm -rf "$HOME/Library/Caches/app.molvy.mac" "$HOME/Library/Saved Application State/app.molvy.mac.savedState"
    rm -f "$HOME/Library/Logs/Molvy.log" "$HOME/Library/Logs/Molvy-agent.launchd.log" "$HOME/Library/Logs/Molvy-update.log"
fi
printf 'Molvy removed. Source code, backups, shared models and Keychain items were preserved.\n'
