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
# 1. Boot tuning: ADIOS, UFS, BBRv3 + fq/CAKE mobile/tether network, VM, ZRAM.
# 2. BORE v7.0.4 control + HyperOS WildBoost auto-trigger watcher.
# 3. Lightweight mobile-data & USB/Wi-Fi tethering qdisc watcher (zero-fork idle).
#
# Shared mode file (single source of truth for watcher + Quick Settings tile):
#   /data/adb/justthetip_bore.mode -> "auto" (default) | "on" | "off"
# Optional carrier anti-throttle flag (disabled by default to keep full BPF offload):
#   /data/adb/justthetip_tether_ttl65 -> "1" to normalize tethered IPv4/IPv6 TTL/HL=65
#
# CLI usage (invoked by JustTheTip BORE Quick Settings Tile or Termux):
#   99-justthetip-tuning.sh --bore-mode <auto|on|off>
#   99-justthetip-tuning.sh --cycle-bore
#   99-justthetip-tuning.sh --bore-status
#   99-justthetip-tuning.sh --net-apply
#   99-justthetip-tuning.sh --net-status
#   99-justthetip-tuning.sh --tether-ttl <on|off|status>

BORE_NODE="/proc/sys/kernel/sched_bore"
BORE_MODE_FILE="/data/adb/justthetip_bore.mode"
BORE_PID_FILE="/data/adb/.justthetip_bore_watcher.pid"
TETHER_TTL_FILE="/data/adb/justthetip_tether_ttl65"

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

apply_tether_ttl() {
    local enabled="0"
    [ -r "$TETHER_TTL_FILE" ] && enabled=$(cat "$TETHER_TTL_FILE" 2>/dev/null | tr -d '\r\n ')
    if [ "$enabled" = "1" ]; then
        if command -v iptables >/dev/null 2>&1; then
            iptables -t mangle -C POSTROUTING -o rmnet_data+ -j TTL --ttl-set 65 2>/dev/null || \
                iptables -t mangle -A POSTROUTING -o rmnet_data+ -j TTL --ttl-set 65 2>/dev/null
        fi
        if command -v ip6tables >/dev/null 2>&1; then
            ip6tables -t mangle -C POSTROUTING -o rmnet_data+ -j HL --hl-set 65 2>/dev/null || \
                ip6tables -t mangle -A POSTROUTING -o rmnet_data+ -j HL --hl-set 65 2>/dev/null
        fi
    else
        if command -v iptables >/dev/null 2>&1; then
            while iptables -t mangle -D POSTROUTING -o rmnet_data+ -j TTL --ttl-set 65 2>/dev/null; do :; done
        fi
        if command -v ip6tables >/dev/null 2>&1; then
            while ip6tables -t mangle -D POSTROUTING -o rmnet_data+ -j HL --hl-set 65 2>/dev/null; do :; done
        fi
    fi
}

