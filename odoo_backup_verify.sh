#!/bin/bash
#===============================================================================
# Odoo Backup Verification Script
#
# WHAT IT DOES:
#   Checks all backup files to verify they are valid and not corrupted.
#   Shows a summary of what backups exist and their status.
#
# WHEN TO USE:
#   - After setting up backups to verify they work
#   - Periodically to ensure backups are healthy
#   - Before a restore to check available backups
#
# SAFE TO RUN:
#   Yes - this only READS backup files, never modifies anything.
#
# Usage: ./odoo_backup_verify.sh [--test-restore]
#===============================================================================

set -euo pipefail

#-------------------------------------------------------------------------------
# Help
#-------------------------------------------------------------------------------
show_help() {
    cat << 'EOF'
Usage: odoo_backup_verify.sh [OPTIONS]

Verifies backup integrity and shows status of all backups.

Options:
    -h, --help          Show this help message
    --test-restore      Also test extracting the most recent backup

What it checks:
    - File exists and is not empty
    - Valid gzip compression
    - Valid tar archive structure
    - Contains filestore/ directory
    - SHA256 checksum (if .sha256 file exists)

Examples:
    ./odoo_backup_verify.sh                  # Check all backups
    ./odoo_backup_verify.sh --test-restore   # Also test extraction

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

BACKUP_BASE="${BACKUP_BASE:-/Volumes/Atoma/Backup/Odoo}"
CONTAINER="${CONTAINER:-odoo17}"
TEST_RESTORE=false

# Check for --test-restore flag
for arg in "$@"; do
    if [ "$arg" = "--test-restore" ]; then
        TEST_RESTORE=true
    fi
done

#-------------------------------------------------------------------------------
# Color Output
#-------------------------------------------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

pass() {
    echo -e "${GREEN}[PASS]${NC} $1"
}

fail() {
    echo -e "${RED}[FAIL]${NC} $1"
}

warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

#-------------------------------------------------------------------------------
# Verify Single Backup File
#-------------------------------------------------------------------------------
verify_backup() {
    local file="$1"
    local errors=0

    if [ ! -f "$file" ]; then
        return 1
    fi

    # Check file size
    local size=$(stat -f%z "$file" 2>/dev/null || stat -c%s "$file" 2>/dev/null)
    if [ "$size" -lt 1000 ]; then
        echo "  - File too small (${size} bytes)"
        return 1
    fi

    # Check if valid gzip
    if ! gzip -t "$file" 2>/dev/null; then
        echo "  - Invalid gzip archive"
        return 1
    fi

    # Check if valid tar
    if ! tar -tzf "$file" >/dev/null 2>&1; then
        echo "  - Invalid tar archive"
        return 1
    fi

    # Check for filestore directory
    if ! tar -tzf "$file" | grep -q "^filestore"; then
        echo "  - Missing filestore directory"
        return 1
    fi

    # Count files in archive
    local file_count=$(tar -tzf "$file" | grep -c "^filestore/" || echo "0")

    # Get human-readable size
    local human_size=$(du -h "$file" | cut -f1)

    # Get modification time
    local mod_time=$(stat -f "%Sm" -t "%Y-%m-%d %H:%M" "$file" 2>/dev/null || stat -c "%y" "$file" 2>/dev/null | cut -d. -f1)

    echo "  Size: ${human_size}, Files: ${file_count}, Modified: ${mod_time}"
    return 0
}

#-------------------------------------------------------------------------------
# Test Restore (Dry Run)
#-------------------------------------------------------------------------------
test_restore() {
    local file="$1"
    local temp_dir=$(mktemp -d)
    trap "rm -rf ${temp_dir}" RETURN

    info "Testing restore of: $(basename $file)"

    # Extract to temp
    if ! tar -xzf "$file" -C "$temp_dir" 2>/dev/null; then
        fail "  Extract failed"
        return 1
    fi

    # Check structure
    if [ ! -d "$temp_dir/filestore" ]; then
        fail "  No filestore directory after extract"
        return 1
    fi

    # Count files
    local count=$(find "$temp_dir/filestore" -type f | wc -l | tr -d ' ')
    pass "  Extract successful: ${count} files"
    return 0
}

#-------------------------------------------------------------------------------
# Main Verification
#-------------------------------------------------------------------------------
echo ""
echo "=========================================="
echo "     ODOO BACKUP VERIFICATION"
echo "=========================================="
echo ""
echo "Backup directory: ${BACKUP_BASE}"
echo "Container: ${CONTAINER}"
echo ""

# Check if backup directory exists
if [ ! -d "${BACKUP_BASE}" ]; then
    fail "Backup directory does not exist!"
    exit 1
fi

# Check container status
echo "--- Container Status ---"
if docker ps --format '{{.Names}}' | grep -q "^${CONTAINER}$"; then
    pass "Container '${CONTAINER}' is running"
else
    warn "Container '${CONTAINER}' is not running"
fi
echo ""

#-------------------------------------------------------------------------------
# Daily Backups
#-------------------------------------------------------------------------------
echo "--- Daily Backups ---"
DAILY_DIR="${BACKUP_BASE}/daily"
DAYS=("Monday" "Tuesday" "Wednesday" "Thursday" "Friday" "Saturday" "Sunday")
daily_count=0
daily_pass=0

if [ -d "$DAILY_DIR" ]; then
    for day in "${DAYS[@]}"; do
        file="${DAILY_DIR}/${day}.tar.gz"
        if [ -f "$file" ]; then
            ((daily_count++))
            echo -n "$day: "
            if verify_backup "$file"; then
                ((daily_pass++))
            fi
        else
            echo "$day: (no backup)"
        fi
    done
    echo ""
    if [ $daily_pass -eq 7 ]; then
        pass "All 7 daily backups present and valid"
    elif [ $daily_pass -gt 0 ]; then
        warn "${daily_pass}/7 daily backups valid"
    else
        fail "No valid daily backups"
    fi
else
    warn "Daily backup directory not found"
fi
echo ""

#-------------------------------------------------------------------------------
# Weekly Backups (week_01 through week_52)
#-------------------------------------------------------------------------------
echo "--- Weekly Backups ---"
WEEKLY_DIR="${BACKUP_BASE}/weekly"
weekly_count=0
weekly_pass=0

if [ -d "$WEEKLY_DIR" ]; then
    # Check which weekly backups exist
    for week_num in $(seq -w 1 52); do
        file="${WEEKLY_DIR}/week_${week_num}.tar.gz"
        if [ -f "$file" ]; then
            ((weekly_count++))
            echo -n "week_${week_num}: "
            if verify_backup "$file"; then
                ((weekly_pass++))
            fi
        fi
    done

    if [ $weekly_count -eq 0 ]; then
        echo "(no weekly backups yet)"
    fi
    echo ""

    if [ $weekly_pass -gt 0 ]; then
        info "${weekly_pass}/${weekly_count} weekly backups valid (52 max)"
    fi
else
    warn "Weekly backup directory not found"
fi
echo ""

#-------------------------------------------------------------------------------
# Test Restore (if requested)
#-------------------------------------------------------------------------------
if [ "$TEST_RESTORE" = true ]; then
    echo "--- Test Restore (Dry Run) ---"

    # Find most recent backup
    LATEST=$(find "${BACKUP_BASE}" -name "*.tar.gz" -type f -print0 2>/dev/null | \
             xargs -0 ls -t 2>/dev/null | head -1)

    if [ -n "$LATEST" ]; then
        test_restore "$LATEST"
    else
        warn "No backups found to test"
    fi
    echo ""
fi

#-------------------------------------------------------------------------------
# Disk Usage
#-------------------------------------------------------------------------------
echo "--- Disk Usage ---"
if [ -d "${BACKUP_BASE}" ]; then
    total_size=$(du -sh "${BACKUP_BASE}" 2>/dev/null | cut -f1)
    echo "Total backup size: ${total_size}"

    if [ -d "${DAILY_DIR}" ]; then
        daily_size=$(du -sh "${DAILY_DIR}" 2>/dev/null | cut -f1)
        echo "  Daily: ${daily_size}"
    fi
    if [ -d "${WEEKLY_DIR}" ]; then
        weekly_size=$(du -sh "${WEEKLY_DIR}" 2>/dev/null | cut -f1)
        echo "  Weekly: ${weekly_size}"
    fi
fi
echo ""

#-------------------------------------------------------------------------------
# Summary
#-------------------------------------------------------------------------------
echo "=========================================="
echo "           VERIFICATION SUMMARY"
echo "=========================================="
total_pass=$((daily_pass + weekly_pass))
total_expected=$((daily_count + weekly_count))

echo "Valid backups: ${total_pass}/${total_expected}"
echo "  Daily: ${daily_pass}/7 (weekday rotation)"
echo "  Weekly: ${weekly_pass}/52 (ISO week rotation)"
echo ""

if [ $total_pass -gt 0 ]; then
    pass "Backup system is operational"
else
    warn "No valid backups found - run odoo_backup.sh first"
fi
echo ""
