# BLUEPRINT.md — Agent & Developer Handoff (`Gama-Personal-Kernel-Builder`)

> **For AI Agents:** Read this file first instead of scanning the repo. It is the complete source of truth for architecture, pinned versions, KMI invariants, known pitfalls, and build commands.

---

## 1. Project Goal & Target Hardware
- **Device:** Xiaomi POCO F7 / Redmi Turbo 4 Pro (`onyx`, Qualcomm SM8735 / Snapdragon 8s Gen 4)
- **Target ROM:** HyperOS 4 (HOS4) — stock `vendor_boot`, `vendor_dlkm` (including native Qualcomm `sched-walt.ko`), and `system_dlkm` (`zram.ko`, etc.) remain **untouched**. Only `boot` (`Image`) is flashed via AnyKernel3.
- **Kernel Base:** Clean ACK `android15-6.6-lts` (`Linux 6.6.164`, commit `807d8c34a74fa74debabf4e5a72b950baddd3c9b`) from personal fork `https://github.com/AndreGamaliel/LuminaireKernel-6.6.git` (single branch `android15-6.6-lts`; fork of `chainonyourdoor/LuminaireKernel-6.6`).
- **Kernel Name:** `6.6.164-Luminaire-personal` (`CONFIG_LOCALVERSION="-Luminaire-personal"`, `CONFIG_LOCALVERSION_AUTO=n`, `LOCALVERSION=""` passed to `make` to suppress trailing `+`).
- **Builder Repo:** `https://github.com/AndreGamaliel/Gama-Personal-Kernel-Builder` (local builds only — no GitHub Actions CI).
- **Non-Goals (Intentional):** No CLO merge (pure ACK GKI for HOS4 KMI safety), no custom CPU scheduler/governor (keeps native Qualcomm WALT from `vendor_dlkm`), no in-kernel bypass charging (handled via root/app).

---

## 2. File Map (Do Not Re-Scan Unless Editing)
| Path | Role |
| :--- | :--- |
| `sources.lock` | Single source of truth for pinned upstream repos, branches, SHAs, and default `LOCALVERSION`. |
| `scripts/check_env.sh` | Host dependency, Clang, RAM/swap, and disk preflight check (Arch + Debian/Ubuntu). |
| `scripts/fetch_sources.sh` | Downloads/clones all sources into `.build/` (`kernel-source`, `KernelSU-Next`, `susfs4ksu`, `Baseband-guard`, `nomount`, `AnyKernel3`). |
| `scripts/setup_clang.sh` | Configures `system`, `neutron`, `aosp`, `cirrus`, `weebx`, or `zyc` Clang -> `.build/clang.env`. |
| `scripts/local_build.sh` | Main orchestrator: reset tree -> apply `patches/series` (zero-fuzz) -> inject addons -> merge Kconfig -> compile (with `-mtune=cortex-a720`) -> verify `System.map` -> run 9,365-symbol GKI KMI gate -> package AnyKernel3 `.zip`. |
| `scripts/lib/rekernel.sh` | Writes `drivers/android/rekernel.h` (with `#ifndef __GENKSYMS__` guard) and injects binder/signal hooks. |
| `patches/series` | Ordered list of 23 zero-fuzz patches (applied strictly via `git apply --check`). |
| `addons/tcp_brutal/` | Official `apernet/tcp-brutal` (`brutal*.{c,h}`, `Kconfig`, `Makefile` with auto `-DBRUTAL_HAVE_TSO_SEGS`). |
| `addons/boeffla_wl_blocker/` | GKI KMI-safe Boeffla WL Blocker `v1.1.0` (hooks `wakeup_source_activate()`, empty default blocklist). |
| `configs/base.fragment` | Core GKI KMI-safe config (`300Hz`, ThinLTO, ADIOS default, Kcompressd, BBRv3+`fq`+Brutal+CAKE, TTL/HL, NTSync, Boeffla, AES-CCM CE, ZRAM `lz4hc`+`zstd`, RCU Lazy default-on, NTFS3, SquashFS ZSTD/LZ4, FUSE, DS4, USB HID). |
| `configs/droidspaces.fragment` | Official GKI-safe Droidspaces options (`SYSVIPC`, `POSIX_MQUEUE`, `IPC/PID/UTS/NET/USER_NS`, `DEVTMPFS`, `OVERLAY_FS`, `MACVLAN`, `IP6_NF_NAT`, `IP_SET`, `NETFILTER_XT_*`, `TMPFS_POSIX_ACL/XATTR`). |
| `configs/nomount.fragment` | `CONFIG_NOMOUNT=y` (built-in NoMount `v2.3.1`, staged into `fs/nomount/`). |
| `configs/ksunext_susfs.fragment` | Built-in `CONFIG_KSU=y` + `CONFIG_KSU_SUSFS=y` options (`ksunext` variant only). |
| `anykernel/anykernel.sh` | POCO F7 (`onyx`) installer using AK3 `20261027` **uppercase** vars, `6.6.*` kernel guard, and auto-install of `/data/adb/service.d/99-luminaire-adios.sh`. |

