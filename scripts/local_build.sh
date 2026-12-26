#!/usr/bin/env bash
# local_build.sh — Gama-Personal-Kernel-Builder (POCO F7 onyx / HOS4 GKI 6.6)
#
# Built on pinned Google ACK android15-6.6-lts (gki_defconfig) with:
#   - Droidspaces built-in container/namespace support
#   - Mainline Linux 6.14 NTSync (/dev/ntsync)
#   - TCP BBRv3 + fq default + TCP Brutal
#   - Baseband Guard
#   - Re:Kernel
#   - Boeffla Wakelock Blocker (GKI KMI-safe)
#   - NoMount v2.3.1 built-in (CONFIG_NOMOUNT=y)
#   - KernelSU-Next + SuSFS (ksunext variant) or no-root (vanilla variant)
#
# Usage:
#   ./scripts/local_build.sh ksunext [options]
#   ./scripts/local_build.sh vanilla [options]
#
# Options:
#   --clang <system|neutron|aosp|cirrus|weebx|zyc>  Clang toolchain (default: system)
#   --name <LOCALVERSION>                           Kernel name suffix (default: -JustTheTip-CLO)
#   --lto <full|thin|none>                          LTO mode (default: full)
#   --hz <300|250|100|500|1000>                     Timer frequency (default: 300)
#   --jobs <N>                                      Parallel make jobs (default: nproc)
#   --no-droidspaces                                Skip Droidspaces Kconfig fragment
#   --no-rekernel                                   Skip Re:Kernel hooks
#   --no-bbg                                        Skip Baseband Guard
#   --no-boeffla                                    Skip Boeffla Wakelock Blocker
#   --no-nomount                                    Skip built-in NoMount
#   --clean                                         Clean out/<variant> before building
#   --patch-only                                    Stop after patching + defconfig (no compile)
#   --no-reset                                      Do not reset kernel-source git tree before patching
#   -h, --help                                      Show this help
set -euo pipefail

PROJ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../sources.lock
source "${PROJ}/sources.lock"

VARIANT=""
CLANG_VARIANT="system"
KERNEL_NAME="${DEFAULT_KERNEL_NAME:--JustTheTip-CLO}"
LTO_MODE="full"
HZ_VAL="300"
JOBS="$(nproc)"
ENABLE_DROIDSPACES=1
ENABLE_REKERNEL=1
ENABLE_BBG=1
ENABLE_BOEFFLA=1
ENABLE_BYPASS=1
ENABLE_NOMOUNT=1
CLEAN_OUT=0
PATCH_ONLY=0
RESET_TREE=1

usage() {
  sed -n '2,28p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    ksunext|vanilla) VARIANT="$1" ;;
    --clang)         shift; CLANG_VARIANT="${1:?missing value for --clang}" ;;
    --name)          shift; KERNEL_NAME="${1:?missing value for --name}" ;;
    --lto)           shift; LTO_MODE="${1:?missing value for --lto}" ;;
    --hz)            shift; HZ_VAL="${1:?missing value for --hz}" ;;
    --jobs|-j)       shift; JOBS="${1:?missing value for --jobs}" ;;
    --no-droidspaces) ENABLE_DROIDSPACES=0 ;;
    --no-rekernel)    ENABLE_REKERNEL=0 ;;
    --no-bbg)         ENABLE_BBG=0 ;;
    --no-boeffla)     ENABLE_BOEFFLA=0 ;;
    --no-bypass)      ENABLE_BYPASS=0 ;;
    --no-nomount)     ENABLE_NOMOUNT=0 ;;
    --clean)          CLEAN_OUT=1 ;;
    --patch-only)     PATCH_ONLY=1 ;;
    --no-reset)       RESET_TREE=0 ;;
    -h|--help)        usage ;;
    *) echo "[-] Unknown option: $1" >&2; usage ;;
  esac
  shift
done

[[ -n "$VARIANT" ]] || { echo "[-] Specify variant: ksunext or vanilla (use --help for options)" >&2; exit 1; }

BUILD_ROOT="${PROJ}/.build"
export KERNEL_DIR="${BUILD_ROOT}/kernel-source"
OUT_DIR="${PROJ}/out/${VARIANT}"
RELEASE_DIR="${PROJ}/out/release"
KSUNEXT_DIR="${BUILD_ROOT}/KernelSU-Next"
SUSFS_DIR="${BUILD_ROOT}/susfs4ksu"
BBG_DIR="${BUILD_ROOT}/Baseband-guard"
NOMOUNT_DIR="${BUILD_ROOT}/nomount"
AK3_DIR="${BUILD_ROOT}/AnyKernel3"

BUILD_START="$(date +%s)"

hdr()  { echo; echo "============================================================"; echo "[*] $*"; echo "============================================================"; }
log()  { echo "[+] $*"; }
warn() { echo "[!] $*" >&2; }
die()  { echo "[-] $*" >&2; exit 1; }

# ── 1. Preflight & Sources Check ─────────────────────────────────────────────
hdr "Preflight Check (${VARIANT}, clang=${CLANG_VARIANT}, lto=${LTO_MODE}, hz=${HZ_VAL})"
bash "${PROJ}/scripts/check_env.sh" "$CLANG_VARIANT" "$LTO_MODE"

