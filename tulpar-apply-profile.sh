#!/usr/bin/env bash
# Monster Tulpar T7 V20.2 - Real Hardware Power & Performance Profile Applier
# Usage: tulpar-apply-profile <power-saver|balanced|performance>

set -u

MODE="${1:-}"

write_sysfs() {
    local path="$1"
    local val="$2"
    if [ -w "$path" ]; then
        printf '%s' "$val" > "$path" 2>/dev/null || true
    fi
}

set_all_cpus() {
    local attr="$1"
    local val="$2"
    for f in /sys/devices/system/cpu/cpu*/cpufreq/"$attr"; do
        [ -w "$f" ] && printf '%s' "$val" > "$f" 2>/dev/null || true
    done
}

clamp_and_write_rapl() {
    local limit_path="$1"
    local max_path="$2"
    local target_uw="$3"

    if [ ! -w "$limit_path" ]; then
        return
    fi

    if [ -r "$max_path" ]; then
        local max_uw
        max_uw=$(cat "$max_path" 2>/dev/null || echo 0)
        if [ "$max_uw" -gt 0 ] 2>/dev/null && [ "$target_uw" -gt "$max_uw" ]; then
            target_uw="$max_uw"
        fi
    fi

    write_sysfs "$limit_path" "$target_uw"
}

set_rapl_watts() {
    local pl1_w="$1"
    local pl2_w="$2"
    local base="/sys/class/powercap/intel-rapl:0"
    if [ -d "$base" ]; then
        clamp_and_write_rapl "$base/constraint_0_power_limit_uw" "$base/constraint_0_max_power_uw" "$((pl1_w * 1000000))"
        clamp_and_write_rapl "$base/constraint_1_power_limit_uw" "$base/constraint_1_max_power_uw" "$((pl2_w * 1000000))"
        write_sysfs "$base/enabled" "1"
    fi
}

set_sata_policy() {
    local pol="$1"
    for f in /sys/class/scsi_host/host*/link_power_management_policy; do
        [ -w "$f" ] && printf '%s' "$pol" > "$f" 2>/dev/null || true
    done
}

set_audio_powersave() {
    local val="$1"
    write_sysfs /sys/module/snd_hda_intel/parameters/power_save "$val"
}

set_wifi_powersave() {
    local state="$1"
    if command -v iw >/dev/null 2>&1; then
        for dev in $(iw dev 2>/dev/null | awk '$1=="Interface"{print $2}'); do
            iw dev "$dev" set power_save "$state" 2>/dev/null || true
        done
    fi
}

case "$MODE" in
    power-saver)
        # Maksimum batarya omru, minimum isi ve fan sesi
        set_all_cpus scaling_governor powersave
        set_all_cpus energy_performance_preference power
        write_sysfs /sys/devices/system/cpu/intel_pstate/no_turbo 1
        write_sysfs /sys/devices/system/cpu/intel_pstate/hwp_dynamic_boost 0
        write_sysfs /sys/devices/system/cpu/intel_pstate/min_perf_pct 10
        write_sysfs /sys/devices/system/cpu/intel_pstate/max_perf_pct 45
        set_rapl_watts 15 20
        write_sysfs /sys/module/pcie_aspm/parameters/policy powersupersave
        set_sata_policy min_power
        set_audio_powersave 1
        set_wifi_powersave on
        write_sysfs /proc/sys/kernel/nmi_watchdog 0
        ;;

    balanced)
        # Gunluk kullanim ve dengeli oyun performansi
        set_all_cpus scaling_governor powersave
        set_all_cpus energy_performance_preference balance_performance
        write_sysfs /sys/devices/system/cpu/intel_pstate/no_turbo 0
        write_sysfs /sys/devices/system/cpu/intel_pstate/hwp_dynamic_boost 1
        write_sysfs /sys/devices/system/cpu/intel_pstate/min_perf_pct 15
        write_sysfs /sys/devices/system/cpu/intel_pstate/max_perf_pct 85
        set_rapl_watts 45 60
        write_sysfs /sys/module/pcie_aspm/parameters/policy powersave
        set_sata_policy med_power_with_dipm
        set_audio_powersave 1
        set_wifi_powersave off
        ;;

    performance)
        # Maksimum CPU/Turbo/Watt performansi
        set_all_cpus scaling_governor performance
        set_all_cpus energy_performance_preference performance
        write_sysfs /sys/devices/system/cpu/intel_pstate/no_turbo 0
        write_sysfs /sys/devices/system/cpu/intel_pstate/hwp_dynamic_boost 1
        write_sysfs /sys/devices/system/cpu/intel_pstate/min_perf_pct 30
        write_sysfs /sys/devices/system/cpu/intel_pstate/max_perf_pct 100
        set_rapl_watts 75 90
        write_sysfs /sys/module/pcie_aspm/parameters/policy performance
        set_sata_policy max_performance
        set_audio_powersave 0
        set_wifi_powersave off
        ;;

    throttle)
        # 1. Kademe Termal Guvenlik Sibobu (CPU >= 90C veya GPU >= 84C)
        set_all_cpus scaling_governor powersave
        set_all_cpus energy_performance_preference balance_power
        write_sysfs /sys/devices/system/cpu/intel_pstate/no_turbo 0
        write_sysfs /sys/devices/system/cpu/intel_pstate/hwp_dynamic_boost 0
        write_sysfs /sys/devices/system/cpu/intel_pstate/min_perf_pct 10
        write_sysfs /sys/devices/system/cpu/intel_pstate/max_perf_pct 70
        set_rapl_watts 30 40
        ;;

    emergency)
        # 2. Kademe Acil Termal Guvenlik Sibobu (CPU >= 96C veya GPU >= 89C)
        set_all_cpus scaling_governor powersave
        set_all_cpus energy_performance_preference power
        write_sysfs /sys/devices/system/cpu/intel_pstate/no_turbo 1
        write_sysfs /sys/devices/system/cpu/intel_pstate/hwp_dynamic_boost 0
        write_sysfs /sys/devices/system/cpu/intel_pstate/min_perf_pct 10
        write_sysfs /sys/devices/system/cpu/intel_pstate/max_perf_pct 40
        set_rapl_watts 15 18
        write_sysfs /sys/module/pcie_aspm/parameters/policy powersupersave
        ;;

    *)
        echo "Kullanim: $0 <power-saver|balanced|performance|throttle|emergency>" >&2
        exit 1
        ;;
esac
