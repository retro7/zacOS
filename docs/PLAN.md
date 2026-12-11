# แผนสร้าง zacOS

zacOS คือ Linux distribution ที่หน้าตาและความรู้สึกในการใช้งานได้แรงบันดาลใจจาก macOS
(แถบเมนูด้านบน, Dock ตรงกลางด้านล่าง, ปุ่มหน้าต่างด้านซ้าย, พื้นหลังเบลอโปร่งแสง, มุมโค้ง, แอนิเมชันลื่น)
โดยไส้ในเป็น Linux ที่เราประกอบและปรับแต่งเองทั้งหมด ผลลัพธ์ของ repo นี้คือ **ระบบ build ที่สร้างไฟล์ ISO
บูตได้และติดตั้งลงเครื่องได้จริง**

เอกสารนี้เป็นทั้งแผนสำหรับเจ้าของโปรเจกต์ และเป็นสเปกที่ผู้ลงมือทำ (implementer) ต้องทำตาม
ผู้ตรวจ (reviewer) จะตรวจงานแต่ละ milestone เทียบกับ "เกณฑ์รับงาน" ในเอกสารนี้

## สถานะ

| Milestone | สถานะ |
|---|---|
| M1 โครง build + ISO ที่บูตได้ + ปรับแต่งระบบ | ผ่านการตรวจแล้ว (2026-12-11) |
| M2a เดสก์ท็อป: แพ็กเกจ Plasma, session, ค่าเริ่มต้น, layout, เครื่องมือจับภาพหน้าจอ | กำลังทำ (branch งาน ยังไม่ได้ตรวจ) |
| M2b เดสก์ท็อป: หน้าตา zacOS (สี, ขอบหน้าต่าง, ไอคอน, วอลเปเปอร์, plasmoid) | ยังไม่เริ่ม |
| M3 แบรนด์ตลอดเส้นทางบูต | ยังไม่เริ่ม |
| M4 ตัวติดตั้ง | ยังไม่เริ่ม |
| M5 CI และเอกสาร | ยังไม่เริ่ม |
| M6 kernel ของ zacOS (เสริม) | ยังไม่เริ่ม |

## 1. ขอบเขตและข้อตกลงที่ตัดสินใจแล้ว

| เรื่อง | ตัดสินใจ | เหตุผล |
|---|---|---|
| ฐานระบบ | Ubuntu 26.04 LTS (`resolute`) สร้างด้วย `debootstrap` แบบ minimal | ได้ kernel 7.0, systemd 259, Mesa/ไดรเวอร์ใหม่, อัปเดตความปลอดภัยระยะยาว |
| Kernel | `linux-image-generic` ของ Ubuntu (เซ็นแล้ว) + การปรับแต่งของเรา | Secure Boot ใช้ได้ และได้แพตช์ความปลอดภัยต่อเนื่อง — kernel คอมไพล์เองเป็นตัวเลือกเสริมใน M6 |
| เครื่องยนต์เดสก์ท็อป | KDE Plasma 6.6 บน Wayland (KWin) | มี global menu, blur, gesture แบบ 1:1, ตั้งค่าได้ครบ และเร็ว — เราเขียนชั้นหน้าตา zacOS ทับทั้งหมด |
| เซิร์ฟเวอร์แสดงผล | Wayland อย่างเดียว (มี XWayland ไว้รันแอปเก่า) ไม่ลง Xorg server | เบากว่า ลื่นกว่า |
| แพ็กเกจ | ไม่มี snapd — ใช้ apt + Flatpak (Flathub) ผ่าน Discover | บูตเร็วขึ้น ใช้ RAM น้อยลง |
| ระบบ live | `casper` (ถ้าใช้ไม่ได้ให้ใช้ `live-boot`) + squashfs | ทางมาตรฐานของ Ubuntu |
| ตัวติดตั้ง | Calamares + การตั้งค่า/แบรนด์ของ zacOS | |
| Bootloader | GRUB — ISO แบบ hybrid บูตได้ทั้ง BIOS และ UEFI (ใช้ shim + grub ที่เซ็นแล้วของ Ubuntu) | Secure Boot ใช้ได้ |
| งานศิลป์ | **วาด/สร้างขึ้นใหม่ทั้งหมด** ห้ามใช้โลโก้ ไอคอน วอลเปเปอร์ ฟอนต์ หรือชื่อผลิตภัณฑ์ของ Apple | ลิขสิทธิ์และเครื่องหมายการค้า |
| ฟอนต์ | Inter (UI), JetBrains Mono (terminal), Noto Sans Thai (ภาษาไทย) | ไลเซนส์เปิด มีใน archive |
| ภาษา | อังกฤษ + ไทย (`en_US.UTF-8`, `th_TH.UTF-8`), คีย์บอร์ด us+th, timezone เริ่มต้น Asia/Bangkok | |