[[ -d "${KERNEL_DIR}/.git" ]] || die "Kernel source missing at ${KERNEL_DIR}. Run: ./scripts/fetch_sources.sh"
[[ -d "${AK3_DIR}/.git" ]]    || die "AnyKernel3 missing at ${AK3_DIR}. Run: ./scripts/fetch_sources.sh --only anykernel"
if [[ "$ENABLE_BBG" == 1 ]]; then
  [[ -d "${BBG_DIR}" ]] || die "Baseband-guard missing at ${BBG_DIR}. Run: ./scripts/fetch_sources.sh --only bbg"
fi
if [[ "$ENABLE_NOMOUNT" == 1 ]]; then
  [[ -d "${NOMOUNT_DIR}/.git" ]] || die "NoMount missing at ${NOMOUNT_DIR}. Run: ./scripts/fetch_sources.sh --only nomount"
fi
if [[ "$VARIANT" == "ksunext" ]]; then
  [[ -d "${KSUNEXT_DIR}/.git" ]] || die "KernelSU-Next missing at ${KSUNEXT_DIR}. Run: ./scripts/fetch_sources.sh --only ksunext"
  [[ -d "${SUSFS_DIR}/.git" ]]   || die "susfs4ksu missing at ${SUSFS_DIR}. Run: ./scripts/fetch_sources.sh --only susfs"
fi

# ── 2. Toolchain & Local ccache ──────────────────────────────────────────────
hdr "Setting Up Clang & Local ccache"
bash "${PROJ}/scripts/setup_clang.sh" "$CLANG_VARIANT"
# shellcheck source=/dev/null
source "${BUILD_ROOT}/clang.env"

export CCACHE_DIR="${BUILD_ROOT}/ccache"
export CCACHE_BASEDIR="${PROJ}"
export CCACHE_MAXSIZE="4G"
export CCACHE_COMPRESS="true"
mkdir -p "$CCACHE_DIR"
ccache --set-config=max_size="$CCACHE_MAXSIZE"
ccache --set-config=compiler_check=content
ccache -z

CCACHE_SHIM_DIR="${BUILD_ROOT}/ccache-shim"
mkdir -p "$CCACHE_SHIM_DIR"
CCACHE_BIN="$(command -v ccache)"
ln -sf "$CCACHE_BIN" "${CCACHE_SHIM_DIR}/clang"
ln -sf "$CCACHE_BIN" "${CCACHE_SHIM_DIR}/clang++"

export PATH="${CCACHE_SHIM_DIR}:${CLANG_PATH}:${PATH}"
export ARCH=arm64
export SUBARCH=arm64
export KBUILD_BUILD_USER="${DEFAULT_BUILD_USER:-gamaliel}"
export KBUILD_BUILD_HOST="${DEFAULT_BUILD_HOST:-gama-builder}"
log "Using Clang: ${KBUILD_COMPILER_STRING} (ccache shim active)"

# ── 3. Reset Kernel Tree to Pristine Pinned Base ─────────────────────────────
if [[ "$RESET_TREE" == 1 ]]; then
  hdr "Resetting Kernel Source to Pristine Commit"
  git -C "$KERNEL_DIR" reset -q --hard HEAD
  git -C "$KERNEL_DIR" clean -fdx -q
  log "Kernel tree clean at $(git -C "$KERNEL_DIR" rev-parse --short HEAD)"
fi

# ── 4. Apply KMI-Safe Patch Series (GKI protect, NTSync, BBRv3) ──────────────
hdr "Applying KMI-Safe Patch Series (patches/series)"
mapfile -t PATCHES < <(awk '!/^[[:space:]]*(#|$)/ {print $1}' "${PROJ}/patches/series")
SCRATCH_IDX="$(mktemp -d)"
trap 'rm -rf "$SCRATCH_IDX"' EXIT
export GIT_INDEX_FILE="${SCRATCH_IDX}/index"
git -C "$KERNEL_DIR" read-tree HEAD
for p in "${PATCHES[@]}"; do
  [[ -f "${PROJ}/patches/${p}" ]] || die "Missing patch: patches/${p}"
  git -C "$KERNEL_DIR" apply --whitespace=nowarn --cached --check "${PROJ}/patches/${p}" \
    || die "Patch '${p}' failed strict zero-fuzz check against kernel-source!"
  git -C "$KERNEL_DIR" apply --whitespace=nowarn --cached "${PROJ}/patches/${p}"
done
unset GIT_INDEX_FILE
for p in "${PATCHES[@]}"; do
  git -C "$KERNEL_DIR" apply --whitespace=nowarn "${PROJ}/patches/${p}"
  log "Applied patches/${p}"
done

# ── 5. Integrate TCP Brutal ──────────────────────────────────────────────────
hdr "Integrating TCP Brutal (apernet/tcp-brutal)"
rm -rf "${KERNEL_DIR}/net/ipv4/tcp_brutal"
cp -a "${PROJ}/addons/tcp_brutal" "${KERNEL_DIR}/net/ipv4/tcp_brutal"

python3 - "$KERNEL_DIR" << 'PYEOF'
import sys, pathlib

kdir = pathlib.Path(sys.argv[1])

