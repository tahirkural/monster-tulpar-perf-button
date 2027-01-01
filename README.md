# Laptoplarda Performans Sürücüsü - Linux

**Monster** (Tongfang/Uniwill kasa) laptoplarda Windows'ta çalışan ancak Linux'ta hiçbir tuş/olay üretmeyen **fiziksel performans modu tuşunu** çalışır hale getiren özel Linux çekirdek sürücüsü, donanım güç profili yöneticisi, canlı Watt izleyici ve termal güvenlik sibobu.

> **Test Edilen Cihaz:** Monster **Tulpar T7 V20.2** (BIOS `N.1.08`, Arch Linux) ile test edilmiştir. Aynı Tongfang/Uniwill (`ABBC0F6F` WMI) altyapısını kullanan diğer Monster (Tulpar / Abra) laptoplarda da doğrudan veya küçük bir mod kodu düzenlemesiyle çalışır.

> **English summary:** Custom Linux kernel WMI/EC driver (`tulpar_perf.c`), hardware power profiles, thermal safety valve, and live Watt monitor for the dedicated performance mode button on **Monster (Tongfang/Uniwill)** laptops. Tested on **Monster Tulpar T7 V20.2**.

---

## Sorun Neydi, Bu Kod Ne İşe Yarıyor?

Monster (Tongfang/Uniwill) laptoplardaki performans tuşu standart bir klavye tuşu gibi çalışmaz; basıldığında Linux'un `i8042` klavye sürücüsüne veya standart WMI olay kanalına (`ABBC0F72`) sinyal göndermez. Bunun yerine doğrudan Embedded Controller'ın (EC) genişletilmiş 16-bit RAM adresindeki **`EC[0x0751]`** kaydını 3 farklı değer arasında değiştirir *(Tulpar T7 V20.2 üzerinde doğrulanan değerler)*:

| `EC[0x0751]` | Fiziksel Mod | Linux Güç Profili |
| :--- | :--- | :--- |
| `0xA0` | Güç Tasarrufu (Ofis) | `power-saver` |
| `0x20` | Orta / Dengeli (Oyun) | `balanced` |
| `0x30` | En Yüksek Performans (Turbo) | `performance` |

Bu proje şu 4 işi tek paket halinde yapar:

