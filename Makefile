# Raspberry Pi Netboot Kiosk Image Builder
# =========================================
#
# Usage:
#   make build
#   make publish TFTP_ROOT=/srv/tftp
#   make clean
#
# Configuration is loaded from config.env. Edit that file to set:
#   KIOSK_URI_BASE, TFTP_SERVER, NFS_SERVER, etc.

.PHONY: all build docker-build docker-shell publish clean help

# Load config.env (required)
-include config.env
export

# Fallback defaults (config.env should override these)
KIOSK_URI_BASE ?=
TFTP_SERVER ?=
NFS_SERVER ?=
NFS_PATH ?= /srv/nfs/kiosk
PI_GENERATIONS ?= pi4 pi5
TFTP_ROOT ?= /srv/tftp
NFS_ROOT ?= /srv/nfs/kiosk
OVERLAY_TYPE ?= nfs
DOCKER_IMAGE ?= rpi-kiosk-builder
BUILD_ID ?= $(shell git rev-parse --short HEAD 2>/dev/null || echo "dev")
BUILD_DATE ?= $(shell date -u +%Y%m%d-%H%M%S)

# Paths
DIST_DIR := dist
SRC_DIR := src
SCRIPTS_DIR := scripts

# Export for sub-scripts
export KIOSK_URI_BASE
export PI_GENERATIONS
export BUILD_ID
export BUILD_DATE
export DIST_DIR
export TFTP_SERVER
export NFS_SERVER
export NFS_PATH
export OVERLAY_TYPE

# Default target
all: build

# Validate required parameters
.PHONY: check-params
check-params:
ifndef KIOSK_URI_BASE
	$(error KIOSK_URI_BASE is required. Example: make build KIOSK_URI_BASE="https://example.com/kiosk")
endif
	@echo "Build parameters:"
	@echo "  KIOSK_URI_BASE: $(KIOSK_URI_BASE)"
	@echo "  PI_GENERATIONS: $(PI_GENERATIONS)"
	@echo "  BUILD_ID: $(BUILD_ID)"
	@echo "  BUILD_DATE: $(BUILD_DATE)"

# Build the Docker image for cross-compilation
docker-build:
	@echo "Building Docker image for cross-compilation..."
	docker build -t $(DOCKER_IMAGE) .

# Run an interactive shell in the build container
docker-shell: docker-build
	docker run --rm -it \
		--privileged \
		-v $(PWD):/workspace \
		-e KIOSK_URI_BASE="$(KIOSK_URI_BASE)" \
		-e PI_GENERATIONS="$(PI_GENERATIONS)" \
		-e BUILD_ID="$(BUILD_ID)" \
		-e BUILD_DATE="$(BUILD_DATE)" \
		$(DOCKER_IMAGE) /bin/bash

# Main build target - runs inside Docker
build: check-params docker-build
	@echo "Starting build in Docker container..."
	docker run --rm \
		--privileged \
		-v $(PWD):/workspace \
		-e KIOSK_URI_BASE="$(KIOSK_URI_BASE)" \
		-e PI_GENERATIONS="$(PI_GENERATIONS)" \
		-e BUILD_ID="$(BUILD_ID)" \
		-e BUILD_DATE="$(BUILD_DATE)" \
		-e TFTP_SERVER="$(TFTP_SERVER)" \
		-e NFS_SERVER="$(NFS_SERVER)" \
		-e NFS_PATH="$(NFS_PATH)" \
		-e OVERLAY_TYPE="$(OVERLAY_TYPE)" \
		$(DOCKER_IMAGE) /workspace/scripts/build.sh

# Build directly on host (requires rpi-image-gen installed)
build-host: check-params
	@echo "Building directly on host..."
	$(SCRIPTS_DIR)/build.sh

# Build using podman machine (macOS with podman installed)
build-podman: check-params
	@echo "Building using podman machine..."
	@if ! podman machine list | grep -q "Currently running"; then \
		echo "Starting podman machine..."; \
		podman machine start; \
	fi
	@echo "Running build in podman container..."
	podman run --rm \
		--privileged \
		-v $(PWD):/workspace:Z \
		-e KIOSK_URI_BASE="$(KIOSK_URI_BASE)" \
		-e PI_GENERATIONS="$(PI_GENERATIONS)" \
		-e BUILD_ID="$(BUILD_ID)" \
		-e BUILD_DATE="$(BUILD_DATE)" \
		-e TFTP_SERVER="$(TFTP_SERVER)" \
		-e NFS_SERVER="$(NFS_SERVER)" \
		-e NFS_PATH="$(NFS_PATH)" \
		-e OVERLAY_TYPE="$(OVERLAY_TYPE)" \
		localhost/$(DOCKER_IMAGE) /workspace/scripts/build.sh

