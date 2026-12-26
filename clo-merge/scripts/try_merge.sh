#!/usr/bin/env bash
# clo-merge/scripts/try_merge.sh — Non-destructive test/merge of JustTheTip-6.6 x Paw-Kernel (CLO r18-rel)
# Works strictly inside .build/clo-merge-work/ — NEVER modifies .build/kernel-source or main builder files.
#
# Usage:
#   ./clo-merge/scripts/try_merge.sh --mode ack-3way          # Recommended: 3-way merge via CLO's ACK base (keeps 6.6.166!)
#   ./clo-merge/scripts/try_merge.sh --mode full-merge        # Direct git merge of Paw-Kernel into JustTheTip-6.6
#   ./clo-merge/scripts/try_merge.sh --check-builder-patches  # Sequentially test ../patches/series on current merged tree
#   ./clo-merge/scripts/try_merge.sh --clean                  # Remove .build/clo-merge-work/
set -euo pipefail

CM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJ="$(cd "${CM_DIR}/.." && pwd)"
# shellcheck source=../../sources.lock
source "${PROJ}/sources.lock"
# shellcheck source=../clo.lock
source "${CM_DIR}/clo.lock"

WORK="${PROJ}/.build/clo-merge-work"
MERGED="${WORK}/merged"
CONFLICTS_TXT="${WORK}/conflicts.txt"
SUBSYS_TXT="${WORK}/conflicts-by-subsystem.txt"

MODE="ack-3way"
CHECK_ONLY=0
DO_CLEAN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)
      MODE="${2:?missing value for --mode}"
      shift 2
      ;;
    --mode=*)
      MODE="${1#*=}"
      shift
      ;;
    --check-builder-patches)
      CHECK_ONLY=1
      shift
      ;;
    --clean)
      DO_CLEAN=1
      shift
      ;;
    -h|--help)
      sed -n '2,10p' "$0"
      exit 0
      ;;
    *)
      echo "[-] Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

log()  { echo "[+] $*"; }
warn() { echo "[!] $*"; }
die()  { echo "[-] $*" >&2; exit 1; }

if [[ "$DO_CLEAN" -eq 1 ]]; then
  rm -rf "$WORK"
  log "Cleaned ${WORK}"
  exit 0
fi

ensure_ref() {
  local remote="$1" ref="$2" label="$3"
  if git -C "$MERGED" cat-file -e "${ref}^{commit}" 2>/dev/null; then
    log "Using cached ${label} (${ref:0:12})"
    return 0
  fi
  log "Fetching ${label} (${ref:0:12})..."
  git -C "$MERGED" fetch --depth=1 "$remote" "$ref"
}

check_builder_patches() {
  [[ -d "${MERGED}/.git" ]] || die "Merged tree not found at ${MERGED}; run a merge mode first."
  log "Sequentially testing main builder patches (patches/series) against ${MERGED}..."
  local pass=0 fail=0 line pname ppath
  # Snapshot current index/worktree into a temp commit on detached HEAD so we can apply sequentially and restore
  local orig_branch
  orig_branch="$(git -C "$MERGED" symbolic-ref --short HEAD 2>/dev/null || true)"
  local has_merge_head=0
  [[ -f "${MERGED}/.git/MERGE_HEAD" ]] && has_merge_head=1

  while IFS= read -r line; do
    line="${line%%#*}"
    line="$(echo "$line" | xargs)"
    [[ -z "$line" ]] && continue
    pname="${line%% *}"
    ppath="${PROJ}/patches/${pname}"
    if git -C "$MERGED" apply --check "$ppath" 2>/dev/null; then
      git -C "$MERGED" apply "$ppath"
      echo "  [OK]   ${pname}"
      pass=$((pass + 1))
    else
      echo "  [FAIL] ${pname}"
      fail=$((fail + 1))
    fi
  done < "${PROJ}/patches/series"

  # Restore working tree cleanly to pre-check state (only if not mid-conflict)
  if [[ "$has_merge_head" -eq 0 ]]; then
    git -C "$MERGED" checkout -q -- .
    git -C "$MERGED" clean -fd -q
  fi

  log "Builder patch check: ${pass} passed, ${fail} failed."
  return "$fail"
}

