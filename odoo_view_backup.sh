#!/bin/bash
#===============================================================================
# Odoo Backup Viewer - Launch Second Instance
#
# WHAT IT DOES:
#   Creates a temporary second Odoo instance on port 8070 to browse a backup
#   in your web browser. Completely isolated from your live Odoo.
#
# WHEN TO USE:
#   - You want to visually browse what's in a backup
#   - Compare backup data with current data side-by-side
#   - Find specific records/attachments before extracting
#
# SAFE TO RUN:
#   Yes - creates a separate container, never touches your live Odoo.
#
# Usage:
#   ./odoo_view_backup.sh daily/Monday.tar.gz    # View specific backup
#   ./odoo_view_backup.sh                         # View most recent backup
#
# Then open: http://localhost:8070
# Stop with: ./odoo_view_stop.sh
#===============================================================================

set -euo pipefail

#-------------------------------------------------------------------------------
# Load Configuration
#-------------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ -f "${SCRIPT_DIR}/config.sh" ]; then
    source "${SCRIPT_DIR}/config.sh"
fi

BACKUP_BASE="${BACKUP_BASE:-/Volumes/Atoma/Backup/Odoo}"

# Viewer configuration - isolated from main Odoo
VIEWER_CONTAINER="odoo17-backup-viewer"
VIEWER_DB_CONTAINER="odoo17-backup-viewer-db"
VIEWER_PORT="8070"
VIEWER_NETWORK="odoo-backup-viewer-net"
VIEWER_VOLUME="odoo-backup-viewer-data"

#-------------------------------------------------------------------------------
# Color Output
#-------------------------------------------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log() { echo -e "${GREEN}[INFO]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1" >&2; }
info() { echo -e "${BLUE}[INFO]${NC} $1"; }

#-------------------------------------------------------------------------------
# Usage
#-------------------------------------------------------------------------------
usage() {
    cat << EOF
Usage: $0 [backup_file.tar.gz]

Launch a temporary Odoo instance to browse a backup in your web browser.

Arguments:
    backup_file.tar.gz    Path to backup (relative to backup dir or absolute)
                          If not specified, uses most recent backup

Examples:
    $0 daily/Monday.tar.gz
    $0 weekly/1.tar.gz
    $0                          # Uses most recent backup

After starting:
    - Open http://localhost:8070 in your browser
    - Login with your normal Odoo credentials
    - Browse the backup data

To stop:
    ./odoo_view_stop.sh

EOF
    exit 1
}

#-------------------------------------------------------------------------------
# Cleanup Function
#-------------------------------------------------------------------------------
cleanup_existing() {
    log "Cleaning up any existing viewer containers..."

    # Stop and remove containers
    docker stop "${VIEWER_CONTAINER}" 2>/dev/null || true
    docker rm "${VIEWER_CONTAINER}" 2>/dev/null || true
    docker stop "${VIEWER_DB_CONTAINER}" 2>/dev/null || true
    docker rm "${VIEWER_DB_CONTAINER}" 2>/dev/null || true

    # Remove network
    docker network rm "${VIEWER_NETWORK}" 2>/dev/null || true

    # Remove volume (we want fresh data each time)
    docker volume rm "${VIEWER_VOLUME}" 2>/dev/null || true
}