สิ่งที่ **ไม่ได้** อยู่ในขอบเขตเวอร์ชัน 0.1: เขียน kernel/compositor เองจากศูนย์ (kernel ที่ปรับ config แล้วคอมไพล์เอง
อยู่ใน M6), Dock ที่ไอคอนขยายตามเมาส์, การสลับปุ่ม Ctrl↔Cmd ทั้งระบบ, apt repository ของ zacOS เอง (ดูข้อ 8)

เรื่อง "ประสิทธิภาพเหมือน macOS": ความลื่นจริงขึ้นกับฮาร์ดแวร์และไดรเวอร์กราฟิกของเครื่องที่ติดตั้ง
เราปรับแต่งทุกจุดที่ระบบปฏิบัติการควบคุมได้ (ข้อ 5) และวัดผลเป็นตัวเลข ไม่รับประกันว่าจะเท่า macOS บนเครื่อง Apple

## 2. สถาปัตยกรรม

```
┌──────────────────────────────────────────────────────────────┐
│ ชั้น zacOS (เขียนเองใน repo นี้ → แพ็กเกจ .deb)               │
│  zacos-core     แบรนด์ระบบ: os-release, GRUB, Plymouth        │
│  zacos-tuning   ปรับแต่งประสิทธิภาพ: sysctl, zram, udev, ...  │
│  zacos-desktop  หน้าตา: global theme, layout, plasmoid, SDDM  │
│  zacos-installer การตั้งค่า + แบรนด์ของ Calamares             │
├──────────────────────────────────────────────────────────────┤
│ KDE Plasma 6.6 / KWin (Wayland) / SDDM / PipeWire             │
├──────────────────────────────────────────────────────────────┤
│ Ubuntu 26.04 minimal: systemd 259, kernel 7.0, Mesa, apt      │
└──────────────────────────────────────────────────────────────┘
```

การตั้งค่าเริ่มต้นทั้งหมดต้องมาจากแพ็กเกจ `zacos-*` (ไฟล์ระดับระบบ เช่น `/etc/xdg`, `/usr/share`)
ไม่ใช่การแก้ไฟล์ใน rootfs ตรง ๆ จากสคริปต์ build เพื่อให้อัปเดตผ่านแพ็กเกจได้ในอนาคต
ข้อยกเว้นคือสิ่งที่เป็นของ live session เท่านั้น (ผู้ใช้ live, autologin)

## 3. โครงสร้าง repo

```
Makefile                 เป้าหมาย: iso, debs, rootfs, test-boot, shots, lint, clean
build.conf               ชื่อ เวอร์ชัน suite mirror และค่าปรับได้
scripts/                 สคริปต์ build แยกเป็นขั้น + lib.sh
config/packages/*.list   รายชื่อแพ็กเกจ แยกกลุ่ม: base, hardware, desktop, apps, live, installer
config/apt/              sources และ pin (กัน snapd)
packages/zacos-*/        ซอร์สของแพ็กเกจเรา (โครงไฟล์ + DEBIAN/control)
artwork/                 สคริปต์สร้างโลโก้ วอลเปเปอร์ ไอคอน (ผลลัพธ์สร้างตอน build หรือ commit ไว้ถ้าเล็ก)
iso/                     grub.cfg และธีม GRUB ของ ISO
tests/                   boot-qemu, ภาพหน้าจอ, lint
docs/                    PLAN.md, ARCHITECTURE.md, TUNING.md
.github/workflows/       CI สร้าง ISO
```

