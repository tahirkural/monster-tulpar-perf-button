#!/usr/bin/env python3
"""
Monster Tulpar T7 V20.2 Performance Button Handler + Thermal Safety Valve
Listens for KEY_PROG1 (148) on 'Monster Tulpar T7 V20.2 Performance Key',
reads EC[0x0751], syncs power-profiles-daemon + hardware tuning, and monitors
CPU/GPU temperatures to prevent overheating.

Hardware modes (EC 0x0751):
  0xA0 (160) -> power-saver (Guc Tasarrufu / Ofis)
  0x20 (32)  -> balanced    (Orta / Dengeli)
  0x30 (48)  -> performance (En Yuksek / Turbo)

Thermal Safety Valve:
  Stage 1 (throttle):  CPU >= 90C or GPU >= 84C for 4s  -> 30W/40W, max 70%
  Stage 2 (emergency): CPU >= 96C or GPU >= 89C         -> 15W/18W, Turbo OFF
  Auto-recover:        CPU <= 78C and GPU <= 74C for 8s -> restores user mode
"""

import glob
import os
import select
import struct
import subprocess
import sys
import time

DEVICE_NAME = "Monster Tulpar T7 V20.2 Performance Key"
MODE_SYSFS = "/sys/module/tulpar_perf/parameters/current_mode_reg"
APPLY_HELPER = "/usr/local/bin/tulpar-apply-profile"
EV_KEY = 0x01
KEY_PROG1 = 148
EVENT_FORMAT = "llHHI"
EVENT_SIZE = struct.calcsize(EVENT_FORMAT)

EC_TO_PROFILE = {
    0xA0: ("power-saver", "Guc Tasarrufu (Ofis)", "15W | Turbo Kapali | Maksimum Pil"),
    0x20: ("balanced", "Orta / Dengeli (Oyun)", "45W | Turbo Acik | Dengeli"),
    0x30: ("performance", "En Yuksek Performans (Turbo)", "75W | Tam Guc | Maksimum FPS"),
}

# Thermal thresholds (Celsius)
CPU_WARN_C = 90.0
CPU_CRIT_C = 96.0
CPU_RECOVER_C = 78.0

GPU_WARN_C = 84.0
GPU_CRIT_C = 89.0
GPU_RECOVER_C = 74.0

POLL_INTERVAL_S = 2.0


def notify_user(title, body, urgency="normal"):
    subprocess.run(
        [
            "notify-send",
            "-a",
            "Tulpar Performans",
            "-u",
            urgency,
            "-t",
            "3000" if urgency != "critical" else "6000",
            title,
            body,
        ],
        check=False,
    )


def read_mode_reg():
    try:
        with open(MODE_SYSFS, "r", encoding="utf-8") as f:
            return int(f.read().strip())
    except Exception:
        return None


def find_event_devices():
    devices = []
    for name_path in sorted(glob.glob("/sys/class/input/event*/device/name")):
        try:
            with open(name_path, "r", encoding="utf-8") as f:
                if f.read().strip() == DEVICE_NAME:
                    ev = name_path.split("/")[4]
                    devices.append(f"/dev/input/{ev}")
        except OSError:
            continue
    return devices


def read_cpu_temp_c():
    temps = []
    for hwmon in glob.glob("/sys/class/hwmon/hwmon*"):
        try:
            with open(os.path.join(hwmon, "name"), "r", encoding="utf-8") as f:
                name = f.read().strip()
        except OSError:
            continue
        if name == "coretemp":
            for tpath in glob.glob(os.path.join(hwmon, "temp*_input")):
                try:
                    with open(tpath, "r", encoding="utf-8") as f:
                        temps.append(int(f.read().strip()) / 1000.0)
                except (OSError, ValueError):
                    continue
    if temps:
        return max(temps)

    # Fallback to acpitz
    for hwmon in glob.glob("/sys/class/hwmon/hwmon*"):
        try:
            with open(os.path.join(hwmon, "name"), "r", encoding="utf-8") as f:
                if f.read().strip() != "acpitz":
                    continue
            with open(os.path.join(hwmon, "temp1_input"), "r", encoding="utf-8") as f:
                return int(f.read().strip()) / 1000.0
        except (OSError, ValueError):
            continue
    return None


def is_nvidia_awake():
    # Avoid waking sleeping NVIDIA GPU in power-saver mode
    for status_path in glob.glob("/sys/bus/pci/drivers/nvidia/*/power/runtime_status"):
        try:
            with open(status_path, "r", encoding="utf-8") as f:
                return f.read().strip() == "active"
        except OSError:
            continue
    return True


def read_gpu_temp_c(current_profile):
    if current_profile == "power-saver" and not is_nvidia_awake():
        return None
    try:
        out = subprocess.check_output(
            ["nvidia-smi", "--query-gpu=temperature.gpu", "--format=csv,noheader,nounits"],
            text=True,
            stderr=subprocess.DEVNULL,
            timeout=1.5,
        ).strip()
        if out:
            return float(out.splitlines()[0].strip())
    except Exception:
        return None
    return None


