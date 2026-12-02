#!/bin/bash
set -euo pipefail

molvy_fail() { printf 'Molvy: %s\n' "$*" >&2; return 1; }
molvy_app_path() {
    if [[ -n "${MOLVY_APP_PATH:-}" ]]; then printf '%s\n' "$MOLVY_APP_PATH"
    elif [[ -d "$HOME/Applications/Molvy.app" ]]; then printf '%s\n' "$HOME/Applications/Molvy.app"
    elif [[ -d /Applications/Molvy.app ]]; then printf '%s\n' /Applications/Molvy.app
    else printf '%s\n' "$HOME/Applications/Molvy.app"; fi
}
molvy_validate_path() {
    [[ "$1" = /*/Molvy.app && ! -L "$1" && ! -L "$(dirname "$1")" ]] || molvy_fail 'Unsafe application path.'
}
molvy_verify_bundle() {
    local app="$1" version="${2:-}"
    [[ -x "$app/Contents/MacOS/Molvy" ]] || return 1
    [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")" == app.molvy.mac ]] || return 1
    if [[ -n "$version" ]]; then
        [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")" == "$version" ]] || return 1
    fi
    [[ -z "$(find "$app" -type l -print -quit)" ]] || return 1
    file "$app/Contents/MacOS/Molvy" | grep -q arm64 || return 1
    codesign --verify --deep --strict "$app" || return 1
    codesign -d --entitlements :- "$app" 2>/dev/null | grep -q 'com.apple.security.device.audio-input' || return 1
}
molvy_stop() {
    local escaped count
    launchctl bootout "gui/$(id -u)/app.molvy.mac.agent" >/dev/null 2>&1 || true
    escaped="$(printf '%s' "$1/Contents/MacOS/Molvy" | sed 's/[][\.^$*+?(){}|]/\\&/g')"
    pkill -f "^${escaped}( --agent)?$" >/dev/null 2>&1 || true
    for count in {1..40}; do
        if ! pgrep -f "^${escaped}( --agent)?$" >/dev/null 2>&1; then return 0; fi
        sleep 0.25
    done
    molvy_fail 'Application did not stop; its files were not replaced.'
}
molvy_start_and_check() {
    open "$1" || return 1
    if [[ "$(defaults read app.molvy.mac agent_enabled 2>/dev/null || true)" == 0 ]]; then return 0; fi
    local agent_plist="$HOME/Library/LaunchAgents/app.molvy.mac.agent.plist"
    if [[ -f "$agent_plist" ]]; then
        launchctl bootstrap "gui/$(id -u)" "$agent_plist" >/dev/null 2>&1 || true
        launchctl kickstart "gui/$(id -u)/app.molvy.mac.agent" >/dev/null 2>&1 || true
    fi
    local count status_file="$HOME/Library/Application Support/Molvy/AgentStatus.json" state_pid running_pid
    for count in {1..30}; do
        # The first launch may migrate a disabled service from VoiceSwap.
        if [[ "$(defaults read app.molvy.mac agent_enabled 2>/dev/null || true)" == 0 ]]; then return 0; fi
        running_pid="$(launchctl print "gui/$(id -u)/app.molvy.mac.agent" 2>/dev/null | sed -n 's/^[[:space:]]*pid = //p' | head -1)"
        if [[ -n "$running_pid" && -f "$status_file" ]]; then
            state_pid="$(plutil -extract pid raw -o - "$status_file" 2>/dev/null || true)"
            if [[ "$running_pid" == "$state_pid" ]] && kill -0 "$running_pid" 2>/dev/null; then return 0; fi
        fi
        sleep 1
    done
    molvy_fail 'The new background service did not start.'
}
# VoiceSwap was this app's previous name. After Molvy starts, stop the old
# copy and move it to the Trash (recoverable); its settings are migrated by
# Molvy itself on first launch.
molvy_retire_legacy() {
    local legacy escaped
    for legacy in "$HOME/Applications/VoiceSwap.app" /Applications/VoiceSwap.app; do
        [[ -d "$legacy" && ! -L "$legacy" ]] || continue
        [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$legacy/Contents/Info.plist" 2>/dev/null || true)" == com.vasya2004.voiceswap ]] || continue
        launchctl bootout "gui/$(id -u)/com.vasya2004.voiceswap.agent" >/dev/null 2>&1 || true
        escaped="$(printf '%s' "$legacy/Contents/MacOS/" | sed 's/[][\.^$*+?(){}|]/\\&/g')"
        pkill -f "^${escaped}" >/dev/null 2>&1 || true
        mkdir -p "$HOME/.Trash"
        if mv "$legacy" "$HOME/.Trash/VoiceSwap-$(date +%Y%m%d-%H%M%S).app"; then
            printf 'Molvy: moved the previous VoiceSwap app to the Trash.\n'
        fi
    done
}
molvy_install_bundle() {
    local staged="$1" app="$2" version="${3:-}" parent transaction previous backup_dir backup
    molvy_validate_path "$app" || return 1
    molvy_verify_bundle "$staged" "$version" || { molvy_fail 'Bundle verification failed.'; return 1; }
    parent="$(dirname "$app")"
    mkdir -p "$parent"
    transaction="$(mktemp -d "$parent/.molvy-install.XXXXXX")"
    previous="$transaction/previous.app"
    if ! ditto "$staged" "$transaction/Molvy.app" || ! molvy_verify_bundle "$transaction/Molvy.app" "$version"; then
        rm -rf "$transaction"; return 1
    fi
    if [[ -d "$app" ]]; then
        backup_dir="${MOLVY_BACKUP_DIR:-$HOME/Library/Application Support/Molvy/Backups}"
        mkdir -p "$backup_dir"
        backup="$backup_dir/Molvy-$(date +%Y%m%d-%H%M%S)-$$-$RANDOM.zip"
        if ! ditto -c -k --sequesterRsrc --keepParent "$app" "$backup"; then rm -rf "$transaction"; return 1; fi
        printf 'Backup: %s\n' "$backup"
        # The default backup folder keeps the five newest; a folder chosen with
        # MOLVY_BACKUP_DIR (development installs) is left alone.
        if [[ -z "${MOLVY_BACKUP_DIR:-}" ]]; then
            local backups=() old
            while IFS= read -r -d '' old; do backups+=("$old"); done \
                < <(find "$backup_dir" -maxdepth 1 -name 'Molvy-*.zip' -type f -print0)
            if (( ${#backups[@]} > 5 )); then
                ls -t "${backups[@]}" | tail -n +6 | while IFS= read -r old; do rm -f "$old"; done
            fi
        fi
    fi
    molvy_stop "$app" || { rm -rf "$transaction"; return 1; }
    if [[ -e "$app" ]] && ! mv "$app" "$previous"; then rm -rf "$transaction"; return 1; fi
    if mv "$transaction/Molvy.app" "$app" && molvy_start_and_check "$app"; then
        rm -rf "$transaction"
        printf 'Molvy: installed and started %s\n' "$app"
        return 0
    fi
    molvy_stop "$app" || { molvy_fail "Rollback pending; previous bundle retained at $previous"; return 1; }
    rm -rf "$app"
    if [[ -d "$previous" ]]; then
        mv "$previous" "$app"
        molvy_start_and_check "$app" || true
    fi
    rm -rf "$transaction"
    molvy_fail 'Installation failed; previous application restored when available.'
}

if [[ "${MOLVY_LIBRARY_ONLY:-0}" == 1 ]]; then return 0; fi

# Everything runs from one function called on the last line, so a download cut off
# midway (curl | bash) defines nothing and executes nothing.
molvy_main() {
    local REPOSITORY VERSION APP_PATH ARCHIVE_URL CHECKSUM_URL PROTOCOLS EXPECTED_SHA
    REPOSITORY="${MOLVY_REPOSITORY:-Vasya2004/Molvy}"
    VERSION="${MOLVY_VERSION:-0.3.6}"
    APP_PATH="$(molvy_app_path)"
    [[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || { molvy_fail 'Apple Silicon macOS required.'; exit 1; }
    [[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ]] || exit 1
    ARCHIVE_URL="${MOLVY_ARCHIVE_URL:-https://github.com/$REPOSITORY/releases/download/v$VERSION/Molvy.zip}"
    CHECKSUM_URL="${MOLVY_CHECKSUM_URL:-$ARCHIVE_URL.sha256}"
    # Downloads go over HTTPS only; file:// is allowed for the CI installer test that sets the URLs.
    PROTOCOLS="=https"
    [[ -n "${MOLVY_ARCHIVE_URL:-}" ]] && PROTOCOLS="=https,file"
    WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/molvy-install.XXXXXX")"
    trap 'rm -rf "${WORK_DIR:-}"' EXIT
    curl --proto "$PROTOCOLS" --proto-redir "$PROTOCOLS" --fail --location --show-error --max-filesize 67108864 --retry 3 "$ARCHIVE_URL" -o "$WORK_DIR/Molvy.zip"
    EXPECTED_SHA="$(curl --proto "$PROTOCOLS" --proto-redir "$PROTOCOLS" --fail --location --show-error --max-filesize 4096 "$CHECKSUM_URL" | awk 'NR == 1 {print $1}')"
    [[ "$EXPECTED_SHA" =~ ^[0-9a-f]{64}$ ]] || exit 1
    [[ "$(shasum -a 256 "$WORK_DIR/Molvy.zip" | awk '{print $1}')" == "$EXPECTED_SHA" ]] || { molvy_fail 'Checksum mismatch.'; exit 1; }
    ditto -x -k "$WORK_DIR/Molvy.zip" "$WORK_DIR/unpacked"
    molvy_install_bundle "$WORK_DIR/unpacked/Molvy.app" "$APP_PATH" "$VERSION"
    molvy_retire_legacy
}

molvy_main "$@"
