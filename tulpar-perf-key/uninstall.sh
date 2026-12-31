#!/usr/bin/env bash
set -euo pipefail

KVER="$(uname -r)"

echo "=== 1. Kullanici systemd servisi durduruluyor ve siliniyor ==="
systemctl --user disable --now tulpar-perf.service 2>/dev/null || true
rm -f "$HOME/.config/systemd/user/tulpar-perf.service"
systemctl --user daemon-reload

echo "=== 2. Kernel modulu kaldiriliyor ==="
sudo rmmod tulpar_perf 2>/dev/null || true
sudo rm -f "/usr/lib/modules/$KVER/extra/tulpar_perf.ko"
sudo rm -f /etc/modules-load.d/tulpar_perf.conf
sudo depmod -a "$KVER"

echo "=== 3. Helper, sudoers ve udev kurallari siliniyor ==="
sudo rm -f /usr/local/bin/tulpar-apply-profile
sudo rm -f /etc/sudoers.d/tulpar-perf
sudo rm -f /etc/udev/rules.d/99-tulpar-perf.rules
sudo udevadm control --reload-rules

echo ""
echo "=== KALDIRMA TAMAMLANDI ==="