ผลลัพธ์ build อยู่ใน `build/` (อยู่ใน `.gitignore`) ห้าม commit ไฟล์ ISO, rootfs หรือไฟล์ .deb

## 4. ข้อกำหนดของระบบ build (บังคับ)

สคริปต์ build รันเป็น root และ chroot เข้า rootfs ความผิดพลาดทำลายเครื่อง host ได้ จึงบังคับดังนี้

1. ทุกสคริปต์ขึ้นต้นด้วย `set -euo pipefail` และผ่าน `shellcheck`
2. ทุกคำสั่งลบใช้ตัวแปรที่ตรวจแล้วว่าไม่ว่าง (`"${VAR:?}"`) ใช้ `rm -rf --one-file-system`
   และต้องตรวจว่าไม่มีอะไร mount ค้างอยู่ใต้ path นั้นก่อนลบ ถ้ามีให้หยุดพร้อมข้อความชัดเจน
3. การ mount (`/proc`, `/sys`, `/dev`, `/dev/pts`, แคช apt) ทำผ่านฟังก์ชันเดียวใน `lib.sh`
   ที่มี `trap` ปลด mount เสมอ แม้สคริปต์ล้มกลางทาง
4. ห้ามรัน `apt`/`dpkg` กับ host โดยไม่ตั้งใจ — ทุกคำสั่งติดตั้งต้องผ่านฟังก์ชัน `in_chroot`
5. ป้องกัน service เริ่มทำงานใน chroot (`policy-rc.d` คืนค่า 101) และลบออกก่อนทำ squashfs
6. build แบ่งขั้นและแคชได้: แก้ธีมใน `packages/zacos-*` แล้ว build ใหม่ต้องไม่ดาวน์โหลด/ติดตั้งแพ็กเกจ Ubuntu
   ทั้งหมดซ้ำ (แคชไฟล์ .deb และแคช rootfs ฐาน)
7. ค่าปรับได้ผ่านตัวแปร: `ZACOS_BUILD_DIR`, `ZACOS_MIRROR`, `BROWSER=firefox|falkon`,
   `COMPRESS=fast|max` (squashfs), `PROFILE=full|dev` (`dev` ข้าม firmware เพื่อทดสอบใน QEMU เร็วขึ้น)
8. เบราว์เซอร์: ค่าเริ่มต้น `firefox` จาก APT repo ของ Mozilla (ไม่ใช่ snap) ถ้าเข้าถึง repo ไม่ได้ให้ build
   ล้มพร้อมข้อความแนะนำ `BROWSER=falkon` (ใน sandbox ที่ใช้พัฒนาเข้าได้เฉพาะ archive ของ Ubuntu จึงใช้ `falkon`)
9. แพ็กเกจของเราสร้างด้วย `dpkg-deb --root-owner-group --build` เวอร์ชันมาจาก `build.conf`
10. build ซ้ำสองรอบจากสถานะเดียวกันต้องสำเร็จทั้งสองรอบ (idempotent)
11. ติดตั้งแพ็กเกจ **พร้อม Recommends** (ชุด dependency ที่ Ubuntu ทดสอบแล้ว) สิ่งที่ตั้งใจไม่เอาให้ใส่ใน
    `config/packages/exclude.list` พร้อมเหตุผล — มีผลตอน build เท่านั้น ไม่ pin ใน image (ยกเว้น snapd)
    build ต้องล้มถ้ามี Recommends ที่ขาดโดยไม่ได้ระบุไว้ (`build/stages/rootfs.missing-recommends.txt`)
