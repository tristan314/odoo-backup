#!/bin/bash
#===============================================================================
# Odoo Backup Common Functions
#
# This file contains shared functions used by both:
#   - odoo_backup_daily.sh
#   - odoo_backup_weekly.sh
#
# Do not run this file directly. It is sourced by the backup scripts.
#===============================================================================

#-------------------------------------------------------------------------------
# Pre-flight Checks
#-------------------------------------------------------------------------------
preflight_checks() {
    log "Starting preflight checks..."

    # Check if container is running
    if ! "${DOCKER}" ps --format '{{.Names}}' | grep -q "^${CONTAINER}$"; then
        log_error "Container '${CONTAINER}' is not running!"
        exit 1
    fi

    # Verify filestore exists
    if ! "${DOCKER}" exec "${CONTAINER}" test -d "${FILESTORE_PATH}"; then
        log_error "Filestore path '${FILESTORE_PATH}' not found in container!"
        # Try to find it
        log "Attempting to locate filestore..."
        FOUND_PATH=$("${DOCKER}" exec "${CONTAINER}" find /var/lib/odoo -name "filestore" -type d 2>/dev/null | head -1)
        if [ -n "${FOUND_PATH}" ]; then
            log "Found filestore at: ${FOUND_PATH}"
            log_error "Please update FILESTORE_PATH in config.sh to: ${FOUND_PATH}"
        fi
        exit 1
    fi

    # Check if rsync is available in container
    if ! "${DOCKER}" exec "${CONTAINER}" which rsync >/dev/null 2>&1; then
        log "Installing rsync in container (requires root)..."
        "${DOCKER}" exec -u root "${CONTAINER}" apt-get update -qq
        "${DOCKER}" exec -u root "${CONTAINER}" apt-get install -y -qq rsync
    fi

    log "Preflight checks passed."
}

#-------------------------------------------------------------------------------
# Cleanup Failed Backup
#-------------------------------------------------------------------------------
cleanup_failed_backup() {
    local backup_file="$1"
    local checksum_file="${backup_file}.sha256"

    log "Cleaning up failed backup..."

    # Remove partial backup file
    if [ -f "${backup_file}" ]; then
        rm -f "${backup_file}"
        log "Removed partial backup: ${backup_file}"
    fi

    # Remove checksum file if exists
    if [ -f "${checksum_file}" ]; then
        rm -f "${checksum_file}"
    fi
}

#-------------------------------------------------------------------------------
# Verify Archive Integrity
#-------------------------------------------------------------------------------
verify_archive() {
    local archive="$1"

    # Check file exists and has content
    if [ ! -f "${archive}" ] || [ ! -s "${archive}" ]; then
        log_error "Archive is missing or empty: ${archive}"
        return 1
    fi

    # Verify tar.gz can be listed (tests both gzip and tar integrity)
    if ! tar -tzf "${archive}" >/dev/null 2>&1; then
        log_error "Archive failed integrity check: ${archive}"
        return 1
    fi

    # Verify it contains filestore
    if ! tar -tzf "${archive}" | grep -q "^filestore"; then
        log_error "Archive missing filestore directory: ${archive}"
        return 1
    fi

    return 0
}

#-------------------------------------------------------------------------------
# Create SHA256 Checksum
#-------------------------------------------------------------------------------
create_checksum() {
    local archive="$1"
    local checksum_file="${archive}.sha256"

    if command -v shasum &>/dev/null; then
        shasum -a 256 "${archive}" > "${checksum_file}"
    elif command -v sha256sum &>/dev/null; then
        sha256sum "${archive}" > "${checksum_file}"
    else
        log "Warning: No SHA256 tool available, skipping checksum"
        return 0
    fi

    log "Created checksum: ${checksum_file}"
    return 0
}