# Build podman image
podman-build:
	@echo "Building podman image..."
	podman build -t $(DOCKER_IMAGE) .

# Build natively in podman machine (requires setup-podman-machine.sh first)
build-podman-native: check-params
	@echo "Building natively in podman machine..."
	@if ! podman machine list | grep -q "Currently running"; then \
		echo "Starting podman machine..."; \
		podman machine start; \
	fi
	@echo "Syncing workspace to podman machine..."
	podman machine ssh podman-machine-default "mkdir -p /tmp/rpi-build"
	tar -czf - --exclude=work --exclude=dist --exclude=.git . | \
		podman machine ssh podman-machine-default "cd /tmp/rpi-build && tar -xzf -"
	@echo "Running build in podman machine..."
	podman machine ssh podman-machine-default "cd /tmp/rpi-build && \
		export PATH=/opt/rpi-image-gen:\$$PATH && \
		export KIOSK_URI_BASE='$(KIOSK_URI_BASE)' && \
		export TFTP_SERVER='$(TFTP_SERVER)' && \
		export NFS_SERVER='$(NFS_SERVER)' && \
		export NFS_PATH='$(NFS_PATH)' && \
		export OVERLAY_TYPE='$(OVERLAY_TYPE)' && \
		export PI_GENERATIONS='$(PI_GENERATIONS)' && \
		export BUILD_ID='$(BUILD_ID)' && \
		export BUILD_DATE='$(BUILD_DATE)' && \
		./scripts/build.sh"
	@echo "Copying build artifacts back..."
	podman machine ssh podman-machine-default "cd /tmp/rpi-build && tar -czf - dist" | tar -xzf -
	@echo "Build complete!"

# Setup podman machine for native builds
setup-podman:
	@echo "Setting up podman machine for rpi-image-gen..."
	./scripts/setup-podman-machine.sh

# Publish to TFTP server
publish:
	@echo "Publishing to TFTP root: $(TFTP_ROOT)"
	$(SCRIPTS_DIR)/publish-tftp.sh $(TFTP_ROOT)

# Initialize NFS overlay for a device
# Usage: make init-overlay SERIAL=10000000abcd1234
init-overlay:
ifndef SERIAL
	$(error SERIAL is required. Example: make init-overlay SERIAL=10000000abcd1234)
endif
	NFS_ROOT=$(NFS_ROOT) $(SCRIPTS_DIR)/init-overlay.sh $(SERIAL)

# Clean build artifacts
clean:
	@echo "Cleaning build artifacts..."
	rm -rf $(DIST_DIR)
	rm -rf work

# Deep clean including Docker images
distclean: clean
	docker rmi $(DOCKER_IMAGE) 2>/dev/null || true

# Show help
help:
	@echo "Raspberry Pi Netboot Kiosk Image Builder"
	@echo ""
	@echo "Targets:"
	@echo "  build          Build via Docker (firmware + boot files only)"
	@echo "  build-host     Build on native Linux with rpi-image-gen (full rootfs)"
	@echo "  docker-build   Build the Docker build environment"
	@echo "  docker-shell   Open a shell in the build container"
	@echo "  publish        Sync dist/ to TFTP server"
	@echo "  init-overlay   Create NFS overlay dirs (requires SERIAL)"
	@echo "  clean          Remove build artifacts"
	@echo "  distclean      Remove artifacts and Docker image"
	@echo "  help           Show this help"
	@echo ""
	@echo "Configuration:"
	@echo "  Edit config.env to set KIOSK_URI_BASE, TFTP_SERVER, NFS_SERVER, etc."
	@echo ""
	@echo "Building the full rootfs:"
	@echo "  Option 1 (Recommended): Use GitHub Actions"
	@echo "    - Push to GitHub to trigger .github/workflows/build.yml"
	@echo "    - Downloads artifacts from Actions tab"
	@echo ""
	@echo "  Option 2: Build on native Linux"
	@echo "    - Run './scripts/setup-build-env.sh' to install rpi-image-gen"
	@echo "    - Run 'make build-host' to build with full rootfs"
	@echo ""
	@echo "  Option 3: Use Docker (macOS/Windows)"
	@echo "    - Run 'make build' for boot files only"
	@echo "    - Uses placeholder rootfs (sufficient for testing)"
	@echo ""
	@echo "Documentation:"
	@echo "  See docs/ROOTFS.md for rootfs contents and customization"
	@echo ""
	@echo "Examples:"
	@echo "  make build                    # Build boot files (Docker)"
	@echo "  make build-host               # Full build (native Linux)"
	@echo "  make publish TFTP_ROOT=/tftpboot"
	@echo "  make init-overlay SERIAL=10000000abcd1234"
