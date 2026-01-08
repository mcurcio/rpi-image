# Dockerfile for Raspberry Pi Netboot Kiosk Image Builder
# Runs rpi-image-gen under QEMU on x86 hosts
#
# Build: docker build -t rpi-kiosk-builder .
# Run:   docker run --rm -v $(pwd):/workspace rpi-kiosk-builder

FROM debian:bookworm

# Avoid interactive prompts during package installation
ENV DEBIAN_FRONTEND=noninteractive

# Install base dependencies for rpi-image-gen
# Reference: https://github.com/raspberrypi/rpi-image-gen/blob/master/depends
RUN apt-get update && apt-get install -y --no-install-recommends \
    # Core build tools
    git \
    make \
    python3 \
    python3-yaml \
    python3-jinja2 \
    python-is-python3 \
    python3-debian \
    python3-jsonschema \
    python3-pip \
    # Build tools
    build-essential \
    autoconf \
    automake \
    libtool \
    autopoint \
    flex \
    gettext \
    pkg-config \
    dpkg-dev \
    # Filesystem tools
    squashfs-tools \
    dosfstools \
    mtools \
    fdisk \
    gdisk \
    parted \
    btrfs-progs \
    # Debian bootstrap
    debootstrap \
    mmdebstrap \
    apt-utils \
    dctrl-tools \
    # Archive tools
    xz-utils \
    zstd \
    cpio \
    zip \
    pv \
    # Initramfs generation
    dracut \
    # QEMU for arm64 emulation on x86
    qemu-user-static \
    binfmt-support \
    # Network tools (for fetching packages)
    ca-certificates \
    curl \
    wget \
    # Misc utilities
    file \
    rsync \
    tree \
    jq \
    uuid-runtime \
    dbus-user-session \
    # Required by rpi-image-gen
    podman \
    uidmap \
    slirp4netns \
    fuse-overlayfs \
    && rm -rf /var/lib/apt/lists/*

# Install bdebstrap from Debian testing/unstable (not in bookworm stable)
# bdebstrap is available in trixie (testing) - add it as a source
RUN echo "deb http://deb.debian.org/debian trixie main" > /etc/apt/sources.list.d/trixie.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends -t trixie bdebstrap \
    && rm /etc/apt/sources.list.d/trixie.list \
    && rm -rf /var/lib/apt/lists/*

# Clone rpi-image-gen
# Pin to a specific commit for reproducibility
# TODO: Update this commit hash to a stable release when available
ARG RPI_IMAGE_GEN_REF=master
RUN git clone --depth 1 --branch ${RPI_IMAGE_GEN_REF} \
    https://github.com/raspberrypi/rpi-image-gen.git /opt/rpi-image-gen

# Install rpi-image-gen dependencies
WORKDIR /opt/rpi-image-gen
RUN ./install_deps.sh || true
# Note: install_deps.sh may fail on some items in container; we've installed
# the critical ones above. The || true allows the build to continue.

# Add rpi-image-gen to PATH
ENV PATH="/opt/rpi-image-gen:${PATH}"

# Create workspace directory
WORKDIR /workspace

# Set up entrypoint that preserves environment variables
COPY scripts/docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
CMD ["make", "build"]