if [[ "$CHECK_ONLY" -eq 1 ]]; then
  check_builder_patches
  exit $?
fi

mkdir -p "$WORK"

# 1. Prepare isolated git repo in .build/clo-merge-work/merged
if [[ ! -d "${MERGED}/.git" ]]; then
  log "Initializing isolated merge workspace at ${MERGED}..."
  mkdir -p "$MERGED"
  git -C "$MERGED" init -q -b merge-test
  git -C "$MERGED" remote add justthetip "$KERNEL_COMMON_URL"
  git -C "$MERGED" remote add paw "$PAW_KERNEL_URL"
  git -C "$MERGED" remote add ack "https://android.googlesource.com/kernel/common"
else
  git -C "$MERGED" merge --abort 2>/dev/null || true
  git -C "$MERGED" reset -q --hard HEAD 2>/dev/null || true
  git -C "$MERGED" clean -fdx -q
  git -C "$MERGED" remote set-url justthetip "$KERNEL_COMMON_URL"
  git -C "$MERGED" remote set-url paw "$PAW_KERNEL_URL"
fi

# Local repo identity so commit-tree and merge never fail on systems without global git user.name/email
git -C "$MERGED" config user.name "clo-merge"
git -C "$MERGED" config user.email "clo-merge@local"

# Ensure all needed commits are cached locally
ensure_ref justthetip "$KERNEL_COMMON_REF" "JustTheTip-6.6"
JTT_SHA="$KERNEL_COMMON_REF"

if [[ -n "${PAW_KERNEL_REF:-}" && "$PAW_KERNEL_REF" != "__PAW_SHA__" ]]; then
  ensure_ref paw "$PAW_KERNEL_REF" "Paw-Kernel (${PAW_KERNEL_BRANCH})"
  PAW_SHA="$PAW_KERNEL_REF"
else
  log "Fetching Paw-Kernel (${PAW_KERNEL_BRANCH})..."
  git -C "$MERGED" fetch --depth=1 paw "$PAW_KERNEL_BRANCH"
  PAW_SHA="$(git -C "$MERGED" rev-parse FETCH_HEAD)"
fi

# Pin refs so git gc never prunes our cached objects
git -C "$MERGED" update-ref refs/clo-cache/justthetip "$JTT_SHA"
git -C "$MERGED" update-ref refs/clo-cache/paw "$PAW_SHA"

git -C "$MERGED" checkout -q -B merge-test "$JTT_SHA"
log "Workspace base set to JustTheTip-6.6 (${JTT_SHA:0:12}, $(awk -F' = ' '/^VERSION/{v=$2} /^PATCHLEVEL/{p=$2} /^SUBLEVEL/{s=$2} END{print v"."p"."s}' "${MERGED}/Makefile"))"

# 2. Perform selected merge strategy
MERGE_RC=0
if [[ "$MODE" == "ack-3way" ]]; then
  ensure_ref ack "$CLO_UPSTREAM_ACK_SHA" "CLO ACK base (${CLO_UPSTREAM_ACK_TAG})"
  ACK_BASE="$CLO_UPSTREAM_ACK_SHA"
  git -C "$MERGED" update-ref refs/clo-cache/ack-base "$ACK_BASE"

  log "Running true 3-way tree merge: base=ACK(${ACK_BASE:0:12}), ours=JustTheTip-6.6(${JTT_SHA:0:12}), theirs=Paw-Kernel(${PAW_SHA:0:12})..."
  JTT_TREE="$(git -C "$MERGED" rev-parse "${JTT_SHA}^{tree}")"
  PAW_TREE="$(git -C "$MERGED" rev-parse "${PAW_SHA}^{tree}")"
  BASE_TREE="$(git -C "$MERGED" rev-parse "${ACK_BASE}^{tree}")"

  SYN_BASE="$(git -C "$MERGED" commit-tree "$BASE_TREE" -m "Synthetic ACK base ${ACK_BASE:0:12}")"
  SYN_JTT="$(git -C "$MERGED" commit-tree "$JTT_TREE" -p "$SYN_BASE" -m "JustTheTip-6.6 ${JTT_SHA:0:12}")"
  SYN_PAW="$(git -C "$MERGED" commit-tree "$PAW_TREE" -p "$SYN_BASE" -m "Paw-Kernel r18-rel ${PAW_SHA:0:12}")"

  git -C "$MERGED" checkout -q -B merge-test "$SYN_JTT"
  set +e
  git -C "$MERGED" merge --no-commit --no-ff -X rename-threshold=50 "$SYN_PAW" > "${WORK}/merge.log" 2>&1
  MERGE_RC=$?
  set -e
