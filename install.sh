#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KVER="$(uname -r)"
TARGET_USER="$USER"

echo "=== 1. Kernel modulu derleniyor ==="
make -C "$DIR" clean
make -C "$DIR"

echo "=== 2. Kernel modulu kalici olarak kuruluyor ==="
sudo install -Dm644 "$DIR/tulpar_perf.ko" "/usr/lib/modules/$KVER/extra/tulpar_perf.ko"
sudo depmod -a "$KVER"
echo "tulpar_perf" | sudo tee /etc/modules-load.d/tulpar_perf.conf >/dev/null

echo "=== 3. Donanim guc profili yardimcisi ve sudoers kurali kuruluyor ==="
sudo install -Dm755 "$DIR/tulpar-apply-profile.sh" /usr/local/bin/tulpar-apply-profile
SUDOERS_TMP="$(mktemp)"
cat << EOF > "$SUDOERS_TMP"
$TARGET_USER ALL=(root) NOPASSWD: /usr/local/bin/tulpar-apply-profile power-saver, /usr/local/bin/tulpar-apply-profile balanced, /usr/local/bin/tulpar-apply-profile performance, /usr/local/bin/tulpar-apply-profile throttle, /usr/local/bin/tulpar-apply-profile emergency
EOF
sudo visudo -cf "$SUDOERS_TMP"
sudo install -Dm440 "$SUDOERS_TMP" /etc/sudoers.d/tulpar-perf
rm -f "$SUDOERS_TMP"

echo "=== 4. udev kurali ekleniyor (kullaniciya input okuma izni) ==="
cat << 'EOF' | sudo tee /etc/udev/rules.d/99-tulpar-perf.rules >/dev/null
SUBSYSTEM=="input", ATTRS{name}=="Monster Tulpar T7 V20.2 Performance Key", TAG+="uaccess", MODE="0644"
EOF
sudo udevadm control --reload-rules

echo "=== 5. Modul yeniden yukleniyor ==="
sudo rmmod tulpar_perf 2>/dev/null || true
sudo modprobe tulpar_perf
sudo udevadm trigger --subsystem-match=input

echo "=== 6. Kullanici systemd servisi kuruluyor ==="
mkdir -p "$HOME/.config/systemd/user"
cat << EOF > "$HOME/.config/systemd/user/tulpar-perf.service"
[Unit]
Description=Monster Tulpar T7 V20.2 Performance Button Handler
After=graphical-session.target

[Service]
ExecStart=/usr/bin/python3 $DIR/tulpar-perf-handler.py
Restart=on-failure
RestartSec=3

[Install]
WantedBy=default.target
EOF

systemctl --user daemon-reload
systemctl --user enable --now tulpar-perf.service
systemctl --user restart tulpar-perf.service

echo ""
echo "=== KURULUM TAMAMLANDI! ==="
echo "Servis durumu: systemctl --user status tulpar-perf.service --no-pager"
echo "Not: Arch Linux'ta kernel guncellendiginde '$DIR/install.sh' betigini tekrar calistirmaniz yeterlidir."
