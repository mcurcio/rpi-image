#!/bin/bash
# Initialize Overlay Script
# =========================
# Creates per-device overlay directories on NFS for a new Raspberry Pi.
# This should be run once per device before first boot.
#
# Usage:
#   ./init-overlay.sh <serial>
#   NFS_ROOT=/exports/kiosk ./init-overlay.sh <serial>

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Configuration
NFS_ROOT="${NFS_ROOT:-/srv/nfs/kiosk}"

# Logging
log() {
    echo "[init-overlay] $(date '+%Y-%m-%d %H:%M:%S') $*"
}

error() {
    log "ERROR: $*" >&2
    exit 1
}

# Show usage
usage() {
    cat << EOF
Usage: $(basename "$0") <serial>

Creates overlay directories for a new Raspberry Pi device.

Arguments:
  serial    The Pi's serial number (e.g., 10000000abcd1234)

Environment variables:
  NFS_ROOT  Base NFS export directory (default: /srv/nfs/kiosk)

Examples:
  $(basename "$0") 10000000abcd1234
  NFS_ROOT=/exports/kiosk $(basename "$0") 10000000abcd1234

The script creates:
  \$NFS_ROOT/<serial>/
    ├── upper/     # Overlay upper directory (writable changes)
    ├── work/      # Overlay work directory (required by overlayfs)
    └── identity/  # Optional device-specific files (SSH keys, etc.)
EOF
    exit 1
}

# Validate serial number format
validate_serial() {
    local serial="$1"
    
    # Pi serials are typically 16 hex characters
    if [[ ! "$serial" =~ ^[0-9a-fA-F]{8,16}$ ]]; then
        log "WARNING: Serial '$serial' doesn't match expected format (8-16 hex chars)"
        log "Proceeding anyway, but verify this is correct"
    fi
}

# Create overlay directories
create_overlay_dirs() {
    local serial="$1"
    local device_dir="$NFS_ROOT/$serial"
    
    log "Creating overlay directories for device: $serial"
    log "Target: $device_dir"
    
    # Check if NFS root exists
    if [[ ! -d "$NFS_ROOT" ]]; then
        log "NFS root doesn't exist, creating: $NFS_ROOT"
        mkdir -p "$NFS_ROOT"
    fi
    
    # Check if device directory already exists
    if [[ -d "$device_dir" ]]; then
        log "WARNING: Device directory already exists: $device_dir"
        read -p "Overwrite? (y/N) " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            log "Aborted"
            exit 0
        fi
    fi
    
    # Create directory structure
    mkdir -p "$device_dir/upper"
    mkdir -p "$device_dir/work"
    mkdir -p "$device_dir/identity"
    
    # Set permissions
    # These need to be accessible by the Pi (typically running as root during boot)
    chmod 755 "$device_dir"
    chmod 755 "$device_dir/upper"
    chmod 755 "$device_dir/work"
    chmod 700 "$device_dir/identity"
    
    log "Directories created successfully"
}

# Generate optional identity files
generate_identity() {
    local serial="$1"
    local identity_dir="$NFS_ROOT/$serial/identity"
    
    log "Generating identity files..."
    
    # Generate machine-id (used by systemd)
    # Each device should have a unique machine-id
    local machine_id
    machine_id=$(cat /proc/sys/kernel/random/uuid | tr -d '-')
    echo "$machine_id" > "$identity_dir/machine-id"
    chmod 444 "$identity_dir/machine-id"
    log "Generated machine-id: $machine_id"
    
    # Optionally generate SSH host keys
    # Uncomment if you want unique SSH keys per device
    # ssh-keygen -t ed25519 -f "$identity_dir/ssh_host_ed25519_key" -N "" -q
    # ssh-keygen -t rsa -b 4096 -f "$identity_dir/ssh_host_rsa_key" -N "" -q
    # log "Generated SSH host keys"
    
    # Create a device info file
    cat > "$identity_dir/device-info.txt" << EOF
Serial: $serial
Initialized: $(date -u +%Y-%m-%dT%H:%M:%SZ)
Machine ID: $machine_id
EOF
    
    log "Identity files created"
}

# Create symlinks for overlay paths
# These help the initramfs find the right files
create_overlay_structure() {
    local serial="$1"
    local device_dir="$NFS_ROOT/$serial"
    
    log "Setting up overlay structure..."
    
    # Pre-create some directories in upper that need to exist
    # This ensures they're writable from the start
    mkdir -p "$device_dir/upper/var/lib/chromium"
    mkdir -p "$device_dir/upper/etc"
    
    # Copy machine-id to where systemd expects it
    if [[ -f "$device_dir/identity/machine-id" ]]; then
        cp "$device_dir/identity/machine-id" "$device_dir/upper/etc/machine-id"
        chmod 444 "$device_dir/upper/etc/machine-id"
    fi
    
    log "Overlay structure ready"
}

# Show summary
show_summary() {
    local serial="$1"
    local device_dir="$NFS_ROOT/$serial"
    
    log ""
    log "=== Device Initialized ==="
    log "Serial: $serial"
    log "Directory: $device_dir"
    log ""
    log "Contents:"
    find "$device_dir" -type f -o -type d | head -20
    log ""
    log "NFS export configuration (add to /etc/exports if not already present):"
    log "  $NFS_ROOT  *(rw,sync,no_subtree_check,no_root_squash)"
    log ""
    log "After updating /etc/exports, run:"
    log "  sudo exportfs -ra"
}

# Main
main() {
    if [[ $# -lt 1 ]]; then
        usage
    fi
    
    local serial="$1"
    
    log "=== Initialize Device Overlay ==="
    
    validate_serial "$serial"
    create_overlay_dirs "$serial"
    generate_identity "$serial"
    create_overlay_structure "$serial"
    show_summary "$serial"
    
    log "=== Initialization Complete ==="
}

main "$@"
