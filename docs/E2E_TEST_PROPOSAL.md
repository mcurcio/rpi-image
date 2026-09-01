# End-to-end boot test proposal

Status: proposal, not approved. Written 2026-09-01.

## Goal

Every PR boots the real build artifacts and passes only when the browser
inside the guest requests the kiosk URL with the right query string.
A nightly hardware tier runs the same assertions on a real Pi 4 and Pi 5.

## Assertions (one scenario)

1. Overlay persistence. Host pre-creates `/srv/nfs/kiosk/<serial>/upper`.
   After boot a marker file written by the guest exists there.
   Proves DHCP, TFTP fetch, squashfs, NFS mount, overlayfs, switch_root.
2. Kiosk active. Marker contains `systemctl show kiosk.service` with
   `ActiveState=active`. Proves systemd, unit, user, compositor start.
3. Browser request. Host HTTP server logs one GET with
   `pi=<serial>&outputs=<...>`. Proves launcher, URL construction, Chromium.
4. Stateless fallback. Reboot with NFS export stopped: assertion 3 still
   passes, marker does not appear on host. Proves tmpfs fallback.

Serial is injected by patching the QEMU device tree with `serial-number`.
Guest side: one systemd unit in the layer, gated on `netboot.test=1`,
that waits for kiosk.service, writes the marker, powers off.
Host timeout is the failure mode.

## Topology (QEMU tier)

- Runner: GitHub `ubuntu-24.04-arm` for KVM. Assumption to verify: KVM exposed.
- Network: QEMU user-mode networking. Built-in DHCP and TFTP rooted at
  `dist/tftp`. Guest reaches host at the slirp host address for NFS and HTTP.
  `nfs-kernel-server` on the runner.
- Kernel: Debian trixie `linux-image-arm64`. Pi kernel lacks virtio; QEMU's
  Pi 4 model has no ethernet. Rootfs, initramfs script, layer are identical
  across tiers; only kernel and DTB differ.
- Display: virtio-gpu gives cage a DRM device.

## Hardware tier

Pi 4 and Pi 5 on an isolated VLAN. Self-hosted runner is DHCP, TFTP, NFS,
HTTP. Power-cycle via PoE port or smart plug. Same four assertions.
Only tier covering firmware, EEPROM netboot, Pi kernels, DTBs, config.txt,
GPU, multi-display. Nightly and on demand.

## Blockers (must land before the QEMU tier can pass)

1. Initramfs busybox is copied from the build host. On x86 CI that is an
   x86 binary in an arm64 initramfs. Use arm64 `busybox-static` from the
   Debian suite.
2. Initramfs has no kernel modules. Builder takes kernel version + modules
   dir, copies squashfs/overlay/nfs/net driver, runs depmod. Pi modules
   come from the firmware repo (not fetched today).
3. Reconcile the two kiosk definitions: layer installs the launcher,
   service calls it.
4. Remove silent fallbacks in `scripts/build.sh`.

## Not covered by the QEMU tier

Pi firmware/bootloader, Pi kernels, DTB overlays, config.txt, vc4 GPU,
multi-display enumeration (`outputs=` is a single virtio output).

## Plan

| Step | Effort |
|---|---|
| Spike: Debian kernel + current squashfs in QEMU on arm runner; confirm KVM, NFS, cage on virtio-gpu | 1 day |
| Blockers 1-4 | 2-3 days |
| QEMU tier: harness, guest unit, CI job | 2 days |
| Hardware tier (after bench hardware) | 2-3 days |

Spike first: it retires the KVM and virtio-gpu assumptions. Fallback if
either fails: self-hosted arm64 runner; rest of design unchanged.