# Wire net/ipv4/Kconfig right before Default TCP congestion control choice
kc_path = kdir / "net/ipv4/Kconfig"
kc = kc_path.read_text()
inc_line = 'source "net/ipv4/tcp_brutal/Kconfig"\n'
if inc_line not in kc:
    anchor = 'choice\n\tprompt "Default TCP congestion control"'
    if anchor not in kc:
        sys.exit("[-] TCP Brutal: anchor not found in net/ipv4/Kconfig")
    kc = kc.replace(anchor, inc_line + "\n" + anchor, 1)
    kc_path.write_text(kc)
    print("[+] Wired net/ipv4/Kconfig for TCP Brutal")

# Wire net/ipv4/Makefile
mk_path = kdir / "net/ipv4/Makefile"
mk = mk_path.read_text()
mk_line = "obj-$(CONFIG_TCP_CONG_BRUTAL) += tcp_brutal/\n"
if mk_line not in mk:
    mk = mk.rstrip("\n") + "\n" + mk_line
    mk_path.write_text(mk)
    print("[+] Wired net/ipv4/Makefile for TCP Brutal")
PYEOF

# ── 6. Integrate Boeffla Wakelock Blocker (GKI KMI-Safe) ─────────────────────
if [[ "$ENABLE_BOEFFLA" == 1 ]]; then
  hdr "Integrating Boeffla Wakelock Blocker (GKI KMI-Safe)"
  cp -f "${PROJ}/addons/boeffla_wl_blocker/boeffla_wl_blocker.h" "${KERNEL_DIR}/drivers/base/power/"
  cp -f "${PROJ}/addons/boeffla_wl_blocker/boeffla_wl_blocker.c" "${KERNEL_DIR}/drivers/base/power/"

  python3 - "$KERNEL_DIR" << 'PYEOF'
import sys, pathlib

kdir = pathlib.Path(sys.argv[1])

# Wire kernel/power/Kconfig
kc_path = kdir / "kernel/power/Kconfig"
kc = kc_path.read_text()
if "config BOEFFLA_WL_BLOCKER" not in kc:
    kc += """
config BOEFFLA_WL_BLOCKER
\tbool "Boeffla generic wakelock blocker driver"
\tdefault y
\thelp
\t  Allows blocking arbitrary kernel wakelocks at runtime via
\t  /sys/class/misc/boeffla_wakelock_blocker/wakelock_blocker
\t  without modifying struct wakeup_source ABI.
"""
    kc_path.write_text(kc)
    print("[+] Wired kernel/power/Kconfig for Boeffla WL Blocker")

# Wire drivers/base/power/Makefile
mk_path = kdir / "drivers/base/power/Makefile"
mk = mk_path.read_text()
mk_line = "obj-$(CONFIG_BOEFFLA_WL_BLOCKER) += boeffla_wl_blocker.o\n"
if mk_line not in mk:
    mk = mk.rstrip("\n") + "\n" + mk_line
    mk_path.write_text(mk)
    print("[+] Wired drivers/base/power/Makefile for Boeffla WL Blocker")

# Hook drivers/base/power/wakeup.c inside wakeup_source_activate()
wk_path = kdir / "drivers/base/power/wakeup.c"
wk = wk_path.read_text()
if '#include "boeffla_wl_blocker.h"' not in wk:
    hdr_anchor = '#include "power.h"'
    if hdr_anchor not in wk:
        sys.exit("[-] Boeffla: '#include \"power.h\"' anchor not found in wakeup.c")
    wk = wk.replace(hdr_anchor, hdr_anchor + '\n#include "boeffla_wl_blocker.h"', 1)

if "boeffla_wl_is_blocked(" not in wk:
    fn_idx = wk.find("static void wakeup_source_activate(struct wakeup_source *ws)")
    if fn_idx == -1:
        sys.exit("[-] Boeffla: wakeup_source_activate() not found in wakeup.c")
    act_anchor = "\tws->active = true;"
    act_idx = wk.find(act_anchor, fn_idx)
    if act_idx == -1 or (act_idx - fn_idx) > 400:
        sys.exit("[-] Boeffla: 'ws->active = true;' anchor not found near wakeup_source_activate()")
    hook = "\tif (boeffla_wl_is_blocked(ws->name))\n\t\treturn;\n\n"
    wk = wk[:act_idx] + hook + wk[act_idx:]
    wk_path.write_text(wk)
    print("[+] Hooked wakeup_source_activate() in drivers/base/power/wakeup.c")
PYEOF
fi


# ── 6b. Integrate GKI Bypass Charging (TCCM V9 & Xiaomi Surge MCA) ───────────
if [[ "$ENABLE_BYPASS" == 1 ]]; then
  hdr "Integrating GKI Bypass Charging (TCCM V9 & Xiaomi Surge MCA)"
  cp -f "${PROJ}/addons/gki_bypass_chg/gki_bypass_chg.h" "${KERNEL_DIR}/drivers/power/supply/"
  cp -f "${PROJ}/addons/gki_bypass_chg/gki_bypass_chg.c" "${KERNEL_DIR}/drivers/power/supply/"
  cp -f "${PROJ}/addons/gki_bypass_chg/gki_bypass_chg.h" "${KERNEL_DIR}/include/linux/gki_bypass_chg.h"

  python3 - "$KERNEL_DIR" << 'PYEOF'
