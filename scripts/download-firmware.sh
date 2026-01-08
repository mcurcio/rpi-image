#!/bin/bash
# Download Raspberry Pi Firmware
# ===============================
# Downloads the required firmware files from the official Raspberry Pi firmware repository.
#
# Usage:
#   ./download-firmware.sh [output_dir]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Output directory
OUTPUT_DIR="${1:-$REPO_ROOT/firmware}"

# Firmware repository base URL (using raw GitHub content)
FIRMWARE_BASE="https://raw.githubusercontent.com/raspberrypi/firmware/master/boot"

# Logging
log() {
    echo "[download-firmware] $(date '+%Y-%m-%d %H:%M:%S') $*"
}

error() {
    log "ERROR: $*" >&2
    exit 1
}

# Download a file
download_file() {
    local url="$1"
    local dest="$2"
    
    if [[ -f "$dest" ]]; then
        log "Already exists: $(basename "$dest")"
        return 0
    fi
    
    log "Downloading: $(basename "$dest")"
    curl -fSL --progress-bar "$url" -o "$dest" || {
        log "WARNING: Failed to download $(basename "$dest")"
        return 1
    }
}

# Download firmware files for Pi 4
download_pi4_firmware() {
    local dest_dir="$OUTPUT_DIR/pi4"
    mkdir -p "$dest_dir" "$dest_dir/overlays"
    
    log "Downloading Pi 4 firmware..."
    
    # Core firmware files
    download_file "$FIRMWARE_BASE/bootcode.bin" "$dest_dir/bootcode.bin"
    download_file "$FIRMWARE_BASE/start4.elf" "$dest_dir/start4.elf"
    download_file "$FIRMWARE_BASE/fixup4.dat" "$dest_dir/fixup4.dat"
    
    # Device tree blobs for Pi 4 variants
    download_file "$FIRMWARE_BASE/bcm2711-rpi-4-b.dtb" "$dest_dir/bcm2711-rpi-4-b.dtb"
    download_file "$FIRMWARE_BASE/bcm2711-rpi-400.dtb" "$dest_dir/bcm2711-rpi-400.dtb"
    download_file "$FIRMWARE_BASE/bcm2711-rpi-cm4.dtb" "$dest_dir/bcm2711-rpi-cm4.dtb"
    download_file "$FIRMWARE_BASE/bcm2711-rpi-cm4s.dtb" "$dest_dir/bcm2711-rpi-cm4s.dtb"
    
    # Kernel (arm64)
    download_file "$FIRMWARE_BASE/kernel8.img" "$dest_dir/kernel8.img"
    
    # Essential overlays
    local overlays=(
        "vc4-kms-v3d.dtbo"
        "dwc2.dtbo"
        "disable-bt.dtbo"
        "disable-wifi.dtbo"
    )
    
    for overlay in "${overlays[@]}"; do
        download_file "$FIRMWARE_BASE/overlays/$overlay" "$dest_dir/overlays/$overlay"
    done
    
    log "Pi 4 firmware download complete"
}

# Download firmware files for Pi 5
download_pi5_firmware() {
    local dest_dir="$OUTPUT_DIR/pi5"
    mkdir -p "$dest_dir" "$dest_dir/overlays"
    
    log "Downloading Pi 5 firmware..."
    
    # Pi 5 uses different firmware structure - it boots from EEPROM
    # but still needs these files for the kernel stage
    download_file "$FIRMWARE_BASE/start4.elf" "$dest_dir/start4.elf"
    download_file "$FIRMWARE_BASE/fixup4.dat" "$dest_dir/fixup4.dat"
    
    # Device tree blob for Pi 5
    download_file "$FIRMWARE_BASE/bcm2712-rpi-5-b.dtb" "$dest_dir/bcm2712-rpi-5-b.dtb"
    
    # Pi 5 specific kernel
    download_file "$FIRMWARE_BASE/kernel_2712.img" "$dest_dir/kernel_2712.img"
    
    # Also include standard kernel8 as fallback
    download_file "$FIRMWARE_BASE/kernel8.img" "$dest_dir/kernel8.img"
    
    # Essential overlays
    local overlays=(
        "vc4-kms-v3d.dtbo"
        "dwc2.dtbo"
    )
    
    for overlay in "${overlays[@]}"; do
        download_file "$FIRMWARE_BASE/overlays/$overlay" "$dest_dir/overlays/$overlay"
    done
    
    log "Pi 5 firmware download complete"
}

# Main
main() {
    log "=== Raspberry Pi Firmware Download ==="
    log "Output directory: $OUTPUT_DIR"
    
    mkdir -p "$OUTPUT_DIR"
    
    # Check for curl
    if ! command -v curl &>/dev/null; then
        error "curl is required but not installed"
    fi
    
    download_pi4_firmware
    download_pi5_firmware
    
    log "=== Download Complete ==="
    log ""
    log "Firmware files:"
    find "$OUTPUT_DIR" -type f -name "*.elf" -o -name "*.dtb" -o -name "*.img" -o -name "*.bin" | sort
    log ""
    log "Total size: $(du -sh "$OUTPUT_DIR" | cut -f1)"
}

main "$@"