12. chroot ของ build ต้องไม่เห็นอุปกรณ์ของ host: `/dev` เป็น tmpfs ส่วนตัวที่มีเฉพาะ pseudo-device,
    `/proc/sys` อ่านอย่างเดียว และตัดสิทธิ์ `mknod` — ห้ามผูก `/dev` ของ host เข้า chroot
13. ความปลอดภัยพื้นฐานของ Ubuntu ต้องคงอยู่: AppArmor, ค่า sysctl ของ distribution, และ `unattended-upgrades`
    ที่ชี้ origin ของ Ubuntu ถูกต้อง (os-release ของเราเป็น zacOS จึงต้องระบุเอง) — selftest ตรวจทุกครั้ง

## 5. Milestones

แต่ละ milestone จบเมื่อผ่านเกณฑ์รับงานทุกข้อ **พร้อมหลักฐาน** (log, ภาพหน้าจอ, ผลคำสั่ง)
ถ้าทำข้อใดไม่ได้ ให้รายงานตรง ๆ ว่าติดอะไร ลองอะไรไปแล้ว ห้ามข้ามเงียบ ๆ หรือปลอมผลทดสอบ

### M1 — โครง build + ISO ขั้นต่ำที่บูตได้ + ปรับแต่งระบบ

งาน
- โครง repo, `Makefile`, `build.conf`, `scripts/` ตามข้อ 3–4
- rootfs ฐาน: debootstrap `resolute` (host เป็น Ubuntu 24.04 ไม่มีสคริปต์ `resolute` ให้ชี้ไปที่สคริปต์ `gutsy`),
  kernel, systemd, NetworkManager, เครื่องมือพื้นฐาน, locale อังกฤษ+ไทย
- `zacos-core`: `os-release` (`NAME="zacOS"`, `ID=zacos`, `ID_LIKE="ubuntu debian"`, คง `UBUNTU_CODENAME`)
  ผ่าน `dpkg-divert`, `lsb-release`, `issue`, hostname เริ่มต้น `zacos`, โลโก้ ASCII สำหรับ `fastfetch`
- `zacos-tuning` (ทุกค่าต้องมีคำอธิบายเหตุผลใน `docs/TUNING.md`)
  - zram swap (`systemd-zram-generator`, zstd) พร้อม sysctl ที่เข้าคู่กัน (`vm.swappiness`, `vm.page-cluster=0` ฯลฯ)
  - sysctl: หน่วยความจำ/ดิสก์ (`vfs_cache_pressure`, dirty limits, `max_map_count`), เครือข่าย (BBR + fq/cake, TCP fast open)
  - udev: I/O scheduler ตามชนิดดิสก์ (NVMe → none, SSD → mq-deadline, HDD → bfq)
  - kernel cmdline: `quiet splash preempt=full` (ผ่าน `/etc/default/grub.d/`) — ห้ามปิด mitigations
  - ลดเวลาบูต: ปิด `NetworkManager-wait-online`, จำกัด journald, initramfs บีบด้วย zstd, เปิด `fstrim.timer`
  - `power-profiles-daemon`, `thermald`, systemd-oomd
  - `zacos-selftest.service`: ทำงานเฉพาะเมื่อ kernel cmdline มี `zacos.selftest` — พิมพ์ os-release,
    `systemd-analyze`, `free -m`, รายการ unit ที่ล้ม และบรรทัด `ZACOS_SELFTEST_DONE` ออก serial console
- ระบบ live (casper หรือ live-boot), squashfs, ISO hybrid BIOS+UEFI, เมนู GRUB (Try/Install zacOS, safe graphics)
- `tests/boot-qemu.sh`: บูต ISO ใน QEMU (ไม่มี KVM ใช้ TCG) ทั้ง BIOS และ UEFI (OVMF), เก็บ serial log,
  จับภาพหน้าจอผ่าน QMP, คืน exit code ตามผล selftest