import sys, pathlib

kdir = pathlib.Path(sys.argv[1])

# Wire drivers/power/supply/Kconfig
kc_path = kdir / "drivers/power/supply/Kconfig"
kc = kc_path.read_text()
if "config GKI_BYPASS_CHARGING" not in kc:
    anchor = "if POWER_SUPPLY\n"
    if anchor not in kc:
        sys.exit("[-] GKI Bypass: 'if POWER_SUPPLY' anchor not found in drivers/power/supply/Kconfig")
    entry = """
config GKI_BYPASS_CHARGING
\tbool "GKI KMI-safe Hardware Bypass Charging bridge (TCCM V9 / Surge MCA)"
\tdefault y
\thelp
\t  Exposes /sys/class/qcom-battery/bypass_charging_enable and
\t  /sys/class/power_supply/battery/{night_charging,bypass_charging}
\t  to drive hardware bypass charging (Xiaomi Surge MCA charge_enable
\t  with generic AOSP fallback) without modifying any GKI KMI struct.
"""
    kc = kc.replace(anchor, anchor + entry, 1)
    kc_path.write_text(kc)
    print("[+] Wired drivers/power/supply/Kconfig for GKI Bypass Charging")

# Wire drivers/power/supply/Makefile
mk_path = kdir / "drivers/power/supply/Makefile"
mk = mk_path.read_text()
mk_line = "obj-$(CONFIG_GKI_BYPASS_CHARGING) += gki_bypass_chg.o\n"
if mk_line not in mk:
    mk = mk.rstrip("\n") + "\n" + mk_line
    mk_path.write_text(mk)
    print("[+] Wired drivers/power/supply/Makefile for GKI Bypass Charging")

# Hook drivers/base/class.c (class_register & class_unregister) to attach qcom-battery node
cls_path = kdir / "drivers/base/class.c"
cls = cls_path.read_text()
if "#include <linux/gki_bypass_chg.h>" not in cls:
    inc_anchor = '#include "base.h"'
    if inc_anchor not in cls:
        sys.exit("[-] GKI Bypass: '#include \"base.h\"' not found in drivers/base/class.c")
    cls = cls.replace(inc_anchor, inc_anchor + "\n#include <linux/gki_bypass_chg.h>", 1)

if "gki_bypass_on_class_register(" not in cls:
    reg_anchor = "\terror = sysfs_create_groups(&cp->subsys.kobj, cls->class_groups);\n\tif (error) {\n\t\tkobject_del(&cp->subsys.kobj);\n\t\tkfree_const(cp->subsys.kobj.name);\n\t\tgoto err_out;\n\t}\n\treturn 0;"
    if reg_anchor not in cls:
        sys.exit("[-] GKI Bypass: class_register() anchor not found in drivers/base/class.c")
    cls = cls.replace(
        reg_anchor,
        reg_anchor.replace("\treturn 0;", "\tgki_bypass_on_class_register(cls);\n\treturn 0;"),
        1,
    )

if "gki_bypass_on_class_unregister(" not in cls:
    unreg_anchor = "\tsysfs_remove_groups(&sp->subsys.kobj, cls->class_groups);"
    if unreg_anchor not in cls:
        sys.exit("[-] GKI Bypass: class_unregister() anchor not found in drivers/base/class.c")
    cls = cls.replace(
        unreg_anchor,
        "\tgki_bypass_on_class_unregister(cls);\n" + unreg_anchor,
        1,
    )
cls_path.write_text(cls)
print("[+] Hooked class_register()/class_unregister() in drivers/base/class.c")
PYEOF
fi

# ── 7. Integrate Baseband Guard ──────────────────────────────────────────────
if [[ "$ENABLE_BBG" == 1 ]]; then
  hdr "Integrating Baseband Guard"
  rm -rf "${KERNEL_DIR}/Baseband-guard"
  cp -a "${BBG_DIR}" "${KERNEL_DIR}/Baseband-guard"
  (cd "$KERNEL_DIR" && sh "${KERNEL_DIR}/Baseband-guard/setup.sh")
  log "Baseband Guard integrated"
fi

# ── 8. Integrate Re:Kernel ───────────────────────────────────────────────────
if [[ "$ENABLE_REKERNEL" == 1 ]]; then
  hdr "Integrating Re:Kernel"
  bash "${PROJ}/scripts/lib/rekernel.sh"
fi

# ── 8b. Integrate Built-in NoMount (CONFIG_NOMOUNT=y) ────────────────────────
if [[ "$ENABLE_NOMOUNT" == 1 ]]; then
  hdr "Integrating Built-in NoMount (${NOMOUNT_REF})"
  git -C "$NOMOUNT_DIR" checkout -q -- . 2>/dev/null || true
  git -C "$NOMOUNT_DIR" clean -fdq 2>/dev/null || true
  git -C "$NOMOUNT_DIR" checkout -q "$NOMOUNT_REF" \
    || git -C "$NOMOUNT_DIR" checkout -q "origin/${NOMOUNT_REF}" \
    || die "NoMount ref '${NOMOUNT_REF}' not found"

  [[ -d "${NOMOUNT_DIR}/kernel/src" ]] || die "NoMount kernel/src not found in ${NOMOUNT_DIR}"
  rm -rf "${KERNEL_DIR}/fs/nomount"
  mkdir -p "${KERNEL_DIR}/fs/nomount"
  cp -a "${NOMOUNT_DIR}/kernel/src/." "${KERNEL_DIR}/fs/nomount/"

  python3 - "$KERNEL_DIR" << 'PYEOF'
