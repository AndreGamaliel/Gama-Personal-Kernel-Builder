# Gama-Personal-Kernel-Builder (`JustTheTip`)

Reproducible, **GKI KMI-safe** custom kernel build system for **Xiaomi POCO F7 / Redmi Turbo 4 Pro (`onyx`, SM8735)** targeting **HyperOS 3 / 4 (A15–A16)** on **ACK `android15-6.6-lts` merged with Linux `6.6.166`**.

Every build is automatically verified against the official ACK `android/abi_gki_aarch64.stg` symbol table (**`9,370+` vmlinux KMI CRCs matched, `mismatched=0`**, `module_layout = 0x4e276f37`) so all **600/600** stock Xiaomi/Qualcomm `vendor_boot`, `vendor_dlkm` (including native Qualcomm WALT, Adreno GPU, Wi-Fi, camera, and MIGT/WildBoost), and `system_dlkm` modules load cleanly out of the box.

---

## Kernel Features (`6.6.166-JustTheTip`)

### Core, Compiler & KMI Compatibility
- **Base:** ACK `android15-6.6-lts` merged with upstream **Linux `6.6.166`** (GKI KMI-safe) via [`AndreGamaliel/JustTheTip-6.6`](https://github.com/AndreGamaliel/JustTheTip-6.6)
- **KMI Safety:** Preserves `module_layout = 0x4e276f37`, stock kCFI/hardening, and all GKI `vmlinux` exports (`patches/05-gki-protect-no-module-exports.patch`)
- **Compiler & Microarchitecture Tuning:** Clang **Full LTO** (default in GitHub Actions CI; `--lto thin` default locally for 8 GB hosts) + `-mtune=cortex-a720` (tuned for SM8735's Cortex-X4 + 7× Cortex-A720)
- **Timer & Crypto:** `300Hz` (`CONFIG_HZ=300`, clean 60/90/120 Hz frame alignment), `CONFIG_CRYPTO_LZ4HC=y`, `CONFIG_CRYPTO_ZSTD=y`, `CONFIG_CRYPTO_AES_ARM64_CE_CCM=y`

### CPU Scheduler: BORE `v7.0.4` + HyperOS WildBoost Auto-Trigger + QS Tile
- **BORE CPU Scheduler `v7.0.4` (GKI KMI-Safe):** Backported from `firelzrd/bore-scheduler` using `ANDROID_KABI_USE(3, struct bore_ctx *bore)` + dedicated `kmem_cache` (`bore_ctx_cachep`), including Linux 6.6 `RUN_TO_PARITY` slice-cancellation fix (`patches/99h-backport-bore-7.0.4-gki.patch`).
  - **Boots OFF (`kernel.sched_bore=0`)** by default with `static_branch_unlikely` hardware-NOP fast paths (zero overhead when idle, staying on stock EEVDF + native Qualcomm WALT).
- **Auto-Installed Boot Tuning & WildBoost Watcher (`/data/adb/service.d/99-justthetip-tuning.sh`):**
  - Automatically installed by the AnyKernel3 flasher (with ARM64 busybox tools for OrangeFox recovery compatibility).
  - Applies **ADIOS**, UFS tuning (`128 KB` RA, `iostats=0`), **BBRv3 + `fq`**, TFO/ECN, `le9uo`, and upgrades `zram0` to `lz4hc`/`zstd` while preserving HyperOS's 12 GB disksize.
  - Runs a single-instance, zero-wakelock **HyperOS WildBoost / Game Turbo watcher** reading `/data/adb/justthetip_bore.mode` (`auto` | `on` | `off`):
    - **`auto`:** Automatically enables `sched_bore=1` when HyperOS WildBoost activates (`gb_boosting=1`), and returns to `0` when you exit the game or turn the screen off (pure backlight sysfs check, zero binder IPC while screen is off).
    - **`on` / `off`:** Forces BORE on or off without clashing with the watcher.
- **Optional Headless Quick Settings Tile APK (`bore-tile/`, `v1.1.0`, ~17 KB, Root):**
  - No GUI and hidden from the app drawer (visible in Settings → Apps & KernelSU-Next Manager).
  - 3-state Control Center tile cycling **`Auto`** (`bolt + A`) → **`Enable`** (solid `bolt`, active) → **`Disable`** (slashed `bolt`, inactive) with dynamic labels and tap Toast feedback.

### Root, Stealth & Containers
- **KernelSU-Next (`ksunext` variant):** Built-in `pershoot/KernelSU-Next` (`dev-susfs`, UAPI v6) + **SuSFS `v2.4.0`** (`simonpunk/susfs4ksu`, includes 6.6 `seccomp_filter_release` fix) — *or build `vanilla` for no root*
- **NoMount `v2.4.0` (Built-in):** `CONFIG_NOMOUNT=y` (`maxsteeel/nomount`, staged in `fs/nomount/`) — pair with the matching NoMount `v2.4.0` metamodule in KernelSU-Next
- **Droidspaces Built-in (GKI KMI-Safe):** Full container namespaces & IPC (`SYSVIPC` via `ANDROID_KABI_RESERVE(6..8)` padding in `patches/07-droidspaces-sysvipc-kabi.patch`, `POSIX_MQUEUE`, `IPC/PID/UTS/NET/USER_NS`, `DEVTMPFS`, `OVERLAY_FS`, `TMPFS_POSIX_ACL/XATTR`, `MACVLAN`, `IP6_NF_NAT`, `IP_SET`, `NETFILTER_XT_*`)

### Gaming, Memory, I/O, Networking & Power
- **NTSync (`/dev/ntsync`):** Mainline Linux 6.14 NT synchronization driver for Winlator / Wine / Proton (`patches/20-ntsync-mainline.patch`)
- **ADIOS `v3.3.0` I/O Scheduler:** Adaptive Deadline `blk-mq` scheduler set as **default** (`patches/50-adios-3.3.0.patch`, `CONFIG_MQ_IOSCHED_DEFAULT_ADIOS=y`)
- **In-Kernel `lib/zstd` `v1.5.7`:** Upgraded from 6.6's stock `v1.5.2` (`patches/99g-backport-zstd-1.5.7.patch`, KMI-safe) for faster ZRAM & SquashFS compression
- **Kcompressd `v0.5`:** Offloads ZRAM compression out of `kswapd` to dedicated kthreads (`patches/60-kcompressd-0.5-gki.patch`)
- **le9uo `v1.15b` Working-Set Protection:** Enabled by **default** (`vm.workingset_protection=1`, `patches/70-le9uo-1.15b.patch`)
- **TCP BBRv3 + `fq` Default + CAKE + TTL/HL:** KABI-safe Google BBRv3 (`patches/80-bbr3-gki-kabi.patch`), `fq` default qdisc, `CAKE`, and TTL/Hop-Limit netfilter targets
- **TCP Brutal:** Official `apernet/tcp-brutal` (`v2.0.2`) built-in (`addons/tcp_brutal/`)
- **Full Gamepad Suite & USB HID Gadget:** Xbox (`xpad` + FF/LEDs), PlayStation & DS4 clone calibration fix (`patches/85-hid-ds4-clones.patch`), Sony, Nintendo Switch, Steam, Microsoft, Logitech HID++, and `CONFIG_USB_CONFIGFS_F_HID=y`
- **OTG, Network & Container Filesystems:** `CIFS`/`SMB3` (with XATTR & POSIX), `NTFS3` (R/W + LZX/Xpress + POSIX ACL), `SquashFS` (`ZSTD` + `LZ4`), and `FUSE` built-in
- **Baseband Guard:** Built-in LSM (`vc-teahouse/Baseband-guard`, automatically appended to `CONFIG_LSM`)
- **Re:Kernel:** Binder/signal netlink hooks (`/proc/rekernel/`) with `__GENKSYMS__` KMI guard (`scripts/lib/rekernel.sh`)
- **Boeffla Wakelock Blocker `v1.1.0`:** GKI KMI-safe runtime wakelock blocker (`/sys/class/misc/boeffla_wakelock_blocker/`, `addons/boeffla_wl_blocker/`)

### Upstream Performance Backports (`patches/90*–99*`, all KMI-safe)
1. **ARM64 4-way PMULL CRC32 / CRC32C** (`fc7454107d1b`, `b98b23e19492`, `a6478d69cf56`)
2. **RCU Lazy enabled by default** + **RCU NOCB barrier removal** (`7562eed272b4`)
3. **epoll:** Batched `kfree_rcu()` in `__ep_remove()` (`0611a640e60a`)
4. **Swap readahead:** VMA window underflow fix (`653ea80e666b`) + single folio allocation (`1d3440305e07`)
5. **EROFS:** Skip unnecessary `readmore` I/O on fragment maps (`334c0e493c2a`)
6. **F2FS:** `kfree()` fast path (`e9705c61b1db`) + tracepoint cleanup (`95d7c508b212`)
7. **fd fast path:** O(1) word-scan fast path in `find_next_fd()` (`0c40bf47cf2d`)
8. **Pipe fast path:** Avoid spurious writer wakeups in `pipe_read()` while full (`aaec5a95d596`)
9. **COW / MM LRU drain:** Remove redundant `lru_add_drain()` calls (`1aa43598c03b`) + refcount pre-check
10. **EEVDF backports:** `PLACE_LAG` zero-vlag fastpath (`4423af84b297`) + prioritize eligible task migration (`873199d27bb2`)
11. **MGLRU backports:** Reset LRU tier bits on activate (`f1001f3d3b68`) + `try_to_inc_min_seq()` early return (`526660b950a4`)
12. **`lib/zstd` `v1.5.7` upgrade** (`65d1f5507ed2`, GKI KMI-safe)
13. **BORE CPU Scheduler `v7.0.4`** (GKI KMI-safe, boots OFF)

---

## Building via GitHub Actions (Recommended for Full LTO)

Two ready-to-run `workflow_dispatch` pipelines are included under `.github/workflows/`:

1. **Kernel Build (`.github/workflows/build.yml`):**
   - Builds `ksunext`, `vanilla`, or `both` with **Full LTO** (adds a 12 GB swapfile on the runner), `300 Hz`, `-mtune=cortex-a720`, runs the full GKI KMI CRC gate, and uploads flashable AnyKernel3 `.zip` + `.sha256` artifacts.
2. **BORE Quick Settings Tile APK (`.github/workflows/build-bore-tile.yml`):**
   - Zero-Gradle Android SDK build (`aapt2` + `javac` + `d8` + `zipalign` + `apksigner`) producing the signed ~17 KB `JustTheTip-BORE-Tile-v1.1.0.apk` in ~15 seconds.

---

## Quick Start (Local Linux Build)

### 0. Clone This Builder Repo
```bash
git clone https://github.com/AndreGamaliel/Gama-Personal-Kernel-Builder.git
cd Gama-Personal-Kernel-Builder
```

### 1. Install Host Dependencies

**Arch Linux:**
```bash
sudo pacman -S --needed base-devel bc ccache clang dtc git jq lld llvm openssl pahole patch perl python rsync unzip zip zstd
```

**Debian / Ubuntu:**
```bash
sudo apt-get update && sudo apt-get install -y \
  bc bison build-essential ccache clang curl device-tree-compiler dwarves flex \
  git jq libelf-dev libssl-dev lld llvm lz4 patch perl python3 rsync unzip zip zstd
```

Verify your environment:
```bash
./scripts/check_env.sh
```

### 2. Fetch Pinned Sources
Downloads `AndreGamaliel/JustTheTip-6.6` (`6.6.166`), KernelSU-Next (`dev-susfs`), SuSFS `v2.4.0`, Baseband Guard, NoMount `v2.4.0`, and AnyKernel3 (`master` + `arm64-tools`) into `.build/`:
```bash
./scripts/fetch_sources.sh
```

### 3. Build & Package
Optional fast dry-run (applies all 29 patches, addons, and Kconfig without compiling):
```bash
./scripts/local_build.sh ksunext --patch-only
```

Full build + `System.map` verification + GKI KMI gate + AnyKernel3 zip:
```bash
# Built-in KernelSU-Next + SuSFS + NoMount:
./scripts/local_build.sh ksunext

# No-root variant:
./scripts/local_build.sh vanilla
```

#### Useful Options
```bash
./scripts/local_build.sh ksunext \
  --clang system \          # system | neutron | aosp | cirrus | weebx | zyc
  --name -JustTheTip \
  --lto thin \              # thin (default) | full (needs 16+ GB RAM) | none
  --hz 300 \                # 300 (default) | 250 | 500 | 1000 | 100
  --jobs "$(nproc)"
```
Feature toggles: `--no-droidspaces`, `--no-nomount`, `--no-rekernel`, `--no-bbg`, `--no-boeffla`, `--clean`, `--patch-only`.

---

## Flashing Notes (POCO F7 `onyx` / HyperOS 3–4)
1. **Back up stock `boot.img`** (and `init_boot.img` if switching from LKM root).
2. Flash the zip in **OrangeFox recovery** or a kernel flasher (flashes `boot` only; automatically installs `/data/adb/service.d/99-justthetip-tuning.sh` when `/data/adb` is accessible).
3. For the `ksunext` variant, install a matching **KernelSU-Next Manager APK** (`dev-susfs`, UAPI v6) and the **NoMount `v2.4.0`** metamodule zip.
4. *(Optional — BORE Quick Settings Tile)*: Install `JustTheTip-BORE-Tile-v1.1.0.apk`, grant root to **JustTheTip BORE** in KernelSU-Next Manager → Superuser, then add the **BORE** tile from **Control Center → Edit**.

---

## Repository Layout
- `sources.lock` — Pinned upstream repos, branches, and commit SHAs (`6.6.166`, NoMount `v2.4.0`, etc.)
- `patches/` — Zero-fuzz patch series (`patches/series`, `05`–`99h`)
- `addons/` — Self-contained kernel addons (`tcp_brutal`, `boeffla_wl_blocker`)
- `configs/` — Modular GKI KMI-safe Kconfig fragments (`base`, `droidspaces`, `nomount`, `ksunext_susfs`)
- `scripts/` — `check_env.sh`, `fetch_sources.sh`, `setup_clang.sh`, `local_build.sh`, `lib/rekernel.sh`
- `anykernel/` — POCO F7 (`onyx`) AnyKernel3 installer + embedded `99-justthetip-tuning.sh` (boot tuning + WildBoost watcher)
- `bore-tile/` — Zero-Gradle headless 3-state Android Quick Settings Tile APK source
- `.github/workflows/` — GitHub Actions CI workflows (`build.yml`, `build-bore-tile.yml`)

---

## Disclaimer
- Full AI Build; Gemini Neon 4
- Tested on POCO F7 (ID Variant) by **@penjualgorengan**

## Credits
- All upstream Linux Kernel, Android Common Kernel (ACK), and community patch developers & maintainers (including `firelzrd` for BORE/ADIOS/Kcompressd/le9uo, `DumpC2J-Builder`, `LuminaireKernel-6.6`, `poco-f7-kernel`, `Droidspaces-OSS`, `KernelSU-Next`, `susfs4ksu`, `nomount`, `tcp-brutal`, `Baseband-guard`, `Boeffla`, and `AnyKernel3`).
