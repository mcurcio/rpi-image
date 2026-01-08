#!/bin/bash
# Publish TFTP Script
# ===================
# Syncs build outputs to a TFTP server directory.
#
# Usage:
#   ./publish-tftp.sh /srv/tftp
#   ./publish-tftp.sh user@server:/srv/tftp  # Remote sync via rsync

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Default paths
DIST_DIR="${DIST_DIR:-$REPO_ROOT/dist}"
TFTP_SOURCE="$DIST_DIR/tftp"

# Logging
log() {
    echo "[publish-tftp] $(date '+%Y-%m-%d %H:%M:%S') $*"
}

error() {
    log "ERROR: $*" >&2
    exit 1
}

# Show usage
usage() {
    cat << EOF
Usage: $(basename "$0") <tftp_root>

Syncs the built TFTP tree to a TFTP server directory.

Arguments:
  tftp_root    Target TFTP directory (local path or user@host:/path for remote)

Examples:
  $(basename "$0") /srv/tftp
  $(basename "$0") /tftpboot
  $(basename "$0") root@server:/srv/tftp

Environment variables:
  DIST_DIR     Source distribution directory (default: ./dist)
  DRY_RUN      Set to 1 for dry-run mode (show what would be copied)
EOF
    exit 1
}

# Validate source exists
validate_source() {
    if [[ ! -d "$TFTP_SOURCE" ]]; then
        error "Source directory not found: $TFTP_SOURCE"
        error "Run 'make build' first to generate the TFTP tree."
    fi
    
    # Check for essential files
    local missing=0
    for file in shared/rootfs.squashfs shared/initramfs.img; do
        if [[ ! -f "$TFTP_SOURCE/$file" ]]; then
            log "WARNING: Missing expected file: $file"
            missing=1
        fi
    done
    
    if [[ $missing -eq 1 ]]; then
        log "WARNING: Some expected files are missing. Build may be incomplete."
    fi
}

# Sync to local directory
sync_local() {
    local target="$1"
    
    log "Syncing to local directory: $target"
    
    # Create target if it doesn't exist
    if [[ ! -d "$target" ]]; then
        log "Creating target directory..."
        mkdir -p "$target"
    fi
    
    # Check write permissions
    if [[ ! -w "$target" ]]; then
        error "Cannot write to target directory: $target"
    fi
    
    # Rsync options
    local rsync_opts=(
        -av                    # Archive mode, verbose
        --delete               # Delete files not in source
        --checksum             # Use checksum for comparison
        --progress             # Show progress
    )
    
    if [[ "${DRY_RUN:-0}" == "1" ]]; then
        rsync_opts+=(--dry-run)
        log "DRY RUN MODE - no files will be modified"
    fi
    
    rsync "${rsync_opts[@]}" "$TFTP_SOURCE/" "$target/"
    
    log "Sync complete"
}

# Sync to remote server
sync_remote() {
    local target="$1"
    
    log "Syncing to remote: $target"
    
    # Rsync options for remote
    local rsync_opts=(
        -avz                   # Archive, verbose, compress
        --delete               # Delete files not in source
        --checksum             # Use checksum for comparison
        --progress             # Show progress
        -e ssh                 # Use SSH
    )
    
    if [[ "${DRY_RUN:-0}" == "1" ]]; then
        rsync_opts+=(--dry-run)
        log "DRY RUN MODE - no files will be modified"
    fi
    
    rsync "${rsync_opts[@]}" "$TFTP_SOURCE/" "$target/"
    
    log "Remote sync complete"
}

# Main
main() {
    if [[ $# -lt 1 ]]; then
        usage
    fi
    
    local target="$1"
    
    log "=== TFTP Publish ==="
    log "Source: $TFTP_SOURCE"
    log "Target: $target"
    
    validate_source
    
    # Determine if target is local or remote
    if [[ "$target" == *":"* ]] && [[ "$target" != "/"* ]]; then
        # Contains : but doesn't start with / - likely remote
        sync_remote "$target"
    else
        sync_local "$target"
    fi
    
    log "=== Publish Complete ==="
    
    # Show summary
    log ""
    log "Published files:"
    if [[ -d "$target" ]] && [[ "$target" != *":"* ]]; then
        find "$target" -type f -exec ls -lh {} \; 2>/dev/null | head -20
    fi
    
    log ""
    log "Next steps:"
    log "  1. Verify firmware files are present in each Pi generation directory"
    log "  2. Update cmdline.txt with correct TFTP/NFS server IPs"
    log "  3. Configure DHCP to point Pi devices to this TFTP server"
}

main "$@"
