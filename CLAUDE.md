# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo produces

A netboot tree for Raspberry Pi 4/5 kiosks: a read-only SquashFS rootfs (Debian trixie arm64, Chromium under the Cage Wayland compositor), a busybox initramfs, and per-generation firmware/kernel/`config.txt`/`cmdline.txt`. Output lands in `dist/tftp/{pi4,pi5,shared}` and is rsynced to a TFTP server. At boot the initramfs fetches the squashfs over TFTP and stacks a per-device NFS overlay on it (tmpfs fallback).

There are no tests and no linter. The only gate is a build that produces a real rootfs (see "Silent degradation" below).

## Commands

Everything is bash + GNU Make. `config.env` (Make syntax, `KEY := value`, not committed) is `-include`d by the Makefile and its values are exported to the scripts. `scripts/build.sh` deliberately does **not** source `config.env`; it reads env vars only.

```bash
make build            # Docker build: firmware + boot files, placeholder rootfs (macOS/Windows OK)
make build-host       # Native Linux with rpi-image-gen on PATH: full rootfs (what CI runs)
make build-podman-native  # macOS: rsyncs the tree into the podman VM and builds there
make publish TFTP_ROOT=/srv/tftp          # rsync --delete dist/tftp -> target (DRY_RUN=1 to preview)
make init-overlay SERIAL=10000000abcd1234 # create $NFS_ROOT/<serial>/{upper,work,identity}; prompts if it exists
make clean            # rm -rf dist/ work/
./scripts/download-firmware.sh   # fetch firmware into firmware/ (gitignored, unpinned master)
./scripts/setup-build-env.sh     # clone rpi-image-gen to /opt and run its install_deps.sh (uses sudo)
```

Required env for `build.sh`: `KIOSK_URI_BASE` (must match `^https?://`), `TFTP_SERVER`, `NFS_SERVER`. Note the Makefile's `check-params` only validates `KIOSK_URI_BASE`; a missing `TFTP_SERVER`/`NFS_SERVER` fails inside `build.sh`. CI (`.github/workflows/build.yml`) hardcodes all of these in its `env:` block rather than reading `config.env`.

## Build pipeline (`scripts/build.sh`)

`validate_env -> prepare_dirs -> build_rootfs -> create_squashfs -> build_initramfs -> copy_boot_files -> create_version_stamp`.

- `build_rootfs` runs `rpi-image-gen build -S src -B work -c netboot-kiosk.yaml -- IGconf_kiosk_uri_base=...`. `-S src` means rpi-image-gen discovers `src/config/netboot-kiosk.yaml` and `src/layer/kiosk.yaml` by directory convention.
- `create_squashfs` globs `work/image-*/rootfs.tar*` or `work/**/rootfs` for the output; the expected path is marked PLACEHOLDER in the script and has not been confirmed against real rpi-image-gen output.
- `build_initramfs` copies the **host's** busybox and `src/initramfs/netboot-init` as `/init`. It adds no kernel modules (another PLACEHOLDER). The Dockerfile does not install busybox, so a Docker build produces an initramfs with only the init script.
- `copy_boot_files` generates `config.txt` and `cmdline.txt` per generation. `cmdline.txt` is the contract with the initramfs: `netboot.tftp=`, `netboot.nfs=`, `netboot.nfs_path=`, `netboot.overlay=` (and optional `netboot.rootfs=`) are parsed by `parse_cmdline` in `src/initramfs/netboot-init`. Change both sides together.

### Silent degradation

`build.sh` never fails on a missing or broken rootfs. If `rpi-image-gen` is absent or its build fails it writes a stub tree (`create_minimal_rootfs`), and if no output is found it squashes a one-file placeholder. The build still reports success. To tell what you got, inspect `dist/version.txt` and look for `etc/kiosk-build-info` inside the squashfs (present only in the stub). CI's artifact size in the step summary is the practical signal.

## Two kiosk definitions that do not agree

This is the main trap in the repo. There are two independent implementations of "the kiosk", and only one is used by each build path:

| | rpi-image-gen layer (full build) | rootfs-overlay (stub build only) |
|---|---|---|
| Files | `src/layer/kiosk.yaml`, `src/layer/kiosk.service.tpl` | `src/assets/rootfs-overlay/{etc/systemd/system/kiosk.service, usr/local/bin/kiosk-launcher}` |
| Who copies it in | rpi-image-gen `customize-hooks` (`envsubst` the `.tpl` into `/etc/systemd/system`, then `enable-units`) | only `create_minimal_rootfs` in `build.sh` |
| Runs as | `$IGconf_device_user1` (the base layer's user), `XDG_RUNTIME_DIR=/home/<user>` | a `kiosk` user (uid 1000 assumed) that nothing creates |
| URL | `$IGconf_kiosk_url` baked into `ExecStart`, plus a hardcoded second tab `https://time.is/London` | read at runtime from `/etc/kiosk/uri_base`, then `?pi=<serial>&outputs=<drm outputs>` appended |

Consequences to keep in mind:
- The layer never copies `src/assets/rootfs-overlay/` and never writes `/etc/kiosk/uri_base`; `docs/ROOTFS.md` describes the layer as if it did. Treat the docs as intent, not as what the build does.
- The layer's variable is `kiosk_url` (`X-Env-VarPrefix: kiosk` + `X-Env-Var-url`), so the override name is `IGconf_kiosk_url`. `build.sh` passes `IGconf_kiosk_uri_base=`, and `netboot-kiosk.yaml` sets `kiosk: url: "${KIOSK_URI_BASE}"`. Confirm which of these rpi-image-gen actually honours before changing URL plumbing.
- Serial/output query parameters and the Chromium flag set exist only in `kiosk-launcher`. To ship them in the real image the layer must install the launcher and the service must call it.

When editing kiosk behaviour, decide which definition is canonical and change that one; do not patch both to drift further.

## rpi-image-gen conventions

- A layer file starts with a `# METABEGIN ... # METAEND` header (name, category, `X-Env-Layer-Requires`, `X-Env-VarPrefix`, `X-Env-Var-*` declarations with validation regex), then a YAML doc with an `mmdebstrap:` block (`packages`, `customize-hooks`). Hooks receive the rootfs path as `$1`; `$BDEBSTRAP_HOOKS/enable-units "$1" <unit>` enables a systemd unit.
- `src/config/netboot-kiosk.yaml` includes `trixie-minbase-ab.yaml` from rpi-image-gen itself and binds the `app` layer slot to `kiosk`. The `kiosk:` top-level key feeds the layer's `X-Env-VarPrefix: kiosk` variables.
- rpi-image-gen is cloned unpinned from `master` in both the Dockerfile (`RPI_IMAGE_GEN_REF` build arg) and `setup-build-env.sh`. Firmware is likewise pulled from `raspberrypi/firmware` master. Expect upstream drift.

## Runtime layout on the Pi

Immutable squashfs lower + overlay upper/work from `$NFS_SERVER:$NFS_PATH/<serial>` (serial from device tree or `/proc/cpuinfo`). `init-overlay.sh` pre-seeds `upper/etc/machine-id` and `upper/var/lib/chromium` so those persist per device. `/tmp`, `/var/tmp`, `/var/log` are intended to be tmpfs. If NFS fails the initramfs falls back to a 512M tmpfs overlay and the device boots stateless.
