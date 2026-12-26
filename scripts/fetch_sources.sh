#!/usr/bin/env bash
# fetch_sources.sh — Download pinned kernel & addon sources into .build/
# Run this explicitly when you are ready to start building locally.
#
# Usage:
#   ./scripts/fetch_sources.sh                # Fetch everything
#   ./scripts/fetch_sources.sh --only kernel  # Fetch one component (kernel|ksunext|susfs|bbg|nomount|anykernel)
set -euo pipefail

PROJ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../sources.lock
source "${PROJ}/sources.lock"

BUILD_ROOT="${PROJ}/.build"
mkdir -p "$BUILD_ROOT"

ONLY="all"
if [[ "${1:-}" == "--only" && -n "${2:-}" ]]; then
  ONLY="$2"
fi

log() { echo "[+] $*"; }
die() { echo "[-] $*" >&2; exit 1; }

fetch_kernel() {
  local ksrc="${BUILD_ROOT}/kernel-source"

  if [[ ! -d "${ksrc}/.git" ]]; then
    rm -rf "$ksrc"
    if [[ -n "${KERNEL_COMMON_REF:-}" ]]; then
      log "Fetching kernel source (${KERNEL_COMMON_URL} @ ${KERNEL_COMMON_REF:0:12})..."
      mkdir -p "$ksrc"
      git -C "$ksrc" init -q -b "$KERNEL_COMMON_BRANCH"
      git -C "$ksrc" remote add origin "$KERNEL_COMMON_URL"
      git -C "$ksrc" fetch --depth=1 origin "$KERNEL_COMMON_REF"
      git -C "$ksrc" checkout -q FETCH_HEAD
    else
      log "Cloning kernel source (${KERNEL_COMMON_URL}, branch ${KERNEL_COMMON_BRANCH}, --depth=1)..."
      git clone --depth=1 --single-branch -b "$KERNEL_COMMON_BRANCH" "$KERNEL_COMMON_URL" "$ksrc"
    fi
  else
    log "Updating existing kernel source at ${ksrc}..."
    git -C "$ksrc" remote set-url origin "$KERNEL_COMMON_URL"
    git -C "$ksrc" reset -q --hard HEAD
    git -C "$ksrc" clean -fdx -q
    if [[ -n "${KERNEL_COMMON_REF:-}" ]]; then
      git -C "$ksrc" fetch --depth=1 origin "$KERNEL_COMMON_REF"
      git -C "$ksrc" checkout -q FETCH_HEAD
    else
      git -C "$ksrc" fetch --depth=1 origin "$KERNEL_COMMON_BRANCH"
      git -C "$ksrc" checkout -q -B "$KERNEL_COMMON_BRANCH" FETCH_HEAD
    fi
  fi

  local got_ver got_sha
  got_ver="$(awk -F' = ' '/^VERSION/{v=$2} /^PATCHLEVEL/{p=$2} /^SUBLEVEL/{s=$2} END{print v"."p"."s}' "${ksrc}/Makefile")"
  got_sha="$(git -C "$ksrc" rev-parse HEAD)"
  if [[ -n "${KERNEL_COMMON_VERSION:-}" && "$got_ver" != "$KERNEL_COMMON_VERSION" ]]; then
    echo "[!] Note: fetched kernel version is ${got_ver} (sources.lock notes ${KERNEL_COMMON_VERSION})"
  fi
  log "Kernel source ready: ${ksrc} (${got_ver} @ ${got_sha:0:12})"
}

fetch_ksunext() {
  local dir="${BUILD_ROOT}/KernelSU-Next"
  if [[ ! -d "${dir}/.git" ]]; then
    log "Cloning KernelSU-Next (full history required for KSU_VERSION rev-count)..."
    git clone -b "$KSUNEXT_BRANCH" "$KSUNEXT_REPO" "$dir"
  else
    log "Fetching KernelSU-Next updates..."
    git -C "$dir" fetch origin "$KSUNEXT_BRANCH" --tags --force
  fi
  if [[ -n "${KSUNEXT_REF:-}" ]] && git -C "$dir" cat-file -e "${KSUNEXT_REF}^{commit}" 2>/dev/null; then
    git -C "$dir" checkout -q "$KSUNEXT_REF"
  else
    [[ -n "${KSUNEXT_REF:-}" ]] && echo "[!] KSUNEXT_REF=${KSUNEXT_REF:0:12} not in branch history (upstream rebase); using origin/${KSUNEXT_BRANCH}"
    git -C "$dir" checkout -q -B "$KSUNEXT_BRANCH" "origin/${KSUNEXT_BRANCH}"
  fi
  log "KernelSU-Next ready at $(git -C "$dir" rev-parse --short HEAD) (${KSUNEXT_BRANCH})"
}

