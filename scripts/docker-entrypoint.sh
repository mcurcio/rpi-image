#!/bin/bash
# Docker Entrypoint Script
# ========================
# Sets up the build environment and runs the specified command.

set -euo pipefail

# Ensure QEMU is registered for arm64 emulation
if [[ -f /proc/sys/fs/binfmt_misc/qemu-aarch64 ]]; then
    echo "[entrypoint] QEMU arm64 emulation available"
else
    echo "[entrypoint] WARNING: QEMU arm64 emulation may not be available"
    echo "[entrypoint] Run on host: docker run --rm --privileged multiarch/qemu-user-static --reset -p yes"
fi

# Validate required environment variables
if [[ -z "${KIOSK_URI_BASE:-}" ]]; then
    echo "[entrypoint] ERROR: KIOSK_URI_BASE environment variable is required"
    echo "[entrypoint] Example: docker run -e KIOSK_URI_BASE='https://example.com/kiosk' ..."
    exit 1
fi

# Export variables for child processes
export KIOSK_URI_BASE
export PI_GENERATIONS="${PI_GENERATIONS:-pi4 pi5}"
export BUILD_ID="${BUILD_ID:-dev}"
export BUILD_DATE="${BUILD_DATE:-$(date -u +%Y%m%d-%H%M%S)}"

# Set USER if not already set (required by rpi-image-gen)
export USER="${USER:-root}"
export HOME="${HOME:-/root}"

echo "[entrypoint] Build configuration:"
echo "[entrypoint]   KIOSK_URI_BASE: $KIOSK_URI_BASE"
echo "[entrypoint]   PI_GENERATIONS: $PI_GENERATIONS"
echo "[entrypoint]   BUILD_ID: $BUILD_ID"
echo "[entrypoint]   BUILD_DATE: $BUILD_DATE"

# Execute the provided command
exec "$@"