import sys, pathlib

kdir = pathlib.Path(sys.argv[1])

# Wire fs/Kconfig right before the final endmenu
kc_path = kdir / "fs/Kconfig"
kc = kc_path.read_text()
inc = 'source "fs/nomount/Kconfig"\n'
if inc not in kc:
    idx = kc.rfind("endmenu")
    if idx == -1:
        kc = kc.rstrip("\n") + "\n" + inc
    else:
        kc = kc[:idx] + inc + "\n" + kc[idx:]
    kc_path.write_text(kc)
    print("[+] Wired fs/Kconfig for NoMount")

# Wire fs/Makefile
mk_path = kdir / "fs/Makefile"
mk = mk_path.read_text()
mk_line = "obj-$(CONFIG_NOMOUNT) += nomount/\n"
if mk_line not in mk:
    mk = mk.rstrip("\n") + "\n" + mk_line
    mk_path.write_text(mk)
    print("[+] Wired fs/Makefile for NoMount")
PYEOF
  log "NoMount built-in sources staged in fs/nomount/"
fi

# ── 9. Integrate KernelSU-Next + SuSFS (ksunext variant) ─────────────────────
if [[ "$VARIANT" == "ksunext" ]]; then
  hdr "Integrating KernelSU-Next + SuSFS"

  git -C "$KSUNEXT_DIR" checkout -q -- . 2>/dev/null || true
  git -C "$KSUNEXT_DIR" clean -fdq 2>/dev/null || true
  if [[ -n "${KSUNEXT_REF:-}" ]]; then
    git -C "$KSUNEXT_DIR" checkout -q "$KSUNEXT_REF"
  fi

  git -C "$SUSFS_DIR" checkout -q -- . 2>/dev/null || true
  git -C "$SUSFS_DIR" clean -fdq 2>/dev/null || true
  if [[ -n "${SUSFS_REF:-}" ]]; then
    git -C "$SUSFS_DIR" checkout -q "$SUSFS_REF"
  fi

  KVCOMMIT="${KSUNEXT_VERBASE:-HEAD}"
  KVERNUM=$(( 30000 + $(git -C "$KSUNEXT_DIR" rev-list --count "$KVCOMMIT") ))
  KSUN_TAG="$(git -C "$KSUNEXT_DIR" describe --tags --abbrev=0 --match 'v[0-9]*' --exclude '*-legacy' "$KVCOMMIT" 2>/dev/null || echo 'v3.x')"
  KSUN_SHA="$(git -C "$KSUNEXT_DIR" rev-parse --short HEAD)"
  log "KernelSU-Next ${KSUN_TAG} (KSU_VERSION=${KVERNUM}, ref=${KSUN_SHA})"

  rm -rf "${KERNEL_DIR}/drivers/kernelsu"
  cp -a "${KSUNEXT_DIR}/kernel" "${KERNEL_DIR}/drivers/kernelsu"
  rm -rf "${KERNEL_DIR}/drivers/kernelsu/.git"

  # Materialize any symlinks pointing outside drivers/kernelsu (e.g. uapi)
  while IFS= read -r lnk; do
    [[ -n "$lnk" ]] || continue
    rel="${lnk#${KERNEL_DIR}/drivers/kernelsu/}"
    src_target="$(cd "$(dirname "${KSUNEXT_DIR}/kernel/${rel}")" && readlink -f "$(basename "$(readlink "$lnk")")" 2>/dev/null || true)"
    [[ -z "$src_target" ]] && src_target="$(readlink -f "${KSUNEXT_DIR}/kernel/${rel}" 2>/dev/null || true)"
    [[ -n "$src_target" && -e "$src_target" ]] || die "Cannot resolve KSU symlink: ${rel}"
    rm -f "$lnk"
    cp -aL "$src_target" "$lnk"
  done < <(find "${KERNEL_DIR}/drivers/kernelsu" -type l 2>/dev/null)

  # Pin KSU_GIT_VERSION/TAG since drivers/kernelsu is copied without .git
  KBD="${KERNEL_DIR}/drivers/kernelsu/Kbuild"
  if grep -q '^# Check if this is a git repository' "$KBD"; then
    PIN="# Pinned by local_build.sh