---

## 3. Patch Stack Summary (`patches/series` — 23 Patches)
- **GKI / Host / Core (`05–85`):**
  - `05-gki-protect-no-module-exports.patch` — clears `ABI_PROTECTED_EXPORTS_FILE` + guards Clang 18 `icc_path` CRC.
  - `06-openssl4-extract-cert.patch` — guards `ENGINE_*` in `certs/extract-cert.c` with `OPENSSL_NO_ENGINE` (Arch OpenSSL 4.x host build fix).
  - `07-droidspaces-sysvipc-kabi.patch` — moves `task_struct::{sysvsem,sysvshm}` into `ANDROID_KABI_RESERVE(6..8)` (rebased for `6.6.164`).
  - `20-ntsync-mainline.patch` — mainline Linux 6.14 `/dev/ntsync`.
  - `50-adios-3.3.0.patch` — ADIOS `v3.3.0` `blk-mq` I/O scheduler (set as default via `CONFIG_MQ_IOSCHED_DEFAULT_ADIOS=y`).
  - `60-kcompressd-0.5-gki.patch` — Kcompressd `v0.5` ZRAM compression offload.
  - `70-le9uo-1.15b.patch` — le9uo `v1.15b` working-set protection (rebased to `6.6.164` `mm/vmscan.c`; `sysctl_workingset_protection = true` by default).
  - `80-bbr3-gki-kabi.patch` — Google BBRv3 with `__GENKSYMS__` KABI preservation.
  - `85-hid-ds4-clones.patch` — DS4 clone MAC/calibration fallback.
- **11 Upstream Backports (`90a–99b`, all KMI-safe):**
  - `90a–90d`: ARM64 4-way PMULL CRC32 (`fc7454107d1b`, `b98b23e19492`, `a6478d69cf56` + `90d` local `crc32_*_base` decls for 6.6).
  - `91`: RCU NOCB barrier removal (`7562eed272b4`) + `# CONFIG_RCU_LAZY_DEFAULT_OFF is not set`.
  - `92`: epoll batched `kfree_rcu()` (`0611a640e60a`).
  - `93` & `94`: Swap readahead underflow fix (`653ea80e666b`) + alloc-once `__read_swap_cache_async()` (`1d3440305e07`, preserving Android vendor hook).
  - `95`: EROFS avoid readmore on fragment maps (`334c0e493c2a`).
  - `96` & `97`: F2FS `kfree()` fast path (`e9705c61b1db`) & redundant tracepoint check removal (`95d7c508b212`).
  - `98`: `fs/file.c` O(1) word-scan fast path in `find_next_fd()` (`0c40bf47cf2d`).
  - `99a`: `pipe_read()` avoid waking writers while full (`aaec5a95d596`).
  - `99b`: COW/MM redundant `lru_add_drain()` removal (`1aa43598c03b`) + `wp_can_reuse_anon_folio()` refcount pre-check.

---

## 4. Critical Invariants & Pitfalls (NEVER Break These)
1. **GKI KMI Gate MUST Pass `9365 / 9365` (`0` mismatches, `module_layout = 0x4e276f37`):**
   - `local_build.sh` runs this check automatically against `.build/kernel-source/android/abi_gki_aarch64.stg`.
   - **NEVER enable** `CONFIG_CGROUP_PIDS`, `CONFIG_CGROUP_DEVICE`, or `CONFIG_CFS_BANDWIDTH` — they resize cgroup/sched structs and break ~6,000 GKI CRCs (hard bootloop on stock HOS4 `vendor_dlkm`).
   - **NEVER remove** `patches/07-droidspaces-sysvipc-kabi.patch` while `CONFIG_SYSVIPC=y`.
   - **NEVER include** `<net/sock.h>` in `binder.c` / `signal.c` without `#ifndef __GENKSYMS__` (already guarded in `scripts/lib/rekernel.sh`) — otherwise 8 `signal.c`/`binder.c` KMI CRCs break.
   - **NEVER enable** `CONFIG_DEBUG_INFO_REDUCED` (breaks `CONFIG_DEBUG_INFO_BTF=y` / `pahole`).
   - **NEVER mention `CONFIG_FOO`** inside `#` comment lines of `configs/*.fragment` (`merge_config.sh` greps comments too!).
