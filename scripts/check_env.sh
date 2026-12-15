#!/usr/bin/env bash
# check_env.sh — Preflight check for local POCO F7 (onyx, HOS4) kernel builds.
set -euo pipefail

CLANG_VARIANT="${1:-system}"
LTO_MODE="${2:-thin}"
STRICT="${STRICT:-1}"

RED='\033[1;31m'; GRN='\033[1;32m'; YLW='\033[1;33m'; CYN='\033[1;36m'; RST='\033[0m'
ok()   { echo -e "${GRN}[OK]${RST} $*"; }
warn() { echo -e "${YLW}[WARN]${RST} $*"; }
fail() { echo -e "${RED}[MISSING]${RST} $*"; }

echo -e "${CYN}=== Gama-Personal-Kernel-Builder — Environment Check ===${RST}"

REQUIRED_CMDS=(
  git curl tar xz zstd lz4 zip unzip make gcc g++ bc bison flex
  python3 perl jq ccache pahole rsync patch openssl dtc
)

MISSING_CMDS=()
for cmd in "${REQUIRED_CMDS[@]}"; do
  if command -v "$cmd" >/dev/null 2>&1; then
    ok "$cmd -> $(command -v "$cmd")"
  else
    fail "$cmd"
    MISSING_CMDS+=("$cmd")
  fi
done

if [[ "$CLANG_VARIANT" == "system" ]]; then
  for tool in clang ld.lld llvm-ar llvm-nm llvm-objcopy llvm-strip; do
    if command -v "$tool" >/dev/null 2>&1; then
      ok "$tool -> $(command -v "$tool")"
    else
      fail "$tool"
      MISSING_CMDS+=("$tool")
    fi
  done
  if command -v clang >/dev/null 2>&1; then
    echo "    $(clang --version | head -n1)"
  fi
else
  TOOL_DIR="${HOME}/toolchains/${CLANG_VARIANT}-clang"
  if [[ -x "${TOOL_DIR}/bin/clang" ]]; then
    ok "Toolchain (${CLANG_VARIANT}) -> ${TOOL_DIR}/bin/clang"
    echo "    $("${TOOL_DIR}/bin/clang" --version | head -n1)"
  else
    warn "Toolchain '${CLANG_VARIANT}' not downloaded yet (will be fetched by setup_clang.sh)"
  fi
fi

# Check RAM + Swap
TOTAL_RAM_MB=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
TOTAL_SWAP_MB=$(awk '/SwapTotal/ {print int($2/1024)}' /proc/meminfo)
TOTAL_MEM_MB=$((TOTAL_RAM_MB + TOTAL_SWAP_MB))
ok "Memory: ${TOTAL_RAM_MB} MiB RAM + ${TOTAL_SWAP_MB} MiB swap (${TOTAL_MEM_MB} MiB total)"
if [[ "$LTO_MODE" == "full" && "$TOTAL_MEM_MB" -lt 14000 ]]; then
  warn "Full LTO typically needs 14+ GiB RAM+swap; consider --lto thin (default) to avoid OOM."
fi

# Check disk space
FREE_GB=$(df -BG --output=avail . | tail -n1 | tr -dc '0-9')
if [[ "$FREE_GB" -ge 15 ]]; then
  ok "Disk space: ${FREE_GB} GiB free"
else
  warn "Low disk space: ${FREE_GB} GiB free (recommend >= 15 GiB for kernel source + build + ccache)"
fi

if [[ "${#MISSING_CMDS[@]}" -gt 0 ]]; then
  echo ""
  warn "Missing tools: ${MISSING_CMDS[*]}"
  if [[ -f /etc/arch-release ]]; then
    # Map command names to Arch package names
    ARCH_PKGS=()
    for c in "${MISSING_CMDS[@]}"; do
      case "$c" in
        clang) ARCH_PKGS+=(clang) ;;
        ld.lld) ARCH_PKGS+=(lld) ;;
        llvm-*) ARCH_PKGS+=(llvm) ;;
        pahole) ARCH_PKGS+=(pahole) ;;
        dtc) ARCH_PKGS+=(dtc) ;;
        python3) ARCH_PKGS+=(python) ;;
        g++) ARCH_PKGS+=(gcc) ;;
        *) ARCH_PKGS+=("$c") ;;
      esac
    done
    # Deduplicate
    UNIQ_PKGS=$(printf '%s\n' "${ARCH_PKGS[@]}" | sort -u | tr '\n' ' ')
    echo -e "${CYN}Install on Arch Linux with:${RST}"
    echo "  sudo pacman -S --needed ${UNIQ_PKGS}"
  elif command -v apt-get >/dev/null 2>&1; then
    echo -e "${CYN}Install on Debian/Ubuntu with:${RST}"
    echo "  sudo apt-get install -y bc bison build-essential ccache curl device-tree-compiler dwarves flex git jq libssl-dev libelf-dev lz4 rsync unzip zip clang lld llvm"
  fi
  if [[ "$STRICT" == "1" ]]; then
    exit 1
  fi
fi

echo -e "${GRN}=== Environment check passed ===${RST}"
