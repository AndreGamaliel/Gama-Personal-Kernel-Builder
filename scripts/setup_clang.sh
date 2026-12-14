#!/usr/bin/env bash
# setup_clang.sh — Configure local (or CI) Clang toolchain.
# Supports: system, neutron, cirrus, aosp, weebx, zyc
set -euo pipefail

PROJ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLANG_VARIANT="${1:-system}"
TOOLCHAIN_DIR="${HOME}/toolchains/${CLANG_VARIANT}-clang"
LOCAL_ENV_FILE="${PROJ}/.build/clang.env"

emit_env() {
  local clang_bin="$1" compiler_str="$2"
  mkdir -p "${PROJ}/.build"
  cat > "$LOCAL_ENV_FILE" << EOF
export CLANG_VARIANT="${CLANG_VARIANT}"
export CLANG_PATH="${clang_bin}"
export KBUILD_COMPILER_STRING="${compiler_str}"
EOF

  if [[ -n "${GITHUB_ENV:-}" ]]; then
    {
      echo "CLANG_VARIANT=${CLANG_VARIANT}"
      echo "CLANG_PATH=${clang_bin}"
      echo "KBUILD_COMPILER_STRING=${compiler_str}"
    } >> "${GITHUB_ENV}"
  fi
  if [[ -n "${GITHUB_PATH:-}" ]]; then
    echo "${clang_bin}" >> "${GITHUB_PATH}"
  fi

  echo "[+] Clang ready: ${clang_bin} (${compiler_str})"
  "${clang_bin}/clang" --version | head -n 2
}

if [[ "${CLANG_VARIANT}" == "system" ]]; then
  CLANG_BIN="$(dirname "$(command -v clang || true)")"
  if [[ -z "${CLANG_BIN}" || ! -x "${CLANG_BIN}/clang" ]]; then
    echo "[-] System clang not found in PATH" >&2
    exit 1
  fi
  VER="$("${CLANG_BIN}/clang" --version | head -n1 | grep -oP 'clang version \K[0-9.]+' || echo "system")"
  emit_env "${CLANG_BIN}" "System Clang ${VER}"
  exit 0
fi

if [[ -x "${TOOLCHAIN_DIR}/bin/clang" ]]; then
  CLANG_BIN="${TOOLCHAIN_DIR}/bin"
  VER="$("${CLANG_BIN}/clang" --version | head -n1 | grep -oP 'clang version \K[0-9.]+' || echo "cached")"
  case "${CLANG_VARIANT}" in
    neutron) COMPILER_STRING="Neutron Clang ${VER}" ;;
    cirrus)  COMPILER_STRING="Cirrus Clang ${VER}" ;;
    aosp)    COMPILER_STRING="AOSP Clang ${VER}" ;;
    weebx)   COMPILER_STRING="WeebX Clang ${VER}" ;;
    zyc)     COMPILER_STRING="ZyC Clang ${VER}" ;;
    *)       COMPILER_STRING="${CLANG_VARIANT} Clang ${VER}" ;;
  esac
  emit_env "${CLANG_BIN}" "${COMPILER_STRING}"
  exit 0
fi

echo "[*] Setting up Clang: ${CLANG_VARIANT}"

