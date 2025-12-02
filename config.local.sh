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

CONTAINER="odoo17"
FILESTORE_PATH="/var/lib/odoo/filestore"

#-------------------------------------------------------------------------------
# Backup Location
#-------------------------------------------------------------------------------
# Where backups are stored. Can be an external drive, NAS, etc.
BACKUP_BASE="/Volumes/Atoma/Backup/Odoo"

#-------------------------------------------------------------------------------
# Schedule (for reference - actual schedule is in the LaunchAgents)
#-------------------------------------------------------------------------------
# Daily backup: Every day at 2:00 AM
#   - Named by weekday (Monday, Tuesday, etc.)
#   - 7 rotating backups
#
# Weekly backup: Every Sunday at 3:00 AM
#   - Named by ISO week (week_01 through week_52)
#   - 52 rotating backups