def apply_helper(mode_arg):
    if not os.path.exists(APPLY_HELPER):
        return
    res = subprocess.run(
        ["sudo", "-n", APPLY_HELPER, mode_arg],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        print(f"tulpar-apply-profile ({mode_arg}) hatasi: {res.stderr.strip()}", file=sys.stderr, flush=True)


def sync_profile(notify=True):
    reg = read_mode_reg()
    if reg not in EC_TO_PROFILE:
        print(f"Bilinmeyen EC[0x0751] degeri: {reg}", file=sys.stderr, flush=True)
        return None

    profile, label, detail = EC_TO_PROFILE[reg]
    subprocess.run(["powerprofilesctl", "set", profile], check=False)
    time.sleep(0.1)
    apply_helper(profile)

    print(f"Mod uygulandi: 0x{reg:02x} -> {profile} ({label} | {detail})", flush=True)
    if notify:
        notify_user(label, detail)
    return profile


def main():
    dev_paths = []
    for _ in range(20):
        dev_paths = find_event_devices()
        if dev_paths:
            break
        time.sleep(0.5)

    if not dev_paths:
        print(
            f"'{DEVICE_NAME}' input cihazi bulunamadi. tulpar_perf modulu yuklu mu?",
            file=sys.stderr,
        )
        sys.exit(1)

    fds = []
    for path in dev_paths:
        try:
            fds.append(os.open(path, os.O_RDONLY))
            print(f"Dinleniyor: {path}", flush=True)
        except PermissionError:
            print(
                f"Izin hatasi ({path}). install.sh ile udev kuralini yukleyin.",
                file=sys.stderr,
            )
            sys.exit(1)

    active_profile = sync_profile(notify=False) or "balanced"
    thermal_state = "normal"  # normal | throttle | emergency
    warn_streak = 0
    cool_streak = 0

    try:
        while True:
            rlist, _, _ = select.select(fds, [], [], POLL_INTERVAL_S)

            # 1. Handle physical performance button press immediately
            for fd in rlist:
                data = os.read(fd, EVENT_SIZE)
                if len(data) < EVENT_SIZE:
                    continue
                _, _, ev_type, code, value = struct.unpack(EVENT_FORMAT, data)
                if ev_type == EV_KEY and code == KEY_PROG1 and value == 1:
                    new_prof = sync_profile(notify=True)
                    if new_prof:
                        active_profile = new_prof
                        thermal_state = "normal"
                        warn_streak = 0
                        cool_streak = 0

            # 2. Thermal Safety Valve check
            cpu_t = read_cpu_temp_c()
            gpu_t = read_gpu_temp_c(active_profile)

            cpu_val = cpu_t if cpu_t is not None else 0.0
            gpu_val = gpu_t if gpu_t is not None else 0.0

            is_crit = (cpu_val >= CPU_CRIT_C) or (gpu_val >= GPU_CRIT_C)
            is_warn = (cpu_val >= CPU_WARN_C) or (gpu_val >= GPU_WARN_C)
            is_cool = (cpu_val <= CPU_RECOVER_C) and (gpu_val <= GPU_RECOVER_C)

            if is_crit:
                cool_streak = 0
                if thermal_state != "emergency":
                    thermal_state = "emergency"
                    subprocess.run(["powerprofilesctl", "set", "power-saver"], check=False)
                    apply_helper("emergency")
                    msg = f"CPU: {cpu_val:.0f}C | GPU: {gpu_val:.0f}C -> 15W Turbo Kapali guvenli moda gecildi!"
                    print(f"[ACIL TERMAL KORUMA] {msg}", flush=True)
                    notify_user("ACIL TERMAL KORUMA", msg, urgency="critical")

            elif is_warn and active_profile != "power-saver":
                cool_streak = 0
                warn_streak += 1
                if warn_streak >= 2 and thermal_state == "normal":
                    thermal_state = "throttle"
                    apply_helper("throttle")
                    msg = f"CPU: {cpu_val:.0f}C | GPU: {gpu_val:.0f}C -> Guc 30W'a kisildi"
                    print(f"[TERMAL KORUMA] {msg}", flush=True)
                    notify_user("Termal Koruma Aktif", msg, urgency="normal")

            else:
                warn_streak = 0
                if thermal_state != "normal":
                    if is_cool:
                        cool_streak += 1
                        if cool_streak >= 4:  # ~8 saniye boyunca serin kaldiysa
                            thermal_state = "normal"
                            cool_streak = 0
                            reg = read_mode_reg()
                            restored = sync_profile(notify=False)
                            if restored:
                                active_profile = restored
                            label = EC_TO_PROFILE.get(reg, ("", active_profile, ""))[1]
                            msg = f"CPU: {cpu_val:.0f}C | GPU: {gpu_val:.0f}C -> {label} geri yuklendi"
                            print(f"[TERMAL NORMAL] {msg}", flush=True)
                            notify_user("Sicaklik Normale Dondu", msg, urgency="low")
                    else:
                        cool_streak = 0
    except KeyboardInterrupt:
        pass
    finally:
        for fd in fds:
            os.close(fd)


if __name__ == "__main__":
    main()
