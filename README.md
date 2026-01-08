# Raspberry Pi Netboot Kiosk Image Builder

A reproducible build system for generating netboot-capable Raspberry Pi kiosk images using [rpi-image-gen](https://github.com/raspberrypi/rpi-image-gen).

## Overview

This repository produces:
- A **read-only SquashFS root filesystem** optimized for kiosk use
- **Netboot artifacts** (firmware, kernel, DTBs, initramfs) for TFTP delivery
- A **Wayland-based Chromium kiosk** that spans all connected displays

### Runtime Model

```
┌─────────────────────────────────────────────────────────────────┐
│                         Raspberry Pi                            │
├─────────────────────────────────────────────────────────────────┤
│  ┌─────────────┐  ┌─────────────┐  ┌─────────────────────────┐  │
│  │   /tmp      │  │  /var/log   │  │  /etc/machine-id, etc   │  │
│  │   (tmpfs)   │  │   (tmpfs)   │  │  (overlayfs upper/NFS)  │  │
│  └─────────────┘  └─────────────┘  └─────────────────────────┘  │
│  ─────────────────────────────────────────────────────────────  │
│                    overlayfs merged view                        │
│  ─────────────────────────────────────────────────────────────  │
│  ┌─────────────────────────────────────────────────────────────┐│
│  │              SquashFS rootfs (read-only)                    ││
│  │              Delivered via TFTP at boot                     ││
│  └─────────────────────────────────────────────────────────────┘│
└─────────────────────────────────────────────────────────────────┘
```

## Directory Structure

```
.
├── README.md              # This file
├── Dockerfile             # Cross-build environment (x86 + QEMU)
├── Makefile               # Build entrypoint
├── src/
│   ├── config/
│   │   └── netboot-kiosk.yaml    # rpi-image-gen profile
│   ├── layer/
│   │   └── kiosk.yaml            # Custom kiosk layer
│   ├── assets/
│   │   └── rootfs-overlay/       # Files copied into rootfs
│   └── initramfs/
│       └── netboot-init          # Initramfs init script
├── scripts/
│   ├── build.sh           # Main build script
│   ├── publish-tftp.sh    # Sync dist/ to TFTP server
│   └── init-overlay.sh    # Create per-device NFS directories
└── dist/                  # Build outputs (gitignored)
    ├── rootfs.squashfs
    ├── initramfs.img
    ├── version.txt
    └── tftp/
        ├── pi4/           # Pi 4 firmware/kernel
        ├── pi5/           # Pi 5 firmware/kernel
        └── shared/        # Shared rootfs, initramfs
```

### Directory Purposes

| Directory | Purpose |
|-----------|---------|
| `src/config/` | rpi-image-gen configuration YAML files |
| `src/layer/` | Custom layers (kiosk functionality) |
| `src/assets/` | Static files to overlay onto rootfs |
| `src/initramfs/` | Initramfs scripts for netboot |
| `scripts/` | Build and deployment automation |
| `dist/` | Build outputs (gitignored) |

## Prerequisites

### For Full Rootfs Build (Native Linux)

The `rpi-image-gen` tool requires native Linux with user namespace support:

- **Raspberry Pi** running Raspberry Pi OS (recommended)
- **Linux VM** (Debian/Ubuntu) with `podman` and `bdebstrap`
- ~10GB disk space

```bash
# On Debian/Ubuntu, install rpi-image-gen dependencies:
git clone https://github.com/raspberrypi/rpi-image-gen.git
cd rpi-image-gen && ./install_deps.sh
```

### For Boot Files Only (Docker on any OS)

If you only need firmware, kernel, and boot configuration:

- Docker
- GNU Make
- ~2GB disk space

## Building

### Configuration

Edit `config.env` to set your parameters:

```bash
KIOSK_URI_BASE := http://your-kiosk-url.example.com/
TFTP_SERVER := 10.0.254.69
NFS_SERVER := 10.0.1.2
```

### Quick Start

```bash
# Build boot files via Docker (works on macOS/Windows/Linux)
make build

# Full build on native Linux (creates complete rootfs)
make build-host

# Or use GitHub Actions for automated builds (recommended)
git push  # Triggers .github/workflows/build.yml
```

### Build Modes

| Mode | Command | Rootfs | Firmware | Requirements |
|------|---------|--------|----------|--------------|
| Docker | `make build` | Placeholder | ✓ | Docker |
| Native | `make build-host` | Full | ✓ | Linux + rpi-image-gen |
| GitHub Actions | `git push` | Full | ✓ | GitHub repository |

The Docker build creates all boot files (firmware, kernel, DTBs, config.txt, cmdline.txt) but uses a placeholder rootfs. For a production deployment with full rootfs, use GitHub Actions or run `make build-host` on native Linux.

### What's in the Rootfs?

See [docs/ROOTFS.md](docs/ROOTFS.md) for detailed information about:
- Package list and sources
- Custom files and scripts
- How to customize the rootfs
- Build process internals

### Build Targets

| Target | Description |
|--------|-------------|
| `make build` | Full build (requires `KIOSK_URI_BASE`) |
| `make docker-build` | Build the Docker build environment |
| `make clean` | Remove build artifacts |
| `make publish TFTP_ROOT=/srv/tftp` | Sync to TFTP server |

### Required Build Parameters

| Parameter | Description | Example |
|-----------|-------------|---------|
| `KIOSK_URI_BASE` | Base URL for kiosk browser | `https://app.example.com/display` |

### Optional Build Parameters

| Parameter | Default | Description |
|-----------|---------|-------------|
| `PI_GENERATIONS` | `pi4 pi5` | Space-separated list of Pi generations |
| `TFTP_ROOT` | `/srv/tftp` | Target TFTP directory for publish |
| `NFS_ROOT` | `/srv/nfs/kiosk` | NFS export root for overlays |

## Netboot Architecture

### What is Served via TFTP

The TFTP server provides all files needed for network boot:

```
/srv/tftp/
├── pi4/
│   ├── bootcode.bin          # Stage 2 bootloader (Pi 4 only)
│   ├── start4.elf            # GPU firmware
│   ├── fixup4.dat            # GPU firmware fixup
│   ├── bcm2711-rpi-4-b.dtb   # Device tree
│   ├── overlays/             # Device tree overlays
│   ├── kernel8.img           # Linux kernel (arm64)
│   ├── config.txt            # Boot configuration
│   └── cmdline.txt           # Kernel command line
├── pi5/
│   ├── start4.elf            # GPU firmware (Pi 5 uses start4)
│   ├── fixup4.dat
│   ├── bcm2712-rpi-5-b.dtb
│   ├── overlays/
│   ├── kernel_2712.img       # Pi 5 kernel
│   ├── config.txt
│   └── cmdline.txt
└── shared/
    ├── rootfs.squashfs       # Read-only root filesystem
    └── initramfs.img         # Initial RAM filesystem
```

### Boot Sequence

1. **DHCP**: Pi obtains IP, TFTP server address, and boot filename
2. **TFTP Stage 1**: Pi downloads `bootcode.bin` (Pi 4) or uses EEPROM (Pi 5)
3. **TFTP Stage 2**: Downloads `start*.elf`, `config.txt`, kernel, DTB, initramfs
4. **Initramfs**: 
   - Brings up networking via DHCP
   - Downloads `rootfs.squashfs` via TFTP
   - Mounts SquashFS as read-only lower
   - Mounts NFS for overlay upper/work (or tmpfs fallback)
   - Executes `switch_root` into composed filesystem
5. **Systemd**: Normal boot continues, kiosk service starts

### Initramfs Flow

```
┌──────────────────────────────────────────────────────────────┐
│                      initramfs boot                          │
├──────────────────────────────────────────────────────────────┤
│  1. Load kernel modules (network, squashfs, overlay, nfs)    │
│  2. Bring up eth0 via DHCP                                   │
│  3. tftp -g -r shared/rootfs.squashfs $TFTP_SERVER           │
│  4. mount -t squashfs /rootfs.squashfs /lower                │
│  5. mount -t nfs $NFS_SERVER:/kiosk/$SERIAL /overlay         │
│     (fallback: mount -t tmpfs tmpfs /overlay)                │
│  6. mount -t overlay overlay -o lowerdir=/lower,             │
│         upperdir=/overlay/upper,workdir=/overlay/work /newroot│
│  7. switch_root /newroot /sbin/init                          │
└──────────────────────────────────────────────────────────────┘
```

### Immutable vs Writable Paths

| Path | Type | Notes |
|------|------|-------|
| `/` (base) | SquashFS (immutable) | All system files |
| `/tmp` | tmpfs | Cleared on reboot |
| `/var/tmp` | tmpfs | Cleared on reboot |
| `/var/log` | tmpfs or overlay | Logs lost on reboot unless NFS |
| `/etc/machine-id` | overlay | Persisted per-device on NFS |
| `/var/lib/chromium` | overlay | Browser state persisted on NFS |

## Multi-Generation Pi Support

### TFTP Tree Structure

Each Pi generation has its own firmware/kernel subtree:

```
tftp/
├── pi4/     # BCM2711-based devices
├── pi5/     # BCM2712-based devices
└── shared/  # Common rootfs (arm64, works on all)
```

### DHCP Configuration

The Pi's network boot uses DHCP Option 66 (TFTP server) and Option 67 (boot filename).

**Approach 1: Separate DHCP Scopes**

Create separate DHCP scopes for each Pi generation based on MAC address prefixes:
- Pi 4: `dc:a6:32:*`, `e4:5f:01:*`
- Pi 5: `d8:3a:dd:*`, `2c:cf:67:*`

```
# Example dnsmasq configuration
dhcp-match=set:pi4,60,PXEClient:Arch:00000:UNDI:002001
dhcp-boot=tag:pi4,pi4/bootcode.bin

dhcp-match=set:pi5,60,PXEClient:Arch:00011:UNDI:003000
dhcp-boot=tag:pi5,pi5/config.txt
```

**Approach 2: ProxyDHCP (Separate PXE Server)**

Run a ProxyDHCP server (e.g., dnsmasq in proxy mode) that responds to PXE requests without interfering with your main DHCP server:

```bash
dnsmasq --port=0 --dhcp-range=192.168.1.0,proxy \
        --pxe-service=0,"Raspberry Pi 4",pi4/bootcode.bin \
        --pxe-service=0,"Raspberry Pi 5",pi5/start4.elf
```

**Approach 3: Serial-Based Directory**

Configure Pi EEPROM to request boot files from a directory matching its serial:

```bash
# On each Pi, set EEPROM config:
TFTP_PREFIX=2  # Use serial number as directory prefix
```

Then structure TFTP as:
```
tftp/
├── 10000000abcd1234/  # Symlink or copy to pi4/
├── 1000000012345678/  # Symlink or copy to pi5/
└── shared/
```

## Kiosk Behavior

### Display Configuration

The kiosk launcher:
1. Reads the Pi serial from `/proc/cpuinfo`
2. Enumerates connected displays via `wlr-randr` or compositor environment
3. Constructs the final URL with query parameters

### URL Construction

Given `KIOSK_URI_BASE=https://app.example.com/display`:

```
https://app.example.com/display?pi=10000000abcd1234&outputs=HDMI-A-1,HDMI-A-2
```

### Crash Recovery

The kiosk service uses systemd's restart policy:
- `Restart=always`
- `RestartSec=5`
- `StartLimitIntervalSec=60`
- `StartLimitBurst=5`

After 5 crashes in 60 seconds, systemd stops restarting (prevents boot loops).

## Deployment

### Publishing to TFTP

```bash
# Sync build outputs to TFTP server
make publish TFTP_ROOT=/srv/tftp

# Or directly:
./scripts/publish-tftp.sh /srv/tftp
```

### Initializing Per-Device NFS Overlays

```bash
# Create overlay directories for a new device
./scripts/init-overlay.sh 10000000abcd1234

# With custom NFS root
NFS_ROOT=/exports/kiosk ./scripts/init-overlay.sh 10000000abcd1234
```

This creates:
```
/srv/nfs/kiosk/10000000abcd1234/
├── upper/     # Overlay upper directory
├── work/      # Overlay work directory
└── identity/  # Optional: SSH keys, machine-specific config
```

### NFS Export Configuration

```bash
# /etc/exports
/srv/nfs/kiosk  *(rw,sync,no_subtree_check,no_root_squash)
```

## Troubleshooting

### Build Issues

**QEMU not available:**
```bash
docker run --rm --privileged multiarch/qemu-user-static --reset -p yes
```

**Out of disk space:**
```bash
make clean
docker system prune -a
```

### Boot Issues

**Pi not getting DHCP:**
- Check DHCP server logs
- Verify Pi is set to network boot in EEPROM

**TFTP timeout:**
- Verify TFTP server is running
- Check firewall allows UDP port 69
- Test with: `tftp $SERVER -c get pi4/config.txt`

**Kernel panic / no root:**
- Verify initramfs includes required modules
- Check kernel cmdline has correct TFTP server IP

### Runtime Issues

**Kiosk not starting:**
```bash
journalctl -u kiosk.service
```

**Display not detected:**
```bash
wlr-randr  # List outputs
```

## License

See individual component licenses:
- rpi-image-gen: BSD-3-Clause
- Raspberry Pi firmware: Proprietary (redistributable)
