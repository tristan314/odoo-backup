#!/bin/bash
#===============================================================================
# Odoo Daily Backup Script
#
# WHAT IT DOES:
#   Creates a daily backup named by weekday (Monday, Tuesday, etc.)
#   7 rotating backups - each day overwrites the same weekday from last week.
#
# WHEN TO RUN:
#   Every day at 2 AM (via LaunchAgent)
#
# SAFE TO RUN:
#   Yes - only READS from Odoo, never modifies it.
#
# Usage: ./odoo_backup_daily.sh [BACKUP_BASE_DIR]
#        ./odoo_backup_daily.sh --help
#===============================================================================

set -euo pipefail

#-------------------------------------------------------------------------------
# Help
#-------------------------------------------------------------------------------
show_help() {
    cat << 'EOF'
Usage: odoo_backup_daily.sh [OPTIONS] [BACKUP_BASE_DIR]

Creates a daily backup named by weekday (Monday, Tuesday, etc.)

Arguments:
    BACKUP_BASE_DIR     Override backup location (default from config.sh)

Options:
    -h, --help          Show this help message

Output:
    daily/Monday.tar.gz (or Tuesday, Wednesday, etc.)
    daily/Monday.tar.gz.sha256

Features:
    - Uses rsync with verification for corruption-free live backups
    - Creates SHA256 checksums
    - Verifies archive integrity
    - Cleans up failed/partial backups

Examples:
    ./odoo_backup_daily.sh                    # Run with default settings
    ./odoo_backup_daily.sh /custom/backup     # Override backup location

EOF
    exit 0
}

# Check for help flag
case "${1:-}" in
    -h|--help|help)
        show_help
        ;;
esac

#-------------------------------------------------------------------------------
# Load Configuration
#-------------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ -f "${SCRIPT_DIR}/config.sh" ]; then
    source "${SCRIPT_DIR}/config.sh"
fi

# Allow override via command line argument
BACKUP_BASE="${1:-${BACKUP_BASE:-/Volumes/Atoma/Backup/Odoo}}"
CONTAINER="${CONTAINER:-odoo17}"
FILESTORE_PATH="${FILESTORE_PATH:-/var/lib/odoo/filestore}"

LOG_FILE="${BACKUP_BASE}/backup.log"

# Today's weekday name (force English locale)
DAY_NAME=$(LC_TIME=en_US.UTF-8 date +%A)

#-------------------------------------------------------------------------------
# Logging Functions
#-------------------------------------------------------------------------------
log() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] [DAILY] $1"
    echo "$msg" | tee -a "${LOG_FILE}"
}

log_error() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] [DAILY] ERROR: $1"
    echo "$msg" | tee -a "${LOG_FILE}" >&2
}

log_success() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] [DAILY] SUCCESS: $1"
    echo "$msg" | tee -a "${LOG_FILE}"
}

#-------------------------------------------------------------------------------
# Source common backup functions
#-------------------------------------------------------------------------------
source "${SCRIPT_DIR}/odoo_backup_common.sh"

#-------------------------------------------------------------------------------
# Main Execution
#-------------------------------------------------------------------------------
main() {
    log "=============================================="
    log "Odoo DAILY Backup Started"
    log "Container: ${CONTAINER}"
    log "Backup name: ${DAY_NAME}"
    log "=============================================="

    # Run preflight checks
    preflight_checks

    # Create backup directory
    mkdir -p "${BACKUP_BASE}/daily"

    # Perform daily backup
    if perform_backup "${BACKUP_BASE}/daily" "${DAY_NAME}"; then
        log_success "Daily backup (${DAY_NAME}) completed"
        exit 0
    else
        log_error "Daily backup failed!"
        exit 1
    fi
}

# Run main function
main
