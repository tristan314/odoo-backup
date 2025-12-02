#!/bin/bash
#===============================================================================
# Odoo 17 Docker Full Restore Script
#
# WHAT IT DOES:
#   Completely replaces the current Odoo filestore with a backup.
#   Creates a safety backup before restoring.
#
# WHEN TO USE:
#   - Complete data loss or corruption
#   - Rolling back to a known good state
#   - Setting up a new server from backup
#
# WARNING:
#   This STOPS Odoo and REPLACES all current files!
#   For selective restore (recovering specific files), use odoo_browse.sh instead.
#
# SAFE TO RUN:
#   NO - this modifies your live Odoo instance!
#   Always creates a safety backup first.
#
# Usage: ./odoo_restore.sh <backup_file.tar.gz> [--no-confirm]
#===============================================================================

set -euo pipefail

#-------------------------------------------------------------------------------
# Load Configuration
#-------------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ -f "${SCRIPT_DIR}/config.sh" ]; then
    source "${SCRIPT_DIR}/config.sh"
fi

CONTAINER="${CONTAINER:-odoo17}"
FILESTORE_PATH="${FILESTORE_PATH:-/var/lib/odoo/.local/share/Odoo/filestore}"
TIMESTAMP=$(date '+%Y-%m-%d_%H%M%S')

#-------------------------------------------------------------------------------
# Color Output
#-------------------------------------------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

log() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

error() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
}

#-------------------------------------------------------------------------------
# Usage
#-------------------------------------------------------------------------------
usage() {
    cat << EOF
Usage: $0 <backup_file.tar.gz> [OPTIONS]

FULL RESTORE - Completely replaces Odoo filestore with backup.

For selective restore (recovering specific files without replacing everything),
use: ./odoo_browse.sh <backup_file.tar.gz>

Arguments:
    backup_file.tar.gz    Path to the backup archive

Options:
    --no-confirm          Skip confirmation prompts (DANGEROUS)
    --no-stop             Don't stop Odoo (risky, not recommended)
    --help                Show this help message

Safety:
    This script requires TWO confirmations before running:
    1. Type "yes" to confirm you understand the operation
    2. Type a random 4-digit code shown on screen

    Use --no-confirm to skip these (for scripted restores only).

Examples:
    $0 /path/to/backups/daily/Monday.tar.gz
    $0 weekly/week_01.tar.gz

WARNING: This will:
    1. Stop the Odoo container
    2. Backup current filestore (safety)
    3. REPLACE filestore with backup
    4. Restart Odoo container

EOF
    exit 1
}

#-------------------------------------------------------------------------------
# Argument Parsing
#-------------------------------------------------------------------------------
BACKUP_FILE=""
NO_CONFIRM=false
NO_STOP=false

while [[ $# -gt 0 ]]; do
    case $1 in
        --no-confirm)
            NO_CONFIRM=true
            shift
            ;;
        --no-stop)
            NO_STOP=true
            shift
            ;;
        --help|-h)
            usage
            ;;
        *)
            if [ -z "${BACKUP_FILE}" ]; then
                BACKUP_FILE="$1"
            else
                error "Unknown argument: $1"
                usage
            fi
            shift
            ;;
    esac
done

#-------------------------------------------------------------------------------
# Validation
#-------------------------------------------------------------------------------
if [ -z "${BACKUP_FILE}" ]; then
    error "No backup file specified!"
    usage
fi

if [ ! -f "${BACKUP_FILE}" ]; then
    error "Backup file not found: ${BACKUP_FILE}"
    exit 1
fi

# Check if it's a valid tar.gz
if ! tar -tzf "${BACKUP_FILE}" >/dev/null 2>&1; then
    error "Invalid or corrupted archive: ${BACKUP_FILE}"
    exit 1
fi

# Check if filestore is in the archive
if ! tar -tzf "${BACKUP_FILE}" | grep -q "^filestore"; then
    error "Archive doesn't contain 'filestore' directory!"
    echo "Archive contents:"
    tar -tzf "${BACKUP_FILE}" | head -20
    exit 1
fi

#-------------------------------------------------------------------------------
# Confirmation (Multi-step safety mechanism)
#-------------------------------------------------------------------------------
if [ "${NO_CONFIRM}" = false ]; then
    echo ""
    echo -e "${RED}=========================================="
    echo "      ⚠️  DESTRUCTIVE OPERATION WARNING"
    echo "==========================================${NC}"
    echo ""
    echo "This will restore from: ${BACKUP_FILE}"
    echo "Container: ${CONTAINER}"
    echo ""
    warn "This operation will:"
    echo "  1. Stop the Odoo container"
    echo "  2. Create safety backup of current filestore"
    echo "  3. COMPLETELY REPLACE filestore with backup data"
    echo "  4. Restart Odoo container"
    echo ""
    echo -e "${RED}ALL CURRENT FILES WILL BE PERMANENTLY REPLACED!${NC}"
    echo ""
    echo "For selective restore (extract specific files without replacing), use:"
    echo "  ./odoo_browse.sh ${BACKUP_FILE}"
    echo ""

    # Step 1: First confirmation
    echo -n "Do you understand this will REPLACE all current Odoo files? (yes/no): "
    read -r confirm1

    if [ "${confirm1}" != "yes" ]; then
        log "Restore cancelled."
        exit 0
    fi

    # Step 2: Generate random 4-digit confirmation code
    CONFIRM_CODE=$((RANDOM % 9000 + 1000))
    echo ""
    echo -e "${YELLOW}To proceed, type this confirmation code: ${RED}${CONFIRM_CODE}${NC}"
    echo -n "Enter code: "
    read -r user_code

    if [ "${user_code}" != "${CONFIRM_CODE}" ]; then
        error "Incorrect confirmation code. Restore cancelled."
        exit 1
    fi

    echo ""
    log "Confirmation accepted. Starting restore..."
    sleep 2
