#!/bin/bash
# Setup script to install rpi-image-gen in the podman machine
set -euo pipefail

echo "Setting up podman machine for rpi-image-gen builds..."

# Install required packages in the podman machine
podman machine ssh podman-machine-default << 'EOF'
set -e

# Install dependencies
sudo dnf install -y \
    git \
    make \
    python3 \
    python3-pip \
    python3-yaml \
    python3-jinja2 \
    squashfs-tools \
    dosfstools \
    mtools \
    fdisk \
    gdisk \
    parted \
    debootstrap \
    xz \
    zstd \
    cpio \
    rsync \
    podman \
    systemd-container

# Clone rpi-image-gen if not already present
if [ ! -d /opt/rpi-image-gen ]; then
    sudo git clone --depth 1 https://github.com/raspberrypi/rpi-image-gen.git /opt/rpi-image-gen
    cd /opt/rpi-image-gen
    sudo ./install_deps.sh || true
fi

# Add to PATH
echo 'export PATH="/opt/rpi-image-gen:$PATH"' >> ~/.bashrc

echo "Setup complete!"
EOF

echo "Podman machine is ready for builds"
echo "Run: make build-podman-native"
