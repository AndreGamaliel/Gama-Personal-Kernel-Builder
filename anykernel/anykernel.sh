### AnyKernel3 Ramdisk Mod Script
## POCO F7 / Redmi Turbo 4 Pro (onyx, SM8735) — HOS4 GKI 6.6

### AnyKernel setup
properties() { '
kernel.string=JustTheTip — POCO F7 (onyx) HOS4 GKI 6.6
do.devicecheck=0
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=onyx
device.name2=
device.name3=
device.name4=
device.name5=
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties

### AnyKernel install
BLOCK=boot;
IS_SLOT_DEVICE=auto;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;
NO_MAGISK_CHECK=1;

# import functions/variables and setup patching
. tools/ak3-core.sh

kernel_version=$(uname -r)

ui_print " "
ui_print " JustTheTip — POCO F7 (onyx) HOS4 GKI 6.6"
ui_print " Running : $kernel_version"
ui_print " "

# Guard: ensure the current ROM is on a 6.6.* GKI kernel base
case "$kernel_version" in
  6.6.*) ;;
  *)
    abort "Aborting: this package is for 6.6.* GKI kernels (found: $kernel_version)"
    ;;
esac

ui_print " Flashing kernel Image into boot partition..."

if [ -L "/dev/block/bootdevice/by-name/init_boot_a" ] || [ -L "/dev/block/by-name/init_boot_a" ]; then
    split_boot
    flash_boot
else
    dump_boot
    write_boot
fi

# Auto-install KSU/Magisk service.d script to apply boot tuning after HyperOS post_boot
if [ -d "/data/adb" ]; then
    mkdir -p /data/adb/service.d 2>/dev/null
    rm -f /data/adb/service.d/99-luminaire-adios.sh /data/adb/service.d/99-justthetip-adios.sh 2>/dev/null
    cat << 'EOF' > /data/adb/service.d/99-justthetip-tuning.sh
#!/system/bin/sh
# Installed by JustTheTip AnyKernel3 flasher.
# 1. Boot tuning: ADIOS, UFS, BBRv3 TCP, VM, ZRAM (lz4hc/zstd).
# 2. BORE v7.0.2 control + HyperOS WildBoost auto-trigger watcher.
#
# Shared mode file (single source of truth for watcher + Quick Settings tile):
#   /data/adb/justthetip_bore.mode -> "auto" (default) | "on" | "off"
#
# CLI usage (invoked by JustTheTip BORE Quick Settings Tile or Termux):
#   99-justthetip-tuning.sh --bore-mode <auto|on|off>
#   99-justthetip-tuning.sh --cycle-bore
#   99-justthetip-tuning.sh --bore-status

BORE_NODE="/proc/sys/kernel/sched_bore"
BORE_MODE_FILE="/data/adb/justthetip_bore.mode"
BORE_PID_FILE="/data/adb/.justthetip_bore_watcher.pid"

read_bore_mode() {
    local m
    m=$(cat "$BORE_MODE_FILE" 2>/dev/null | tr -d '\r\n ')
    case "$m" in
        auto|on|off) echo "$m" ;;
        *) echo "auto" ;;
    esac
}

write_bore_mode() {
    local tmp="${BORE_MODE_FILE}.tmp.$$"
    printf '%s\n' "$1" > "$tmp" 2>/dev/null && mv -f "$tmp" "$BORE_MODE_FILE" 2>/dev/null
    chmod 0644 "$BORE_MODE_FILE" 2>/dev/null
}

read_bore_val() {
    if [ -r "$BORE_NODE" ]; then
        cat "$BORE_NODE" 2>/dev/null | tr -d '\r\n '
    else
        echo "unsupported"
    fi
}

set_bore_val() {
    local target="$1" cur
    [ -w "$BORE_NODE" ] || return 0
    cur=$(cat "$BORE_NODE" 2>/dev/null | tr -d '\r\n ')
    [ "$cur" = "$target" ] && return 0
    echo "$target" > "$BORE_NODE" 2>/dev/null
}