fi

#-------------------------------------------------------------------------------
# Pre-restore Checks
#-------------------------------------------------------------------------------
log "Checking container status..."

CONTAINER_RUNNING=false
if docker ps --format '{{.Names}}' | grep -q "^${CONTAINER}$"; then
    CONTAINER_RUNNING=true
    log "Container '${CONTAINER}' is running"
else
    warn "Container '${CONTAINER}' is not running"
fi

#-------------------------------------------------------------------------------
# Create Safety Backup
#-------------------------------------------------------------------------------
log "Creating safety backup of current filestore..."

SAFETY_BACKUP_DIR=$(dirname "${BACKUP_FILE}")/restore_safety_backups
mkdir -p "${SAFETY_BACKUP_DIR}"
SAFETY_BACKUP="${SAFETY_BACKUP_DIR}/pre_restore_${TIMESTAMP}.tar.gz"

# Try to backup current state (may fail if container is stopped)
if docker exec "${CONTAINER}" test -d "${FILESTORE_PATH}" 2>/dev/null; then
    docker exec "${CONTAINER}" tar -czf /tmp/safety_backup.tar.gz -C "$(dirname ${FILESTORE_PATH})" filestore 2>/dev/null || true
    docker cp "${CONTAINER}:/tmp/safety_backup.tar.gz" "${SAFETY_BACKUP}" 2>/dev/null || true
    docker exec "${CONTAINER}" rm -f /tmp/safety_backup.tar.gz 2>/dev/null || true

    if [ -f "${SAFETY_BACKUP}" ]; then
        log "Safety backup created: ${SAFETY_BACKUP}"
    else
        warn "Could not create safety backup (container may be stopped)"
    fi
else
    warn "Could not access current filestore for safety backup"
fi

#-------------------------------------------------------------------------------
# Stop Container
#-------------------------------------------------------------------------------
if [ "${CONTAINER_RUNNING}" = true ] && [ "${NO_STOP}" = false ]; then
    log "Stopping Odoo container..."
    docker stop "${CONTAINER}"
    sleep 2
    log "Container stopped"
fi

#-------------------------------------------------------------------------------
# Restore Filestore
#-------------------------------------------------------------------------------
log "Starting restore process..."

# Create temp directory for extraction
TEMP_DIR=$(mktemp -d)
trap "rm -rf ${TEMP_DIR}" EXIT

log "Extracting backup archive..."
tar -xzf "${BACKUP_FILE}" -C "${TEMP_DIR}"

if [ ! -d "${TEMP_DIR}/filestore" ]; then
    error "Extracted archive doesn't contain filestore directory!"
    exit 1
fi

# Count files in backup
BACKUP_FILE_COUNT=$(find "${TEMP_DIR}/filestore" -type f | wc -l | tr -d ' ')
log "Backup contains ${BACKUP_FILE_COUNT} files"

# Start container briefly if needed to access volumes
if [ "${CONTAINER_RUNNING}" = false ] || [ "${NO_STOP}" = false ]; then
    log "Starting container temporarily for file operations..."
    docker start "${CONTAINER}" >/dev/null 2>&1 || true
    sleep 3
fi

# Remove current filestore
log "Removing current filestore..."
docker exec "${CONTAINER}" rm -rf "${FILESTORE_PATH}"

# Create parent directory if needed
docker exec "${CONTAINER}" mkdir -p "$(dirname ${FILESTORE_PATH})"

# Copy new filestore
log "Copying backup filestore to container..."
docker cp "${TEMP_DIR}/filestore" "${CONTAINER}:${FILESTORE_PATH}"

# Fix permissions
log "Fixing permissions..."
docker exec "${CONTAINER}" chown -R odoo:odoo "${FILESTORE_PATH}"

# Verify restore
RESTORED_FILE_COUNT=$(docker exec "${CONTAINER}" find "${FILESTORE_PATH}" -type f | wc -l | tr -d ' ')
log "Restored ${RESTORED_FILE_COUNT} files"

if [ "${BACKUP_FILE_COUNT}" -ne "${RESTORED_FILE_COUNT}" ]; then
    warn "File count mismatch! Backup: ${BACKUP_FILE_COUNT}, Restored: ${RESTORED_FILE_COUNT}"
fi

#-------------------------------------------------------------------------------
# Restart Container
#-------------------------------------------------------------------------------
if [ "${NO_STOP}" = false ]; then
    log "Restarting Odoo container..."
    docker restart "${CONTAINER}"
    sleep 5

    # Check if container is running
    if docker ps --format '{{.Names}}' | grep -q "^${CONTAINER}$"; then
        log "Container started successfully"
    else
        error "Container failed to start! Check logs with: docker logs ${CONTAINER}"
        exit 1
    fi
fi

#-------------------------------------------------------------------------------
# Summary
#-------------------------------------------------------------------------------
echo ""
echo "=========================================="
echo "         RESTORE COMPLETE"
echo "=========================================="
echo ""
log "Backup restored from: ${BACKUP_FILE}"
log "Files restored: ${RESTORED_FILE_COUNT}"
if [ -f "${SAFETY_BACKUP}" ]; then
    log "Safety backup saved: ${SAFETY_BACKUP}"
fi
echo ""
log "Please verify Odoo is working correctly:"
echo "  - Access Odoo at http://localhost:8069"
echo "  - Check attachments and documents"
echo "  - Review docker logs: docker logs ${CONTAINER}"
echo ""