เกณฑ์รับงาน
- `make iso PROFILE=dev BROWSER=falkon` สำเร็จจาก repo สะอาด และรันซ้ำได้
- `tests/boot-qemu.sh` ผ่านทั้ง BIOS และ UEFI: เห็น `ZACOS_SELFTEST_DONE`, os-release เป็น zacOS, ไม่มี unit ล้ม
- ใน guest: มี zram swap ทำงาน, sysctl ตามที่ตั้ง, ไม่มี snapd
- `make lint` ผ่าน

### M2 — เดสก์ท็อป zacOS

M2 ทำเป็นสองช่วง: **M2a** คือเครื่องยนต์ (แพ็กเกจ, session, ค่าเริ่มต้น, layout ด้วย widget มาตรฐาน,
เครื่องมือจับภาพหน้าจอและการตรวจเดสก์ท็อปในชุดทดสอบ) และ **M2b** คือหน้าตา zacOS ที่ทำต่อบนเครื่องมือของ M2a

งาน
- แพ็กเกจ Plasma ชุดเล็กที่สุดที่ครบใช้งาน (ไม่ลง metapackage ใหญ่ที่ดึงแอปเกิน), SDDM แบบ Wayland greeter, PipeWire,
  Bluetooth, การพิมพ์, Flatpak + Discover, แอปพื้นฐาน (Dolphin, Konsole, Kate/KWrite, Gwenview, Okular, Ark,
  Spectacle, KCalc, System Monitor, เครื่องเล่นสื่อหนึ่งตัว, เบราว์เซอร์)
- `zacos-desktop`
  - **Global theme** `org.zacos.desktop` (look-and-feel) เป็นค่าเริ่มต้นของผู้ใช้ใหม่ทุกคน มีโหมดสว่างและมืด
  - **Layout**: แถบบนสูง ~28–30px โปร่งแสงเบลอ = [เมนูโลโก้ zacOS] [ชื่อแอปที่ใช้งานอยู่ ตัวหนา] [global menu]
    …ช่องว่าง… [system tray] [นาฬิกา] — Dock ล่างแบบลอย กึ่งกลาง กว้างพอดีเนื้อหา =
    [ตัวเปิดแอปเต็มจอ] [แอปที่ปักหมุด/กำลังรัน แบบไอคอนอย่างเดียว] [ถังขยะ]
  - **Plasmoid ที่เขียนเอง** (QML): `org.zacos.menu` (เกี่ยวกับเครื่องนี้, System Settings, App Store, Force Quit,
    Sleep, Restart, Shut Down, Lock, Log Out) และ `org.zacos.appname` (ชื่อแอปของหน้าต่างที่ active)
  - **Color scheme** zacOS Light / zacOS Dark, **Plasma style** โปร่งแสง, **ขอบหน้าต่าง** มีปุ่มกลมสามปุ่มด้านซ้าย
    (ปิด/ย่อ/ขยาย) วาดเอง, มุมหน้าต่างโค้ง
  - **ไอคอน**: ธีม `zacOS` สืบทอดจากธีมไอคอนใน archive และวาดทับไอคอนแอปหลัก + โฟลเดอร์ ด้วยสไตล์สี่เหลี่ยมมุมมน
    ของเราเอง (สร้างด้วยสคริปต์ใน `artwork/`)
  - **วอลเปเปอร์** ต้นฉบับ สว่าง/มืด ความละเอียด ≥ 3840×2160 สร้างด้วยสคริปต์
  - **KWin**: blur, แอนิเมชันย่อแบบ magic lamp, เปิด/ปิดแบบ scale, Overview, gesture ทัชแพด
  - **ทางลัด**: Meta+Space = ค้นหา (KRunner ลอยกลางจอ), Meta+Q = ปิดแอป, Meta+Tab = สลับแอป,
    สลับภาษา us↔th
  - ฟอนต์ระบบ Inter + fallback ภาษาไทย, เคอร์เซอร์, โปรไฟล์ Konsole, ค่าเริ่มต้น Dolphin,
    จำกัด Baloo ให้ index เฉพาะชื่อไฟล์
  - หน้า "About this System" แสดงโลโก้และชื่อ zacOS