2. **Baseband Guard LSM Activation:** `local_build.sh` automatically appends `,baseband_guard` to `CONFIG_LSM`. Without it, `CONFIG_BBG=y` compiles but stays inactive.
3. **AnyKernel3 `20261027` Uppercase Vars:** `anykernel/anykernel.sh` MUST use `BLOCK=boot`, `IS_SLOT_DEVICE=auto`, `RAMDISK_COMPRESSION=auto`, `PATCH_VBMETA_FLAG=auto`, `NO_MAGISK_CHECK=1` (lowercase causes `Unable to determine  partition`).
4. **KSU-Next Version / Variant Choice (`ksunext` vs `vanilla`):**
   - **`ksunext` (built-in KSU-Next + SuSFS):** Tracks `pershoot/KernelSU-Next` `dev-susfs` HEAD (rebases frequently; verified at `8f41fd04a15b`, `v3.4.2`). Full git history is required in `.build/KernelSU-Next` for rev-count calculation. Use **stock unpatched `init_boot`** with this variant (never stack built-in `CONFIG_KSU=y` on top of an LKM-patched `init_boot`).
   - **`vanilla` (no built-in KSU/SuSFS):** Use this if your ROM's `init_boot` is already patched with **KernelSU-Next LKM** (or Magisk) — `kernelsu.ko` and `nomount.ko` LKM load cleanly on top thanks to `9365/9365` GKI KMI matching (`module_layout = 0x4e276f37`).
5. **ZRAM on HOS4:** `zram.ko` lives in stock `system_dlkm`, so `CONFIG_ZRAM` stays `=m` while `CONFIG_CRYPTO_LZ4HC=y` & `CONFIG_CRYPTO_ZSTD=y` are built into `vmlinux`. Use the KSU `service.d` snippet in `README.md` to switch `zram0` to `lz4hc` at boot.

---

## 5. Ubuntu WSL2 Setup (Xeon E5-2690 v4 — 14c/28t, 32 GB RAM)
> **For AI Agents on PC:** Run through steps 1–4 in order before building.

1. **Windows-side `.wslconfig` (`%USERPROFILE%\.wslconfig`)** — default WSL2 caps RAM at 50% (16 GB) & swap at 4 GB, which is tight for `--lto full`. Create/update it on Windows, then run `wsl --shutdown` in PowerShell:
   ```ini
   [wsl2]
   memory=24GB
   swap=12GB
   processors=24
   ```
2. **Clone inside Linux ext4 (`~`), NEVER `/mnt/c/...`** — NTFS is case-insensitive (breaks Linux netfilter headers like `xt_DSCP.h` vs `xt_dscp.h`) and 5–10× slower over 9p:
   ```bash
   cd ~
   git clone https://github.com/AndreGamaliel/Gama-Personal-Kernel-Builder.git
   cd ~/Gama-Personal-Kernel-Builder
   ```
3. **Install all Ubuntu WSL2 build dependencies** (Ubuntu 24.04 ships Clang 18 + LLD 18 + `dwarves` `pahole` 1.25+, matching Google's Android 15 Clang 18 closely):
   ```bash
   sudo apt update && sudo apt install -y \
     git curl tar xz-utils zstd lz4 zip unzip make gcc g++ bc bison flex \
     python3 perl jq ccache dwarves rsync patch openssl device-tree-compiler \
     clang lld llvm libssl-dev libelf-dev zlib1g-dev pkg-config ca-certificates
   ```
4. **Verify environment, fetch sources, and build:**
   ```bash
   ./scripts/check_env.sh
   ./scripts/fetch_sources.sh

   # Fast dry-run (patches + Kconfig, ~15s, no compile)
   ./scripts/local_build.sh ksunext --patch-only

   # Build ThinLTO (fast) or Full LTO (recommended final keeper on 24 GB WSL2 RAM)
   ./scripts/local_build.sh ksunext --lto full
   ./scripts/local_build.sh vanilla --lto full          # if using init_boot KSU LKM

   # Optional: use Neutron Clang instead of Ubuntu system Clang
   ./scripts/local_build.sh ksunext --clang neutron --lto full
   ```
5. **Copy finished zip back to Windows easily** (from inside WSL2):
   ```bash
   cp out/release/Luminaire-personal-*.zip /mnt/c/Users/<YourWindowsUser>/Downloads/
   ```
Output flashable zip: `out/release/Luminaire-personal-<variant>-6.6.164-<timestamp>.zip` (+ `.sha256`).
