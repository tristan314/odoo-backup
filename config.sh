#!/bin/bash
#===============================================================================
# Odoo Backup Configuration
#
# This file contains all configurable settings for the backup system.
# Edit this file to customize paths, container name, etc.
#
# All other scripts source this file to get their configuration.
#===============================================================================

#-------------------------------------------------------------------------------
# Docker Settings
#-------------------------------------------------------------------------------
# Full path to docker binary (needed for LaunchDaemon which has minimal PATH)
DOCKER="/usr/local/bin/docker"

# Name of your Odoo container
CONTAINER="odoo17"

# Path to filestore inside the container
FILESTORE_PATH="/var/lib/odoo/filestore"

#-------------------------------------------------------------------------------
# Backup Location
#-------------------------------------------------------------------------------
# Where backups are stored. Can be an external drive, NAS, etc.
BACKUP_BASE="/path/to/your/backup/location"

#-------------------------------------------------------------------------------
# Schedule (for reference - actual schedule is in the LaunchDaemons)
#-------------------------------------------------------------------------------
# Daily backup: Every day at 2:00 AM
#   - Named by weekday (Monday, Tuesday, etc.)
#   - 7 rotating backups
#
# Weekly backup: Every Sunday at 3:00 AM
#   - Named by ISO week (week_01 through week_52)
#   - 52 rotating backups