#-------------------------------------------------------------------------------
# Backup Function with Rsync and Verification
#-------------------------------------------------------------------------------
perform_backup() {
    local backup_dir="$1"
    local backup_name="$2"
    local backup_file="${backup_dir}/${backup_name}.tar.gz"
    local temp_archive="/tmp/odoo_backup_${backup_name}.tar.gz"
    local backup_temp="/tmp/odoo_backup_temp"
    local max_retries=3

    log "Starting backup: ${backup_name} -> ${backup_file}"

    # Clean up any previous temp files in container
    "${DOCKER}" exec "${CONTAINER}" rm -rf "${backup_temp}" 2>/dev/null || true
    "${DOCKER}" exec "${CONTAINER}" rm -f "${temp_archive}" 2>/dev/null || true

    # Create temp directory in container
    "${DOCKER}" exec "${CONTAINER}" mkdir -p "${backup_temp}"

    #---------------------------------------------------------------------------
    # Step 1: Rsync with verification loop
    #---------------------------------------------------------------------------
    log "Copying filestore with rsync (corruption-safe)..."

    # Initial rsync copy
    "${DOCKER}" exec "${CONTAINER}" rsync \
        --archive \
        --checksum \
        --delete \
        --quiet \
        "${FILESTORE_PATH}/" "${backup_temp}/filestore/"

    if [ $? -ne 0 ]; then
        log_error "Initial rsync failed!"
        "${DOCKER}" exec "${CONTAINER}" rm -rf "${backup_temp}" 2>/dev/null || true
        return 1
    fi

    # Verification loop: check if files changed during copy and re-sync
    local retry=0
    local files_changed=true

    while [ "$files_changed" = true ] && [ $retry -lt $max_retries ]; do
        retry=$((retry + 1))
        log "Verification pass ${retry}/${max_retries}..."

        # Run rsync again with --itemize-changes to detect modifications
        # If nothing changed, output will be empty
        local changes=$("${DOCKER}" exec "${CONTAINER}" rsync \
            --archive \
            --checksum \
            --delete \
            --itemize-changes \
            "${FILESTORE_PATH}/" "${backup_temp}/filestore/" 2>&1)

        if [ -z "$changes" ]; then
            files_changed=false
            log "Verification passed - no files changed during copy"
        else
            local change_count=$(echo "$changes" | grep -c "^" || echo "0")
            log "Detected ${change_count} changed files, re-syncing..."

            if [ $retry -eq $max_retries ]; then
                log "Warning: Max retries reached, proceeding with current copy"
                files_changed=false
            fi
        fi
    done

    #---------------------------------------------------------------------------
    # Step 2: Verify copy inside container
    #---------------------------------------------------------------------------
    log "Verifying copy integrity..."

    local verify_result=$("${DOCKER}" exec "${CONTAINER}" python3 << 'PYTHON_EOF'
import os
import sys

source = os.environ.get('FILESTORE_PATH', '/var/lib/odoo/.local/share/Odoo/filestore')
dest = '/tmp/odoo_backup_temp/filestore'

try:
    source_count = sum([len(files) for _, _, files in os.walk(source)])
    dest_count = sum([len(files) for _, _, files in os.walk(dest)])

    if source_count != dest_count:
        print(f"MISMATCH: source={source_count}, dest={dest_count}", file=sys.stderr)
        sys.exit(1)

    print(f"OK: {dest_count} files")
    sys.exit(0)
except Exception as e:
    print(f"ERROR: {e}", file=sys.stderr)
    sys.exit(1)
PYTHON_EOF
    )

    if [ $? -ne 0 ]; then
        log_error "File count verification failed: ${verify_result}"
        "${DOCKER}" exec "${CONTAINER}" rm -rf "${backup_temp}" 2>/dev/null || true
        return 1
    fi

    log "Copy verified: ${verify_result}"

    #---------------------------------------------------------------------------
    # Step 3: Create compressed archive
    #---------------------------------------------------------------------------
    log "Creating compressed archive..."

    "${DOCKER}" exec "${CONTAINER}" tar -czf "${temp_archive}" -C "${backup_temp}" filestore

    if [ $? -ne 0 ]; then
        log_error "Failed to create archive!"
        "${DOCKER}" exec "${CONTAINER}" rm -rf "${backup_temp}" "${temp_archive}" 2>/dev/null || true
        return 1
    fi

    #---------------------------------------------------------------------------
    # Step 4: Verify archive inside container before copy
    #---------------------------------------------------------------------------
    log "Verifying archive inside container..."

    if ! "${DOCKER}" exec "${CONTAINER}" tar -tzf "${temp_archive}" >/dev/null 2>&1; then
        log_error "Archive verification failed inside container!"
        "${DOCKER}" exec "${CONTAINER}" rm -rf "${backup_temp}" "${temp_archive}" 2>/dev/null || true
        return 1
    fi

    #---------------------------------------------------------------------------
    # Step 5: Copy archive to host
    #---------------------------------------------------------------------------
    log "Copying archive to backup location..."

    "${DOCKER}" cp "${CONTAINER}:${temp_archive}" "${backup_file}"

    if [ $? -ne 0 ]; then
        log_error "Failed to copy archive to host!"
        "${DOCKER}" exec "${CONTAINER}" rm -rf "${backup_temp}" "${temp_archive}" 2>/dev/null || true
        cleanup_failed_backup "${backup_file}"
        return 1
    fi

    # Cleanup container temp files
    "${DOCKER}" exec "${CONTAINER}" rm -rf "${backup_temp}" "${temp_archive}"

    #---------------------------------------------------------------------------
    # Step 6: Verify archive on host
    #---------------------------------------------------------------------------
    log "Verifying archive on host..."

    if ! verify_archive "${backup_file}"; then
        log_error "Archive verification failed on host!"
        cleanup_failed_backup "${backup_file}"
        return 1
    fi

    #---------------------------------------------------------------------------
    # Step 7: Create checksum
    #---------------------------------------------------------------------------
    create_checksum "${backup_file}"

    # Get backup size
    local size=$(du -h "${backup_file}" | cut -f1)
    local file_count=$(tar -tzf "${backup_file}" | grep -c "^filestore/" || echo "0")

    log_success "Backup completed: ${backup_file} (${size}, ${file_count} files)"

    return 0
}
