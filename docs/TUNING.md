# การปรับแต่งระบบของ zacOS

ทุกค่ามาจากแพ็กเกจ `zacos-tuning` (`packages/zacos-tuning/`) ไม่ได้แก้ไฟล์ใน rootfs ตรง ๆ
ค่าทั้งหมดถูกตรวจจริงตอนบูตโดย `zacos-selftest.service` และ `tests/boot-qemu.sh`

## หน่วยความจำและ swap

| ค่า | ตั้งเป็น | เหตุผล |
|---|---|---|
| zram (`systemd-zram-generator`) | อุปกรณ์ `zram0` เป็น swap | swap ลง RAM ที่บีบอัด เร็วกว่าดิสก์หลายเท่า และไม่ต้องมี swap partition |
| `zram-size` | `min(ram, 8192)` (MiB) | ขนาดสูงสุดเท่า RAM แต่ไม่เกิน 8 GiB — ข้อมูลถูกบีบ ~3:1 จึงใช้ RAM จริงราว 1/3 ของขนาดนี้; จำกัดไว้กันเครื่อง RAM มากเสีย metadata โดยเปล่าประโยชน์ |
| `compression-algorithm` | `zstd` | อัตราบีบดีกว่า lzo-rle (ค่าเริ่มต้นของ kernel) ชัดเจน ความเร็วยังพอสำหรับ desktop |
| `swap-priority` | `100` | ให้ zram ถูกใช้ก่อน swap file/partition บนดิสก์ถ้ามี |
| `vm.swappiness` | `180` | swap ไป zram ถูกกว่าการทิ้ง page cache แล้วอ่านดิสก์ใหม่; ค่า > 100 ใช้ได้ตั้งแต่ kernel 5.8 และเป็นค่าที่แนะนำเมื่อ swap คือ zram |
| `vm.page-cluster` | `0` | zram ไม่มีต้นทุน seek การอ่านล่วงหน้า 8 หน้า (ค่าเริ่มต้น 3) จึงเสียเวลาเปล่า อ่านทีละหน้าให้ latency ต่ำสุด |
| `vm.watermark_boost_factor` | `0` | ปิดการเร่ง reclaim หลัง fragmentation ซึ่งทำให้ระบบกระตุกเป็นช่วง ๆ เมื่อมี zram |
| `vm.watermark_scale_factor` | `125` | ให้ kswapd เริ่มคืนหน่วยความจำเร็วขึ้นเล็กน้อย (1.25% ของ RAM) ลดโอกาส direct reclaim ที่ทำให้แอปค้าง |
| `vm.vfs_cache_pressure` | `50` | เก็บ dentry/inode ไว้นานขึ้น (ค่าเริ่มต้น 100) — เปิดโฟลเดอร์ ค้นไฟล์ เปิดแอปซ้ำเร็วขึ้น |
| `vm.dirty_bytes` | `268435456` (256 MiB) | กำหนดเป็นไบต์แทนเปอร์เซ็นต์: เครื่อง RAM มากจะไม่สะสมข้อมูลรอเขียนเป็น GB จนเขียนทีเดียวแล้วค้าง |
| `vm.dirty_background_bytes` | `67108864` (64 MiB) | เริ่มเขียนเบื้องหลังเร็ว การคัดลอกไฟล์ใหญ่ไม่ทำให้ desktop สะดุด |
| `vm.max_map_count` | `1048576` | เกมผ่าน Proton/Wine และ runtime บางตัวต้องใช้ mapping จำนวนมาก (ตรงกับค่าของ Ubuntu แต่ประกาศไว้เองเพื่อไม่ขึ้นกับ base) |
| `systemd-oomd` | เปิด (`systemd-oomd.service`) | ฆ่า cgroup ที่กิน RAM/สร้าง pressure ก่อนระบบค้างทั้งเครื่อง ใช้ค่า `ManagedOOM*` ที่ Ubuntu ตั้งไว้กับ user slice |

## เครือข่าย

| ค่า | ตั้งเป็น | เหตุผล |
|---|---|---|
| `net.ipv4.tcp_congestion_control` | `bbr` | throughput สูงและ latency ต่ำกว่า cubic บนเน็ตบ้าน/Wi-Fi ที่มี packet loss; โหลด `tcp_bbr` ผ่าน `modules-load.d` ก่อน sysctl ทำงาน |
| `net.core.default_qdisc` | `fq` | BBR ออกแบบมาคู่กับ pacing ของ `fq` (`sch_fq`); แทน `fq_codel` ของ Ubuntu — เลือก fq แทน cake เพราะ cake เหมาะกับคอขวดที่ router มากกว่า host |

## ดิสก์

| ค่า | ตั้งเป็น | เหตุผล |
|---|---|---|
| NVMe | scheduler `none` | ฮาร์ดแวร์มีคิวลึกหลายคิวอยู่แล้ว scheduler ในซอฟต์แวร์มีแต่เพิ่ม overhead |
| SSD (SATA/USB/MMC) | `mq-deadline` | overhead ต่ำ และกัน request อ่านถูกเขียนแซงจนอดตาย |
| HDD | `bfq` | แบ่ง bandwidth ตามความสำคัญ ทำให้ desktop ยังตอบสนองตอนมีงาน I/O หนัก บนจานหมุนที่ seek แพง |
| `fstrim.timer` | เปิด (รายสัปดาห์) | TRIM แบบเป็นรอบแทน `discard` ตอน mount — รักษาประสิทธิภาพ SSD โดยไม่เพิ่ม latency ทุกครั้งที่ลบไฟล์ |

