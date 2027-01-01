#!/usr/bin/env bash
# Monster Tulpar T7 V20.2 - Live Power (Watt) & Thermal Monitor
set -u

if [ "$EUID" -ne 0 ]; then
    exec sudo "$0" "$@"
fi

echo "Monster Tulpar T7 V20.2 - Canli Guc & Sicaklik Izleyici (Cikis: Ctrl+C)"
echo "-----------------------------------------------------------------------"

while true; do
    e1=$(cat /sys/class/powercap/intel-rapl:0/energy_uj 2>/dev/null || echo 0)
    sleep 1
    e2=$(cat /sys/class/powercap/intel-rapl:0/energy_uj 2>/dev/null || echo 0)

    cpu_w=$(awk -v d=$((e2 - e1)) 'BEGIN { if (d < 0) d = 0; printf "%.1f", d / 1e6 }')
    gpu_w=$(nvidia-smi --query-gpu=power.draw --format=csv,noheader,nounits 2>/dev/null | head -n1 || echo "0.0")
    gpu_t=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits 2>/dev/null | head -n1 || echo "-")

    cpu_t="-"
    for h in /sys/class/hwmon/hwmon*; do
        if [ "$(cat "$h/name" 2>/dev/null)" = "coretemp" ]; then
            raw=$(cat "$h/temp1_input" 2>/dev/null || echo "")
            [ -n "$raw" ] && cpu_t=$((raw / 1000))
            break
        fi
    done

    bat_w=$(awk '{a[NR]=$1} END {printf "%.1f", (a[1]*a[2])/1e12}' \
        /sys/class/power_supply/BAT0/current_now \
        /sys/class/power_supply/BAT0/voltage_now 2>/dev/null || echo "0.0")
    bat_st=$(cat /sys/class/power_supply/BAT0/status 2>/dev/null || echo "?")

    mode_raw=$(cat /sys/module/tulpar_perf/parameters/current_mode_reg 2>/dev/null || echo "")
    case "$mode_raw" in
        160) mode="Guc Tasarrufu" ;;
        32)  mode="Orta/Dengeli" ;;
        48)  mode="En Yuksek" ;;
        *)   mode="Bilinmiyor" ;;
    esac

    printf "\rMod: %-13s | CPU: %5sW (%sC) | GPU: %5sW (%sC) | Pil(%s): %5sW   " \
        "$mode" "$cpu_w" "$cpu_t" "$gpu_w" "$gpu_t" "$bat_st" "$bat_w"
done
