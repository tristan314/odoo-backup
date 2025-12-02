#!/bin/bash
#===============================================================================
# Odoo Weekly Backup Script
#
# WHAT IT DOES:
#   Creates a weekly backup named by ISO week number (week_01 through week_52)
#   52 rotating backups - each week overwrites the same week from last year.
#
# WHEN TO RUN:
#   Once per week (e.g., Sunday at 3 AM via LaunchAgent)
#
# SAFE TO RUN:
#   Yes - only READS from Odoo, never modifies it.
#
# Usage: ./odoo_backup_weekly.sh [BACKUP_BASE_DIR]
#        ./odoo_backup_weekly.sh --help
#===============================================================================

set -euo pipefail

#-------------------------------------------------------------------------------
# Help
#-------------------------------------------------------------------------------
show_help() {
    cat << 'EOF'
Usage: odoo_backup_weekly.sh [OPTIONS] [BACKUP_BASE_DIR]

Creates a weekly backup named by ISO week number (week_01 through week_52)

Arguments:
    BACKUP_BASE_DIR     Override backup location (default from config.sh)

Options:
    -h, --help          Show this help message

Output:
    weekly/week_01.tar.gz (through week_52)
    weekly/week_01.tar.gz.sha256

Features:
    - Uses rsync with verification for corruption-free live backups
    - Creates SHA256 checksums
    - Verifies archive integrity
    - Cleans up failed/partial backups

Examples:
    ./odoo_backup_weekly.sh                    # Run with default settings
    ./odoo_backup_weekly.sh /custom/backup     # Override backup location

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

# Current ISO week number (01-52)
ISO_WEEK=$(date +%V)
WEEK_NAME="week_${ISO_WEEK}"

#-------------------------------------------------------------------------------
# Logging Functions
#-------------------------------------------------------------------------------
log() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] [WEEKLY] $1"
    echo "$msg" | tee -a "${LOG_FILE}"
}

log_error() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] [WEEKLY] ERROR: $1"
    echo "$msg" | tee -a "${LOG_FILE}" >&2
}

log_success() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] [WEEKLY] SUCCESS: $1"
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
    log "Odoo WEEKLY Backup Started"
    log "Container: ${CONTAINER}"
    log "Backup name: ${WEEK_NAME}"
    log "=============================================="

    # Run preflight checks
    preflight_checks

    # Create backup directory
    mkdir -p "${BACKUP_BASE}/weekly"

    # Perform weekly backup
    if perform_backup "${BACKUP_BASE}/weekly" "${WEEK_NAME}"; then
        log_success "Weekly backup (${WEEK_NAME}) completed"
        exit 0
    else
        log_error "Weekly backup failed!"
        exit 1
    fi
}

# Run main function
main
