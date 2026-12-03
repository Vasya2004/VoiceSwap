#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

bash -n install.sh install-molvy.sh scripts/notarize.sh scripts/update-signing-key.sh scripts/build-app.sh scripts/check.sh scripts/package-model.sh scripts/install-local.sh scripts/prepare-release.sh scripts/test-install.sh uninstall.sh
plutil -lint swift/Info.plist entitlements.plist
python3 -m py_compile scripts/test-download.py && rm -rf scripts/__pycache__

app_version="$(plutil -extract CFBundleShortVersionString raw -o - swift/Info.plist)"
installer_version="$(sed -n 's/^ *VERSION="${MOLVY_VERSION:-\([^}]*\)}"$/\1/p' install-molvy.sh)"
[[ -n "$installer_version" && "$app_version" == "$installer_version" ]] || {
    printf 'Version mismatch: Info.plist=%s install-molvy.sh=%s\n' "$app_version" "$installer_version" >&2
    exit 1
}

grep -q 'com.apple.security.device.audio-input' entitlements.plist
grep -q 'com.apple.security.device.microphone' entitlements.plist

grep -q 'raw.githubusercontent.com/Vasya2004/Molvy/main/install-molvy.sh' README.md
grep -q 'app.molvy.mac' swift/Info.plist
grep -q 'Molvy.icns' scripts/build-app.sh
grep -q 'Restarting the build natively for Apple Silicon' scripts/build-app.sh
grep -q 'validate_output_app_path "$OUTPUT_APP"' scripts/build-app.sh
grep -q 'EXPECTED_CONTENT_SHA256=' scripts/package-model.sh

# Settings apply immediately: every draft change must schedule an autosave.
grep -Fq 'didSet { if settingsDraft != nil, settingsDraft != oldValue { scheduleAutosave() } }' swift/Sources/Molvy/ControlPanel.swift || {
    printf 'Control panel settings must autosave when the draft changes.\n' >&2
    exit 1
}

# Behaviour (pgrep -a for the agent lookup and the rest) is covered by
# `Molvy --self-test all` and MolvyCoreChecks, not by searching the source.

if grep -rn 'shlgd/SuperDictate/main/install.sh' swift/Sources --include='*.swift' | grep -v LegacySelfTests; then
    printf 'User-facing update instructions must use the Molvy installer.\n' >&2
    exit 1
fi

git diff --check
printf 'Molvy checks passed (v%s).\n' "$app_version"
