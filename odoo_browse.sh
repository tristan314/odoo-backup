#!/bin/bash
#===============================================================================
# Odoo Backup Browser & Selective Extract
#
# WHAT IT DOES:
#   Browse backup contents and extract specific files to a folder.
#   Useful for recovering individual files without doing a full restore.
#
# WHEN TO USE:
#   - You need to recover a specific attachment that was deleted
#   - You want to compare backup files with current files
#   - You need to extract specific files to manually add to Odoo
#
# SAFE TO RUN:
#   Yes - this only extracts to a folder, never touches the live Odoo.
#   You manually copy recovered files into Odoo if needed.
#
# Usage:
#   ./odoo_browse.sh <backup_file.tar.gz>           # List all files
#   ./odoo_browse.sh <backup_file.tar.gz> --search <pattern>  # Search
#   ./odoo_browse.sh <backup_file.tar.gz> --extract <path>    # Extract
#   ./odoo_browse.sh <backup_file.tar.gz> --extract-all       # Extract all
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
EXTRACT_DIR="${BACKUP_BASE}/extracted"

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
Usage: $0 <backup_file.tar.gz> [COMMAND] [OPTIONS]

Browse and extract files from Odoo backups without affecting the live system.

Commands:
    (none)              List all files in the backup
    --search <pattern>  Search for files matching pattern (grep regex)
    --extract <path>    Extract specific file/directory
    --extract-all       Extract entire backup to browse folder
    --recent [N]        Show N most recently modified files (default: 20)
    --databases         List database folders in filestore
    --help              Show this help

Options:
    --output <dir>      Output directory (default: ${EXTRACT_DIR})

Examples:
    # List all files in Monday's backup
    $0 daily/Monday.tar.gz

    # Search for PDF files
    $0 daily/Monday.tar.gz --search "\.pdf$"

    # Extract a specific file
    $0 daily/Monday.tar.gz --extract "filestore/mydb/ab/abc123"

    # Extract everything to browse
    $0 daily/Monday.tar.gz --extract-all

    # Show 50 most recent files
    $0 daily/Monday.tar.gz --recent 50

After extraction, files are in: ${EXTRACT_DIR}
You can then manually copy needed files into Odoo.

EOF
    exit 1
}

#-------------------------------------------------------------------------------
# List Databases in Filestore
#-------------------------------------------------------------------------------
list_databases() {
    local archive="$1"

    echo ""
    echo "Databases in backup:"
    echo "===================="
    tar -tzf "$archive" | grep -E "^filestore/[^/]+/$" | sed 's|filestore/||; s|/$||' | sort -u
    echo ""
}

#-------------------------------------------------------------------------------
# List All Files
#-------------------------------------------------------------------------------
list_files() {
    local archive="$1"
    local count=$(tar -tzf "$archive" | wc -l | tr -d ' ')

    echo ""
    echo "Files in backup: ${count} total"
    echo "================================"
    echo ""

    if [ "$count" -gt 100 ]; then
        echo "Showing first 100 files (use --search to filter):"
        echo ""
        tar -tzf "$archive" | head -100
        echo ""
        echo "... and $((count - 100)) more files"
    else
        tar -tzf "$archive"
    fi
    echo ""
}

#-------------------------------------------------------------------------------
# Search Files
#-------------------------------------------------------------------------------
search_files() {
    local archive="$1"
    local pattern="$2"

    echo ""
    echo "Searching for: ${pattern}"
    echo "=============================="
    echo ""

    local results=$(tar -tzf "$archive" | grep -iE "$pattern" || true)
    local count=$(echo "$results" | grep -c . || echo "0")

    if [ "$count" -eq 0 ]; then
        warn "No files found matching: ${pattern}"
    else
        echo "$results"
        echo ""
        log "Found ${count} matching files"
    fi
    echo ""
}

#-------------------------------------------------------------------------------
# Show Recent Files
#-------------------------------------------------------------------------------
show_recent() {
    local archive="$1"
    local limit="${2:-20}"

    echo ""
    echo "Most recent ${limit} files (by name, not actual date):"
    echo "======================================================="
    echo ""

    # Note: tar doesn't store modification times in listing easily
    # This lists files sorted by path which often correlates with recency
    tar -tzf "$archive" | grep -v "/$" | tail -"$limit"
    echo ""
}