elif [[ "$MODE" == "full-merge" ]]; then
  log "Running direct unrelated-histories merge of Paw-Kernel (${PAW_SHA:0:12}) into JustTheTip-6.6 (${JTT_SHA:0:12})..."
  set +e
  git -C "$MERGED" merge --allow-unrelated-histories --no-commit --no-ff "$PAW_SHA" > "${WORK}/merge.log" 2>&1
  MERGE_RC=$?
  set -e
else
  die "Unknown mode '$MODE' (expected: ack-3way | full-merge)"
fi

if [[ "$MERGE_RC" -gt 1 ]]; then
  cat "${WORK}/merge.log" >&2
  die "git merge failed fatally (exit ${MERGE_RC})"
fi

# 3. Summarize results & conflicts
MERGED_VER="$(awk -F' = ' '/^VERSION/{v=$2} /^PATCHLEVEL/{p=$2} /^SUBLEVEL/{s=$2} END{print v"."p"."s}' "${MERGED}/Makefile" 2>/dev/null || echo unknown)"
git -C "$MERGED" diff --name-only --diff-filter=U | sort > "$CONFLICTS_TXT"
CONFLICT_COUNT="$(wc -l < "$CONFLICTS_TXT")"
CHANGED_COUNT="$(git -C "$MERGED" diff --cached --name-only | wc -l)"

awk -F/ '{ if (NF >= 2) print $1"/"$2; else print $1 }' "$CONFLICTS_TXT" \
  | sort | uniq -c | sort -rn > "$SUBSYS_TXT" || true

echo ""
echo "============================================================"
echo " CLO Merge Report (mode=${MODE})"
echo "============================================================"
echo " Base (ours)   : JustTheTip-6.6 @ ${JTT_SHA:0:12}"
echo " CLO (theirs)  : Paw-Kernel r18-rel @ ${PAW_SHA:0:12}"
echo " Result version: ${MERGED_VER}"
echo " Merge exit    : ${MERGE_RC}"
echo " Cleanly merged: ${CHANGED_COUNT} files"
echo " Conflicts     : ${CONFLICT_COUNT} files"
echo " Workspace     : ${MERGED}"
echo " Conflict list : ${CONFLICTS_TXT}"
echo "============================================================"

if [[ "$CONFLICT_COUNT" -gt 0 ]]; then
  echo ""
  echo "Conflicting subsystems:"
  head -n 30 "$SUBSYS_TXT"
  echo ""
  echo "First 30 conflicting files:"
  head -n 30 "$CONFLICTS_TXT"
  echo ""
  warn "Merge has ${CONFLICT_COUNT} conflicting file(s). Main builder (.build/kernel-source) is untouched."
  warn "Inspect ${CONFLICTS_TXT}, resolve in ${MERGED}, or save fixups under clo-merge/patches/."
  exit 0
fi

# 4. If clean, apply any clo-merge/patches/series fixups
while IFS= read -r line; do
  line="${line%%#*}"
  line="$(echo "$line" | xargs)"
  [[ -z "$line" ]] && continue
  pname="${line%% *}"
  ppath="${CM_DIR}/patches/${pname}"
  log "Applying clo-merge fixup patch: ${pname}"
  git -C "$MERGED" apply --check "$ppath" || die "clo-merge patch failed: ${pname}"
  git -C "$MERGED" apply "$ppath"
done < "${CM_DIR}/patches/series"

log "Merge succeeded with 0 conflicts! Running builder patch check..."
check_builder_patches || true