- live session: autologin เข้า Plasma Wayland
- `tests/` เพิ่มการจับภาพหน้าจอเดสก์ท็อป (รัน Plasma แบบ headless ใน chroot ถ้าทำได้ ไม่งั้นจับจาก QEMU)

เกณฑ์รับงาน
- ภาพหน้าจอจากการบูต ISO จริงใน QEMU แสดง: แถบบนครบองค์ประกอบ, Dock, วอลเปเปอร์, หน้าต่างแอปอย่างน้อยหนึ่งตัว
  ที่มีขอบหน้าต่าง zacOS — ทั้งโหมดสว่างและมืด
- ข้อความภาษาไทยแสดงผลถูกต้อง (ภาพหน้าจอ)
- selftest: ไม่มี unit ล้ม, บันทึก RAM ที่ใช้ขณะ idle และเวลาบูตลง `docs/TUNING.md`
- QML ทุกไฟล์ผ่าน `qmllint` (เท่าที่เครื่องมือรองรับ) และ plasmoid โหลดได้โดยไม่มี error ใน journal
- ขนาด ISO (`PROFILE=full`) รายงานไว้ เป้าหมาย ≤ 3.5 GB

### M3 — แบรนด์ตลอดเส้นทางบูต

งาน: ธีม GRUB, ธีม Plymouth (โลโก้ + แถบความคืบหน้า), ธีม SDDM (QML ต้นฉบับ: วอลเปเปอร์เบลอ รูปผู้ใช้กลม
ช่องรหัสผ่าน นาฬิกา), splash ของ Plasma, หน้าจอล็อกใช้วอลเปเปอร์ zacOS

เกณฑ์รับงาน: ภาพหน้าจอจาก QEMU ของ GRUB, Plymouth, SDDM (ปิด autologin ด้วย boot option ทดสอบ), splash

### M4 — ตัวติดตั้ง

งาน: `zacos-installer` — Calamares + การตั้งค่าโมดูล + แบรนด์ zacOS, ไอคอน "Install zacOS" บน Dock ของ live,
ลบแพ็กเกจ live/installer หลังติดตั้ง, fstab ใช้ `noatime`, ติดตั้ง GRUB ได้ทั้ง BIOS และ UEFI

เกณฑ์รับงาน: ติดตั้งลงดิสก์เสมือนใน QEMU จนจบแล้วบูตจากดิสก์เข้า SDDM ได้ (อย่างน้อยโหมด UEFI)
ถ้าทดสอบเต็มรูปแบบใน TCG ไม่ทันเวลา ให้รายงานว่าส่วนไหนทดสอบแล้ว ส่วนไหนยัง

### M5 — CI และเอกสาร

งาน: GitHub Actions workflow สร้าง ISO (`PROFILE=full BROWSER=firefox`) และอัปโหลดเป็น artifact,
`README.md` (ไทย + อังกฤษ: วิธี build, วิธีเขียนลง USB, วิธีทดสอบใน VM, ภาพหน้าจอ), `docs/ARCHITECTURE.md`

เกณฑ์รับงาน: workflow ผ่าน `actionlint` (ถ้าติดตั้งได้), README ทำตามแล้ว build ได้จริง

### M6 — kernel ของ zacOS (ตัวเลือกเสริม ทำหลัง M5)

งาน
- แพ็กเกจ `linux-zacos`: คอมไพล์จากซอร์ส kernel ของ Ubuntu รุ่นเดียวกับฐาน (`apt-get source`) + config fragment
  ของเราใน `packages/linux-zacos/` (เช่น preemption เต็มเป็นค่าเริ่มต้น, ปรับ timer/scheduler สำหรับเดสก์ท็อป,
  ปิดตัวเลือก debug ที่ไม่ใช้, ต่อท้ายชื่อรุ่นด้วย `-zacos`) ทุกตัวเลือกที่เปลี่ยนต้องมีเหตุผลใน `docs/TUNING.md`
