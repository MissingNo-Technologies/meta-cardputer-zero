# Testing the layer on hardware

`tests/vm-test.sh` boots the layer's image on an emulated board, which models only part of the
hardware. This procedure tests a real Cardputer Zero (Full) or Zero-Lite with a bench image. The bench image is
the minimal image plus:

- `hwtest`, the on-board test tool (`recipes-bsp/cardputer-zero-hwtest`);
- root login on the LCD console without a password;
- what a distribution adds for the radios: `packagegroup-base` (Wi-Fi and Bluetooth firmware, the
  machine's recommended modules), `iw` and `bluez5`.

The kernel, the drivers and the boot files are those of the normal image.

`hwtest` writes its report to the SD card's boot partition. You read it on a PC, so the test needs
no network or serial cable. Serial numbers and MAC addresses are redacted, and the Wi-Fi and
Bluetooth scans record only how many networks or devices they found.

## What you need

- The board, charged or on USB power.
- A microSD card (any size from 1 GB; the image uses about 400 MB). Keep the card the board came
  with untouched: it is the vendor baseline to compare against.
- A PC with a card reader.
- Optional, for the guided checks: an Ethernet cable to a router, a USB thumb drive (only read)
  and a USB-C device or adapter, headphones, an IR remote (any TV remote), a phone camera (to see
  the IR LED), a Wi-Fi access point and a discoverable Bluetooth device nearby, and a Cap for the
  expansion port (Cap CC1101 or Cap LoRa-1262, fitted with the board powered off).
- The current UTC time (`date -u` on the PC), to check the RTC.

## 1. Build the bench image

```bash
scripts/kas build kas/cardputer-zero.yml:tests/kas/hw.yml
```

Output: `build/build/tmp/deploy/images/cardputer-zero/cardputer-zero-minimal-image-cardputer-zero.rootfs.wic.bz2`
and `.wic.bmap`. The same image runs on both editions: at boot, `cardputer-zero-edition` detects
the Full (its IMU) and enables its camera and IMU; `hwtest` uses that result
(`/run/cardputer-zero/edition`) to decide which checks apply.

## 2. Flash the card

Insert the card in the PC and find its device. The device is the one that appears when you insert
the card, with the card's size. Writing to the wrong device destroys that disk.

```bash
lsblk -o NAME,SIZE,MODEL,TRAN,MOUNTPOINTS
sudo umount /dev/sdX?* 2>/dev/null                # the card's partitions, if mounted
sudo bmaptool copy build/build/tmp/deploy/images/cardputer-zero/cardputer-zero-minimal-image-cardputer-zero.rootfs.wic.bz2 /dev/sdX
sync
```

Without bmaptool: `bzcat <image>.wic.bz2 | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress`.

## 3. Boot and log in

1. Insert the card in the board, then power it on.
2. Note the time from power-on until kernel text appears on the LCD, and until the
   `cardputer-zero login:` prompt appears.
3. Type `root`, then Enter. There is no password.

The console keymap for the keyboard's Sym layer is loaded at boot, so symbols (`-`, `/`, `.`)
work at the prompt. `hwtest` is typed with letters only anyway, in case it is not: K02 reports it.

## 4. Run the test

```
hwtest
```

1. The automatic checks run first, in about a minute.
2. Then the guided checks ask you to look, listen, type or move the board. Answer `y` if it works,
   `n` if it does not (then type a short note), or `s` to skip.

The whole run takes 5 to 10 minutes. The LCD shows about 40 × 10 characters, so read each prompt
before answering.

The guided checks include:

- **Typing a test line exactly as shown.** A typo counts as a keyboard failure, so type carefully.
- **Unplugging and replugging USB power,** to check that the battery charge state follows.
- **Full edition only: laying the board flat, then standing it on its long edge,** to check the
  IMU.
- **Full edition only: a 10-second camera preview on the LCD.** Aim the camera at something
  bright. The picture is saved as `logs/camera.ppm`, which `tests/hw-collect.sh` keeps out of the
  repository (it shows what the camera saw).
- **Plugging in an Ethernet cable, a thumb drive (USB-A) and a USB-C device (left port).**
- **Saying which Cap is attached, if any.** One Cap at a time; fit or remove it only with the
  board powered off. The test powers the Cap (`ext_5v_out`), reads each chip's identification
  register, and restores the power switch.
- **Checking the clock.** When asked whether the time is right, compare with UTC. If it is wrong,
  enter the correct UTC time, for example `2026-11-22 14:05`. The test then sets the RTC.

At the end it prints the report's path, for example `Report: /boot/hwtest/run01-full`. The run
number and the edition vary.

### Rerunning some checks

A rerun does not have to repeat everything. Each rerun writes a new report with only the
selected checks:

```
hwtest failed           # the checks that failed in the latest report on this card
hwtest w c03 h13        # checks whose IDs start with W, C03 or H13 (any case)
hwtest failed h18       # both
```

After flashing a new image the card has no report yet, so name the checks instead of `failed`.
The IDs are in the [Checks](#checks) table.

`hwtest` exits with 0 if no check failed, 1 if at least one did, and 2 if it could not write the
report. The boot-time service (`cardputer.hwtest=auto`) treats 1 as success, so failed checks
show in the report, not as a failed systemd unit.

## 5. Power off, then check the RTC

1. Type `poweroff`. Note whether the LCD goes off and the board powers down.
2. If the test set the RTC in step 4, unplug USB power, wait at least 5 minutes, and boot again.
3. Log in and run `hwtest` again. The clock check now shows whether the RTC kept the time while
   the board was off. Each run gets its own report.

## 6. Collect the results

Put the card in the PC. If the desktop mounts the `boot` partition:

```bash
tests/hw-collect.sh /media/$USER/boot                       # where the desktop mounted it
# or, unmounted:  sudo tests/hw-collect.sh /dev/sdX1
```

Each new run is copied to:

- `docs/hardware/results/<date>-<time>-<edition>-<board>/`: `report.md`, the text logs (already
  redacted), and a `notes.md` to fill in with what `hwtest` cannot see (boot times, power-off,
  anything odd). This copy is meant for sharing, for example in an issue; git ignores it.
- `build/hw-results/<date>-<time>-<edition>-<board>/`: everything, including a dump of the device tree, for
  debugging. This copy is not committed.

`<board>` is a short hash of the SoC serial number. It tells reports from different boards apart
without printing the serial. It is a pseudonym, not a secret: the serial is small enough to
recover from the hash by brute force.

## 7. Report

Fill in `notes.md`, then report the result (for example, in the review conversation or in an
issue):

- the `report.md` table, or just its path in the repository;
- every `FAIL`, with what you saw.

The logs in the results directory (`dmesg.txt`, `journal.txt`, `asound.txt`, `i2c-devices.txt`,
...) are what a failure is debugged from.

The matrix below records the latest result per edition.

## If the board does not get to a usable login

**The LCD stays dark, or you cannot type.** Run the automatic checks without logging in:

1. On the PC, open `cmdline.txt` on the boot partition. Append ` cardputer.hwtest=auto` at the end
   of its single line.
2. Boot the board and wait 3 minutes.
3. Power it off and collect the results (step 6). The report and the logs tell where it stopped.

**There is no report even after that.** Linux did not reach user space, and only a serial console
shows why.

1. Connect a 3.3 V USB-UART adapter to the expansion-port UART (TX, RX, GND), with nothing else
   attached to the port.
2. Build with a serial console, using a local kas overlay (`kas/local/` is ignored by git):

   ```yaml
   header:
     version: 14
   local_conf_header:
     serial: |
       CMDLINE_SERIAL = "console=serial0,115200"
       SERIAL_CONSOLES = "115200;ttyS0"
   ```

3. Capture the boot, for example with `picocom -b 115200 /dev/ttyUSB0 | tee build/hw-results/serial.log`.

**Comparing with the vendor image.** On the card the board came with, the vendor image shows
whether a problem is the hardware or this layer.

## USB ports

The CM0 has one USB port. It feeds an on-board 4-port hub (Genesys GL850G, `05e3:0610`), seen
by Linux as `1-1`:

| Hub port | Device path | Connects |
|---|---|---|
| 1 | `1-1.1` | Ethernet chip (CoreChips SR9900, `0fe6:9900`, `cdc_ether`): the RJ45 port |
| 2 | `1-1.2` | USB-A port |
| 3 | `1-1.3` | USB-C port on the left side (data, 480M) |
| 4 | `1-1.4` | nothing seen yet |

All high speed (480M), shared through the CM0's single port. H18 and H20 check the port a
device appears on.

## Checks

| ID | Check | Kind |
|---|---|---|
| S01–S06 | systemd state, boot time, undervoltage, kernel errors, deferred probes, temperature and memory | auto |
| D01, D02 | vendor drivers loaded; LCD modalias alias (DP-003) | auto |
| I01 | I2C devices bound on i2c-1: codec 0x10, RTC 0x32, keyboard 0x34, I/O expander 0x4f, fuel gauge 0x55, IMU 0x68 (Full) | auto |
| L01–L03 | LCD framebuffer 320×170, console on the LCD, backlight device | auto |
| K01, K02 | keyboard input device; console keymap loaded at boot (Sym+R gives `-`) | auto |
| B01 | fuel gauge readings | auto |
| R01–R03 | RTC is rtc0, sets the clock at boot, holds a plausible date | auto |
| A01, A02 | sound card, playback and capture devices | auto |
| G01–G03 | I/O expander gpiochip, power-output switches (read, not toggled), power-fail handler | auto |
| U01, U03 | USB host: the on-board hub (GL850G, behind the CM0's only USB port); its Ethernet chip (SR9900) is `eth0` | auto |
| U02 | expansion UART without a getty | auto |
| IR1, IR2 | IR receiver and transmitter devices | auto |
| W01, W02 | Wi-Fi interface and firmware; scan finds networks | auto |
| BT1, BT2 | Bluetooth powers on; scan finds devices | auto |
| C01, C02 | Full: IMX219 probed, CSI receiver (unicam) bound. Lite: no camera bound | auto |
| C03 | Full: 10 frames of the sensor's colour-bar test pattern arrive through CSI-2 (`camtest`) | auto |
| M01, M02 | Full: BMI270 and BMM150 readings | auto |
| H01, H02 | LCD picture; backlight dim, off and full | guided |
| H03–H06 | keyboard: letters and digits, Shift, Sym layer, every key | guided |
| H07–H09 | speaker; headphones (jack detection); microphone recorded and played back | guided |
| H10 | battery state follows USB power | guided |
| H11 | Full: IMU follows orientation | guided |
| H12, H13 | IR receiver gets a remote; the IR LED's NEC frames reach the board's own receiver (a phone camera if they do not) | guided |
| H15, H16 | Full: live camera picture on the LCD (10 s, simple auto exposure and white balance); its orientation | guided |
| H17 | Ethernet: link on the RJ45 port and a DHCP lease (the address is not configured) | guided |
| H18, H19 | USB-A: a thumb drive enumerates and 32 MB are read (read only); removal detected | guided |
| H20 | USB-C on the left: a device enumerates on its hub port | guided |
| X01, X02 | Cap CC1101: the CC1101 (SPI chip select 1) and the ST25R3916 NFC reader (chip select 2, overlay applied for the check) answer | guided |
| X03, X04, X05 | Cap LoRa-1262: the SX1262 answers (chip select 1), its I/O expander answers on i2c-1 at 0x43, the GNSS sends NMEA on `ttyS0` | guided |
| H14 | RTC keeps the time (across a power-off: second run) | guided |
| E01 | the edition detected at boot matches the board | guided |

Not covered: camera image quality (the preview has no ISP: no denoising, lens shading or
colour correction; that needs libcamera), USB gadget functions (the hub is wired to the only USB
port), the expansion port and Grove signals, the power-fail behaviour
on a supply cut, and suspend.

## Matrix

Latest full run per edition (`—`: not run yet).

| Edition | Board | Date | Layer revision | Pass | Fail | Skip | Report |
|---|---|---|---|---|---|---|---|
| Full | 749d7ff5 | 2026-11-25 | wrynose; hwtest 9 | 55 | 0 | 0 | Every check passed, detected `full`: camera test pattern and live picture, IMU, magnetometer and orientation, with headphones, remote, Ethernet, USB-A drive and USB-C device. The kernel logs 7 `OF: overlay: WARNING: memory leak will occur if overlay removed` lines when the camera and IMU overlays are applied, and the ASoC driver-name warning. |
| Lite | 546739a1 | 2026-11-25 | wrynose; hwtest 9 | 48 | 0 | 2 | Every check passed, detected `lite`; H11 (IMU) and H15 (camera) skipped as on any Lite, C01 confirmed no camera bound. The kernel log has nothing about the camera, the IMU or overlays; its only error is the ASoC driver-name warning. |

Caps on the expansion port (`hwtest x`, one Cap at a time):

| Cap | Board | Date | hwtest | Result |
|---|---|---|---|---|
| Cap CC1101 | 749d7ff5 (Full) | 2026-11-25 | 10 | X01 PASS: CC1101 PARTNUM 0x00, VERSION 0x14. X02 PASS: ST25R3916 identity 0x2A (type 5, revision 2), through `/dev/spidev0.2` with the overlay applied for the check. |
| Cap LoRa-1262 | 749d7ff5 (Full) | 2026-11-25 | 10 | X03 PASS: SX1262 version string "SX1261 V2D 2D02", BUSY low after reset. X04 PASS: I/O expander at i2c-1 0x43. X05 PASS: 90 NMEA sentences in 6 s (no fix indoors; the receiver reported `ANTENNA OPEN`). |
