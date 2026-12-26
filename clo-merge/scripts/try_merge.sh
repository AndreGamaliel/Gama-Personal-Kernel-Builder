#!/usr/bin/env bash
# clo-merge/scripts/try_merge.sh — Non-destructive test/merge of JustTheTip-6.6 x Paw-Kernel (CLO r18-rel)
# Works strictly inside .build/clo-merge-work/ — NEVER modifies .build/kernel-source or main builder files.
#
# Usage:
#   ./clo-merge/scripts/try_merge.sh --mode ack-3way --resolve           # Merge + auto-resolve conflicts (CLO-priority) + test all 29 patches
#   ./clo-merge/scripts/try_merge.sh --mode ack-3way --resolve --compile # Same + isolated gki_defconfig & targeted Clang compile check
#   ./clo-merge/scripts/try_merge.sh --mode ack-3way                     # Raw merge report only (no auto-resolve)
#   ./clo-merge/scripts/try_merge.sh --check-builder-patches             # Sequentially test all 29 patches on current merged tree
#   ./clo-merge/scripts/try_merge.sh --clean                             # Remove .build/clo-merge-work/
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
AUTO_RESOLVE=0
DO_COMPILE=0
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
    --resolve)
      AUTO_RESOLVE=1
      shift
      ;;
    --compile|--compile-check)
      DO_COMPILE=1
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
      sed -n '2,11p' "$0"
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
  if [[ "$remote" == "ack" ]]; then
    # Fetch ACK into an isolated temp bare repo and import as a non-shallow tree commit
    # so $MERGED never mixes multiple .git/shallow roots (fixes Git 2.56+ 'shallow file has changed')
    local ack_tmp="${WORK}/ack-fetch.git"
    rm -rf "$ack_tmp"
    git init -q --bare "$ack_tmp"
    git -C "$ack_tmp" fetch -q --depth=1 --no-tags "https://android.googlesource.com/kernel/common" "$ref"
    local ack_tree ack_syn
    ack_tree="$(git -C "$ack_tmp" rev-parse FETCH_HEAD^{tree})"
    ack_syn="$(git -C "$ack_tmp" -c user.name="clo-merge" -c user.email="clo-merge@local" commit-tree "$ack_tree" -m "ACK base ${ref:0:12}")"
    git -C "$ack_tmp" update-ref refs/heads/ack-snap "$ack_syn"
    git -C "$MERGED" fetch -q "$ack_tmp" refs/heads/ack-snap:refs/clo-cache/ack-base
    rm -rf "$ack_tmp"
  else
    # JustTheTip-6.6 (4 commits) and Paw-Kernel (1 commit) are already compact standalone repos;
    # fetching without --depth=1 keeps $MERGED completely non-shallow.
    git -C "$MERGED" fetch --no-tags "$remote" "$ref"
  fi
}

