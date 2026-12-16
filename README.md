# Gama-Personal-Kernel-Builder

Local, reproducible, **GKI KMI-safe** custom kernel build system for **Xiaomi POCO F7 / Redmi Turbo 4 Pro (`onyx`, SM8735)** targeting **HyperOS 4 (HOS4)** on **ACK `android15-6.6-lts` (`6.6.165`)**.

Every build is automatically verified against the official ACK `android/abi_gki_aarch64.stg` symbol table (**`9,365 / 9,365` vmlinux KMI CRCs matched**, `module_layout = 0x4e276f37`) so stock HyperOS `vendor_boot`, `vendor_dlkm` (including native Qualcomm WALT), and `system_dlkm` modules load cleanly out of the box.

---

## Kernel Features (`6.6.165-Luminaire-personal`)

### Core & Compatibility
- **Base:** Clean ACK `android15-6.6-lts` (`6.6.165` @ `212c9ae8e217`) via [`AndreGamaliel/LuminaireKernel-6.6`](https://github.com/AndreGamaliel/LuminaireKernel-6.6) (mirror of Google ACK via [`chainonyourdoor/LuminaireKernel-6.6`](https://github.com/chainonyourdoor/LuminaireKernel-6.6))
- **KMI Safety:** Preserves `module_layout = 0x4e276f37`, stock kCFI/hardening, and all `9,365` GKI `vmlinux` exports (`patches/05-gki-protect-no-module-exports.patch`)
- **Timer / LTO / ZRAM:** `300Hz` (`CONFIG_HZ=300`), ThinLTO (`CONFIG_LTO_CLANG_THIN=y`; `--lto full` supported on 16+ GB RAM hosts), `CONFIG_CRYPTO_LZ4HC=y` (`lz4hc` default) + `CONFIG_CRYPTO_ZSTD=y`, `CONFIG_CRYPTO_AES_ARM64_CE_CCM=y`
- **Scheduler & Governor:** Native stock GKI (uses Qualcomm's native `sched-walt` from stock HOS4 `vendor_dlkm`)
- **Bypass Charging:** Handled via root/userspace app (keeps stock HOS4 charging drivers untouched)

### Root, Stealth & Containers
- **KernelSU-Next (`ksunext` variant):** Built-in `pershoot/KernelSU-Next` (`dev-susfs`, `v3.4.2`, UAPI v6) + **SuSFS `v2.4.0`** (`simonpunk/susfs4ksu`) — *or build `vanilla` for no root*
- **NoMount `v2.3.1` (Built-in):** `CONFIG_NOMOUNT=y` (`maxsteeel/nomount`, staged in `fs/nomount/`) — pair with the matching NoMount `v2.3.1` metamodule in KernelSU-Next
- **Droidspaces Built-in (GKI KMI-Safe):** Full container namespaces & IPC (`SYSVIPC` via `ANDROID_KABI_RESERVE(6..8)` padding in `patches/07-droidspaces-sysvipc-kabi.patch`, `POSIX_MQUEUE`, `IPC/PID/UTS/NET/USER_NS`, `DEVTMPFS`, `OVERLAY_FS`, `TMPFS_POSIX_ACL/XATTR`, `MACVLAN`, `IP6_NF_NAT`, `IP_SET`, `NETFILTER_XT_*`)

### Gaming, Memory, I/O, Networking & Power
- **NTSync (`/dev/ntsync`):** Mainline Linux 6.14 NT synchronization driver for Winlator / Wine / Proton (`patches/20-ntsync-mainline.patch`)
- **ADIOS `v3.3.0` I/O Scheduler:** Adaptive Deadline `blk-mq` scheduler set as **default** (`patches/50-adios-3.3.0.patch`, `CONFIG_MQ_IOSCHED_DEFAULT_ADIOS=y`)
- **Kcompressd `v0.5`:** Offloads ZRAM compression out of `kswapd` to dedicated kthreads (`patches/60-kcompressd-0.5-gki.patch`, `vm.kcompressd`)
- **le9uo `v1.15b` Working-Set Protection:** Enabled by **default** (`vm.workingset_protection=1`, `patches/70-le9uo-1.15b.patch`) to protect active UI/app cache under memory pressure
- **TCP BBRv3 + `fq` Default + CAKE + TTL/HL:** KABI-safe Google BBRv3 (`patches/80-bbr3-gki-kabi.patch`), `fq` default qdisc, `CAKE`, and TTL/Hop-Limit netfilter targets (`XT_TARGET_HL`, `IP_NF_TARGET_TTL`, `IP6_NF_TARGET_HL`)
- **TCP Brutal:** Official `apernet/tcp-brutal` built-in (`addons/tcp_brutal/`, auto-configured for BBRv3 `tso_segs`)
- **DS4 Clone Gamepad Fix & USB HID Gadget:** Third-party DualShock 4 clone MAC/calibration fallback (`patches/85-hid-ds4-clones.patch`) + `CONFIG_USB_CONFIGFS_F_HID=y`
- **OTG & Container Filesystems:** `NTFS3` (R/W + LZX/Xpress + POSIX ACL), `SquashFS` (`ZSTD` + `LZ4`), and `FUSE` built-in
- **Baseband Guard:** Built-in LSM (`vc-teahouse/Baseband-guard`, automatically appended to `CONFIG_LSM`)
- **Re:Kernel:** Binder/signal netlink hooks (`/proc/rekernel/`) with `__GENKSYMS__` KMI guard (`scripts/lib/rekernel.sh`)
- **Boeffla Wakelock Blocker `v1.1.0`:** GKI KMI-safe runtime wakelock blocker (`/sys/class/misc/boeffla_wakelock_blocker/`) with zero `struct wakeup_source` ABI changes (`addons/boeffla_wl_blocker/`)

### 11 Upstream Performance Backports (`patches/90*–99*`, all KMI-safe)
1. **ARM64 4-way PMULL CRC32 / CRC32C** (`fc7454107d1b`, `b98b23e19492`, `a6478d69cf56`)
2. **RCU Lazy enabled by default** (`RCU_LAZY_DEFAULT_OFF` unset) + **RCU NOCB barrier removal** (`7562eed272b4`)
3. **epoll:** Batched `kfree_rcu()` in `__ep_remove()` (`0611a640e60a`)
4. **Swap readahead:** VMA window underflow fix (`653ea80e666b`)
5. **Swap readahead:** Single folio allocation in `__read_swap_cache_async()` (`1d3440305e07`)
6. **EROFS:** Skip unnecessary `readmore` I/O on fragment maps (`334c0e493c2a`)
7. **F2FS:** Use `kfree()` fast path instead of `kvfree()` (`e9705c61b1db`)
8. **F2FS:** Remove redundant tracepoint-enabled check on read/write hot paths (`95d7c508b212`)
9. **fd fast path:** O(1) word-scan fast path in `find_next_fd()` (`0c40bf47cf2d`)
10. **Pipe fast path:** Avoid waking writers in `pipe_read()` while pipe is still full (`aaec5a95d596`)
11. **COW / MM LRU drain:** Remove redundant `lru_add_drain()` calls (`1aa43598c03b`) + refcount pre-check in `wp_can_reuse_anon_folio()`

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
Downloads the pinned ACK `android15-6.6-lts` kernel source (`AndreGamaliel/LuminaireKernel-6.6` @ `212c9ae8e217`), KernelSU-Next, SuSFS, Baseband Guard, NoMount `v2.3.1`, and AnyKernel3 into `.build/`:
```bash
./scripts/fetch_sources.sh
```
*(Need to pull directly from upstream instead of the fork? Run `KERNEL_COMMON_URL="https://github.com/chainonyourdoor/LuminaireKernel-6.6.git" ./scripts/fetch_sources.sh`.)*

### 3. Build & Package
Optional fast dry-run (applies all patches, addons, and Kconfig without compiling):
```bash
./scripts/local_build.sh ksunext --patch-only
```

Full build + `System.map` verification + 9,365-symbol GKI KMI gate + AnyKernel3 zip:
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
  --name -Luminaire-personal \
  --lto thin \              # thin (default) | full (needs 16+ GB RAM) | none
  --hz 300 \                # 300 (default) | 250 | 500 | 1000 | 100
  --jobs "$(nproc)"         # e.g. 28 on Xeon E5-2690 v4
```
Feature toggles: `--no-droidspaces`, `--no-nomount`, `--no-rekernel`, `--no-bbg`, `--no-boeffla`, `--clean`, `--patch-only`.

Flashable output zip and `.sha256` are written to `out/release/Luminaire-personal-<variant>-6.6.165-<timestamp>.zip`.

---

## Flashing Notes (POCO F7 / HOS4)
1. **Back up stock `boot.img`** (and `init_boot.img` if switching from LKM root).
2. Flash the zip from `out/release/` in recovery or a kernel flasher (flashes `boot` only; verifies running `6.6.*` kernel).
3. Install a **KernelSU-Next CI Manager APK** (`v3.4.2`, UAPI v6, build `33779`+) and the **NoMount `v2.3.1`** metamodule zip.
4. *(Optional — ZRAM `lz4hc` on stock `system_dlkm/zram.ko`)*: Because HyperOS loads `zram.ko` from stock `system_dlkm`, you can switch `zram0` to the kernel's built-in `lz4hc` backend at boot via a KernelSU `/data/adb/service.d/zram_lz4hc.sh` script (or any ZRAM KSU module / kernel manager):
   ```sh
   #!/system/bin/sh
   # Wait for zram0, then re-initialize with lz4hc
   [ -e /sys/block/zram0/comp_algorithm ] || exit 0
   grep -q '\[lz4hc\]' /sys/block/zram0/comp_algorithm && exit 0
   SIZE="$(cat /sys/block/zram0/disksize)"
   swapoff /dev/block/zram0 2>/dev/null || true
   echo 1 > /sys/block/zram0/reset
   echo lz4hc > /sys/block/zram0/comp_algorithm
   echo "$SIZE" > /sys/block/zram0/disksize
   mkswap /dev/block/zram0 >/dev/null
   swapon /dev/block/zram0
   ```

---

## Repository Layout
- `sources.lock` — Pinned upstream repos, branches, and commit SHAs
- `patches/` — Zero-fuzz patch series (`patches/series`)
- `addons/` — Self-contained kernel addons (`tcp_brutal`, `boeffla_wl_blocker`)
- `configs/` — Modular GKI KMI-safe Kconfig fragments (`base`, `droidspaces`, `nomount`, `ksunext_susfs`)
- `scripts/` — `check_env.sh`, `fetch_sources.sh`, `setup_clang.sh`, `local_build.sh`, `lib/rekernel.sh`
- `anykernel/` — POCO F7 (`onyx`) AnyKernel3 installer script

---

## Credits
- **[@adennnqt](https://github.com/adennnqt) / [DumpC2J-Builder](https://github.com/Lavax88/DumpC2J-Builder)** — Original builder structure, toolchain switcher, and Re:Kernel integration that inspired and seeded this project
- **[chainonyourdoor/LuminaireKernel-6.6](https://github.com/chainonyourdoor/LuminaireKernel-6.6)** — Clean `android15-6.6-lts` mirror of Google ACK
- **[riza220201/poco-f7-kernel](https://github.com/riza220201/poco-f7-kernel)** — GKI KMI/ABI protection, mainline 6.14 NTSync, ADIOS, Kcompressd, le9uo, DS4 clone fix, and KABI-safe BBRv3 patches for POCO F7 (`onyx`)
- **[firelzrd (Masahito Suzuki)](https://github.com/firelzrd)** — ADIOS I/O scheduler, Kcompressd-unofficial, and le9uo working-set protection
- **[ravindu644/Droidspaces-OSS](https://github.com/ravindu644/Droidspaces-OSS)** & **nullptr-t-oss** — GKI `SYSVIPC` kABI padding patch and Droidspaces kernel guide
- **[pershoot/KernelSU-Next](https://github.com/pershoot/KernelSU-Next)** & **[KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next)** — In-kernel root manager
- **[simonpunk/susfs4ksu](https://gitlab.com/simonpunk/susfs4ksu)** — SuSFS root-hiding framework
- **[maxsteeel/nomount](https://github.com/maxsteeel/nomount)** — NoMount in-RAM VFS path redirection framework
- **[apernet/tcp-brutal](https://github.com/apernet/tcp-brutal)** — TCP Brutal congestion control
- **[vc-teahouse/Baseband-guard](https://github.com/vc-teahouse/Baseband-guard)** — Baseband partition LSM protection
- **Lord Boeffla (`andip71`)** — Boeffla Wakelock Blocker
- **[osm0sis/AnyKernel3](https://github.com/osm0sis/AnyKernel3)** — Flashable zip framework
- **Linux Kernel & Android Common Kernel contributors** — Upstream 6.7–6.14 performance backports
