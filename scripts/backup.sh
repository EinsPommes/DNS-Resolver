#!/bin/bash
# DNS Resolver Backup Script
# Creates backups of configurations, certificates, and data

set -euo pipefail

# Configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_DIR="/var/backups/dns-resolver"
DATE=$(date +%Y%m%d_%H%M%S)
BACKUP_FILE="dns-resolver-backup-${DATE}.tar.gz"
LOG_FILE="/var/log/dns-resolver-backup.log"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Logging function
log() {
    echo -e "${BLUE}[$(date '+%Y-%m-%d %H:%M:%S')]${NC} $1" | tee -a "$LOG_FILE"
}

error_exit() {
    echo -e "${RED}ERROR: $1${NC}" | tee -a "$LOG_FILE"
    exit 1
}

success() {
    echo -e "${GREEN}SUCCESS: $1${NC}" | tee -a "$LOG_FILE"
}

warning() {
    echo -e "${YELLOW}WARNING: $1${NC}" | tee -a "$LOG_FILE"
}

# Check if running as root
check_root() {
    if [ "$EUID" -ne 0 ]; then
        error_exit "This script must be run as root"
    fi
}

# Create backup directory
create_backup_dir() {
    log "Creating backup directory"
    mkdir -p "$BACKUP_DIR"
    success "Backup directory created: $BACKUP_DIR"
}

# Backup configurations
backup_configs() {
    log "Backing up configuration files"
    
    local temp_dir=$(mktemp -d)
    
    # Copy configuration files
    cp -r /etc/unbound "$temp_dir/"
    cp -r /etc/dnsdist "$temp_dir/"
    cp -r /etc/nginx/sites-available "$temp_dir/nginx-sites-available" 2>/dev/null || true
    cp -r /etc/nginx/sites-enabled "$temp_dir/nginx-sites-enabled" 2>/dev/null || true
    cp -r /etc/logrotate.d "$temp_dir/" 2>/dev/null || true
    
    # Copy systemd service files
    cp /etc/systemd/system/unbound.service "$temp_dir/" 2>/dev/null || true
    cp /etc/systemd/system/dnsdist.service "$temp_dir/" 2>/dev/null || true
    cp /etc/systemd/system/blocklist-update.service "$temp_dir/" 2>/dev/null || true
    cp /etc/systemd/system/blocklist-update.timer "$temp_dir/" 2>/dev/null || true
    cp /etc/systemd/system/prometheus-exporter.service "$temp_dir/" 2>/dev/null || true
    
    # Copy scripts
    cp -r /opt/dns-resolver "$temp_dir/"
    
    # Copy SSL certificates (if they exist)
    if [ -d "/etc/letsencrypt" ]; then
        cp -r /etc/letsencrypt "$temp_dir/"
    fi
    
    # Copy blocklist data
    if [ -d "/etc/unbound/blocklists" ]; then
        cp -r /etc/unbound/blocklists "$temp_dir/"
    fi
    
    # Copy cache data
    if [ -d "/var/cache/blocklists" ]; then
        cp -r /var/cache/blocklists "$temp_dir/"
    fi
    
    success "Configuration files backed up"
    echo "$temp_dir"
}

# Create compressed backup
create_backup_archive() {
    local temp_dir="$1"
    
    log "Creating compressed backup archive"
    
    cd "$temp_dir"
    tar -czf "$BACKUP_DIR/$BACKUP_FILE" .
    
    if [ $? -eq 0 ]; then
        success "Backup archive created: $BACKUP_DIR/$BACKUP_FILE"
    else
        error_exit "Failed to create backup archive"
    fi
    
    # Clean up temporary directory
    rm -rf "$temp_dir"
}

# Verify backup
verify_backup() {
    log "Verifying backup integrity"
    
    if tar -tzf "$BACKUP_DIR/$BACKUP_FILE" >/dev/null 2>&1; then
        success "Backup verification successful"
    else
        error_exit "Backup verification failed"
    fi
    
    # Show backup size
    local backup_size=$(du -h "$BACKUP_DIR/$BACKUP_FILE" | cut -f1)
    log "Backup size: $backup_size"
}

# Clean old backups
cleanup_old_backups() {
    log "Cleaning up old backups (keeping last 30 days)"
    
    find "$BACKUP_DIR" -name "dns-resolver-backup-*.tar.gz" -mtime +30 -delete 2>/dev/null || true
    
    success "Old backups cleaned up"
}

# List available backups
list_backups() {
    log "Available backups:"
    ls -la "$BACKUP_DIR"/dns-resolver-backup-*.tar.gz 2>/dev/null || echo "No backups found"
}

# Main backup function
main() {
    log "Starting DNS Resolver backup"
    
    check_root
    create_backup_dir
    
    local temp_dir=$(backup_configs)
    create_backup_archive "$temp_dir"
    verify_backup
    cleanup_old_backups
    list_backups
    
    success "DNS Resolver backup completed successfully!"
    
    echo ""
    echo "Backup location: $BACKUP_DIR/$BACKUP_FILE"
    echo "To restore: tar -xzf $BACKUP_DIR/$BACKUP_FILE -C /"
    echo ""
}

# Show usage if help requested
if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    echo "DNS Resolver Backup Script"
    echo "Usage: $0 [--help]"
    echo ""
    echo "This script creates a complete backup of the DNS resolver system including:"
    echo "- Configuration files"
    echo "- SSL certificates"
    echo "- Blocklists"
    echo "- Scripts and systemd services"
    echo ""
    echo "Backups are stored in: $BACKUP_DIR"
    echo "Old backups (older than 30 days) are automatically cleaned up."
    exit 0
fi

# Run main function
main "$@"