resolve_conflicts_clo_priority() {
  log "Auto-resolving conflicts (prioritizing CLO/theirs + safe ACK core merges)..."
  python3 - "$MERGED" "$CONFLICTS_TXT" << 'PYEOF'
import subprocess, sys
from pathlib import Path

MERGED = Path(sys.argv[1])
CONFLICTS = [l for l in Path(sys.argv[2]).read_text().splitlines() if l.strip()]

def run(cmd, check=True):
    return subprocess.run(cmd, cwd=MERGED, check=check, capture_output=True, text=True)

st = run(["git", "status", "--porcelain", "-uno"]).stdout.splitlines()
code_map = {l[3:]: l[:2] for l in st}

c_theirs = c_ours = c_both = 0
for rel in CONFLICTS:
    code = code_map.get(rel, "UU")
    p = MERGED / rel
    if rel == "kernel/dma/swiotlb.c":
        # ACK 6.6.166 already passes void *vaddr as parameter; CLO redeclares it
        run(["git", "checkout", "--ours", "--", rel])
        run(["git", "add", "--", rel])
        c_ours += 1
    elif rel == "drivers/virtio/virtio_mmio.c":
        # Keep BOTH ACK wake_irq_enabled and CLO lock/virtqueues/mem_pool
        lines = p.read_text().splitlines(keepends=True)
        out = []
        i = 0
        while i < len(lines):
            if lines[i].startswith("<<<<<<<"):
                while i < len(lines) and not lines[i].startswith(">>>>>>>"):
                    if not lines[i].startswith(("<<<<<<<", "=======")):
                        out.append(lines[i])
                    i += 1
                i += 1
            else:
                out.append(lines[i])
                i += 1
        p.write_text("".join(out))
        run(["git", "add", "--", rel])
        c_both += 1
    elif rel == "android/abi_gki_aarch64_qcom":
        ours_l = run(["git", "show", f":2:{rel}"]).stdout.splitlines()
        theirs_l = run(["git", "show", f":3:{rel}"]).stdout.splitlines()
        syms = sorted({l for l in (ours_l + theirs_l) if l.startswith("  ")})
        p.write_text("[abi_symbol_list]\n" + "\n".join(syms) + "\n")
        run(["git", "add", "--", rel])
        c_both += 1
    elif rel.startswith("Documentation/devicetree/"):
        if code == "UD":
            run(["git", "rm", "-f", "--", rel])
        else:
            run(["git", "checkout", "--theirs", "--", rel], check=False)
            run(["git", "add", "--", rel])
        c_theirs += 1
    else:
        run(["git", "checkout", "--theirs", "--", rel])
        run(["git", "add", "--", rel])
        c_theirs += 1

rem = run(["git", "diff", "--name-only", "--diff-filter=U"]).stdout.strip()
assert not rem, f"Unresolved conflicts remain: {rem}"
print(f"[+] Resolved {len(CONFLICTS)} conflicts cleanly ({c_theirs} CLO/theirs, {c_ours} ACK/ours, {c_both} combined)")
PYEOF
  # Commit the resolved merge inside the isolated merge-test branch so worktree is clean for patch checks
  git -C "$MERGED" commit -q -m "Merged JustTheTip-6.6 (${JTT_SHA:0:12}) x Paw-Kernel r18-rel (${PAW_SHA:0:12}) [CLO-priority]"
}

check_builder_patches() {
  [[ -d "${MERGED}/.git" ]] || die "Merged tree not found at ${MERGED}; run a merge mode first."
  local keep_applied="${1:-0}"
  log "Sequentially testing all builder patches (patches/series, with clo-merge/patches/*-clo.patch overrides)..."
  local pass=0 fail=0 line pname stem override ppath label

  while IFS= read -r line; do
    line="${line%%#*}"
    line="$(echo "$line" | xargs)"
    [[ -z "$line" ]] && continue
    pname="${line%% *}"
    stem="${pname%.patch}"
    override="${CM_DIR}/patches/${stem}-clo.patch"
    if [[ -f "$override" ]]; then
      ppath="$override"
      label="${pname} (via clo-merge/patches/${stem}-clo.patch)"
    else
      ppath="${PROJ}/patches/${pname}"
      label="${pname}"
    fi
    if git -C "$MERGED" apply --check "$ppath" 2>/dev/null; then
      git -C "$MERGED" apply "$ppath"
      echo "  [OK]   ${label}"
      pass=$((pass + 1))
    else
      echo "  [FAIL] ${label}"
      git -C "$MERGED" apply --check "$ppath" 2>&1 | sed 's/^/         /' | head -n 6
      fail=$((fail + 1))
    fi
  done < "${PROJ}/patches/series"

  if [[ "$keep_applied" -eq 0 ]]; then
    git -C "$MERGED" checkout -q -- .
    git -C "$MERGED" clean -fd -q
  fi

  log "Builder patch check: ${pass} passed, ${fail} failed."
  return "$fail"
}

run_targeted_compile() {
  log "Running isolated GKI defconfig + targeted Clang compile check (swiotlb, ntsync, bore, core, fair)..."
  local out_dir="${WORK}/out"
  mkdir -p "$out_dir"
  [[ -f "${PROJ}/.build/clang.env" ]] && source "${PROJ}/.build/clang.env"
  local make_flags=(
    -C "$MERGED"
    "O=${out_dir}"
    ARCH=arm64
    LLVM=1
    LLVM_IAS=1
    "CC=${CC:-clang}"
    LD=ld.lld
    AR=llvm-ar
    NM=llvm-nm
    OBJCOPY=llvm-objcopy
    OBJDUMP=llvm-objdump
    STRIP=llvm-strip
    -j"$(nproc)"
  )
  make "${make_flags[@]}" gki_defconfig >/dev/null
  "${MERGED}/scripts/kconfig/merge_config.sh" -m -O "$out_dir" \
    "${out_dir}/.config" \
    "${PROJ}/configs/base.fragment" \
    "${PROJ}/configs/droidspaces.fragment" >/dev/null
  make "${make_flags[@]}" olddefconfig >/dev/null
  make "${make_flags[@]}" prepare >/dev/null
  make "${make_flags[@]}" \
    kernel/dma/swiotlb.o \
    drivers/misc/ntsync.o \
    kernel/sched/bore.o \
    kernel/sched/core.o \
    kernel/sched/fair.o
  log "Targeted Clang compile check PASSED (swiotlb.o, ntsync.o, bore.o, core.o, fair.o)!"
}