fetch_susfs() {
  local dir="${BUILD_ROOT}/susfs4ksu"
  if [[ ! -d "${dir}/.git" ]]; then
    log "Cloning susfs4ksu (${SUSFS_BRANCH}, --depth=1)..."
    if [[ -n "${SUSFS_REF:-}" ]]; then
      mkdir -p "$dir"
      git -C "$dir" init -q -b "$SUSFS_BRANCH"
      git -C "$dir" remote add origin "$SUSFS_REPO"
      git -C "$dir" fetch --depth=1 origin "$SUSFS_REF"
      git -C "$dir" checkout -q FETCH_HEAD
    else
      git clone --depth=1 --single-branch -b "$SUSFS_BRANCH" "$SUSFS_REPO" "$dir"
    fi
  else
    log "Fetching susfs4ksu updates..."
    if [[ -n "${SUSFS_REF:-}" ]]; then
      git -C "$dir" fetch --depth=1 origin "$SUSFS_REF"
      git -C "$dir" checkout -q FETCH_HEAD
    else
      git -C "$dir" fetch --depth=1 origin "$SUSFS_BRANCH"
      git -C "$dir" checkout -q -B "$SUSFS_BRANCH" FETCH_HEAD
    fi
  fi
  log "susfs4ksu ready at $(git -C "$dir" rev-parse --short HEAD)"
}

fetch_bbg() {
  local dir="${BUILD_ROOT}/Baseband-guard"
  if [[ ! -d "${dir}/.git" ]]; then
    log "Cloning Baseband-guard..."
    git clone --depth=1 -b "$BBG_BRANCH" "$BBG_REPO" "$dir"
  else
    log "Updating Baseband-guard..."
    git -C "$dir" fetch --depth=1 origin "$BBG_BRANCH"
    git -C "$dir" reset --hard "origin/${BBG_BRANCH}"
  fi
  log "Baseband-guard ready at ${dir}"
}

fetch_nomount() {
  local dir="${BUILD_ROOT}/nomount"
  if [[ ! -d "${dir}/.git" ]]; then
    log "Fetching NoMount (${NOMOUNT_REPO} @ ${NOMOUNT_REF:0:12}, --depth=1)..."
    mkdir -p "$dir"
    git -C "$dir" init -q
    git -C "$dir" remote add origin "$NOMOUNT_REPO"
    git -C "$dir" fetch --depth=1 origin "$NOMOUNT_REF" --tags
    git -C "$dir" checkout -q FETCH_HEAD
  else
    log "Fetching NoMount (${NOMOUNT_REF:0:12})..."
    git -C "$dir" remote set-url origin "$NOMOUNT_REPO"
    git -C "$dir" fetch --depth=1 origin "$NOMOUNT_REF" --tags
    git -C "$dir" checkout -q FETCH_HEAD
  fi
  log "NoMount pinned at ${NOMOUNT_REF:0:12} ($(git -C "$dir" rev-parse --short HEAD))"
}

fetch_anykernel() {
  local dir="${BUILD_ROOT}/AnyKernel3"
  local arm64_dir="${BUILD_ROOT}/AnyKernel3-arm64-tools"
  if [[ ! -d "${dir}/.git" ]]; then
    log "Cloning AnyKernel3..."
    git clone --depth=1 -b "$ANYKERNEL_BRANCH" "$ANYKERNEL_REPO" "$dir"
  else
    log "Updating AnyKernel3..."
    git -C "$dir" fetch --depth=1 origin "$ANYKERNEL_BRANCH"
    git -C "$dir" reset --hard "origin/${ANYKERNEL_BRANCH}"
  fi

  # Overlay official arm64-tools binaries (SM8735/onyx is ARM64-only; 32-bit
  # busybox fails with "Busybox setup failed" in OrangeFox/TWRP recovery).
  if [[ ! -d "${arm64_dir}/.git" ]]; then
    log "Cloning AnyKernel3 arm64-tools..."
    git clone --depth=1 -b arm64-tools "$ANYKERNEL_REPO" "$arm64_dir"
  else
    log "Updating AnyKernel3 arm64-tools..."
    git -C "$arm64_dir" fetch --depth=1 origin arm64-tools
    git -C "$arm64_dir" reset --hard origin/arm64-tools
  fi
  for bin in busybox fec httools_static lptools_static magiskboot magiskpolicy snapshotupdater_static; do
    if [[ -f "${arm64_dir}/${bin}" ]]; then
      cp -f "${arm64_dir}/${bin}" "${dir}/tools/${bin}"
      chmod 755 "${dir}/tools/${bin}"
    fi
  done
  log "AnyKernel3 ready at ${dir} (with arm64-tools)"
}

case "$ONLY" in
  all)
    fetch_kernel
    fetch_ksunext
    fetch_susfs
    fetch_bbg
    fetch_nomount
    fetch_anykernel
    ;;
  kernel)    fetch_kernel ;;
  ksunext)   fetch_ksunext ;;
  susfs)     fetch_susfs ;;
  bbg)       fetch_bbg ;;
  nomount)   fetch_nomount ;;
  anykernel) fetch_anykernel ;;
  *)         die "Unknown target '$ONLY' (expected: all|kernel|ksunext|susfs|bbg|nomount|anykernel)" ;;
esac

log "All requested sources fetched into ${BUILD_ROOT}"
