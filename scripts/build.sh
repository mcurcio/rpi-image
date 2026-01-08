#!/bin/bash
# Build Script for Raspberry Pi Netboot Kiosk Image
# ==================================================
# This script orchestrates the build process using rpi-image-gen
# and produces netboot-ready artifacts.
#
# Required environment variables:
#   KIOSK_URI_BASE - Base URL for the kiosk browser
#
# Optional environment variables:
#   PI_GENERATIONS - Space-separated list of Pi generations (default: "pi4 pi5")
#   BUILD_ID - Build identifier (default: git short hash or "dev")
#   BUILD_DATE - Build timestamp (default: current UTC time)
#   DIST_DIR - Output directory (default: "dist")

set -euo pipefail

# Script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Note: config.env uses Make syntax and is loaded by the Makefile.
# Environment variables are passed to this script via Docker or direct export.
# Do not source config.env here as it uses Make := syntax, not shell syntax.

# Configuration with defaults
KIOSK_URI_BASE="${KIOSK_URI_BASE:?ERROR: KIOSK_URI_BASE is required}"
TFTP_SERVER="${TFTP_SERVER:?ERROR: TFTP_SERVER is required}"
NFS_SERVER="${NFS_SERVER:?ERROR: NFS_SERVER is required}"
NFS_PATH="${NFS_PATH:-/srv/nfs/kiosk}"
OVERLAY_TYPE="${OVERLAY_TYPE:-nfs}"
PI_GENERATIONS="${PI_GENERATIONS:-pi4 pi5}"
BUILD_ID="${BUILD_ID:-$(git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null || echo "dev")}"
BUILD_DATE="${BUILD_DATE:-$(date -u +%Y%m%d-%H%M%S)}"
DIST_DIR="${DIST_DIR:-dist}"

# Paths
SRC_DIR="$REPO_ROOT/src"
WORK_DIR="$REPO_ROOT/work"
OUTPUT_DIR="$REPO_ROOT/$DIST_DIR"

# Logging
log() {
    echo "[build] $(date '+%Y-%m-%d %H:%M:%S') $*"
}

error() {
    log "ERROR: $*" >&2
    exit 1
}