- ตรวจ config ของ kernel Ubuntu ก่อน เพื่อไม่เปลี่ยนสิ่งที่เปิดอยู่แล้ว และประเมิน scheduler แบบ `sched_ext`
  ซึ่งใช้กับ kernel เดิมได้โดยไม่ต้องคอมไพล์
- `KERNEL=ubuntu|zacos` ในระบบ build — ค่าเริ่มต้นยังเป็น `ubuntu` (เซ็นแล้ว ใช้ Secure Boot ได้)
  เมื่อเลือก `zacos` ให้ติดตั้งคู่กับ kernel ของ Ubuntu และคง kernel ของ Ubuntu ไว้ในเมนู GRUB เป็นทางถอย
- เอกสารบอกชัดว่า kernel ที่คอมไพล์เองต้องปิด Secure Boot หรือลงทะเบียนกุญแจ (MOK) เอง
  และต้อง build ใหม่ทุกครั้งที่มีแพตช์ความปลอดภัย

เกณฑ์รับงาน: คอมไพล์สำเร็จและได้ไฟล์ .deb, ISO ที่ build ด้วย `KERNEL=zacos` บูตใน QEMU ผ่าน selftest
(`uname -r` ลงท้าย `-zacos`), บันทึกเวลาคอมไพล์ — ตัวเลข latency ต้องวัดบนเครื่องจริง ไม่ใช่ใน QEMU แบบ TCG

## 6. วิธีทำงานและการตรวจ

- ผู้ลงมือทำ (Opus) ทำทีละ milestone ตามลำดับ ไม่ commit และไม่ push เอง — ผู้ตรวจเป็นคน commit/push หลังตรวจผ่าน
- ผู้ลงมือทำต้องอ้างอิง API ของ Plasma/KWin/Calamares จากไฟล์ที่ติดตั้งจริงใน rootfs
  (`/usr/share/plasma/plasmoids/*`, `/usr/share/calamares/*`) หรือซอร์สบน `github.com/KDE` ไม่เดาจากความจำ
- รายงานจบ milestone ต้องมี: สิ่งที่ทำ, ผลเกณฑ์รับงานทีละข้อพร้อม path ของหลักฐาน, สิ่งที่ยังไม่ได้ทำ/ข้อจำกัด,
  จุดที่เบี่ยงจากแผนและเหตุผล
- ผู้ตรวจ: อ่าน diff, รัน `make lint` และการทดสอบซ้ำเอง, เปิดดูภาพหน้าจอ, ตรวจความปลอดภัยของสคริปต์ตามข้อ 4,
  แล้วส่งรายการแก้กลับหรือรับงาน

## 7. ข้อจำกัดของสภาพแวดล้อมที่ใช้พัฒนา

- ไม่มี KVM — QEMU รันแบบ TCG (ช้า) การบูต Plasma เต็มอาจใช้หลายนาที ให้ตั้ง timeout เผื่อ
- เครือข่ายเข้าได้เฉพาะ archive ของ Ubuntu, GitHub และ registry ของภาษาโปรแกรม —
  เข้า Debian, Mozilla, Flathub, KDE ไม่ได้ ดังนั้น build ในนี้ใช้ `BROWSER=falkon`
- ไฟล์ ISO ใหญ่เกินจะเก็บใน git — ผู้ใช้ได้ ISO จากการรัน `make iso` บนเครื่อง Linux ของตัวเอง หรือจาก CI

## 8. งานอนาคต (หลัง 0.1)

- Dock ที่ไอคอนขยายตามเมาส์ (plasmoid เขียนเอง), Quick Look, โหมดคีย์บอร์ดแบบ Mac
- apt repository ของ zacOS สำหรับอัปเดตแพ็กเกจ `zacos-*`
- ธีมแอป (Kvantum) และหน้าจอล็อกที่เขียนเอง