KSU_GIT_VERSION := $((KVERNUM - 30000))
KSU_GIT_TAG := ${KSUN_TAG}
KSU_GIT_VERSION_VALID := 1
"
    PIN="$PIN" awk '/^# Check if this is a git repository/ { printf "%s", ENVIRON["PIN"] } { print }' "$KBD" > "${KBD}.tmp"
    mv "${KBD}.tmp" "$KBD"
  fi

  # Wire drivers/Makefile & drivers/Kconfig
  grep -q 'kernelsu' "${KERNEL_DIR}/drivers/Makefile" || printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "${KERNEL_DIR}/drivers/Makefile"
  grep -q 'drivers/kernelsu/Kconfig' "${KERNEL_DIR}/drivers/Kconfig" || sed -i '/^endmenu/i\source "drivers/kernelsu/Kconfig"' "${KERNEL_DIR}/drivers/Kconfig"

  # Apply SuSFS files + kernel patch
  PATCH50="${SUSFS_DIR}/kernel_patches/50_add_susfs_in_gki-android15-6.6.patch"
  [[ -f "$PATCH50" ]] || die "SuSFS patch not found: ${PATCH50}"
  cp -f "${SUSFS_DIR}/kernel_patches/fs/"*            "${KERNEL_DIR}/fs/"
  cp -f "${SUSFS_DIR}/kernel_patches/include/linux/"* "${KERNEL_DIR}/include/linux/"
  (cd "$KERNEL_DIR" && patch -p1 --no-backup-if-mismatch --forward < "$PATCH50") \
    || die "SuSFS 50_ patch failed! Inspect rejects under ${KERNEL_DIR}"
  [[ -z "$(find "$KERNEL_DIR" -name '*.rej' | head -n1)" ]] || die "SuSFS 50_ patch left .rej files!"
  log "KernelSU-Next + SuSFS integrated cleanly"
fi

# ── 10. Compose GKI KMI-Safe .config ─────────────────────────────────────────
hdr "Configuring Kernel (gki_defconfig + fragments)"
if [[ "$CLEAN_OUT" == 1 ]]; then
  rm -rf "$OUT_DIR"
fi
mkdir -p "$OUT_DIR"

# Tune ARM64 codegen for SM8735 (1x Cortex-X4 + 7x Cortex-A720); KMI-safe
TUNE_FLAG=""
for cpu in cortex-a720 cortex-a710; do
  if clang --target=aarch64-linux-gnu "-mtune=${cpu}" -x c -c /dev/null -o /dev/null 2>/dev/null; then
    TUNE_FLAG="-mtune=${cpu}"
    break
  fi
done
[[ -n "$TUNE_FLAG" ]] && log "CPU microarchitecture tuning: ${TUNE_FLAG}"

MAKE_BASE=(
  make -C "$KERNEL_DIR" O="$OUT_DIR"
  ARCH=arm64 CC=clang LD=ld.lld AR=llvm-ar NM=llvm-nm
  OBJCOPY=llvm-objcopy OBJDUMP=llvm-objdump STRIP=llvm-strip
  LLVM=1 LLVM_IAS=1 LOCALVERSION=""
)
[[ -n "$TUNE_FLAG" ]] && MAKE_BASE+=("KCFLAGS=${TUNE_FLAG}")

"${MAKE_BASE[@]}" gki_defconfig

FRAGMENTS=("${PROJ}/configs/base.fragment")
[[ "$ENABLE_DROIDSPACES" == 1 ]] && FRAGMENTS+=("${PROJ}/configs/droidspaces.fragment")
[[ "$ENABLE_NOMOUNT" == 1 ]]     && FRAGMENTS+=("${PROJ}/configs/nomount.fragment")
[[ "$VARIANT" == "ksunext" ]]    && FRAGMENTS+=("${PROJ}/configs/ksunext_susfs.fragment")

(
  cd "$KERNEL_DIR"
  ARCH=arm64 KCONFIG_CONFIG="${OUT_DIR}/.config" \
    bash scripts/kconfig/merge_config.sh -m -O "$OUT_DIR" "${OUT_DIR}/.config" "${FRAGMENTS[@]}"
)

# Apply LOCALVERSION (disable LOCALVERSION_AUTO so uname has no -gXXXX-dirty suffix),
# LTO override, optional HZ override, and Boeffla toggle
"${KERNEL_DIR}/scripts/config" --file "${OUT_DIR}/.config" \
  --set-str CONFIG_LOCALVERSION "${KERNEL_NAME}" \
  -d CONFIG_LOCALVERSION_AUTO

case "$LTO_MODE" in
  thin)
    "${KERNEL_DIR}/scripts/config" --file "${OUT_DIR}/.config" \
      -d CONFIG_LTO_NONE -d CONFIG_LTO_CLANG_FULL -e CONFIG_LTO_CLANG -e CONFIG_LTO_CLANG_THIN
    ;;
  full)
    "${KERNEL_DIR}/scripts/config" --file "${OUT_DIR}/.config" \
      -d CONFIG_LTO_NONE -d CONFIG_LTO_CLANG_THIN -e CONFIG_LTO_CLANG -e CONFIG_LTO_CLANG_FULL
    ;;
  none)
    "${KERNEL_DIR}/scripts/config" --file "${OUT_DIR}/.config" \
      -d CONFIG_LTO_CLANG -d CONFIG_LTO_CLANG_FULL -d CONFIG_LTO_CLANG_THIN -e CONFIG_LTO_NONE
    ;;
  *) die "Unknown --lto mode: ${LTO_MODE} (expected: thin|full|none)" ;;
esac