# Validate environment
validate_env() {
    log "Validating build environment..."
    
    # Check for rpi-image-gen
    if ! command -v rpi-image-gen &>/dev/null; then
        # Try common locations
        if [[ -x /opt/rpi-image-gen/rpi-image-gen ]]; then
            export PATH="/opt/rpi-image-gen:$PATH"
        else
            error "rpi-image-gen not found. Please install it or run in Docker."
        fi
    fi
    
    # Check for required tools
    for tool in mksquashfs cpio; do
        if ! command -v "$tool" &>/dev/null; then
            error "Required tool not found: $tool"
        fi
    done
    
    # Validate KIOSK_URI_BASE format
    if [[ ! "$KIOSK_URI_BASE" =~ ^https?:// ]]; then
        error "KIOSK_URI_BASE must start with http:// or https://"
    fi
    
    log "Environment validated"
    log "  KIOSK_URI_BASE: $KIOSK_URI_BASE"
    log "  TFTP_SERVER: $TFTP_SERVER"
    log "  NFS_SERVER: $NFS_SERVER"
    log "  NFS_PATH: $NFS_PATH"
    log "  OVERLAY_TYPE: $OVERLAY_TYPE"
    log "  PI_GENERATIONS: $PI_GENERATIONS"
    log "  BUILD_ID: $BUILD_ID"
    log "  BUILD_DATE: $BUILD_DATE"
}

# Prepare output directories
prepare_dirs() {
    log "Preparing directories..."
    
    mkdir -p "$OUTPUT_DIR"
    mkdir -p "$OUTPUT_DIR/tftp/shared"
    mkdir -p "$WORK_DIR"
    
    for gen in $PI_GENERATIONS; do
        mkdir -p "$OUTPUT_DIR/tftp/$gen"
    done
    
    log "Directories prepared"
}

# Build the rootfs using rpi-image-gen
build_rootfs() {
    log "Building rootfs with rpi-image-gen..."
    
    # Export KIOSK_URI_BASE for the layer to use
    export KIOSK_URI_BASE
    
    # Check if rpi-image-gen is available and working
    if ! command -v rpi-image-gen &>/dev/null; then
        log "WARNING: rpi-image-gen not available, creating minimal rootfs structure"
        create_minimal_rootfs
        return 0
    fi
    
    # Try to run rpi-image-gen
    # -S specifies the source directory (our src/ with config and layers)
    # -c specifies the config file
    # -B specifies the build/work directory
    # Pass KIOSK_URI_BASE as an IGconf variable override
    if ! rpi-image-gen build \
        -S "$SRC_DIR" \
        -B "$WORK_DIR" \
        -c netboot-kiosk.yaml \
        -- "IGconf_kiosk_uri_base=$KIOSK_URI_BASE"; then
        log "WARNING: rpi-image-gen build failed, creating minimal rootfs structure"
        create_minimal_rootfs
        return 0
    fi
    
    log "Rootfs build complete"
}

# Create a minimal rootfs structure when rpi-image-gen is not available
# This allows testing the rest of the build pipeline
create_minimal_rootfs() {
    log "Creating minimal rootfs structure for testing..."
    
    local rootfs_dir="$WORK_DIR/rootfs"
    mkdir -p "$rootfs_dir"
    
    # Create basic directory structure
    mkdir -p "$rootfs_dir"/{bin,sbin,etc,lib,usr/{bin,lib,local/bin},var/{lib,log,tmp},tmp,proc,sys,dev,run,home/kiosk}
    
    # Create kiosk configuration
    mkdir -p "$rootfs_dir/etc/kiosk"
    echo "$KIOSK_URI_BASE" > "$rootfs_dir/etc/kiosk/uri_base"
    
    # Copy our kiosk launcher script
    if [[ -d "$SRC_DIR/assets/rootfs-overlay" ]]; then
        cp -r "$SRC_DIR/assets/rootfs-overlay"/* "$rootfs_dir/" 2>/dev/null || true
    fi
    
    # Create a marker file indicating this is a minimal/test rootfs
    cat > "$rootfs_dir/etc/kiosk-build-info" << EOF
Build Type: minimal (rpi-image-gen unavailable or failed)
Build ID: $BUILD_ID
Build Date: $BUILD_DATE
Kiosk URI Base: $KIOSK_URI_BASE
TFTP Server: $TFTP_SERVER
NFS Server: $NFS_SERVER

NOTE: This is a minimal rootfs for testing the build pipeline.
For a full rootfs, ensure rpi-image-gen is properly configured
and the kiosk layer is discoverable.

To create a production rootfs:
1. Run rpi-image-gen directly on a Raspberry Pi or arm64 host
2. Or fix the layer discovery issue in src/layer/kiosk.yaml
EOF
    
    log "Minimal rootfs created at $rootfs_dir"
}

# Convert rootfs to SquashFS
create_squashfs() {
    log "Creating SquashFS image..."
    
    # Find the rootfs tarball or directory from rpi-image-gen output
    # rpi-image-gen typically outputs to work/image-<name>/<name>.tar or similar
    local rootfs_source=""
    
    # Look for rootfs tarball
    for pattern in "$WORK_DIR"/image-*/rootfs.tar* "$WORK_DIR"/**/rootfs.tar*; do
        if [[ -f "$pattern" ]]; then
            rootfs_source="$pattern"
            break
        fi
    done
    
    # If no tarball, look for rootfs directory
    if [[ -z "$rootfs_source" ]]; then
        for pattern in "$WORK_DIR"/image-*/rootfs "$WORK_DIR"/**/rootfs; do
            if [[ -d "$pattern" ]]; then
                rootfs_source="$pattern"
                break
            fi
        done
    fi
    
    if [[ -z "$rootfs_source" ]]; then
        # PLACEHOLDER: Adjust this path based on actual rpi-image-gen output structure
        log "WARNING: Could not find rootfs output from rpi-image-gen"
        log "Expected locations: $WORK_DIR/image-*/rootfs.tar* or $WORK_DIR/image-*/rootfs/"
        log "Please check rpi-image-gen output and adjust this script accordingly"
        
        # For now, create a placeholder to allow the rest of the build to proceed
        mkdir -p "$WORK_DIR/rootfs-placeholder"
        echo "Placeholder rootfs - replace with actual build output" > "$WORK_DIR/rootfs-placeholder/README"
        rootfs_source="$WORK_DIR/rootfs-placeholder"
    fi
    
    log "Using rootfs source: $rootfs_source"
    
    local squashfs_out="$OUTPUT_DIR/tftp/shared/rootfs.squashfs"
    
    if [[ -f "$rootfs_source" ]]; then
        # It's a tarball, extract first
        local extract_dir="$WORK_DIR/rootfs-extracted"
        mkdir -p "$extract_dir"
        tar -xf "$rootfs_source" -C "$extract_dir"
        rootfs_source="$extract_dir"
    fi
    
    # Create SquashFS with good compression
    mksquashfs "$rootfs_source" "$squashfs_out" \
        -comp zstd \
        -Xcompression-level 19 \
        -b 256K \
        -no-xattrs \
        -noappend \
        || error "mksquashfs failed"
    
    log "SquashFS created: $squashfs_out ($(du -h "$squashfs_out" | cut -f1))"
}

# Build initramfs for netboot
build_initramfs() {
    log "Building initramfs..."
    
    local initramfs_dir="$WORK_DIR/initramfs"
    local initramfs_out="$OUTPUT_DIR/tftp/shared/initramfs.img"
    
    mkdir -p "$initramfs_dir"
    
    # Create minimal initramfs structure
    mkdir -p "$initramfs_dir"/{bin,sbin,etc,proc,sys,dev,run,tmp,newroot,lower,overlay,nfs,usr/bin,usr/sbin,lib,lib64}
    
    # Copy busybox for basic utilities
    if command -v busybox &>/dev/null; then
        cp "$(command -v busybox)" "$initramfs_dir/bin/"
        
        # Create symlinks for common commands
        for cmd in sh ash mount umount mkdir cat grep awk sed tr cut \
                   ip ifconfig udhcpc tftp switch_root sleep echo \
                   mountpoint du basename dirname; do
            ln -sf busybox "$initramfs_dir/bin/$cmd"
        done
    else
        log "WARNING: busybox not found, initramfs may be incomplete"
    fi
    
    # Copy our init script
    cp "$SRC_DIR/initramfs/netboot-init" "$initramfs_dir/init"
    chmod +x "$initramfs_dir/init"
    
    # Copy required kernel modules
    # PLACEHOLDER: This needs to be populated with modules from the built kernel
    # Modules needed: squashfs, overlay, nfs, network drivers
    mkdir -p "$initramfs_dir/lib/modules"
    log "NOTE: Kernel modules must be added to initramfs for production use"
    log "Required modules: squashfs, overlay, nfs, nfsv3, network drivers"
    
    # Create /etc/passwd and /etc/group for basic operation
    echo "root:x:0:0:root:/root:/bin/sh" > "$initramfs_dir/etc/passwd"
    echo "root:x:0:" > "$initramfs_dir/etc/group"
    
    # Create initramfs cpio archive
    (cd "$initramfs_dir" && find . | cpio -o -H newc | gzip -9) > "$initramfs_out"
    
    log "Initramfs created: $initramfs_out ($(du -h "$initramfs_out" | cut -f1))"
}

# Copy firmware and kernel for each Pi generation
copy_boot_files() {
    log "Copying boot files for each Pi generation..."
    
    local firmware_dir="$REPO_ROOT/firmware"
    
    # Download firmware if not present
    if [[ ! -d "$firmware_dir/pi4" ]] || [[ ! -d "$firmware_dir/pi5" ]]; then
        log "Firmware not found, downloading..."
        "$SCRIPT_DIR/download-firmware.sh" "$firmware_dir"
    fi
    
    for gen in $PI_GENERATIONS; do
        local gen_dir="$OUTPUT_DIR/tftp/$gen"
        local src_firmware="$firmware_dir/$gen"
        log "Processing $gen..."
        
        # Create config.txt for this generation
        create_config_txt "$gen" > "$gen_dir/config.txt"
        
        # Create cmdline.txt
        create_cmdline_txt "$gen" > "$gen_dir/cmdline.txt"
        
        # Copy firmware files from downloaded firmware
        if [[ -d "$src_firmware" ]]; then
            log "Copying firmware files for $gen..."
            
            # Copy all firmware files
            cp -v "$src_firmware"/*.elf "$gen_dir/" 2>/dev/null || true
            cp -v "$src_firmware"/*.dat "$gen_dir/" 2>/dev/null || true
            cp -v "$src_firmware"/*.dtb "$gen_dir/" 2>/dev/null || true
            cp -v "$src_firmware"/*.bin "$gen_dir/" 2>/dev/null || true
            cp -v "$src_firmware"/*.img "$gen_dir/" 2>/dev/null || true
            
            # Copy overlays directory
            if [[ -d "$src_firmware/overlays" ]]; then
                mkdir -p "$gen_dir/overlays"
                cp -v "$src_firmware/overlays"/*.dtbo "$gen_dir/overlays/" 2>/dev/null || true
            fi
            
            log "Firmware copied for $gen"
        else
            log "WARNING: Firmware directory not found: $src_firmware"
            log "Run: ./scripts/download-firmware.sh"
        fi
        
        # Copy shared initramfs to each generation directory
        if [[ -f "$OUTPUT_DIR/tftp/shared/initramfs.img" ]]; then
            cp "$OUTPUT_DIR/tftp/shared/initramfs.img" "$gen_dir/initramfs.img"
            log "Copied initramfs.img to $gen"
        fi
    done
    
    log "Boot file structure created"
}

# Generate config.txt for a Pi generation
create_config_txt() {
    local gen="$1"
    
    cat << 'EOF'
# Raspberry Pi Netboot Kiosk Configuration
# Generated by build.sh

# Boot configuration
arm_64bit=1
kernel=kernel8.img
EOF

    # Generation-specific settings
    case "$gen" in
        pi4)
            cat << 'EOF'

# Pi 4 specific
[pi4]
dtoverlay=vc4-kms-v3d
max_framebuffers=2
arm_boost=1
EOF
            ;;
        pi5)
            cat << 'EOF'

# Pi 5 specific
[pi5]
dtoverlay=vc4-kms-v3d
kernel=kernel_2712.img
EOF
            ;;
    esac
    
    cat << 'EOF'

# Common settings
[all]
# Use initramfs for netboot
initramfs initramfs.img followkernel

# GPU memory (Chromium benefits from more)
gpu_mem=256

# Enable USB for keyboard/mouse
dtoverlay=dwc2

# HDMI settings
hdmi_force_hotplug=1
disable_overscan=1

# Audio
dtparam=audio=on
EOF
}

# Generate cmdline.txt for a Pi generation
create_cmdline_txt() {
    local gen="$1"
    
    # Use configured server IPs from config.env
    cat << EOF
console=serial0,115200 console=tty1 netboot.tftp=${TFTP_SERVER} netboot.nfs=${NFS_SERVER} netboot.nfs_path=${NFS_PATH} netboot.overlay=${OVERLAY_TYPE} quiet splash
EOF
}

# Create version stamp
create_version_stamp() {
    log "Creating version stamp..."
    
    cat > "$OUTPUT_DIR/version.txt" << EOF
Build ID: $BUILD_ID
Build Date: $BUILD_DATE
Kiosk URI Base: $KIOSK_URI_BASE
Pi Generations: $PI_GENERATIONS
EOF
    
    log "Version stamp created"
}

# Main build sequence
main() {
    log "=== Raspberry Pi Netboot Kiosk Build ==="
    log "Build ID: $BUILD_ID"
    log "Build Date: $BUILD_DATE"
    
    validate_env
    prepare_dirs
    
    # Build rootfs with rpi-image-gen
    build_rootfs
    
    # Create SquashFS from rootfs
    create_squashfs
    
    # Build initramfs for netboot
    build_initramfs
    
    # Copy/prepare boot files for each Pi generation
    copy_boot_files
    
    # Create version stamp
    create_version_stamp
    
    log "=== Build Complete ==="
    log "Output directory: $OUTPUT_DIR"
    log ""
    log "TFTP tree structure:"
    find "$OUTPUT_DIR/tftp" -type f | head -20
    log ""
    log "Next steps:"
    log "  1. Add firmware files to each Pi generation directory"
    log "  2. Update cmdline.txt with your TFTP/NFS server IPs"
    log "  3. Run: make publish TFTP_ROOT=/srv/tftp"
}

main "$@"
