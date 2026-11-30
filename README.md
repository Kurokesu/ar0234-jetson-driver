# AR0234 kernel driver for NVIDIA Jetson

[![Code style](https://github.com/Kurokesu/ar0234-jetson-driver/actions/workflows/code-style.yml/badge.svg)](https://github.com/Kurokesu/ar0234-jetson-driver/actions/workflows/code-style.yml)
[![Version](https://img.shields.io/github/v/tag/Kurokesu/ar0234-jetson-driver?sort=semver&filter=v*)](https://github.com/Kurokesu/ar0234-jetson-driver/tags)
![JetPack 6.2.1](https://img.shields.io/badge/JetPack_6.2.1-L4T_36.4.4-brightgreen?logo=nvidia&logoColor=white)
![JetPack 6.2.2](https://img.shields.io/badge/JetPack_6.2.2-L4T_36.5.0-brightgreen?logo=nvidia&logoColor=white)

NVIDIA Jetson kernel driver for Onsemi AR0234, a 2.3 MP global shutter 1/2.6" CMOS sensor.

- 1920×1200 up to 120 fps
- 960×600 up to 236 fps (2×2 binning)
- 10-bit RAW output
- 2-lane and 4-lane MIPI CSI-2, single or dual camera

![Kurokesu camera modules connected to a Jetson carrier board over CSI ribbon cables.](./docs/kurokesu-on-jetson.jpg)

*AR0234 camera modules are available at [kurokesu.com](https://www.kurokesu.com/item/234C-CSI)*

## Install

Install required tools:

```bash
sudo apt install -y --no-install-recommends dkms
```

Clone this repository:

```bash
cd ~
git clone https://github.com/Kurokesu/ar0234-jetson-driver.git
cd ar0234-jetson-driver/
```

Run install script:

```bash
sudo ./install.sh
```

Install script:

- Fetches NVIDIA device tree headers required for build
- Builds and installs kernel module via [DKMS](https://github.com/dell/dkms)
- Pins DKMS module over stock NVIDIA `nv_ar0234` in `/etc/depmod.d/`
- Builds and copies device tree overlay (`.dtbo`) to `/boot`
- Installs ISP tuning to `/var/nvidia/nvcam/settings/`
- Installs udev rule keeping camera RTCPU awake

Use Jetson-IO to configure CSI connector:

```bash
sudo /opt/nvidia/jetson-io/jetson-io.py
```

Navigate through the menu:

1. Configure Jetson CSI Connector (named "22pin" on 6.2.2, "24pin" on 6.2.1)
2. Configure for compatible hardware
3. Select port configuration:

    - `Camera AR0234-A` - cam0
    - `Camera AR0234-C` - cam1
    - `Camera AR0234 Dual` - cam0 + cam1

    ![Jetson-IO menu with Camera AR0234 Dual selected.](./docs/jetson-io-tool.png)

4. Save pin changes
5. Save and reboot to reconfigure pins

After reboot, verify sensor is detected:

```bash
sudo dmesg | grep ar0234
```

Expected output (dual):

```
nv_ar0234: module verification failed: signature and/or required key missing - tainting kernel
ar0234 9-0010: tegracam sensor driver:ar0234_v2.0.6
tegra-camrtc-capture-vi tegra-capture-vi: subdev ar0234 9-0010 bound
ar0234 10-0010: tegracam sensor driver:ar0234_v2.0.6
tegra-camrtc-capture-vi tegra-capture-vi: subdev ar0234 10-0010 bound
```

*Signature warning is expected since DKMS modules are unsigned.*

## Image output

Sensor modes, selected with Argus `sensor-mode` or V4L2 `sensor_mode`:

| Mode                            | Port | Data rate / lane | Lanes | Bit depth | Width | Height | Max fps |
| ------------------------------- | ---- | ---------------- | ----- | --------- | ----- | ------ | ------- |
| **1920×1200 (full resolution)** |      |                  |       |           |       |        |         |
| 0                               | cam0 | 900 Mbps         | 2     | 10        | 1920  | 1200   | 60 fps  |
| 0                               | cam1 | 900 Mbps         | 4     | 10        | 1920  | 1200   | 120 fps |
| **960×600 (2×2 binned)**        |      |                  |       |           |       |        |         |
| 1                               | cam0 | 900 Mbps         | 2     | 10        | 960   | 600    | 118 fps |
| 1                               | cam1 | 900 Mbps         | 4     | 10        | 960   | 600    | 236 fps |

*Without `sensor-mode`, `nvarguscamerasrc` picks mode from requested resolution and frame rate.*

### GStreamer

Single:

```bash
gst-launch-1.0 -e nvarguscamerasrc sensor-id=0 ! \
   'video/x-raw(memory:NVMM),width=1920,height=1200,framerate=30/1' ! \
   nv3dsink
```

Dual:

```bash
gst-launch-1.0 -e \
   nvarguscamerasrc sensor-id=0 ! \
      'video/x-raw(memory:NVMM),width=1920,height=1200,framerate=30/1' ! \
      nv3dsink \
   nvarguscamerasrc sensor-id=1 ! \
      'video/x-raw(memory:NVMM),width=1920,height=1200,framerate=30/1' ! \
      nv3dsink
```

On JetPack 7, VIC no longer does the RGB conversion `nvvidconv` needs to feed
`nveglglessink`, which fails with `NvVicCompose Failed`. `nv3dsink` takes the
NVMM buffers straight from Argus, so no conversion is needed.

Stream cam1 at 120 fps (C overlay):

```bash
gst-launch-1.0 -e nvarguscamerasrc sensor-id=0 ! \
   'video/x-raw(memory:NVMM),width=1920,height=1200,framerate=120/1' ! \
   nv3dsink
```

> [!IMPORTANT]
> `nvarguscamerasrc` copies frames through VIC, which caps Argus below 120 fps on default clock. With VIC `performance` governor enabled, Orin NX 16 GB reaches 120 fps from 15 W power mode. Binned mode reaches about 205 fps at 15 W and 233 fps at 25 W.

<details>
<summary>VIC governor</summary>

Enable VIC `performance` governor and keep it across reboots:

```bash
echo performance | sudo tee /sys/class/devfreq/15340000.vic/governor
sudo mkdir -p /etc/systemd/system/nvpower.service.d
sudo tee /etc/systemd/system/nvpower.service.d/vic-performance.conf <<'EOF'
[Service]
ExecStartPost=/bin/sh -c "echo performance > /sys/class/devfreq/15340000.vic/governor"
EOF
```

</details>

### nvgstcapture

```bash
nvgstcapture-1.0 --sensor-id 0
```

### Raw V4L2

Install `v4l-utils`:

```bash
sudo apt install -y v4l-utils
```

> [!IMPORTANT]
> With dual overlay, NVIDIA maps cam1 to `/dev/video0` and cam0 to `/dev/video1`.

Stream raw 10-bit frame to file:

```bash
v4l2-ctl -d /dev/video0 \
   --set-ctrl bypass_mode=0,sensor_mode=0,override_enable=1 \
   --set-ctrl frame_rate=30000000,exposure=10000,gain=200 \
   --set-fmt-video=width=1920,height=1200,pixelformat=BA10 \
   --stream-mmap --stream-skip=10 --stream-count=1 \
   --stream-to ar0234_1200p.raw --verbose
```

*`override_enable=1` applies frame rate, exposure and gain. Set `frame_rate` explicitly. Until it is written once after boot, sensor runs at minimum frame rate. Frame rate is in fps × 1000000, exposure in µs and gain as multiplier × 100 (169 to 1600).*

*`sensor_mode` selects sensor readout and must match format resolution.*

Stream cam1 binned at 236 fps. Frame rate limit follows active mode, so select binned mode first:

```bash
v4l2-ctl -d /dev/video0 --set-ctrl sensor_mode=1 \
   --set-fmt-video=width=960,height=600,pixelformat=BA10
v4l2-ctl -d /dev/video0 \
   --set-ctrl bypass_mode=0,sensor_mode=1,override_enable=1 \
   --set-ctrl frame_rate=236000000,exposure=2000,gain=200 \
   --set-fmt-video=width=960,height=600,pixelformat=BA10 \
   --stream-mmap --stream-skip=10 --stream-count=1 \
   --stream-to ar0234_600p_236fps.raw --verbose
```

*`bypass_mode=0` resets what Argus leaves behind. Without it raw capture after an Argus session gets no frames.*

## Trigger modes

AR0234 supports two external trigger modes. Both use `TRIG` pin on camera module as external signal input. `TRIG` is a **1.8 V logic level** input wired directly to sensor. Trigger pulse only initiates capture, exposure time remains controlled by sensor's integration time register.

`TRIG` and `FLASH` signals are available on AUX connector:

![AR0234 module front and back, with AUX connector pins labelled.](./docs/ar0234-aux.png)

*Full module pinout and AUX connector part number are documented in [234x-CSI wiki page](https://wiki.kurokesu.com/books/mipi-csi2-camera-modules/page/234x-csi).*

| trigger_mode | Description |
| ------------ | ----------- |
| 0 | Off (free-running, default) |
| 1 | External trigger (pulsed/automatic) |
| 2 | Sync-sink |

### external-trigger

Sensor stays in standby and waits for activity on `TRIG` pin. Exposure and readout happen sequentially: readout does not begin until exposure is complete. Two sub-modes are available:

- **Pulsed**: each high pulse on `TRIG` pin captures a single frame (minimum pulse width 125 ns, 3 EXTCLK cycles at 24 MHz). Frame rate is determined by pulse frequency.
- **Automatic**: if `TRIG` signal stays high, sensor outputs frames continuously at configured frame rate.

```bash
echo 1 | sudo tee /sys/module/nv_ar0234/parameters/trigger_mode
```

After enabling trigger mode, start sensor stream via `v4l2`. Frames will arrive when there is signal on `TRIG`.

```bash
v4l2-ctl -d /dev/video0 --set-ctrl override_capture_timeout_ms=-1 --stream-mmap --stream-count=1000 --stream-to=/dev/null
```

*Without `override_capture_timeout_ms=-1` capture fails if first trigger arrives later than default 2.5 s VI timeout. On Argus path use `enableCamInfiniteTimeout=1` instead.*

### sync-sink

Sensor streams continuously but locks frame timing to external `TRIG` signal. Unlike `external-trigger`, exposure and readout overlap (pipelined), so higher framerates are possible. Trigger period must not be shorter than configured frame length.

```bash
echo 2 | sudo tee /sys/module/nv_ar0234/parameters/trigger_mode
```

### Disable trigger

```bash
echo 0 | sudo tee /sys/module/nv_ar0234/parameters/trigger_mode
```

## Flash output

AR0234 has a `FLASH` output pin (1.8 V logic level) that goes HIGH during sensor exposure, useful for synchronizing external illumination such as strobes or LEDs.

| Parameter | Type | Description |
| --------- | ---- | ----------- |
| flash | bool | Enable flash output on FLASH pin |
| flash_delay | int | Signed delay (-127..127), negative = lead, positive = lag |

Enable flash output:

```bash
echo Y | sudo tee /sys/module/nv_ar0234/parameters/flash
```

Flash signal start can be shifted relative to exposure using `flash_delay`:

- **Negative values** (lead): flash starts *before* exposure, extending total flash time
- **Positive values** (lag): flash starts *after* exposure begins, shortening total flash time

`flash_delay` accepts values from -127 to 127, where each unit is approximately **6.8 µs** on 2 lanes and **3.4 µs** on 4 lanes.

```bash
# Flash starts ~68 µs before exposure (2-lane)
echo -10 | sudo tee /sys/module/nv_ar0234/parameters/flash_delay

# Flash starts ~68 µs after exposure begins (2-lane)
echo 10 | sudo tee /sys/module/nv_ar0234/parameters/flash_delay
```

Disable flash output:

```bash
echo N | sudo tee /sys/module/nv_ar0234/parameters/flash
```

## Test mode

AR0234 has a built-in test pattern generator for verifying data validity.

Enable test pattern:

```bash
# 100% color-bar test pattern (test_mode = 2)
echo 2 | sudo tee /sys/module/nv_ar0234/parameters/test_mode
```

Disable test pattern:

```bash
echo 0 | sudo tee /sys/module/nv_ar0234/parameters/test_mode
```

| Test pattern code | Description |
| ----------------- | ----------- |
| 0 | Off (normal operation) |
| 1 | Solid color |
| 2 | 100% color bar |
| 3 | Fade-to-grey color bar |
| 256 | Walking 1s (10-bit) |

## ISP tuning

Tuning file carries ISP parameters for this sensor: black level, white balance and color correction. Lens shading is left disabled. Global `camera_overrides.isp` applies to every camera and would shadow it, so `install.sh` retires it to `camera_overrides.isp.bak`.

`install.sh` copies a file per badge, `kurokesu_front_234CSI.isp` and `kurokesu_rear_234CSI.isp`, so each camera on a dual board resolves its own.

To restore default ISP parameters, remove tuning files and restart Argus:

```bash
sudo rm /var/nvidia/nvcam/settings/kurokesu_front_234CSI.isp
sudo rm /var/nvidia/nvcam/settings/kurokesu_rear_234CSI.isp
sudo systemctl restart nvargus-daemon
```

## RTCPU keep-awake

On JetPack 6 camera RTCPU suspends after 5 s idle and redoes NVCSI calibration on resume. When that fails, next Argus (`nvarguscamerasrc`) launch gets no frames until reboot:

```
SCF: Error InvalidState: Timeout!! Skipping requests on sensor GUID 0 ... (FusaCaptureViCsiHw.cpp, function waitCsiFrameStart())
```

`install.sh` installs `udev/99-camera-rtcpu.rules` to keep RTCPU awake, as NVIDIA [suggests](https://forums.developer.nvidia.com/t/issue-about-nvcsi/299349). Manual alternative, lasts until reboot:

```bash
echo on | sudo tee /sys/devices/platform/bc00000.rtcpu/power/control
```

## Uninstall

Pick another camera module in Jetson-IO or boot without overlays:

```bash
sudo sed -i 's/^DEFAULT .*/DEFAULT primary/' /boot/extlinux/extlinux.conf
```

Run uninstall script, then reboot:

```bash
cd ~/ar0234-jetson-driver
git pull
sudo ./uninstall.sh
```

*`uninstall.sh` ships with 0.5.0 and later.*

## Development builds

For manual builds without DKMS:

```bash
make              # build everything (dtbo + kernel module)
sudo make install # copy dtbo to /boot, rmmod + insmod
```

> [!NOTE]
> Module is loaded immediately via `insmod` but won't persist across reboots. Use `sudo ./install.sh` for permanent installation via DKMS.

Individual targets:

```bash
make dtbo      # build only the device tree overlay
make module    # build only the kernel module
make clean     # remove build artifacts
```

Build artifacts are placed in `./build`.