กฎอยู่ใน `60-zacos-ioschedulers.rules` (udev) ใช้ `queue/rotational` แยก SSD/HDD

## บูตและ kernel

| ค่า | ตั้งเป็น | เหตุผล |
|---|---|---|
| kernel cmdline | `quiet splash preempt=full` | ค่าเริ่มต้นของ kernel generic ใน Ubuntu 26.04 คือ `lazy` (`PREEMPT_DYNAMIC`, `HZ=1000`) จึงเป็นการเปลี่ยนจริง; `preempt=full` ให้ kernel ถูกแย่ง CPU ได้แทบทุกจุด ลด latency ของ input/เสียง/แอนิเมชันบน desktop (kernel generic ของ Ubuntu มี `PREEMPT_DYNAMIC` จึงเลือกตอนบูตได้); ตั้งผ่าน `/etc/default/grub.d/zacos.cfg` และในเมนู GRUB ของ ISO; **ไม่แตะ mitigations** ของ CPU |
| `NetworkManager-wait-online` | mask | desktop ไม่มีอะไรต้องรอเน็ตก่อนบูตเสร็จ ประหยัดเวลาบูตได้หลายวินาทีเมื่อไม่มีสายแลน |
| journald `SystemMaxUse` | `200M` | จำกัด journal บนดิสก์ ไม่ให้โตเป็น GB และอ่าน/rotate ช้า |
| journald `RuntimeMaxUse` | `50M` | จำกัด journal ใน RAM (`/run`) สำคัญกับ live session ที่ไม่มีดิสก์ |
| journald `MaxFileSec` | `1week` | rotate ทุกสัปดาห์ ไฟล์เล็กลง ค้นเร็วขึ้น |
| initramfs `COMPRESS=zstd` | `/usr/share/initramfs-tools/conf.d/zacos` | zstd คลายเร็วที่สุดในกลุ่มที่อัตราบีบดี ลดเวลาโหลด initramfs; ประกาศเองไม่พึ่งค่าเริ่มต้นของ Ubuntu |

## พลังงานและความร้อน

| ค่า | ตั้งเป็น | เหตุผล |
|---|---|---|
| `power-profiles-daemon` | ติดตั้งและเปิด | สลับ performance/balanced/power-saver ได้จาก Plasma และใช้ `amd-pstate`/`intel_pstate` EPP ได้ถูกต้อง |
| `thermald` | ติดตั้ง | คุม thermal ของ CPU Intel ก่อนถึงจุด throttle แบบกระชาก; unit มี `ConditionVirtualization=no` จึงไม่ทำงานใน VM (ไม่นับเป็น unit ล้ม) |

## ความปลอดภัยพื้นฐาน

| ส่วน | ตั้งเป็น | เหตุผล |
|---|---|---|
| Recommends | ติดตั้งตามค่าเริ่มต้นของ Ubuntu | ได้ชุด dependency ที่ Ubuntu ทดสอบแล้ว (เช่น `libpam-systemd`, `polkitd`, `wpasupplicant`, `linux-sysctl-defaults`); ตัวที่ไม่เอาอยู่ใน `config/packages/exclude.list` พร้อมเหตุผล และ build ล้มถ้ามี Recommends ขาดโดยไม่ได้ระบุ |
| `apparmor` | ติดตั้งและเปิด (profile โหมด enforce) | จำกัดสิทธิ์โปรแกรมที่มี profile แม้ถูกเจาะ — ค่าเดิมของ Ubuntu |
| `unattended-upgrades` | เปิด (`APT::Periodic::Unattended-Upgrade "1"`) | ติดตั้ง security update อัตโนมัติ |
| `51zacos-unattended-upgrades` (zacos-core) | ระบุ origin `Ubuntu:${distro_codename}-security` ฯลฯ | config เดิมใช้ `${distro_id}` ซึ่งตอนนี้เป็น `zacOS` จึงไม่ตรงกับ repo ใดเลยและจะไม่อัปเดตอะไรเงียบ ๆ; build ตรวจด้วย `unattended-upgrade --dry-run` และเทียบ origin จริงของแพ็กเกจใน pocket `-security` |
| sysctl ของ distribution | ไม่ลดทอน | ค่าจาก `linux-sysctl-defaults` (`50-default.conf`), `procps` (`55-*.conf`) และ systemd ต้องมีผลครบ; `90-zacos-*` ทับได้เฉพาะ `net.core.default_qdisc` และ `vm.max_map_count` (ไม่ใช่ค่าด้านความปลอดภัย) — selftest ตรวจทุก key |
| snapd | pin `-1` ใน image | ตามข้อตกลงของโปรเจกต์ (ข้อ 1 ของแผน) |

## ตรวจสอบ

- `zacos-selftest.service` ทำงานเฉพาะเมื่อ kernel cmdline มี `zacos.selftest` — พิมพ์ค่า sysctl ทุกตัวใน
  `90-zacos-*.conf` (ค่าที่ตั้ง vs ค่าจริง), zram, scheduler ของแต่ละดิสก์, สถานะ unit
- `tests/boot-qemu.sh` เทียบค่าจาก repo กับค่าจริงใน guest ทุกตัว และต่อดิสก์ทดสอบ HDD/SSD/NVMe เพื่อตรวจกฎ udev