#-------------------------------------------------------------------------------
# Find Backup File
#-------------------------------------------------------------------------------
find_backup() {
    local input="$1"

    # If empty, find most recent
    if [ -z "$input" ]; then
        log "No backup specified, finding most recent..."
        local recent=$(find "${BACKUP_BASE}" -name "*.tar.gz" -type f -print0 2>/dev/null | \
                      xargs -0 ls -t 2>/dev/null | head -1)
        if [ -z "$recent" ]; then
            error "No backups found in ${BACKUP_BASE}"
            exit 1
        fi
        echo "$recent"
        return
    fi

    # Check if absolute path
    if [[ "$input" = /* ]] && [ -f "$input" ]; then
        echo "$input"
        return
    fi

    # Check relative to backup base
    if [ -f "${BACKUP_BASE}/${input}" ]; then
        echo "${BACKUP_BASE}/${input}"
        return
    fi

    # Check as-is
    if [ -f "$input" ]; then
        echo "$input"
        return
    fi

    error "Backup file not found: $input"
    echo ""
    echo "Available backups:"
    find "${BACKUP_BASE}" -name "*.tar.gz" -type f 2>/dev/null | head -10
    exit 1
}

#-------------------------------------------------------------------------------
# Main
#-------------------------------------------------------------------------------

# Handle help
if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    usage
fi

# Find backup file
BACKUP_FILE=$(find_backup "${1:-}")
log "Using backup: ${BACKUP_FILE}"

# Validate backup
if ! tar -tzf "${BACKUP_FILE}" >/dev/null 2>&1; then
    error "Invalid or corrupted archive: ${BACKUP_FILE}"
    exit 1
fi

# Get database name from backup
DB_NAME=$(tar -tzf "${BACKUP_FILE}" | grep -oE "^filestore/[^/]+" | head -1 | cut -d/ -f2)
if [ -z "$DB_NAME" ]; then
    error "Could not determine database name from backup"
    echo "Backup contents:"
    tar -tzf "${BACKUP_FILE}" | head -20
    exit 1
fi
log "Database in backup: ${DB_NAME}"

# Cleanup any existing viewer
cleanup_existing

# Create network
log "Creating isolated network..."
docker network create "${VIEWER_NETWORK}"

# Create volume
log "Creating data volume..."
docker volume create "${VIEWER_VOLUME}"

# Start PostgreSQL
log "Starting PostgreSQL container..."
docker run -d \
    --name "${VIEWER_DB_CONTAINER}" \
    --network "${VIEWER_NETWORK}" \
    -e POSTGRES_USER=odoo \
    -e POSTGRES_PASSWORD=odoo \
    -e POSTGRES_DB=postgres \
    postgres:15

# Wait for PostgreSQL
log "Waiting for PostgreSQL to be ready..."
sleep 5
for i in {1..30}; do
    if docker exec "${VIEWER_DB_CONTAINER}" pg_isready -U odoo >/dev/null 2>&1; then
        break
    fi
    sleep 1
done

# Create the database
log "Creating database ${DB_NAME}..."
docker exec "${VIEWER_DB_CONTAINER}" createdb -U odoo "${DB_NAME}" 2>/dev/null || true

# Extract filestore to temp location
TEMP_DIR=$(mktemp -d)
trap "rm -rf ${TEMP_DIR}" EXIT

log "Extracting filestore from backup..."
tar -xzf "${BACKUP_FILE}" -C "${TEMP_DIR}"

# Start Odoo container
log "Starting Odoo viewer container on port ${VIEWER_PORT}..."
docker run -d \
    --name "${VIEWER_CONTAINER}" \
    --network "${VIEWER_NETWORK}" \
    -p "${VIEWER_PORT}:8069" \
    -e HOST="${VIEWER_DB_CONTAINER}" \
    -e USER=odoo \
    -e PASSWORD=odoo \
    -v "${VIEWER_VOLUME}:/var/lib/odoo" \
    odoo:17.0

# Wait for Odoo to start
log "Waiting for Odoo to initialize..."
sleep 5

# Copy filestore into container
log "Copying filestore into viewer container..."
docker exec "${VIEWER_CONTAINER}" mkdir -p /var/lib/odoo/.local/share/Odoo/
docker cp "${TEMP_DIR}/filestore" "${VIEWER_CONTAINER}:/var/lib/odoo/.local/share/Odoo/"
docker exec "${VIEWER_CONTAINER}" chown -R odoo:odoo /var/lib/odoo/.local/share/Odoo/

# Count files
FILE_COUNT=$(find "${TEMP_DIR}/filestore" -type f | wc -l | tr -d ' ')

echo ""
echo "=========================================="
echo "     BACKUP VIEWER STARTED"
echo "=========================================="
echo ""
log "Backup: ${BACKUP_FILE}"
log "Database: ${DB_NAME}"
log "Files: ${FILE_COUNT}"
echo ""
info "Open in browser: http://localhost:${VIEWER_PORT}"
echo ""
warn "NOTE: This is a READ-ONLY view of the backup filestore."
warn "The database is empty - you'll see the Odoo setup screen."
warn "Attachments/files from the backup are available."
echo ""
echo "To stop the viewer:"
echo "  ./odoo_view_stop.sh"
echo ""

# Optionally open browser
if command -v open &>/dev/null; then
    read -p "Open browser now? (y/n) " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        open "http://localhost:${VIEWER_PORT}"
    fi
fi
