# `clo-merge/` — Isolated `JustTheTip-6.6` × `Paw-Kernel` (`kernel.lnx.6.6.r18-rel`) Workspace

This folder is **completely isolated** from the main `Gama-Personal-Kernel-Builder` build pipeline (`../sources.lock`, `../patches/series`, `../scripts/local_build.sh`). Nothing here modifies `.build/kernel-source` or breaks working `JustTheTip-6.6` builds.

## Why `Paw-Kernel` Uses Clean `clo/la/kernel/qcom` (`kernel.lnx.6.6.r18-rel`)
For a kernel that boots on **both HyperOS 3/4 and AOSP ROMs** on **POCO F7 (`onyx`, SM8735 / `tuna`)**:
- **Clean `clo/la/kernel/qcom` (`kernel.lnx.6.6.r18-rel`, `6.6.139`)** contains the unified core kernel + Qualcomm `sun`/`tuna` (`CONFIG_ARCH_TUNA=y`) platform support without overwriting ROM-specific `vendor_dlkm` / `dtbo` techpacks (`qca_cld3_wcn7750`, Xiaomi camera/display/charging `mca` drivers).
- External CLO techpacks (`display`, `camera`, `audio`, `wlan`, `devicetree`) are intentionally excluded from `Paw-Kernel` because flashing generic techpacks breaks hardware on HyperOS 3/4 and AOSP ROMs that ship their own vendor partitions.

## Layout
- `clo.lock` — Pinned `Paw-Kernel` (`kernel.lnx.6.6.r18-rel`) commit + CLO upstream ACK metadata (`5d4cdf2ffe45`, `android15-6.6-2026-07_r5`).
- `patches/` — Conflict-resolution, KMI fixup, or selective CLO patches (`patches/series`), applied cleanly on top of the merge.
- `scripts/try_merge.sh` — Non-destructive merge & patch-test runner operating exclusively in `../.build/clo-merge-work/`.

## Usage

### 1. Test-merge `Paw-Kernel` (`6.6.139`) onto `JustTheTip-6.6` (`6.6.166`)
```bash
# Non-destructive 3-way merge test (uses common ACK 6.6.139 base if fetched, else direct merge):
./clo-merge/scripts/try_merge.sh --mode full-merge

# Preferred GKI-safe merge: uses CLO's exact ACK base (5d4cdf2ffe45) as the 3-way merge ancestor
# so Linux 6.6.166 stays intact and ONLY Qualcomm/CLO deltas are merged onto JustTheTip-6.6:
./clo-merge/scripts/try_merge.sh --mode ack-3way
```

### 2. Inspect conflicts & save fixup patches
When a test merge has conflicts:
1. Check `.build/clo-merge-work/conflicts.txt` and `.build/clo-merge-work/conflicts-by-subsystem.txt`.
2. Resolve conflicts inside `.build/clo-merge-work/merged` (never touches `.build/kernel-source`).
3. Export your fixup diff into `clo-merge/patches/01-fix-....patch` and list it in `clo-merge/patches/series`.

### 3. Verify `Gama-Personal-Kernel-Builder` patches (`patches/series`) on top
```bash
./clo-merge/scripts/try_merge.sh --check-builder-patches
```
