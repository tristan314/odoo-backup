#!/bin/bash
#===============================================================================
# Install/Manage LaunchDaemons for Odoo Backup
#
# WHAT IT DOES:
#   Installs macOS LaunchDaemons (system-level) to run backups automatically:
#   - Daily backup: Every day at 2 AM
#   - Weekly backup: Every Sunday at 3 AM
#
#   LaunchDaemons run even when NO USER IS LOGGED IN - ideal for servers.
#
# WHEN TO USE:
#   - After testing the backup scripts manually
#   - Use 'status' to check if backups are scheduled
#   - Use 'remove' to disable automatic backups
#
# SAFE TO RUN:
#   Yes - only manages the schedule, doesn't touch Odoo or backups.
#
# Usage: sudo ./install_launchd.sh [install|remove]
#        ./install_launchd.sh [status|test-daily|test-weekly|logs]
#===============================================================================

set -euo pipefail

#-------------------------------------------------------------------------------
# Load Configuration
#-------------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ -f "${SCRIPT_DIR}/config.sh" ]; then
    source "${SCRIPT_DIR}/config.sh"
fi

# LaunchDaemon names (system-level, runs even when not logged in)
PLIST_DAILY="com.odoo.backup.daily"
PLIST_WEEKLY="com.odoo.backup.weekly"

PLIST_DAILY_DEST="/Library/LaunchDaemons/${PLIST_DAILY}.plist"
PLIST_WEEKLY_DEST="/Library/LaunchDaemons/${PLIST_WEEKLY}.plist"

# User to run the backup as (needed for Docker access)
# Use SUDO_USER if running via sudo, otherwise current USER
RUN_AS_USER="${SUDO_USER:-${USER}}"

BACKUP_DAILY_SCRIPT="${SCRIPT_DIR}/odoo_backup_daily.sh"
BACKUP_WEEKLY_SCRIPT="${SCRIPT_DIR}/odoo_backup_weekly.sh"
BACKUP_BASE="${BACKUP_BASE:-/Volumes/Atoma/Backup/Odoo}"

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
# Generate Daily Plist
#-------------------------------------------------------------------------------
generate_daily_plist() {
    cat << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${PLIST_DAILY}</string>

    <key>ProgramArguments</key>
    <array>
        <string>${BACKUP_DAILY_SCRIPT}</string>
        <string>${BACKUP_BASE}</string>
    </array>

    <key>StartCalendarInterval</key>
    <dict>
        <key>Hour</key>
        <integer>2</integer>
        <key>Minute</key>
        <integer>0</integer>
    </dict>

    <key>StandardOutPath</key>
    <string>${BACKUP_BASE}/launchd_daily.log</string>

    <key>StandardErrorPath</key>
    <string>${BACKUP_BASE}/launchd_daily.log</string>

    <key>EnvironmentVariables</key>
    <dict>
        <key>PATH</key>
        <string>/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    </dict>

    <key>RunAtLoad</key>
    <false/>

    <key>UserName</key>
    <string>${RUN_AS_USER}</string>

    <key>KeepAlive</key>
    <false/>
</dict>
</plist>
EOF
}

#-------------------------------------------------------------------------------
# Generate Weekly Plist (Sundays at 3 AM)
#-------------------------------------------------------------------------------
generate_weekly_plist() {
    cat << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${PLIST_WEEKLY}</string>

    <key>ProgramArguments</key>
    <array>
        <string>${BACKUP_WEEKLY_SCRIPT}</string>
        <string>${BACKUP_BASE}</string>
    </array>

    <key>StartCalendarInterval</key>
    <dict>
        <key>Weekday</key>
        <integer>0</integer>
        <key>Hour</key>
        <integer>3</integer>
        <key>Minute</key>
        <integer>0</integer>
    </dict>

    <key>StandardOutPath</key>
    <string>${BACKUP_BASE}/launchd_weekly.log</string>

    <key>StandardErrorPath</key>
    <string>${BACKUP_BASE}/launchd_weekly.log</string>

    <key>EnvironmentVariables</key>
    <dict>
        <key>PATH</key>
        <string>/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    </dict>

    <key>RunAtLoad</key>
    <false/>

    <key>UserName</key>
    <string>${RUN_AS_USER}</string>

    <key>KeepAlive</key>
    <false/>
</dict>
</plist>
EOF
}

