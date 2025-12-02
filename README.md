# Odoo Docker Backup Scripts

Automated backup system for Odoo running in Docker on macOS.

## Features

- **Daily backups** - Named by weekday (Monday-Sunday), 7 rotating
- **Weekly backups** - Named by ISO week (week_01-week_52), 52 rotating
- **Corruption-safe** - Uses rsync with verification loop
- **SHA256 checksums** - For archive integrity verification
- **LaunchDaemon scheduling** - Runs even when no user is logged in
- **Portable** - Scripts auto-detect their location

## Quick Start

```bash
# 1. Copy and configure
cp config.example.sh config.sh
nano config.sh  # Set your container name and backup path

# 2. Test backups
./install_launchd.sh test-daily
./install_launchd.sh test-weekly

# 3. Install automatic scheduling
sudo ./install_launchd.sh install
```

## Scripts

| Script | Description |
|--------|-------------|
| `install_launchd.sh` | Install/manage LaunchDaemons for scheduling |
| `odoo_backup_daily.sh` | Manual daily backup |
| `odoo_backup_weekly.sh` | Manual weekly backup |
| `odoo_backup_verify.sh` | Verify backup integrity |
| `odoo_restore.sh` | Restore from backup (2-step confirmation) |
| `odoo_browse.sh` | Browse/extract files from backup |
| `odoo_view_backup.sh` | View backup contents in browser |
| `odoo_view_stop.sh` | Stop the backup viewer |

## Configuration

Edit `config.sh`:

```bash
DOCKER="/usr/local/bin/docker"     # Path to docker binary
CONTAINER="odoo17"                  # Your Odoo container name
FILESTORE_PATH="/var/lib/odoo/filestore"  # Filestore path in container
BACKUP_BASE="/path/to/backups"     # Where to store backups
```

## Schedule

- **Daily**: 2:00 AM every day
- **Weekly**: 3:00 AM every Sunday

Check status: `./install_launchd.sh status`

## Requirements

- macOS with Docker Desktop
- Odoo running in a Docker container
