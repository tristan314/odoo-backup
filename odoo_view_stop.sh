#!/bin/bash
#===============================================================================
# Stop Odoo Backup Viewer
#
# WHAT IT DOES:
#   Stops and removes the temporary backup viewer containers.
#   Cleans up the network and volume.
#
# SAFE TO RUN:
#   Yes - only removes viewer containers, never touches your live Odoo.
#
# Usage: ./odoo_view_stop.sh
#===============================================================================

set -euo pipefail

#-------------------------------------------------------------------------------
# Help
#-------------------------------------------------------------------------------
show_help() {
    cat << 'EOF'
Usage: odoo_view_stop.sh [OPTIONS]

Stops and removes the temporary backup viewer containers.

Options:
    -h, --help          Show this help message

What it removes:
    - odoo17-backup-viewer container
    - odoo17-backup-viewer-db container
    - odoo-backup-viewer-net network
    - odoo-backup-viewer-data volume

This only affects the backup viewer, never your live Odoo.

EOF
    exit 0
}

# Check for help flag
case "${1:-}" in
    -h|--help|help)
        show_help
        ;;
esac

# Viewer configuration - must match odoo_view_backup.sh
VIEWER_CONTAINER="odoo17-backup-viewer"
VIEWER_DB_CONTAINER="odoo17-backup-viewer-db"
VIEWER_NETWORK="odoo-backup-viewer-net"
VIEWER_VOLUME="odoo-backup-viewer-data"

#-------------------------------------------------------------------------------
# Color Output
#-------------------------------------------------------------------------------
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log() { echo -e "${GREEN}[INFO]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }

#-------------------------------------------------------------------------------
# Main
#-------------------------------------------------------------------------------

echo ""
echo "Stopping Odoo backup viewer..."
echo ""

# Stop Odoo container
if docker ps -a --format '{{.Names}}' | grep -q "^${VIEWER_CONTAINER}$"; then
    log "Stopping Odoo viewer..."
    docker stop "${VIEWER_CONTAINER}" 2>/dev/null || true
    docker rm "${VIEWER_CONTAINER}" 2>/dev/null || true
else
    warn "Odoo viewer container not found"
fi

# Stop PostgreSQL container
if docker ps -a --format '{{.Names}}' | grep -q "^${VIEWER_DB_CONTAINER}$"; then
    log "Stopping PostgreSQL..."
    docker stop "${VIEWER_DB_CONTAINER}" 2>/dev/null || true
    docker rm "${VIEWER_DB_CONTAINER}" 2>/dev/null || true
else
    warn "PostgreSQL viewer container not found"
fi

# Remove network
if docker network ls --format '{{.Name}}' | grep -q "^${VIEWER_NETWORK}$"; then
    log "Removing network..."
    docker network rm "${VIEWER_NETWORK}" 2>/dev/null || true
fi

# Remove volume
if docker volume ls --format '{{.Name}}' | grep -q "^${VIEWER_VOLUME}$"; then
    log "Removing data volume..."
    docker volume rm "${VIEWER_VOLUME}" 2>/dev/null || true
fi

echo ""
log "Backup viewer stopped and cleaned up"
echo ""