if [[ "$CHECK_ONLY" -eq 1 ]]; then
  check_builder_patches 0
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
  git -C "$MERGED" clean -ffdx -q
  git -C "$MERGED" remote set-url justthetip "$KERNEL_COMMON_URL"
  git -C "$MERGED" remote set-url paw "$PAW_KERNEL_URL"
fi

git -C "$MERGED" config user.name "clo-merge"
git -C "$MERGED" config user.email "clo-merge@local"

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

git -C "$MERGED" update-ref refs/clo-cache/justthetip "$JTT_SHA"
git -C "$MERGED" update-ref refs/clo-cache/paw "$PAW_SHA"

git -C "$MERGED" checkout -q -B merge-test "$JTT_SHA"
log "Workspace base set to JustTheTip-6.6 (${JTT_SHA:0:12}, $(awk -F' = ' '/^VERSION/{v=$2} /^PATCHLEVEL/{p=$2} /^SUBLEVEL/{s=$2} END{print v"."p"."s}' "${MERGED}/Makefile"))"

# 2. Perform selected merge strategy
MERGE_RC=0
if [[ "$MODE" == "ack-3way" ]]; then
  if ! git -C "$MERGED" rev-parse --verify -q refs/clo-cache/ack-base >/dev/null 2>&1; then
    ensure_ref ack "$CLO_UPSTREAM_ACK_SHA" "CLO ACK base (${CLO_UPSTREAM_ACK_TAG})"
  else
    log "Using cached CLO ACK base (${CLO_UPSTREAM_ACK_TAG})"
  fi
  ACK_BASE="$(git -C "$MERGED" rev-parse refs/clo-cache/ack-base)"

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

# 3. Summarize conflicts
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
echo " Cleanly merged: ${CHANGED_COUNT} files"
echo " Conflicts     : ${CONFLICT_COUNT} files"
echo " Workspace     : ${MERGED}"
echo "============================================================"

if [[ "$CONFLICT_COUNT" -gt 0 ]]; then
  if [[ "$AUTO_RESOLVE" -eq 1 ]]; then
    resolve_conflicts_clo_priority
  else
    echo ""
    echo "Conflicting subsystems:"
    head -n 30 "$SUBSYS_TXT"
    echo ""
    warn "Merge has ${CONFLICT_COUNT} conflicting file(s). Re-run with --resolve to apply CLO-priority auto-resolution."
    exit 0
  fi
fi

# 4. Apply any extra clo-merge/patches/series fixups and commit into merge-test HEAD
#    so downstream local_build.sh `git reset --hard HEAD` preserves them.
APPLIED_FIXUPS=0
while IFS= read -r line; do
  line="${line%%#*}"
  line="$(echo "$line" | xargs)"
  [[ -z "$line" ]] && continue
  pname="${line%% *}"
  ppath="${CM_DIR}/patches/${pname}"
  log "Applying clo-merge fixup patch: ${pname}"
  git -C "$MERGED" apply --check "$ppath" || die "clo-merge patch failed: ${pname}"
  git -C "$MERGED" apply "$ppath"
  APPLIED_FIXUPS=$((APPLIED_FIXUPS + 1))
done < "${CM_DIR}/patches/series"
if [[ "$APPLIED_FIXUPS" -gt 0 ]]; then
  git -C "$MERGED" add -A
  git -C "$MERGED" commit -q -m "Apply ${APPLIED_FIXUPS} clo-merge/patches/series fixup(s)"
fi

# 5. Test all 29 builder patches sequentially (keep applied if --compile was requested)
check_builder_patches "$DO_COMPILE"

if [[ "$DO_COMPILE" -eq 1 ]]; then
  run_targeted_compile
fi