#-------------------------------------------------------------------------------
# Extract Specific Path
#-------------------------------------------------------------------------------
extract_path() {
    local archive="$1"
    local path="$2"
    local output="$3"

    mkdir -p "$output"

    log "Extracting: ${path}"
    log "To: ${output}"
    echo ""

    # Check if path exists in archive
    if ! tar -tzf "$archive" | grep -q "^${path}"; then
        # Try with wildcard
        if ! tar -tzf "$archive" | grep -q "${path}"; then
            error "Path not found in archive: ${path}"
            echo ""
            echo "Try searching first:"
            echo "  $0 $archive --search \"$(basename $path)\""
            exit 1
        fi
    fi

    # Extract
    tar -xzf "$archive" -C "$output" "$path" 2>/dev/null || \
    tar -xzf "$archive" -C "$output" --wildcards "*${path}*" 2>/dev/null || \
    { error "Failed to extract: ${path}"; exit 1; }

    # Count extracted
    local count=$(find "$output" -type f | wc -l | tr -d ' ')

    log "Extracted ${count} files to: ${output}"
    echo ""
    echo "Files extracted:"
    find "$output" -type f | head -20
    if [ "$count" -gt 20 ]; then
        echo "... and $((count - 20)) more"
    fi
    echo ""
}

#-------------------------------------------------------------------------------
# Extract All
#-------------------------------------------------------------------------------
extract_all() {
    local archive="$1"
    local output="$2"
    local timestamp=$(date '+%Y%m%d_%H%M%S')
    local extract_path="${output}/${timestamp}_$(basename $archive .tar.gz)"

    mkdir -p "$extract_path"

    log "Extracting entire backup..."
    log "To: ${extract_path}"
    echo ""

    tar -xzf "$archive" -C "$extract_path"

    local count=$(find "$extract_path" -type f | wc -l | tr -d ' ')
    local size=$(du -sh "$extract_path" | cut -f1)

    log "Extracted ${count} files (${size})"
    echo ""
    echo "Browse the files at:"
    echo "  ${extract_path}"
    echo ""
    echo "To copy a file into Odoo:"
    echo "  docker cp <file> odoo17:/var/lib/odoo/.local/share/Odoo/filestore/<db>/<path>"
    echo ""
}

#-------------------------------------------------------------------------------
# Main
#-------------------------------------------------------------------------------

# Need at least the archive argument
if [ $# -lt 1 ]; then
    usage
fi

ARCHIVE="$1"
shift

# Handle relative paths for archive
if [[ ! "$ARCHIVE" = /* ]]; then
    # Check if it's relative to backup base
    if [ -f "${BACKUP_BASE}/${ARCHIVE}" ]; then
        ARCHIVE="${BACKUP_BASE}/${ARCHIVE}"
    fi
fi

# Validate archive exists
if [ ! -f "$ARCHIVE" ]; then
    error "Backup file not found: ${ARCHIVE}"
    echo ""
    echo "Available backups:"
    find "$BACKUP_BASE" -name "*.tar.gz" -type f 2>/dev/null | head -20
    exit 1
fi

# Validate archive is valid
if ! tar -tzf "$ARCHIVE" >/dev/null 2>&1; then
    error "Invalid or corrupted archive: ${ARCHIVE}"
    exit 1
fi

# Parse command
COMMAND="${1:-list}"
shift || true

case "$COMMAND" in
    --search|-s)
        if [ -z "${1:-}" ]; then
            error "Search pattern required"
            echo "Usage: $0 <archive> --search <pattern>"
            exit 1
        fi
        search_files "$ARCHIVE" "$1"
        ;;
    --extract|-e)
        if [ -z "${1:-}" ]; then
            error "Path to extract required"
            echo "Usage: $0 <archive> --extract <path>"
            exit 1
        fi
        extract_path "$ARCHIVE" "$1" "$EXTRACT_DIR"
        ;;
    --extract-all|-a)
        extract_all "$ARCHIVE" "$EXTRACT_DIR"
        ;;
    --recent|-r)
        show_recent "$ARCHIVE" "${1:-20}"
        ;;
    --databases|--db)
        list_databases "$ARCHIVE"
        ;;
    --help|-h)
        usage
        ;;
    list|--list|-l)
        list_files "$ARCHIVE"
        ;;
    *)
        # If command looks like an option, show error
        if [[ "$COMMAND" == -* ]]; then
            error "Unknown option: $COMMAND"
            usage
        fi
        # Otherwise treat it as part of archive path and list
        list_files "$ARCHIVE"
        ;;
esac
