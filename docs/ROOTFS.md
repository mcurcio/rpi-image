# Rootfs Contents and Sources

## What's in the Rootfs?

The rootfs is a **SquashFS image** containing a minimal Debian Trixie (testing) arm64 system customized for kiosk operation.

### Base System Packages

Installed via `rpi-image-gen` layers:

- **Base**: Debian trixie-minbase (minimal Debian system)
- **Systemd**: systemd, dbus, udev
- **Networking**: NetworkManager, openssh-server
- **Raspberry Pi specific**: firmware, device trees, kernel modules
- **User management**: Default `pi` user with sudo access

### Kiosk-Specific Packages

Defined in `src/layer/kiosk.yaml`:

```yaml
packages:
  - cage          # Wayland kiosk compositor
  - chromium      # Web browser
```

### Custom Files

Files from `src/assets/rootfs-overlay/` are copied into the rootfs:

| Source | Destination | Purpose |
|--------|-------------|---------|
| `src/assets/rootfs-overlay/usr/local/bin/kiosk-launcher` | `/usr/local/bin/kiosk-launcher` | Detects displays, constructs URL, launches Chromium |
| `src/assets/rootfs-overlay/etc/systemd/system/kiosk.service` | `/etc/systemd/system/kiosk.service` | Systemd unit that starts the kiosk on boot |

### Runtime Configuration

Generated during build (from `src/layer/kiosk.yaml` hooks):

- **Kiosk user**: Unprivileged user `kiosk` (member of video, audio, input, render groups)
- **Systemd service**: `kiosk.service` enabled to start at boot
- **Tmpfs mounts**: `/tmp`, `/var/tmp`, `/var/log` mounted as tmpfs (cleared on reboot)
- **Kiosk config**: `/etc/kiosk/uri_base` contains `KIOSK_URI_BASE` from build time

## Source Files

### 1. Layer Definition: `src/layer/kiosk.yaml`

This is the **primary source** for rootfs customization. It defines:

- Package list (cage, chromium)
- Customize hooks that run during rootfs build:
  - Create kiosk user
  - Install systemd service
  - Configure tmpfs mounts
  - Write kiosk configuration

**View the layer**:
```bash
cat src/layer/kiosk.yaml
```

### 2. Kiosk Launcher: `src/assets/rootfs-overlay/usr/local/bin/kiosk-launcher`

Bash script that:
- Reads Pi serial from `/proc/cpuinfo`
- Detects connected displays
- Constructs URL: `${KIOSK_URI_BASE}?pi=${SERIAL}&outputs=${DISPLAYS}`
- Launches Chromium in kiosk mode under Cage compositor

**View the launcher**:
```bash
cat src/assets/rootfs-overlay/usr/local/bin/kiosk-launcher
```

### 3. Systemd Service: `src/assets/rootfs-overlay/etc/systemd/system/kiosk.service`

Systemd unit that:
- Starts after network is online
- Runs as `kiosk` user
- Sets up Wayland environment
- Executes `kiosk-launcher`
- Restarts on failure

**View the service**:
```bash
cat src/assets/rootfs-overlay/etc/systemd/system/kiosk.service
```

### 4. Initramfs: `src/initramfs/netboot-init`

Init script for the initramfs that:
- Loads kernel modules (network, squashfs, overlay, nfs)
- Brings up networking via DHCP
- Downloads rootfs.squashfs via TFTP
- Mounts NFS overlay (or tmpfs fallback)
- Switches to the new root

**View the init script**:
```bash
cat src/initramfs/netboot-init
```

### 5. rpi-image-gen Config: `src/config/netboot-kiosk.yaml`

Top-level configuration that:
- Includes base system (trixie-minbase)
- Specifies device (pi5, pi4)
- Includes our custom `kiosk` layer
- Sets image parameters (size, name)

**View the config**:
```bash
cat src/config/netboot-kiosk.yaml
```

## How Often Will It Change?

### Rarely Changes (Stable)

- **Base system packages**: Only update when Debian releases security updates
- **Kiosk architecture**: The overlay/netboot model is stable
- **Systemd service structure**: Unlikely to change

### Occasionally Changes (As Needed)

- **Kiosk launcher logic**: When you need to change URL parameters or display detection
- **Package list**: When you need additional software (fonts, codecs, utilities)
- **Chromium flags**: When you need different browser behavior

### Frequently Changes (During Development)

- **KIOSK_URI_BASE**: Changes per deployment environment
- **Network configuration**: TFTP/NFS server IPs
- **Overlay paths**: NFS mount points

## Build Process

The rootfs is built by `rpi-image-gen` which:

1. **Bootstraps** a minimal Debian arm64 system using `mmdebstrap`
2. **Applies layers** in order:
   - Base system (essential packages)
   - Raspberry Pi device layer (firmware, kernel)
   - Systemd layer (init system)
   - Network layer (NetworkManager, SSH)
   - **Our kiosk layer** (`src/layer/kiosk.yaml`)
3. **Runs hooks** from each layer:
   - Install packages
   - Configure system
   - Copy overlay files
   - Enable services
4. **Generates image** as SquashFS

## Viewing the Built Rootfs

After a successful build:

```bash
# Extract the SquashFS to inspect
mkdir -p /tmp/rootfs-inspect
sudo unsquashfs -d /tmp/rootfs-inspect dist/tftp/shared/rootfs.squashfs

# View installed packages
ls /tmp/rootfs-inspect/usr/bin/
ls /tmp/rootfs-inspect/etc/systemd/system/

# Check kiosk files
cat /tmp/rootfs-inspect/etc/kiosk/uri_base
cat /tmp/rootfs-inspect/etc/systemd/system/kiosk.service
ls -la /tmp/rootfs-inspect/usr/local/bin/kiosk-launcher
```

## Customizing the Rootfs

To modify what goes into the rootfs:

### Add Packages

Edit `src/layer/kiosk.yaml`:
```yaml
packages:
  - cage
  - chromium
  - fonts-noto-cjk  # Add CJK font support
  - pulseaudio      # Add audio support
```

### Add Files

Place files in `src/assets/rootfs-overlay/`:
```bash
# Example: Add custom wallpaper
mkdir -p src/assets/rootfs-overlay/usr/share/backgrounds/
cp my-wallpaper.jpg src/assets/rootfs-overlay/usr/share/backgrounds/
```

### Run Custom Setup

Add customize hooks to `src/layer/kiosk.yaml`:
```yaml
customize-hooks:
  - 'echo "custom config" > $1/etc/my-config'
  - 'chroot $1 systemctl enable my-service'
```

### Change Kiosk Behavior

Edit `src/assets/rootfs-overlay/usr/local/bin/kiosk-launcher` to modify:
- URL construction
- Display detection
- Chromium flags
- Error handling

## Summary

| Component | Source | Changes Frequency |
|-----------|--------|-------------------|
| Package list | `src/layer/kiosk.yaml` | Occasional |
| Kiosk launcher | `src/assets/rootfs-overlay/usr/local/bin/kiosk-launcher` | Frequent (dev) |
| Systemd service | `src/assets/rootfs-overlay/etc/systemd/system/kiosk.service` | Rare |
| Initramfs | `src/initramfs/netboot-init` | Rare |
| Build config | `src/config/netboot-kiosk.yaml` | Rare |
| Network params | `config.env` | Per deployment |

**Key insight**: Most customization happens in `src/layer/kiosk.yaml` and `src/assets/rootfs-overlay/`. The base system rarely needs changes.