#-------------------------------------------------------------------------------
# Install LaunchDaemons (requires sudo)
#-------------------------------------------------------------------------------
install_agents() {
    log "Installing Odoo backup LaunchDaemons..."

    # Check for root privileges
    if [ "$EUID" -ne 0 ]; then
        error "This command requires sudo privileges"
        echo "Usage: sudo $0 install"
        exit 1
    fi

    # Validate scripts exist
    if [ ! -f "${BACKUP_DAILY_SCRIPT}" ]; then
        error "Daily backup script not found: ${BACKUP_DAILY_SCRIPT}"
        exit 1
    fi
    if [ ! -f "${BACKUP_WEEKLY_SCRIPT}" ]; then
        error "Weekly backup script not found: ${BACKUP_WEEKLY_SCRIPT}"
        exit 1
    fi

    # Make scripts executable
    chmod +x "${SCRIPT_DIR}"/*.sh

    # Create backup directory
    mkdir -p "${BACKUP_BASE}"
    chown "${RUN_AS_USER}" "${BACKUP_BASE}"

    # Unload existing daemons if loaded
    if launchctl list 2>/dev/null | grep -q "${PLIST_DAILY}"; then
        log "Unloading existing daily daemon..."
        launchctl unload "${PLIST_DAILY_DEST}" 2>/dev/null || true
    fi
    if launchctl list 2>/dev/null | grep -q "${PLIST_WEEKLY}"; then
        log "Unloading existing weekly daemon..."
        launchctl unload "${PLIST_WEEKLY_DEST}" 2>/dev/null || true
    fi

    # Generate and install plists
    log "Installing daily backup daemon (2 AM every day)..."
    generate_daily_plist > "${PLIST_DAILY_DEST}"
    chmod 644 "${PLIST_DAILY_DEST}"
    chown root:wheel "${PLIST_DAILY_DEST}"
    launchctl load "${PLIST_DAILY_DEST}"

    log "Installing weekly backup daemon (3 AM every Sunday)..."
    generate_weekly_plist > "${PLIST_WEEKLY_DEST}"
    chmod 644 "${PLIST_WEEKLY_DEST}"
    chown root:wheel "${PLIST_WEEKLY_DEST}"
    launchctl load "${PLIST_WEEKLY_DEST}"

    # Verify
    local success=true
    if ! launchctl list 2>/dev/null | grep -q "${PLIST_DAILY}"; then
        error "Failed to load daily daemon"
        success=false
    fi
    if ! launchctl list 2>/dev/null | grep -q "${PLIST_WEEKLY}"; then
        error "Failed to load weekly daemon"
        success=false
    fi

    if [ "$success" = true ]; then
        log "LaunchDaemons installed successfully!"
        info "Backups will run even when no user is logged in."
    else
        error "Some daemons failed to install"
        exit 1
    fi

    echo ""
    show_status
}

#-------------------------------------------------------------------------------
# Remove LaunchDaemons (requires sudo)
#-------------------------------------------------------------------------------
remove_agents() {
    log "Removing Odoo backup LaunchDaemons..."

    # Check for root privileges
    if [ "$EUID" -ne 0 ]; then
        error "This command requires sudo privileges"
        echo "Usage: sudo $0 remove"
        exit 1
    fi

    # Daily
    if launchctl list 2>/dev/null | grep -q "${PLIST_DAILY}"; then
        launchctl unload "${PLIST_DAILY_DEST}" 2>/dev/null || true
        log "Daily daemon unloaded"
    fi
    if [ -f "${PLIST_DAILY_DEST}" ]; then
        rm "${PLIST_DAILY_DEST}"
        log "Daily plist removed"
    fi

    # Weekly
    if launchctl list 2>/dev/null | grep -q "${PLIST_WEEKLY}"; then
        launchctl unload "${PLIST_WEEKLY_DEST}" 2>/dev/null || true
        log "Weekly daemon unloaded"
    fi
    if [ -f "${PLIST_WEEKLY_DEST}" ]; then
        rm "${PLIST_WEEKLY_DEST}"
        log "Weekly plist removed"
    fi

    log "LaunchDaemons removed - automatic backups are now DISABLED"
}

#-------------------------------------------------------------------------------
# Show Status
#-------------------------------------------------------------------------------
show_status() {
    echo ""
    echo "=========================================="
    echo "   ODOO BACKUP LAUNCHDAEMON STATUS"
    echo "=========================================="
    echo ""
    echo -e "Type: ${BLUE}System-level LaunchDaemon${NC}"
    echo "Runs: Even when no user is logged in"
    echo "User: ${RUN_AS_USER}"
    echo ""

    # Daily daemon status
    echo "--- Daily Backup ---"
    if launchctl list 2>/dev/null | grep -q "${PLIST_DAILY}"; then
        echo -e "Status: ${GREEN}LOADED${NC}"
        echo "Schedule: Every day at 2:00 AM"
        EXIT_STATUS=$(launchctl list 2>/dev/null | grep "${PLIST_DAILY}" | awk '{print $1}')
        if [ "${EXIT_STATUS}" = "-" ]; then
            echo "Last run: Not yet run"
        elif [ "${EXIT_STATUS}" = "0" ]; then
            echo -e "Last exit: ${GREEN}Success (0)${NC}"
        else
            echo -e "Last exit: ${RED}Error (${EXIT_STATUS})${NC}"
        fi
    else
        echo -e "Status: ${YELLOW}NOT LOADED${NC}"
    fi
    echo "Plist: ${PLIST_DAILY_DEST}"
    echo "Script: ${BACKUP_DAILY_SCRIPT}"
    echo "Output: daily/<weekday>.tar.gz"
    echo ""

    # Weekly daemon status
    echo "--- Weekly Backup ---"
    if launchctl list 2>/dev/null | grep -q "${PLIST_WEEKLY}"; then
        echo -e "Status: ${GREEN}LOADED${NC}"
        echo "Schedule: Every Sunday at 3:00 AM"
        EXIT_STATUS=$(launchctl list 2>/dev/null | grep "${PLIST_WEEKLY}" | awk '{print $1}')
        if [ "${EXIT_STATUS}" = "-" ]; then
            echo "Last run: Not yet run"
        elif [ "${EXIT_STATUS}" = "0" ]; then
            echo -e "Last exit: ${GREEN}Success (0)${NC}"
        else
            echo -e "Last exit: ${RED}Error (${EXIT_STATUS})${NC}"
        fi
    else
        echo -e "Status: ${YELLOW}NOT LOADED${NC}"
    fi
    echo "Plist: ${PLIST_WEEKLY_DEST}"
    echo "Script: ${BACKUP_WEEKLY_SCRIPT}"
    echo "Output: weekly/week_<01-52>.tar.gz"
    echo ""

    # Backup location
    echo "--- Backup Location ---"
    echo "Base: ${BACKUP_BASE}"
    echo "Daily: ${BACKUP_BASE}/daily/"
    echo "Weekly: ${BACKUP_BASE}/weekly/"
    echo ""
}

#-------------------------------------------------------------------------------
# Test Run
#-------------------------------------------------------------------------------
test_daily() {
    log "Running DAILY backup manually for testing..."
    echo ""
    "${BACKUP_DAILY_SCRIPT}" "${BACKUP_BASE}"
}

test_weekly() {
    log "Running WEEKLY backup manually for testing..."
    echo ""
    "${BACKUP_WEEKLY_SCRIPT}" "${BACKUP_BASE}"
}

#-------------------------------------------------------------------------------
# Show Logs
#-------------------------------------------------------------------------------
show_logs() {
    LOG_FILE="${BACKUP_BASE}/backup.log"
    DAILY_LOG="${BACKUP_BASE}/launchd_daily.log"
    WEEKLY_LOG="${BACKUP_BASE}/launchd_weekly.log"

    echo ""
    echo "=========================================="
    echo "     RECENT BACKUP LOGS"
    echo "=========================================="

    if [ -f "${LOG_FILE}" ]; then
        echo ""
        log "Last 40 lines of backup.log:"
        echo ""
        tail -40 "${LOG_FILE}"
    else
        warn "No backup.log found"
    fi

    if [ -f "${DAILY_LOG}" ]; then
        echo ""
        log "Last 10 lines of launchd_daily.log:"
        echo ""
        tail -10 "${DAILY_LOG}"
    fi

    if [ -f "${WEEKLY_LOG}" ]; then
        echo ""
        log "Last 10 lines of launchd_weekly.log:"
        echo ""
        tail -10 "${WEEKLY_LOG}"
    fi
    echo ""
}

#-------------------------------------------------------------------------------
# Help
#-------------------------------------------------------------------------------
show_help() {
    cat << 'EOF'
Usage: install_launchd.sh [COMMAND]

Manage automatic Odoo backups via macOS LaunchDaemons.

LaunchDaemons run at the SYSTEM level - backups will run even when
no user is logged in. This is ideal for servers that may restart
without a user session.

Commands:
    install         Install and enable automatic backups (requires sudo)
    remove          Disable and remove automatic backups (requires sudo)
    status          Show current status (default)
    test-daily      Run daily backup now (for testing)
    test-weekly     Run weekly backup now (for testing)
    logs            Show recent log entries
    help            Show this help

Schedule:
    Daily backup:   Every day at 2:00 AM
                    Creates: daily/<weekday>.tar.gz (7 rotating)

    Weekly backup:  Every Sunday at 3:00 AM
                    Creates: weekly/week_<01-52>.tar.gz (52 rotating)

Location:
    Plist files:    /Library/LaunchDaemons/com.odoo.backup.*.plist
    Backups:        /Volumes/Atoma/Backup/Odoo/

Examples:
    ./install_launchd.sh status           # Check status (no sudo needed)
    ./install_launchd.sh test-daily       # Test daily backup
    ./install_launchd.sh test-weekly      # Test weekly backup
    sudo ./install_launchd.sh install     # Enable automatic backups
    sudo ./install_launchd.sh remove      # Disable automatic backups

EOF
    exit 0
}

#-------------------------------------------------------------------------------
# Main
#-------------------------------------------------------------------------------
case "${1:-status}" in
    install|-i)
        install_agents
        ;;
    remove|uninstall|-r)
        remove_agents
        ;;
    status|-s)
        show_status
        ;;
    test-daily|-td)
        test_daily
        ;;
    test-weekly|-tw)
        test_weekly
        ;;
    logs|-l)
        show_logs
        ;;
    help|-h|--help)
        show_help
        ;;
    *)
        error "Unknown command: $1"
        echo "Use '$0 help' for usage information"
        exit 1
        ;;
esac