case "$HZ_VAL" in
  100|250|300|500|1000)
    "${KERNEL_DIR}/scripts/config" --file "${OUT_DIR}/.config" \
      -d CONFIG_HZ_100 -d CONFIG_HZ_250 -d CONFIG_HZ_300 -d CONFIG_HZ_500 -d CONFIG_HZ_1000 \
      -e "CONFIG_HZ_${HZ_VAL}" --set-val CONFIG_HZ "${HZ_VAL}"
    ;;
  *) die "Unknown --hz value: ${HZ_VAL} (expected: 100|250|300|500|1000)" ;;
esac

if [[ "$ENABLE_BOEFFLA" == 0 ]]; then
  "${KERNEL_DIR}/scripts/config" --file "${OUT_DIR}/.config" -d CONFIG_BOEFFLA_WL_BLOCKER
fi

if [[ "$ENABLE_BYPASS" == 0 ]]; then
  "${KERNEL_DIR}/scripts/config" --file "${OUT_DIR}/.config" -d CONFIG_GKI_BYPASS_CHARGING
fi

if [[ "$ENABLE_BBG" == 1 ]]; then
  "${KERNEL_DIR}/scripts/config" --file "${OUT_DIR}/.config" -e CONFIG_BBG
  CUR_LSM="$(grep '^CONFIG_LSM=' "${OUT_DIR}/.config" | sed 's/^CONFIG_LSM="//;s/"$//' || true)"
  if [[ -n "$CUR_LSM" && ",${CUR_LSM}," != *",baseband_guard,"* ]]; then
    "${KERNEL_DIR}/scripts/config" --file "${OUT_DIR}/.config" --set-str CONFIG_LSM "${CUR_LSM},baseband_guard"
    log "Appended baseband_guard to CONFIG_LSM"
  fi
fi

"${MAKE_BASE[@]}" olddefconfig

# Verify key features survived olddefconfig
REQUIRED_CFGS=(
  "CONFIG_HZ_${HZ_VAL}"
  CONFIG_NTSYNC
  CONFIG_MQ_IOSCHED_ADIOS
  CONFIG_MQ_IOSCHED_DEFAULT_ADIOS
  CONFIG_KCOMPRESSD
  CONFIG_SCHED_BORE
  CONFIG_TCP_CONG_BBR
  CONFIG_TCP_CONG_BRUTAL
  CONFIG_DEFAULT_BBR
  CONFIG_DEFAULT_FQ
  CONFIG_NETFILTER_XT_TARGET_HL
  CONFIG_CRYPTO_LZ4HC
  CONFIG_CRYPTO_ZSTD
  CONFIG_CRYPTO_AES_ARM64_CE_CCM
  CONFIG_NTFS3_FS
  CONFIG_CIFS
  CONFIG_SQUASHFS
  CONFIG_SQUASHFS_ZSTD
  CONFIG_JOYSTICK_XPAD
  CONFIG_HID_PLAYSTATION
  CONFIG_HID_SONY
  CONFIG_HID_NINTENDO
  CONFIG_HID_STEAM
  CONFIG_HID_MICROSOFT
  CONFIG_HID_LOGITECH
  CONFIG_USB_CONFIGFS_F_HID
)
[[ "$ENABLE_BOEFFLA" == 1 ]]     && REQUIRED_CFGS+=(CONFIG_BOEFFLA_WL_BLOCKER)
[[ "$ENABLE_BYPASS" == 1 ]]      && REQUIRED_CFGS+=(CONFIG_GKI_BYPASS_CHARGING)
[[ "$ENABLE_BBG" == 1 ]]         && REQUIRED_CFGS+=(CONFIG_BBG)
[[ "$ENABLE_NOMOUNT" == 1 ]]     && REQUIRED_CFGS+=(CONFIG_NOMOUNT)
[[ "$ENABLE_DROIDSPACES" == 1 ]] && REQUIRED_CFGS+=(CONFIG_SYSVIPC CONFIG_IPC_NS CONFIG_PID_NS CONFIG_POSIX_MQUEUE CONFIG_DEVTMPFS CONFIG_OVERLAY_FS)
[[ "$VARIANT" == "ksunext" ]]    && REQUIRED_CFGS+=(CONFIG_KSU CONFIG_KSU_SUSFS)

MISSING_CFGS=()
for cfg in "${REQUIRED_CFGS[@]}"; do
  grep -qx "${cfg}=y" "${OUT_DIR}/.config" || MISSING_CFGS+=("$cfg")
done
if [[ "${#MISSING_CFGS[@]}" -gt 0 ]]; then
  die "Required Kconfig options dropped after olddefconfig: ${MISSING_CFGS[*]}"
fi
log "All required Kconfig options verified =y in ${OUT_DIR}/.config"

if [[ "$PATCH_ONLY" == 1 ]]; then
  log "--patch-only set; stopping before compilation."
  exit 0
fi

# ── 11. Compile Kernel (GKI KMI-Safe) ────────────────────────────────────────
hdr "Compiling Kernel (${JOBS} jobs, LTO=${LTO_MODE})"
"${MAKE_BASE[@]}" "-j${JOBS}" Image Image.gz Image.lz4

# ── 12. Verify Feature Symbols in System.map ─────────────────────────────────
hdr "Verifying Feature Symbols in System.map"
SMAP="${OUT_DIR}/System.map"
[[ -f "$SMAP" ]] || die "System.map not found at ${SMAP}"

