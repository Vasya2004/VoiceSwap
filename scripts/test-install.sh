#!/bin/bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MOLVY_LIBRARY_ONLY=1 source "$ROOT_DIR/install-molvy.sh"
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT
export MOLVY_BACKUP_DIR="$TEST_DIR/backups"
mkdir -p "$TEST_DIR/Molvy.app" "$TEST_DIR/staged/Molvy.app"
printf old > "$TEST_DIR/Molvy.app/version"
printf new > "$TEST_DIR/staged/Molvy.app/version"
# Transaction unit test: no real applications or services are launched/stopped.
molvy_verify_bundle() { [[ -f "$1/version" ]]; }
molvy_stop() { :; }
molvy_start_and_check() { [[ "$(cat "$1/version")" == old ]]; }
if molvy_install_bundle "$TEST_DIR/staged/Molvy.app" "$TEST_DIR/Molvy.app"; then
    echo 'Expected startup failure' >&2; exit 1
fi
[[ "$(cat "$TEST_DIR/Molvy.app/version")" == old ]]
molvy_start_and_check() { :; }
molvy_install_bundle "$TEST_DIR/staged/Molvy.app" "$TEST_DIR/Molvy.app"
[[ "$(cat "$TEST_DIR/Molvy.app/version")" == new ]]
molvy_verify_bundle() { return 1; }
if molvy_install_bundle "$TEST_DIR/staged/Molvy.app" "$TEST_DIR/Molvy.app"; then exit 1; fi
[[ "$(cat "$TEST_DIR/Molvy.app/version")" == new ]]
if molvy_validate_path /; then exit 1; fi
printf 'PASS installer: rollback, replacement, invalid bundle, unsafe path\n'