1. **Çekirdek Sürücüsü (`tulpar_perf.c`):** ACPI WMI `ABBC0F6F-8EA1-11D1-00A0-C90629100000` (`WMBC`, `method_id=4` → `OEMG` → `RKBC`) arayüzü üzerinden `EC[0x0751]` kaydını okur. Mod değiştiğinde gerçek bir Linux input cihazı (`Monster Tulpar T7 V20.2 Performance Key`) üzerinden **`KEY_PROG1` (148 / `XF86Launch1`)** tuş olayı üretir. Böylece tuş artık `evtest`, X11/Wayland ve masaüstü kısayollarında da görünür.
2. **Donanım Güç Profilleri (`tulpar-apply-profile.sh`):** Her mod için `intel_pstate` (governor, EPP, Turbo Boost, `max_perf_pct`), Intel RAPL (PL1/PL2 Watt limitleri), PCIe ASPM, SATA, ses ve Wi-Fi güç tasarrufu ayarlarını uygular.
3. **2 Kademeli Termal Güvenlik Sibobu (`tulpar-perf-handler.py`):** Arka planda her 2 saniyede CPU (`coretemp`) ve NVIDIA GPU sıcaklığını izler (Güç Tasarrufu modunda uyuyan NVIDIA GPU'yu uyandırmaz). Aşırı ısınmada otomatik olarak gücü kısar, soğuyunca seçili moda geri döner.
4. **Canlı Watt ve Sıcaklık İzleyici (`tulpar-watt.sh`):** CPU (Intel RAPL), NVIDIA GPU ve pil tüketimini anlık olarak terminalde gösterir.

---

## Performans Profilleri

| Özellik | Güç Tasarrufu (`0xA0`) | Orta / Dengeli (`0x20`) | En Yüksek (`0x30`) |
| :--- | :--- | :--- | :--- |
| **Linux Profili** | `power-saver` | `balanced` | `performance` |
| **CPU Turbo Boost** | Kapalı (`no_turbo=1`) | Açık | Açık |
| **CPU Tavan Performansı** | %45 | %85 | %100 |
| **CPU Governor / EPP** | `powersave` / `power` | `powersave` / `balance_performance` | `performance` / `performance` |
| **CPU Güç Limiti (RAPL)** | 15W (PL1) / 20W (PL2) | 45W / 60W | 75W / 90W |
| **PCIe ASPM / SATA** | `powersupersave` / `min_power` | `powersave` / `med_power_with_dipm` | `performance` / `max_performance` |
| **Ses / Wi-Fi Tasarrufu** | Açık / Açık | Açık / Kapalı | Kapalı / Kapalı |

---

## Termal Güvenlik Sibobu

| Kademe | Tetikleme Eşiği | Aksiyon |
| :--- | :--- | :--- |
| **1. Kademe (Termal Koruma)** | CPU ≥ 90°C veya GPU ≥ 84°C *(4 sn)* | Güç 30W/40W ve %70 tavanına kısılır, masaüstü uyarısı verilir. |
| **2. Kademe (Acil Soğutma)** | CPU ≥ 96°C veya GPU ≥ 89°C *(anında)* | Turbo Boost kapatılır, güç 15W/18W ve %40 tavanına çekilir, kritik uyarı verilir. |
| **Otomatik Geri Dönüş** | CPU ≤ 78°C ve GPU ≤ 74°C *(8 sn serin)* | Kullanıcının seçtiği orijinal moda otomatik geri dönülür. |

---

## Gereksinimler

- Linux çekirdeği + çekirdek başlık dosyaları (`linux-headers`)
- `gcc`, `make`, `python3`
- `power-profiles-daemon` (`powerprofilesctl`)
- Masaüstü bildirimleri için `libnotify` (`notify-send`) *(opsiyonel)*
- GPU sıcaklığı/gücü için `nvidia-smi` *(opsiyonel)*

---

## Kurulum

```bash
git clone https://github.com/tahirkural/monster-tulpar-perf-button.git
cd monster-tulpar-perf-button
chmod +x install.sh
./install.sh
```

`install.sh` şunları otomatik yapar:
- `tulpar_perf.ko` çekirdek modülünü derler ve `/usr/lib/modules/$(uname -r)/extra/` altına kurar.
- Açılışta otomatik yüklenmesi için `/etc/modules-load.d/tulpar_perf.conf` oluşturur.
- `/usr/local/bin/tulpar-apply-profile` betiğini ve yalnızca bu tek betiğin 5 mod argümanına izin veren kısıtlı `/etc/sudoers.d/tulpar-perf` kuralını ekler.
- Input cihazına erişim için `/etc/udev/rules.d/99-tulpar-perf.rules` kuralını ekler.
- `tulpar-perf.service` kullanıcı systemd servisini etkinleştirip başlatır.

> **Arch Linux Notu:** Çekirdek (`linux`) güncellendiğinde yeni çekirdek için `./install.sh` betiğini bir kez yeniden çalıştırmanız yeterlidir.

---

## Kullanım ve İzleme

- **Servis durumunu kontrol et:**
  ```bash
  systemctl --user status tulpar-perf.service
  ```
- **Çekirdek sürücü loglarını gör:**
  ```bash
  sudo dmesg | grep tulpar_perf
  ```
- **Canlı Watt ve sıcaklık izle:**
  ```bash
  ./tulpar-watt.sh
  ```

---

## Kaldırma

```bash
cd monster-tulpar-perf-button
./uninstall.sh
```

---

## Diğer Bilgisayarlar İçin Uyarlama & Alternatif Yazılımlar

### 1. Bu Sürücüyü Başka Tongfang / Uniwill Laptoplara Uyarlamak
Aynı **Tongfang / Uniwill** OEM altyapısını kullanan diğer laptoplarda (diğer Monster Tulpar/Abra modelleri, XMG Core/Neo, TUXEDO Polaris/Stellaris, Mechrevo, PCSpecialist) bu sürücü doğrudan veya küçük bir düzenlemeyle çalışabilir:

1. Cihazda `ABBC0F6F` WMI cihazının olup olmadığını kontrol edin:
   ```bash
   ls /sys/bus/wmi/devices/ | grep ABBC0F6F
   ```
2. Sürücüyü yükleyip (`make load`) performans tuşuna basarken kendi cihazınızın `EC[0x0751]` hex kodlarını görün:
   ```bash
   sudo dmesg -w | grep tulpar_perf
   ```
3. Çıkan hex değerleri (örn. `0xA0`, `0x20`, `0x30`) kendi mod sıranıza göre `tulpar_perf.c` ve `tulpar-perf-handler.py` içindeki tablolara yazın; işlemcinizin TDP değerine göre `tulpar-apply-profile.sh` içindeki Watt limitlerini ayarlayın.

### 2. Diğer Marka / Modeller İçin Hazır Linux Yazılımları
Eğer bilgisayarınız farklı bir kasa veya marka kullanıyorsa aynı performans tuşu / fan / güç profili işlevini sağlayan açık kaynak projeler:

| Marka / Kasa | Önerilen Linux Yazılımı / Sürücüsü |
| :--- | :--- |
| **Tongfang / Uniwill / Clevo** *(Monster, TUXEDO, XMG, Schenker)* | **TUXEDO Control Center (`tuxedo-drivers`)**, mainline `uniwill_laptop` (yeni `INOU0000` modelleri) |
| **ASUS ROG / TUF** | **`asusctl`** + `supergfxctl` (çekirdek `asus-nb-wmi`) |
| **Lenovo Legion** | **`LenovoLegionLinux`** (`legion_laptop`) |
| **MSI Gaming** | **`MControlCenter`** (`msi-ec`) |
| **Acer Predator / Nitro** | **`linuwu-sense`** (`acer-wmi`) |
| **Marka Bağımsız (Tüm Laptoplar)** | **`power-profiles-daemon`**, **`TLP`**, **`auto-cpufreq`**, **`thermald`** (Intel otomatik termal koruma) |

---

## Dosya Yapısı

- `tulpar_perf.c` — WMI (`ABBC0F6F` / `WMBC`) + 16-bit EC (`0x0751`) + Linux `input_dev` çekirdek modülü
- `Makefile` — Çekirdek modülü derleme dosyası
- `tulpar-perf-handler.py` — Tuş dinleyici, profil senkronizasyonu ve termal güvenlik sibobu
- `tulpar-apply-profile.sh` — CPU/RAPL/ASPM/SATA/Wi-Fi donanım profili uygulayıcı
- `tulpar-watt.sh` — Canlı CPU, GPU ve pil Watt/sıcaklık monitörü
- `install.sh` / `uninstall.sh` — Tek komutla kurulum ve kaldırma betikleri

---

## Lisans

Bu proje **GNU General Public License v2.0 (GPL-2.0-only)** ile lisanslanmıştır. Detaylar için `LICENSE` dosyasına bakın.
