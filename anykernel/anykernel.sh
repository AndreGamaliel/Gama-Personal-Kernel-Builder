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
    rm -f /data/adb/service.d/99-luminaire-adios.sh /data/adb/service.d/99-justthetip-adios.sh \
          /data/adb/justthetip_bore.mode /data/adb/.justthetip_bore_watcher.pid 2>/dev/null
    cat << 'EOF' > /data/adb/service.d/.99-justthetip-tuning.sh.tmp
#!/system/bin/sh
# Installed by JustTheTip AnyKernel3 flasher.
# 1. Boot tuning: ADIOS, UFS, BBRv3 + fq/CAKE mobile/tether network, VM, ZRAM.
#    (BORE v7.0.6 boots ON natively in the kernel — no watcher or tile needed.)
# 2. Lightweight mobile-data & USB/Wi-Fi tethering qdisc watcher (zero-fork idle).
#
# Optional carrier anti-throttle flag (disabled by default to keep full BPF offload):
#   /data/adb/justthetip_tether_ttl65 -> "1" to normalize tethered IPv4/IPv6 TTL/HL=65
#
# CLI usage (Termux / adb shell):
#   99-justthetip-tuning.sh --bypass <on|off|status>
#   99-justthetip-tuning.sh --net-apply
#   99-justthetip-tuning.sh --net-status
#   99-justthetip-tuning.sh --tether-ttl <on|off|status>

NET_PID_FILE="/data/adb/.justthetip_net_watcher.pid"
TETHER_TTL_FILE="/data/adb/justthetip_tether_ttl65"
BYPASS_STATE_FILE="/data/adb/justthetip_bypass_charging"

# ── Bypass Charging (kernel GKI bridge synced with TCCM V9 + MCA/AOSP fallback)
GKI_QCOM_BYPASS="/sys/class/qcom-battery/bypass_charging_enable"
GKI_BAT_BYPASS="/sys/class/power_supply/battery/bypass_charging"
MCA_CHG_EN="/sys/class/xm_power/charger/charge_interface/charge_enable"
QCOM_IN_SUSP="/sys/class/qcom-battery/input_suspend"
BAT_IN_SUSP="/sys/class/power_supply/battery/input_suspend"
BAT_CHG_EN="/sys/class/power_supply/battery/charging_enabled"

apply_bypass() {
    local mode="$1" # on | off
    if [ -w "$GKI_QCOM_BYPASS" ]; then
        [ "$mode" = "on" ] && echo 1 > "$GKI_QCOM_BYPASS" 2>/dev/null || echo 0 > "$GKI_QCOM_BYPASS" 2>/dev/null
        return 0
    elif [ -w "$GKI_BAT_BYPASS" ]; then
        [ "$mode" = "on" ] && echo 1 > "$GKI_BAT_BYPASS" 2>/dev/null || echo 0 > "$GKI_BAT_BYPASS" 2>/dev/null
        return 0
    elif [ -w "$MCA_CHG_EN" ]; then
        if [ "$mode" = "on" ]; then
            echo "gki_bypass buck 0" > "$MCA_CHG_EN" 2>/dev/null
        else
            echo "gki_bypass buck 1" > "$MCA_CHG_EN" 2>/dev/null
        fi
        return 0
    elif [ -w "$QCOM_IN_SUSP" ]; then
        [ "$mode" = "on" ] && echo 1 > "$QCOM_IN_SUSP" 2>/dev/null || echo 0 > "$QCOM_IN_SUSP" 2>/dev/null
        return 0
    elif [ -w "$BAT_IN_SUSP" ]; then
        [ "$mode" = "on" ] && echo 1 > "$BAT_IN_SUSP" 2>/dev/null || echo 0 > "$BAT_IN_SUSP" 2>/dev/null
        return 0
    elif [ -w "$BAT_CHG_EN" ]; then
        [ "$mode" = "on" ] && echo 0 > "$BAT_CHG_EN" 2>/dev/null || echo 1 > "$BAT_CHG_EN" 2>/dev/null
        return 0
    fi
    echo "[-] No supported bypass charging sysfs node found on this ROM." >&2
    return 1
}