REQUIRED_SYMS=(
  crc32_le_arm64_4way
  ntsync_misc
  adios_init
  kcompressd
  vm_workingset_protection_update_handler
  bbr_skb_marked_lost
  dualshock4_set_default_calibration
  tcp_brutal_ops
)
[[ "$ENABLE_BOEFFLA" == 1 ]]  && REQUIRED_SYMS+=(boeffla_wl_blocker_init)
[[ "$ENABLE_BYPASS" == 1 ]]   && REQUIRED_SYMS+=(gki_bypass_chg_init)
[[ "$VARIANT" == "ksunext" ]] && REQUIRED_SYMS+=(kernelsu_init susfs_init)

for sym in "${REQUIRED_SYMS[@]}"; do
  awk -v s="$sym" '$3 == s { found=1 } END { exit !found }' "$SMAP" \
    || die "Feature probe symbol '${sym}' missing from System.map!"
  log "Symbol verified: ${sym}"
done
if [[ "$ENABLE_NOMOUNT" == 1 ]]; then
  awk '$3 ~ /nomount/ { found=1 } END { exit !found }' "$SMAP" \
    || die "No NoMount symbols found in System.map!"
  log "Symbol verified: nomount (*nomount* present in System.map)"
fi

# ── 12b. GKI KMI / ABI CRC Gate (against ACK android/abi_gki_aarch64.stg) ────
if [[ -f "${KERNEL_DIR}/android/abi_gki_aarch64.stg" && -f "${OUT_DIR}/vmlinux.symvers" ]]; then
  hdr "Running GKI KMI / ABI CRC Gate"
  python3 - "${KERNEL_DIR}/android/abi_gki_aarch64.stg" "${OUT_DIR}/vmlinux.symvers" << 'PYEOF'
import re, sys, pathlib

stg_txt = pathlib.Path(sys.argv[1]).read_text()
sym_txt = pathlib.Path(sys.argv[2]).read_text()

stg = {}
for m in re.finditer(r'elf_symbol\s*\{[^}]*?\bname:\s*"([^"]+)"[^}]*?\bcrc:\s*(0x[0-9a-fA-F]+)', stg_txt, re.S):
    stg[m.group(1)] = int(m.group(2), 16)

built = {}
for line in sym_txt.splitlines():
    p = line.split("\t")
    if len(p) >= 2:
        built[p[1]] = int(p[0], 16)

matched = 0
mismatched = []
for name, crc in stg.items():
    if name in built:
        if built[name] == crc:
            matched += 1
        else:
            mismatched.append((name, hex(crc), hex(built[name])))

ml_exp = stg.get("module_layout")
ml_got = built.get("module_layout")
print(f"[+] GKI KMI check: {matched}/{matched + len(mismatched)} vmlinux STG symbols matched (mismatched={len(mismatched)})")
print(f"[+] module_layout: got={hex(ml_got) if ml_got else 'MISSING'} expected={hex(ml_exp) if ml_exp else 'UNKNOWN'}")
if mismatched:
    print("[-] KMI MISMATCHES (first 15):", mismatched[:15], file=sys.stderr)
    sys.exit(1)
PYEOF
fi

# ── 13. Package Flashable AnyKernel3 Zip ─────────────────────────────────────
hdr "Packaging AnyKernel3 Zip"
IMAGE_PATH="${OUT_DIR}/arch/arm64/boot/Image"
[[ -f "$IMAGE_PATH" ]] || die "Kernel Image missing at ${IMAGE_PATH}"

AK3_WORK="$(mktemp -d)"
trap 'rm -rf "$SCRATCH_IDX" "$AK3_WORK"' EXIT
cp -a "${AK3_DIR}/." "${AK3_WORK}/"
rm -rf "${AK3_WORK}/.git" "${AK3_WORK}/.github"
cp -f "${PROJ}/anykernel/anykernel.sh" "${AK3_WORK}/anykernel.sh"
chmod +x "${AK3_WORK}/anykernel.sh"
cp -f "$IMAGE_PATH" "${AK3_WORK}/Image"

KVER="$(awk -F' = ' '/^VERSION/{v=$2} /^PATCHLEVEL/{p=$2} /^SUBLEVEL/{s=$2} END{print v"."p"."s}' "${KERNEL_DIR}/Makefile")"
STAMP="$(date +%Y%m%d-%H%M)"
ZIP_NAME="JustTheTip-CLO-${VARIANT}-${KVER}-${STAMP}.zip"

mkdir -p "$RELEASE_DIR"
(cd "$AK3_WORK" && zip -r9 "${RELEASE_DIR}/${ZIP_NAME}" . -x 'README.md' -x '*placeholder' >/dev/null)
(cd "$RELEASE_DIR" && sha256sum "$ZIP_NAME" > "${ZIP_NAME}.sha256")

BUILD_END="$(date +%s)"
DIFF=$(( BUILD_END - BUILD_START ))

echo
echo "============================================================"
echo "[+] Build succeeded in $((DIFF / 60))m $((DIFF % 60))s"
echo "[+] Flashable zip : ${RELEASE_DIR}/${ZIP_NAME}"
echo "[+] Raw Image     : ${IMAGE_PATH}"
echo "============================================================"
ccache -s
