#!/bin/bash
# Setup script for installing rpi-image-gen and dependencies
# Works on Ubuntu/Debian-based systems (including GitHub Actions runners)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RPI_IMAGE_GEN_DIR="${RPI_IMAGE_GEN_DIR:-/opt/rpi-image-gen}"
RPI_IMAGE_GEN_REF="${RPI_IMAGE_GEN_REF:-master}"

echo "=== Setting up rpi-image-gen build environment ==="
echo "Install directory: $RPI_IMAGE_GEN_DIR"
echo "Git ref: $RPI_IMAGE_GEN_REF"

# Clone rpi-image-gen if not already present
if [ ! -d "$RPI_IMAGE_GEN_DIR" ]; then
    echo "Cloning rpi-image-gen..."
    sudo git clone --depth 1 --branch "$RPI_IMAGE_GEN_REF" \
        https://github.com/raspberrypi/rpi-image-gen.git \
        "$RPI_IMAGE_GEN_DIR"
else
    echo "rpi-image-gen already exists at $RPI_IMAGE_GEN_DIR"
fi

# Install dependencies using rpi-image-gen's script
echo "Installing dependencies..."
cd "$RPI_IMAGE_GEN_DIR"
sudo ./install_deps.sh

# Add to PATH for current session
export PATH="$RPI_IMAGE_GEN_DIR:$PATH"

# Verify installation
if command -v rpi-image-gen &>/dev/null; then
    echo "✓ rpi-image-gen installed successfully"
    rpi-image-gen --help | head -5
else
    echo "✗ rpi-image-gen installation failed"
    exit 1
fi

echo "=== Setup complete ==="