print_bypass_status() {
    local cur_ua status saved="off"
    [ -r "$BYPASS_STATE_FILE" ] && [ "$(cat "$BYPASS_STATE_FILE" 2>/dev/null | tr -d '\r\n ')" = "1" ] && saved="on"
    cur_ua=$(cat /sys/class/power_supply/battery/current_now 2>/dev/null | tr -d '\r\n ')
    status=$(cat /sys/class/power_supply/battery/status 2>/dev/null | tr -d '\r\n ')
    echo "bypass_saved=${saved} battery_status=${status:-unknown} current_now=${cur_ua:-unknown}"
    if [ -r "$GKI_QCOM_BYPASS" ]; then
        echo "backend=gki_bypass_chg qcom_node=$(cat "$GKI_QCOM_BYPASS" 2>/dev/null | tr -d '\r\n ') mca_charge_enable=$(cat "$MCA_CHG_EN" 2>/dev/null | tr '\n' ' ')"
    elif [ -r "$GKI_BAT_BYPASS" ]; then
        echo "backend=gki_bypass_chg bat_node=$(cat "$GKI_BAT_BYPASS" 2>/dev/null | tr -d '\r\n ')"
    elif [ -r "$MCA_CHG_EN" ]; then
        echo "backend=xiaomi_mca charge_enable=$(cat "$MCA_CHG_EN" 2>/dev/null | tr '\n' ' ')"
    else
        echo "backend=none"
    fi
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

start_net_watcher() {
    local old_pid
    if [ -r "$NET_PID_FILE" ]; then
        old_pid=$(cat "$NET_PID_FILE" 2>/dev/null | tr -d '\r\n ')
        if [ -n "$old_pid" ] && [ -d "/proc/$old_pid" ]; then
            if grep -q "99-justthetip-tuning.sh" "/proc/$old_pid/cmdline" 2>/dev/null; then
                return 0
            fi
        fi
    fi

    (
        last_ifaces=""
        while true; do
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
            sleep 10
        done
    ) </dev/null >/dev/null 2>&1 &
    echo $! > "$NET_PID_FILE" 2>/dev/null
}

# Handle CLI invocations immediately
case "$1" in
    --bypass)
        case "$2" in
            on|1)
                apply_bypass on && {
                    printf '1\n' > "$BYPASS_STATE_FILE" 2>/dev/null
                    chmod 0644 "$BYPASS_STATE_FILE" 2>/dev/null
                    print_bypass_status
                }
                exit $?
                ;;
            off|0)
                apply_bypass off && {
                    rm -f "$BYPASS_STATE_FILE" 2>/dev/null
                    print_bypass_status
                }
                exit $?
                ;;
            status|"")
                print_bypass_status
                exit 0
                ;;
            *)
                echo "Usage: $0 --bypass <on|off|status>" >&2
                exit 1
                ;;
        esac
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

    # 2. Network: BBRv3 + fq/CAKE mobile data & USB/Wi-Fi tethering tuning + lightweight watcher
    apply_net_tuning
    start_net_watcher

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

    # 5. Restore persistent Bypass Charging state if explicitly enabled
    if [ -r "$BYPASS_STATE_FILE" ] && [ "$(cat "$BYPASS_STATE_FILE" 2>/dev/null | tr -d '\r\n ')" = "1" ]; then
        apply_bypass on >/dev/null 2>&1 || true
    fi
) &
EOF
    chmod 0755 /data/adb/service.d/.99-justthetip-tuning.sh.tmp 2>/dev/null
    sync
    mv -f /data/adb/service.d/.99-justthetip-tuning.sh.tmp /data/adb/service.d/99-justthetip-tuning.sh 2>/dev/null
    sync
    ui_print " Installed /data/adb/service.d/99-justthetip-tuning.sh"
else
    ui_print " Note: /data/adb not accessible; skipped service.d tuning install"
fi

ui_print " "
ui_print " Done! Reboot to load the new kernel."
ui_print " "
## end boot install