read_gb_boosting() {
    local v
    v=$(settings get secure gb_boosting 2>/dev/null | tr -d '\r\n ')
    [ "$v" = "1" ] && echo 1 || echo 0
}

is_screen_on() {
    local b f
    for f in /sys/class/backlight/panel0-backlight/brightness /sys/class/backlight/*/brightness; do
        if [ -r "$f" ]; then
            b=$(cat "$f" 2>/dev/null | tr -d '\r\n ')
            [ -n "$b" ] && [ "$b" -gt 0 ] 2>/dev/null && return 0 || return 1
        fi
    done
    if [ -r /sys/class/drm/card0-DSI-1/dpms ]; then
        [ "$(cat /sys/class/drm/card0-DSI-1/dpms 2>/dev/null)" = "On" ] && return 0 || return 1
    fi
    return 0
}

apply_bore_now() {
    local mode="$1" boost
    [ -w "$BORE_NODE" ] || return 0
    case "$mode" in
        on)  set_bore_val 1 ;;
        off) set_bore_val 0 ;;
        *)
            boost=$(read_gb_boosting)
            set_bore_val "$boost"
            ;;
    esac
}

start_bore_watcher() {
    [ -w "$BORE_NODE" ] || return 0
    local old_pid
    if [ -r "$BORE_PID_FILE" ]; then
        old_pid=$(cat "$BORE_PID_FILE" 2>/dev/null | tr -d '\r\n ')
        if [ -n "$old_pid" ] && [ -d "/proc/$old_pid" ]; then
            if grep -q "99-justthetip-tuning.sh" "/proc/$old_pid/cmdline" 2>/dev/null; then
                return 0
            fi
        fi
    fi

    (
        echo $$ > "$BORE_PID_FILE" 2>/dev/null
        while true; do
            mode=$(read_bore_mode)
            case "$mode" in
                on)
                    set_bore_val 1
                    sleep 5
                    ;;
                off)
                    set_bore_val 0
                    sleep 5
                    ;;
                auto)
                    if is_screen_on; then
                        boost=$(read_gb_boosting)
                        # Re-check mode right before writing so tile changes never race
                        if [ "$(read_bore_mode)" = "auto" ]; then
                            set_bore_val "$boost"
                        fi
                        sleep 2
                    else
                        if [ "$(read_bore_mode)" = "auto" ]; then
                            set_bore_val 0
                        fi
                        sleep 8
                    fi
                    ;;
            esac
        done
    ) </dev/null >/dev/null 2>&1 &
}

print_bore_status() {
    local mode bore boost
    mode=$(read_bore_mode)
    bore=$(read_bore_val)
    boost=$(read_gb_boosting)
    echo "mode=${mode} bore=${bore} boosting=${boost}"
}

# Handle CLI invocations from Quick Settings tile or shell immediately
case "$1" in
    --bore-status)
        print_bore_status
        exit 0
        ;;
    --bore-mode)
        case "$2" in
            auto|on|off)
                write_bore_mode "$2"
                apply_bore_now "$2"
                start_bore_watcher
                print_bore_status
                exit 0
                ;;
            *)
                echo "Usage: $0 --bore-mode <auto|on|off>" >&2
                exit 1
                ;;
        esac
        ;;
    --cycle-bore)
        cur_mode=$(read_bore_mode)
        case "$cur_mode" in
            auto) next_mode="on" ;;
            on)   next_mode="off" ;;
            *)    next_mode="auto" ;;
        esac
        write_bore_mode "$next_mode"
        apply_bore_now "$next_mode"
        start_bore_watcher
        print_bore_status
        exit 0
        ;;
esac

# Boot-time service.d execution
(
    i=0
    while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 60 ]; do
        sleep 2
        i=$((i + 1))
    done
    sleep 5

    # 1. Storage: ADIOS I/O scheduler + 128 KB read_ahead + disable iostats overhead
    for dev in /sys/block/sd* /sys/block/mmcblk* /sys/block/nvme*; do
        [ -d "$dev/queue" ] || continue
        if [ -f "$dev/queue/scheduler" ] && grep -qw adios "$dev/queue/scheduler"; then
            echo adios > "$dev/queue/scheduler" 2>/dev/null
        fi
        [ -f "$dev/queue/read_ahead_kb" ] && echo 128 > "$dev/queue/read_ahead_kb" 2>/dev/null
        [ -f "$dev/queue/iostats" ] && echo 0 > "$dev/queue/iostats" 2>/dev/null
    done

    # 2. Network: BBRv3 + fq + TCP Fast Open + ECN + no slow-start after idle
    [ -f /proc/sys/net/core/default_qdisc ] && echo fq > /proc/sys/net/core/default_qdisc 2>/dev/null
    if [ -f /proc/sys/net/ipv4/tcp_available_congestion_control ] && grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control; then
        echo bbr > /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null
    fi
    [ -f /proc/sys/net/ipv4/tcp_fastopen ] && echo 3 > /proc/sys/net/ipv4/tcp_fastopen 2>/dev/null
    [ -f /proc/sys/net/ipv4/tcp_slow_start_after_idle ] && echo 0 > /proc/sys/net/ipv4/tcp_slow_start_after_idle 2>/dev/null
    [ -f /proc/sys/net/ipv4/tcp_ecn ] && echo 1 > /proc/sys/net/ipv4/tcp_ecn 2>/dev/null

    # 3. Memory / VM: disable watermark boost storms + keep le9uo protection active
    [ -f /proc/sys/vm/watermark_boost_factor ] && echo 0 > /proc/sys/vm/watermark_boost_factor 2>/dev/null
    [ -f /proc/sys/vm/workingset_protection ] && echo 1 > /proc/sys/vm/workingset_protection 2>/dev/null

    # 4. ZRAM: switch zram0 to lz4hc (if supported) else zstd, preserving exact disksize
    if [ -f /sys/block/zram0/comp_algorithm ]; then
        cur_alg=$(cat /sys/block/zram0/comp_algorithm 2>/dev/null)
        target_alg=""
        for cand in lz4hc zstd; do
            if grep -qw "$cand" /sys/block/zram0/comp_algorithm; then
                target_alg="$cand"
                break
            fi
        done
        bdev=$(cat /sys/block/zram0/backing_dev 2>/dev/null || echo none)
        orig_sz=$(cat /sys/block/zram0/disksize 2>/dev/null || echo 0)
        if [ -n "$target_alg" ]; then
            case "$cur_alg" in
                *"[${target_alg}]"*) ;;
                *)
                    if [ "$bdev" = "none" ] && [ "$orig_sz" -gt 0 ] 2>/dev/null; then
                        if swapoff /dev/block/zram0 2>/dev/null; then
                            echo 1 > /sys/block/zram0/reset 2>/dev/null
                            echo "$target_alg" > /sys/block/zram0/comp_algorithm 2>/dev/null
                            echo "$orig_sz" > /sys/block/zram0/disksize 2>/dev/null
                            mkswap /dev/block/zram0 >/dev/null 2>&1
                            swapon /dev/block/zram0 2>/dev/null
                        fi
                    fi
                    ;;
            esac
        fi
    fi

    # 5. BORE v7.0.2 + HyperOS WildBoost Auto-Trigger Watcher
    if [ -w "$BORE_NODE" ]; then
        [ -f "$BORE_MODE_FILE" ] || write_bore_mode "auto"
        apply_bore_now "$(read_bore_mode)"
        start_bore_watcher
    fi
) &
EOF
    chmod 0755 /data/adb/service.d/99-justthetip-tuning.sh 2>/dev/null
    ui_print " Installed /data/adb/service.d/99-justthetip-tuning.sh"
else
    ui_print " Note: /data/adb not accessible; skipped service.d tuning install"
fi

ui_print " "
ui_print " Done! Reboot to load the new kernel."
ui_print " "
## end boot install