case "${CLANG_VARIANT}" in
  neutron)
    mkdir -p "${TOOLCHAIN_DIR}"
    cd "${TOOLCHAIN_DIR}"
    curl --max-time 60 --retry 3 -fLo antman https://raw.githubusercontent.com/Neutron-Toolchains/antman/main/antman
    chmod +x antman
    for i in 1 2 3; do
      ./antman -S && break
      echo "[!] antman -S failed (attempt ${i}/3), retrying in 15s..."
      sleep 15
      [[ "${i}" -eq 3 ]] && { echo "[-] antman -S failed after 3 attempts" >&2; exit 1; }
    done
    for i in 1 2 3; do
      ./antman --patch=glibc && break
      echo "[!] antman --patch=glibc failed (attempt ${i}/3), retrying in 15s..."
      sleep 15
      [[ "${i}" -eq 3 ]] && { echo "[-] antman --patch=glibc failed after 3 attempts" >&2; exit 1; }
    done
    CLANG_BIN="${TOOLCHAIN_DIR}/bin"
    VER="$("${CLANG_BIN}/clang" --version | head -n1 | grep -oP 'clang version \K[0-9.]+' || echo "latest")"
    COMPILER_STRING="Neutron Clang ${VER}"
    ;;
  cirrus)
    CIRRUS_URL="$(curl -s --max-time 30 https://api.github.com/repos/greenforce-project/greenforce_clang/releases/latest \
      | python3 -c "import json,sys; d=json.load(sys.stdin); print(next((x['browser_download_url'] for x in d.get('assets',[]) if x['name'].endswith('.tar.gz')), ''))")"
    [[ -n "${CIRRUS_URL}" ]] || { echo "[-] Cirrus release not found" >&2; exit 1; }
    mkdir -p "${TOOLCHAIN_DIR}"
    curl -fL --retry 5 --retry-delay 15 --retry-all-errors -C - --max-time 300 -o /tmp/cirrus-clang.tar.gz "${CIRRUS_URL}"
    tar -xf /tmp/cirrus-clang.tar.gz -C "${TOOLCHAIN_DIR}" --strip-components=1
    rm -f /tmp/cirrus-clang.tar.gz
    CLANG_BIN="${TOOLCHAIN_DIR}/bin"
    VER="$("${CLANG_BIN}/clang" --version | head -n1 | grep -oP 'clang version \K[0-9.]+' || echo "latest")"
    COMPILER_STRING="Cirrus Clang ${VER}"
    ;;
  aosp)
    CLANG_VER="r596125"
    AOSP_TAG="android-17.0.0_r1"
    AOSP_URL="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/${AOSP_TAG}/clang-${CLANG_VER}.tar.gz"
    mkdir -p "${TOOLCHAIN_DIR}"
    curl -fL --retry 5 --retry-delay 15 --retry-all-errors -C - --max-time 300 -o /tmp/aosp-clang.tar.gz "${AOSP_URL}"
    tar -xf /tmp/aosp-clang.tar.gz -C "${TOOLCHAIN_DIR}"
    rm -f /tmp/aosp-clang.tar.gz
    CLANG_BIN="${TOOLCHAIN_DIR}/bin"
    VER="$("${CLANG_BIN}/clang" --version | head -n1 | grep -oP 'clang version \K[0-9.]+' || echo "${CLANG_VER}")"
    COMPILER_STRING="AOSP Clang ${VER} (${CLANG_VER})"
    ;;
  weebx)
    WEEBX_URL="$(curl -s --max-time 30 https://raw.githubusercontent.com/XSans0/WeebX-Clang/main/main/link.txt)"
    [[ -n "${WEEBX_URL}" ]] || { echo "[-] WeebX URL not found" >&2; exit 1; }
    mkdir -p "${TOOLCHAIN_DIR}"
    curl -fL --retry 5 --retry-delay 15 --retry-all-errors -C - --max-time 300 -o /tmp/weebx-clang.tar.gz "${WEEBX_URL}"
    tar -xf /tmp/weebx-clang.tar.gz -C "${TOOLCHAIN_DIR}" --strip-components=1
    rm -f /tmp/weebx-clang.tar.gz
    CLANG_BIN="${TOOLCHAIN_DIR}/bin"
    VER="$("${CLANG_BIN}/clang" --version | head -n1 | grep -oP 'clang version \K[0-9.]+' || echo "latest")"
    COMPILER_STRING="WeebX Clang ${VER}"
    ;;
  zyc)
    ZYC_URL="$(curl -sL --max-time 30 https://raw.githubusercontent.com/ZyCromerZ/Clang/main/Clang-main-link.txt | tr -d '[:space:]')"
    [[ -n "${ZYC_URL}" ]] || { echo "[-] ZyC URL not found" >&2; exit 1; }
    mkdir -p "${TOOLCHAIN_DIR}"
    curl -fL --retry 5 --retry-delay 15 --retry-all-errors -C - --max-time 300 -o /tmp/zyc-clang.tar.gz "${ZYC_URL}"
    BIN_PATH="$(tar -tf /tmp/zyc-clang.tar.gz 2>/dev/null | grep -m1 'bin/clang$')"
    [[ -n "$BIN_PATH" ]] || { echo "[-] bin/clang not found in ZyC tarball" >&2; exit 1; }
    DEPTH="$(echo "$BIN_PATH" | tr '/' '\n' | wc -l)"
    STRIP=$(( DEPTH - 2 ))
    [[ "$STRIP" -lt 0 ]] && STRIP=0
    tar -xf /tmp/zyc-clang.tar.gz -C "${TOOLCHAIN_DIR}" --strip-components="${STRIP}"
    rm -f /tmp/zyc-clang.tar.gz
    CLANG_BIN="${TOOLCHAIN_DIR}/bin"
    VER="$("${CLANG_BIN}/clang" --version | head -n1 | grep -oP 'clang version \K[0-9.]+' || echo "latest")"
    COMPILER_STRING="ZyC Clang ${VER}"
    ;;
  *)
    echo "[-] Unknown clang variant: ${CLANG_VARIANT} (use: system|neutron|cirrus|aosp|weebx|zyc)" >&2
    exit 1
    ;;
esac

emit_env "${CLANG_BIN}" "${COMPILER_STRING}"
