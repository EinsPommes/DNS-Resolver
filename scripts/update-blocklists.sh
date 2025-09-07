#!/bin/bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_FILE="/var/log/blocklist-update.log"
LOCK_FILE="/var/run/blocklist-update.lock"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') - $1" | tee -a "$LOG_FILE"
}

error_exit() {
    log "ERROR: $1"
    rm -f "$LOCK_FILE"
    exit 1
}

cleanup() {
    rm -f "$LOCK_FILE"
}

trap cleanup EXIT INT TERM

if [ -f "$LOCK_FILE" ]; then
    log "Blocklist update already running, exiting"
    exit 0
fi

echo $$ > "$LOCK_FILE"
log "Starting blocklist update"

if [ "$EUID" -ne 0 ]; then
    error_exit "This script must be run as root"
fi

if [ ! -f "$SCRIPT_DIR/build-blocklists.py" ]; then
    error_exit "build-blocklists.py not found"
fi

if ! command -v python3 &> /dev/null; then
    error_exit "python3 is required but not installed"
fi

if ! python3 -c "import requests" 2>/dev/null; then
    log "Installing required Python packages"
    pip3 install requests || error_exit "Failed to install requests package"
fi

log "Running blocklist builder"
if python3 "$SCRIPT_DIR/build-blocklists.py"; then
    log "Blocklist update completed successfully"
else
    error_exit "Blocklist update failed"
fi

if systemctl is-active --quiet unbound; then
    log "Reloading Unbound configuration"
    if unbound-control reload; then
        log "Unbound reloaded successfully"
    else
        log "WARNING: Failed to reload Unbound, but blocklists were updated"
    fi
else
    log "Unbound is not running, skipping reload"
fi

# cleanup old cache files
find /var/cache/blocklists -type f -mtime +7 -delete 2>/dev/null || true

log "Blocklist update process completed"
rm -f "$LOCK_FILE"