apply_net_qdiscs() {
    local cur_qd iface st
    if [ -r /proc/sys/net/core/default_qdisc ]; then
        cur_qd=$(cat /proc/sys/net/core/default_qdisc 2>/dev/null | tr -d '\r\n ')
        [ "$cur_qd" = "fq" ] || echo fq > /proc/sys/net/core/default_qdisc 2>/dev/null
    fi
    command -v tc >/dev/null 2>&1 || return 0

    # Mobile data uplinks: ensure mq child queues use fq (BBRv3 pacing) while keeping clsact BPF offload intact
    for iface in /sys/class/net/rmnet_data*; do
        [ -d "$iface" ] || continue
        iface=${iface##*/}
        st=$(cat "/sys/class/net/${iface}/operstate" 2>/dev/null | tr -d '\r\n ')
        [ "$st" = "down" ] && continue
        if tc qdisc show dev "$iface" 2>/dev/null | grep -q 'fq_codel'; then
            tc qdisc replace dev "$iface" root mq 2>/dev/null
        fi
    done

    # USB NCM & Wi-Fi hotspot downstream interfaces: apply CAKE anti-bufferbloat (preserves clsact BPF offload)
    for iface in /sys/class/net/ncm* /sys/class/net/rndis* /sys/class/net/ap* /sys/class/net/swlan* /sys/class/net/wlan1; do
        [ -d "$iface" ] || continue
        iface=${iface##*/}
        st=$(cat "/sys/class/net/${iface}/operstate" 2>/dev/null | tr -d '\r\n ')
        [ "$st" = "down" ] && continue
        if ! tc qdisc show dev "$iface" 2>/dev/null | grep -q 'qdisc cake'; then
            tc qdisc replace dev "$iface" root cake 2>/dev/null
        fi
    done
}

apply_net_tuning() {
    # Core TCP + mobile data + USB/Wi-Fi tethering tuning
    [ -w /proc/sys/net/core/default_qdisc ] && echo fq > /proc/sys/net/core/default_qdisc 2>/dev/null
    if [ -r /proc/sys/net/ipv4/tcp_available_congestion_control ] && grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control; then
        echo bbr > /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null
    fi
    [ -w /proc/sys/net/ipv4/tcp_fastopen ] && echo 3 > /proc/sys/net/ipv4/tcp_fastopen 2>/dev/null
    [ -w /proc/sys/net/ipv4/tcp_slow_start_after_idle ] && echo 0 > /proc/sys/net/ipv4/tcp_slow_start_after_idle 2>/dev/null
    # ECN=2: accept ECN when requested by peer without triggering drops on buggy mobile carrier middleboxes
    [ -w /proc/sys/net/ipv4/tcp_ecn ] && echo 2 > /proc/sys/net/ipv4/tcp_ecn 2>/dev/null
    # PMTU probing: prevents stalled websites/downloads over cellular + tethered PC links
    [ -w /proc/sys/net/ipv4/tcp_mtu_probing ] && echo 1 > /proc/sys/net/ipv4/tcp_mtu_probing 2>/dev/null
    # Cap unsent TCP send buffer to 128 KB (cuts 4G/5G upload bufferbloat while keeping full 5G throughput)
    [ -w /proc/sys/net/ipv4/tcp_notsent_lowat ] && echo 131072 > /proc/sys/net/ipv4/tcp_notsent_lowat 2>/dev/null
    # Socket ancillary & packet-processing burst tuning for 5G + USB NCM forwarding
    [ -w /proc/sys/net/core/optmem_max ] && echo 65536 > /proc/sys/net/core/optmem_max 2>/dev/null
    [ -w /proc/sys/net/core/netdev_budget ] && echo 600 > /proc/sys/net/core/netdev_budget 2>/dev/null
    # Faster dead-socket cleanup & handoff tolerance on mobile data + tethering
    [ -w /proc/sys/net/ipv4/tcp_fin_timeout ] && echo 25 > /proc/sys/net/ipv4/tcp_fin_timeout 2>/dev/null
    [ -w /proc/sys/net/ipv4/tcp_tw_reuse ] && echo 1 > /proc/sys/net/ipv4/tcp_tw_reuse 2>/dev/null
    [ -w /proc/sys/net/netfilter/nf_conntrack_tcp_be_liberal ] && echo 1 > /proc/sys/net/netfilter/nf_conntrack_tcp_be_liberal 2>/dev/null

    apply_net_qdiscs
    apply_tether_ttl
}

print_net_status() {
    local qd cc ecn mtu lowat opt bud fin tw ttl_en="0" st
    qd=$(cat /proc/sys/net/core/default_qdisc 2>/dev/null | tr -d '\r\n ')
    cc=$(cat /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null | tr -d '\r\n ')
    ecn=$(cat /proc/sys/net/ipv4/tcp_ecn 2>/dev/null | tr -d '\r\n ')
    mtu=$(cat /proc/sys/net/ipv4/tcp_mtu_probing 2>/dev/null | tr -d '\r\n ')
    lowat=$(cat /proc/sys/net/ipv4/tcp_notsent_lowat 2>/dev/null | tr -d '\r\n ')
    opt=$(cat /proc/sys/net/core/optmem_max 2>/dev/null | tr -d '\r\n ')
    bud=$(cat /proc/sys/net/core/netdev_budget 2>/dev/null | tr -d '\r\n ')
    fin=$(cat /proc/sys/net/ipv4/tcp_fin_timeout 2>/dev/null | tr -d '\r\n ')
    tw=$(cat /proc/sys/net/ipv4/tcp_tw_reuse 2>/dev/null | tr -d '\r\n ')
    [ -r "$TETHER_TTL_FILE" ] && ttl_en=$(cat "$TETHER_TTL_FILE" 2>/dev/null | tr -d '\r\n ')
    echo "cc=${cc} default_qdisc=${qd} ecn=${ecn} mtu_probing=${mtu} notsent_lowat=${lowat} optmem=${opt} budget=${bud} fin=${fin} tw_reuse=${tw} ttl65=${ttl_en}"
    if command -v tc >/dev/null 2>&1; then
        for iface in /sys/class/net/rmnet_data* /sys/class/net/ncm* /sys/class/net/rndis* /sys/class/net/ap* /sys/class/net/swlan* /sys/class/net/wlan1; do
            [ -d "$iface" ] || continue
            iface=${iface##*/}
            st=$(cat "/sys/class/net/${iface}/operstate" 2>/dev/null | tr -d '\r\n ')
            [ "$st" = "down" ] && continue
            echo "iface=${iface} ($(tc qdisc show dev "$iface" 2>/dev/null | head -n 2 | tr '\n' ';' | sed 's/; $//'))"
        done
    fi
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
        net_tick=0
        last_ifaces=""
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

            # Lightweight mobile/tether qdisc check every ~5 ticks
            net_tick=$((net_tick + 1))
            if [ "$net_tick" -ge 5 ]; then
                net_tick=0
                cur_qd=$(cat /proc/sys/net/core/default_qdisc 2>/dev/null | tr -d '\r\n ')
                cur_ifaces=""
                for p in /sys/class/net/rmnet_data* /sys/class/net/ncm* /sys/class/net/rndis* /sys/class/net/ap* /sys/class/net/swlan* /sys/class/net/wlan1; do
                    [ -d "$p" ] || continue
                    st=$(cat "${p}/operstate" 2>/dev/null | tr -d '\r\n ')
                    [ "$st" = "down" ] && continue
                    cur_ifaces="${cur_ifaces}${p##*/},"
                done
                if [ "$cur_qd" != "fq" ] || [ "$cur_ifaces" != "$last_ifaces" ]; then
                    apply_net_qdiscs
                    last_ifaces="$cur_ifaces"
                fi
            fi
        done
    ) </dev/null >/dev/null 2>&1 &
    echo $! > "$BORE_PID_FILE" 2>/dev/null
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
    --net-apply)
        apply_net_tuning
        print_net_status
        exit 0
        ;;
    --net-status)
        print_net_status
        exit 0
        ;;
    --tether-ttl)
        case "$2" in
            on|1)
                printf '1\n' > "$TETHER_TTL_FILE" 2>/dev/null
                chmod 0644 "$TETHER_TTL_FILE" 2>/dev/null
                apply_tether_ttl
                echo "tether_ttl65=on"
                exit 0
                ;;
            off|0)
                rm -f "$TETHER_TTL_FILE" 2>/dev/null
                apply_tether_ttl
                echo "tether_ttl65=off"
                exit 0
                ;;
            status|"")
                [ -r "$TETHER_TTL_FILE" ] && [ "$(cat "$TETHER_TTL_FILE" 2>/dev/null)" = "1" ] && echo "tether_ttl65=on" || echo "tether_ttl65=off"
                exit 0
                ;;
            *)
                echo "Usage: $0 --tether-ttl <on|off|status>" >&2
                exit 1
                ;;
        esac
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

    # 2. Network: BBRv3 + fq/CAKE mobile data & USB/Wi-Fi tethering tuning
    apply_net_tuning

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

    # 5. BORE v7.0.4 + HyperOS WildBoost Auto-Trigger Watcher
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
