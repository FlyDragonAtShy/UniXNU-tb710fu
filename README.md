# TB710FU · Native macOS 27.3 on Lenovo Xiaoxin Pad Pro GT

Clean-room [UniXNU](https://github.com/UniXNU/UniXNU) device port bringing native **macOS 27.3 (`26C5035r`, arm64e)** to the **Lenovo Xiaoxin Pad Pro GT (`TB710FU`, Qualcomm Snapdragon 8 Gen 3 / `SM8650Q-AB` 6-core)** — booting directly from internal UFS APFS into a **60/120/144 Hz zero-copy 4-pipe DPU + Adreno 750 NativeMetal** desktop with **5 Gbps USB 3.0 OTG Host**, **Iris33 hardware H.264/HEVC decode & encode**, **four-speaker AudioReach playback & dual-mic Siri capture**, **STK6B9X auto-brightness & gravity auto-rotate**, **auto-enabled front & rear camera (Virtual UVC 1.1)**, **native macOS Wi-Fi 7 & Bluetooth**, **Novatek NT36532 touchscreen**, and **ADSP GLINK battery telemetry**.

> **Authoritative compact status**: see [`STATUS.md`](STATUS.md).
> **Branch policy**: `main` is the release branch; active hardware bring-up and latest verified features live on `dev`.
> **Sponsor this port**: [赞赏码 / reward QR](assets/sponsor/reward-qrcode.png) · [钱花在哪](docs/SPONSOR.md)

## Hardware Target

| Component | Lenovo TB710FU Specification |
| --- | --- |
| **SoC** | Qualcomm Snapdragon 8 Gen 3 (`SM8650Q-AB`, 6-core: 1× Cortex-X4 + 3× Cortex-A720 + 2× Cortex-A520) |
| **GPU** | Qualcomm Adreno 750v2 (`A750`, GMU + HFI + SMMU, coordinated thermal DCVS up to 903 MHz, zero Vulkan / zero Turnip) |
| **Display** | 11.1" 3200 × 2000 60/120/144 Hz LCD (`lenovo,nt36532-wqhd`), 4-pipe zero-copy DPU direct scanout (`VIG0..3`), dual Silergy SY7758 I2C backlight (`i2c6`/`i2c2` @ `0x2e`) |
| **Video Codec** | Qualcomm SM8650 Iris33 VPU (`vpu33_4v.mbn`) + Apps SMMU + `VtParavirt` hardware H.264 / HEVC decode & encode (`VTDecompressionSession` / `VTCompressionSession`) |
| **USB / OTG** | SM8650 DWC3 + QMP USB 3.0 5 Gbps PHY + `AppleUSBXHCI` vtable bridge + UCSI automatic Host/Device role switching (`Tb710fuOtg`) |
| **Sensors (ALS & Accel)** | STK6B9X ambient light & gravity/accelerometer via ADSP SSC (`Tb710fuSensors`, FastRPC `sensors.pack` + QRTR `sns_client_api` + native HID + `TB710FUControls`) |
| **Touch & Keys** | Novatek NT36532 over QUP1 SE4 SPI (`spi@a90000`, refresh-aligned HID coalescing) + PMK8550/PM8550 SPMI keys + `COM5` virtual HID keyboard (`type <text>`) |
| **Storage** | Internal UFS (`ufshc@1d84000`, APFS System + persistent writable Data volume) |
| **Battery & SMC** | PMK8550 + PM8550 via ADSP PAS/GLINK (`IOPMPowerSource` + PMIC-GLINK `AppleSMC`) |
| **Speakers** | Four AW88461 smart amplifiers (`0x34`–`0x37`) driven by Qualcomm ADSP AudioReach over Secondary TDM |
| **Wi-Fi 7** | Qualcomm WCN7850 (`17cb:1107`, PCIe0 + Stage-1 SMMU + MHI/QRTR/QMI/ath12k + native `IO80211Controller` / `Apple80211` + `unixnu-wpa_supplicant`) |
| **Bluetooth** | Qualcomm WCN7850 Hamilton (QUP2 SE6 3 Mbaud GENI UART + QCA IBS + Apple/Broadcom VSC shim + `/dev/cu.BLTH` + native `bluetoothd` / `BlueTool`) |
| **OS Profile** | `macos-27.3-26C5035r` (`UniXNU/UniXNU@0c1bac3d51a3009dca1708b15a5198f4b43d057a`) |

## Hardware Adaptation Status

Every **Hardware Verified** status below reflects actual on-device flash-and-boot testing on TB710FU:

| Subsystem | Stage | Verified Details |
| --- | --- | --- |
| **UEFI & XNU Boot** | **Hardware Verified** | Clean-room UEFI ([`unixnu-tb710uefi`](https://github.com/limingerf/unixnu-tb710uefi)) with native Chinese boot menu (UFS LUN4 A/B slot switch + Qualcomm slot reset, PM8550B ADC5 Gen3 battery telemetry, EDL 9008, USB CDC-ACM) + strict prelinked `kernel.macho` (`26C5035r`, 6 GiB compressor limit, `net.necp.allow_local_network=1`), `COM5` USB CDC-ACM live console & diagnostic shell (`help`, `ls`, `cat`, `stat`, `ioreg`, `ps`, `disp`, `frame`, `gpu`, `bl`, `input`, `type`, `wifi`, `edl`, `reboot`) |
| **Internal UFS & APFS** | **Hardware Verified** | Boots from internal UFS APFS System volume with persistent writable Data volume (including optional separate Data partition, `autoLoginUser`), Mac App Store / FairPlay (`acm_fastsim=1`, `vmm-hide`), and PlayCover ad-hoc iOS apps (`no-lc=1`) |
| **CPU EPSS & L3 DVFS** | **Hardware Verified** | `Tb710fuCpuFreq` (`tb710fu-cpufreq=4`) coordinates with GPU thermal telemetry and interactive clock ramp (`d0=2265`, `d1=2956`, `d2=3302`, `d3=2956`, `L3=2035 MHz`) |
| **60/120/144 Hz Display & DPU** | **Hardware Verified** | Native 3200 × 2000 60/120/144 Hz (`vsync=120`, `fb-gamma=2`, `tb710fu-dpu-scanout=1`, `dpu-scanout=2`), 100% zero-copy 4-pipe DPU direct scanout (`VIG0..3`, `copy=0`, `misses=0`), flash-free same-frame HFP-DFPS + HS DCS refresh switching (including 144 Hz boot), notch-free ADT |
| **Adreno 750 GPU (`NativeMetal`)** | **Hardware Verified** | Zero-Vulkan `NativeMetal` (`stage=9/9`, `faults=0/0/0`, DCVS up to `903 MHz`), hardware OpenGL 4.1 Core via `AppleMetalOpenGLRenderer` (`IOGLBundleName`) & Vulkan-on-Metal (`MoltenVK`), AIR vertex float reflection, `fs_kill`/`fs_prefetch` cutout fix, CoreImage MSL & reflected argument binding, Weather depth mip views / vertex address table / FP16 near-subnormal → FP32 promotion (raindrop fix), 16×4-aligned linear `IOSurface` GMEM+HW-VSC routing (4.1–4.7× faster multi-draw Weather/WindowServer passes), private-RT UBWC pool zero skip, and dynamic `CADisplayLink` high-refresh unlock (PlayCover Minecraft PE up to 120 FPS & Java Minecraft 26.4 NeoForge) |
| **Video Codec (`Iris33` + `VtParavirt`)** | **Hardware Verified** | SM8650 Iris33 (`vpu33_4v.mbn`, `phase=2 stage=6 err=0 fault=0 vtpv_rc=1`), end-to-end `VTDecompressionSession` & `VTCompressionSession` hardware H.264 / HEVC decode & encode (QuickTime encoder properties, bounded queues, HEVC prefix SEI, bit-exact `vt-direct=0` copy default, cache-flushed VPU/IOSurface buffers) |
| **USB 3.0 5 Gbps OTG Host (`Tb710fuOtg`)** | **Hardware Verified** | SM8650 QMP USB 3.0 PHY + DWC3 + `AppleUSBXHCI` vtable bridge (`kern.tb710fu_otg_usb3=8` default, `tb710fu-otg-usb3=0` USB 2.0 fallback); both Type-C orientations enumerate at 5 Gbps in **254 ms**, auto-mount external storage at **89.3–90.1 MB/s** (0 link errors), and cleanly return to `COM5` CDC |
| **Auto-Brightness & Auto-Rotate (`Tb710fuSensors`)** | **Hardware Verified** | FastRPC registry + QRTR SSC (`5:21`) live STK6B9X ALS & gravity/accelerometer (`sensors.pack` at `/private/var/firmware/qcom/sm8650/xiaoxin/gt/sensors.pack`), native CoreBrightness ALS toggle, HID accel, and `TB710FUControls` auto-brightness / auto-rotate companion app |
| **Wi-Fi 7 (WCN7850)** | **Hardware Verified** | `wifi=5` — native `IO80211Controller` (`Apple80211`) + `unixnu-wpa_supplicant` with fast scan-retry; connects via macOS Control Center / System Settings (>1 GB traffic, zero drops) |
| **Bluetooth (WCN7850)** | **Hardware Verified** | `bt=4` — 3 Mbaud <1 s firmware load, QCA IBS, Apple/Broadcom VSC shim, `/dev/cu.BLTH` + native `BlueTool` / `bluetoothd` online via macOS Control Center / System Settings |
| **Touchscreen & Virtual Keyboard** | **Hardware Verified** | NT36532 SPI (`tb710fu-touch=3`) with refresh-aligned HID coalescing (`touch_hid` −86%), SPMI Power/Vol keys (`tb710fu-keys=1`), and `TB710FU Keyboard` virtual HID (`type <text>` over `COM5`) |
| **Backlight PM & Platform Standby** | **Hardware Verified** | Dual SY7758 (`i2c6`/`i2c2` @ `0x2e`, `tb710fu-backlight=2`) with native macOS brightness slider, Display PM hooks, and end-to-end platform standby (`platform-sleep=1` default) with single-press Power / Hall-cover instant DarkWake → FullWake promotion (20 ms PON standby polling) |
| **Battery & SMC** | **Hardware Verified** | `Tb710fuAdsp` + `Tb710fuBattery` (`IOPMPowerSource`) + PMIC-GLINK `AppleSMC`, live battery percentage & voltage in menu bar |
| **Internal Speakers** | **Hardware Verified** | `TB710FU Speakers` native 48 kHz CoreAudio stereo output across all four AW88461 amplifiers (`0x34`–`0x37`) |
| **Internal Microphone (`Tb710fuAudio`)** | **Hardware Verified (`dev`)** | `Tb710fuAudio.driver` (`'imic'` CoreAudio capture HAL, 48 kHz 2-ch default input) verified with Siri & macOS audio input |
| **Camera (`Tb710fuCamera`)** | **Hardware Verified** | Front GC13A2 & Rear OV13B10 + Virtual UVC 1.1 auto-enabled at boot (`+3s` DMA pre-reserve, `+18s` bring-up after Iris33 settles, zero contention with hardware video codec; pass `tb710fu-cam=0` to disable) |

## Verified Boot-Args & Runtime Assets

- **Boot Arguments**: Pinned in `[payload].kernel_args` in [`board.toml`](board.toml) (kept under the 1024-byte limit). Enable ALS with `tb710fu-als=1` and install `sensors.pack` at `/private/var/firmware/qcom/sm8650/xiaoxin/gt/sensors.pack`; camera (`Tb710fuCamera` + Virtual UVC 1.1) is enabled by default after Iris33 settles (pass `tb710fu-cam=0` to disable).
- **Verified Addon & TrustCache**: Tracked in [`assets/verified/`](assets/verified/README.md) with `SHA256SUMS.txt`.

## Architecture & Repository Layout

| Path | Responsibility |
| --- | --- |
| `board.toml`, `configs/`, `hardware.toml`, `soc/` | Pinned TB710FU board profile, SM8650Q-AB 6-core facts, canonical boot-args, and XNU defconfig |
| `assets/verified/`, `assets/sponsor/` | Hardware-verified `NGPUADD2` runtime addon, TrustCache, and sponsor QR code |
| `docs/` | Consolidated subsystem reference docs (`HARDWARE.md`, `BOOT_ARGS.md`, `MEMORY_MAP_8GB.md`, `GPU_REFERENCE_A750.md`, `VIDEO_IRIS.md`, `WIFI_WCN7850.md`, `BLUETOOTH_WCN7850.md`, `AUDIO_AW88461_ADSP.md`, `INPUT_TOUCH_KEYS.md`, `PLATFORM_BACKLIGHT_RTC.md`, `POWER_BATTERY.md`, `USB_CDC_PORT.md`, `UEFI_PORT.md`, `FLASH_UFS.md`, `SOURCE_STORAGE_ABI.md`, `PROGT_PERIPHERALS.md`, `SPONSOR.md`) |
| `package/Tb710fuOtg/` | SM8650 DWC3 + QMP USB 3.0 5 Gbps PHY + `AppleUSBXHCI` vtable bridge + UCSI automatic role manager (`libTb710fuOtg.a`) |
| `package/Tb710fuSensors/`, `package/Tb710fuCamera/` | ADSP SSC FastRPC/QRTR STK6B9X ALS auto-brightness (`tb710fu-als=1`) and camera Virtual UVC 1.1 (`tb710fu-cam=1` default; pass `tb710fu-cam=0` to disable) |
| `package/Tb710fuIris/` | SM8650 Iris33 VPU + Apps SMMU + VFS firmware loader + `VtParavirt` hardware H.264/HEVC decode (`libTb710fuIris.a`) |
| `package/Tb710fuA750/` | Adreno 750v2 GMU/HFI/SMMU/DCVS kernel driver (`libTb710fuA750.a`) |
| `package/GopDisplayStart.cpp`, `package/GopDisplaySupport.cpp` | macOS 27 `IOMobileFramebufferLegacy` runtime vtable adoption, 60/120/144 Hz zero-copy 4-pipe DPU direct scanout, PM hooks, and `frame` capture |
| `package/Tb710fuWifi/`, `package/Tb710fuBluetooth/` | WCN7850 PCIe0/SMMU/ath12k native `IO80211Controller` Wi-Fi 7 (`libTb710fuWifi.a`) and QUP2 SE6 3 Mbaud UART Bluetooth (`libTb710fuBt.a`) |
| `package/Tb710fuInput/` | NT36532 GENI SPI touchscreen, SPMI hardware buttons, virtual HID keyboard (`type`), and dual SY7758 GENI I2C backlight PM |
| `package/Tb710fuAdsp/`, `package/Tb710fuPower/` | ADSP PAS/GLINK/QRTR transport, PMIC-GLINK `AppleSMC`, and `IOPMPowerSource` battery driver |
| `package/Tb710fuAudio/`, `hal/` | AudioReach playback/capture graph, four-amp AW88461 control, WCD9395/`swr2` mic bring-up, and CoreAudio HAL |
| `package/Tb710fuCpuFreq.cpp`, `package/Tb710fuEthernet.cpp` | SM8650 EPSS/L3 thermal-coordinated frequency scaling and synthetic `en0` for `clocksyncd` |
| `package/Tb710fuUsbCdc/`, `package/Tb710fuSourceStorage/` | DWC3 USB CDC-ACM `COM5` console/shell and internal UFS + APFS root binding |
| `scripts/`, `patches/`, `.github/workflows/` | Reproducible per-archive XNU build scripts, ABI/host unit tests, scoped XNU/Metal patches, and GitHub Actions macOS 26 cloud workflows |

## Cloud Build Workflows (GitHub Actions)

All macOS arm64e builds run on GitHub `macos-26` runners (Xcode 26.6, Python 3.13) without committing any Apple binaries, IPSW members, credentials, or signing keys:

1. **`macos-kernel.yml`** — Defaults to `stage: prelink`: builds the native arm64e XNU kernel, strictly prelinks it, and packages the fileset with `unixnu-wpa_supplicant` and the CoreAudio HAL. Use `native` for a compile/link-only check.
2. **`macos-prelink.yml`** — Retries strict prelinking from an existing `stage: native` artifact.
3. **`macos-gpu-addon.yml`** — Builds the zero-Vulkan L3 `NativeMetal` bundle (`AGXMetalA750.bundle` / `gpuaddon.bin`) and trustcache.
4. **`macos-userdata.yml`** — Builds a clean APFS `data.dbr` seed image with optional local user auto-login provisioning.
5. **`uefi-firmware.yml`** — Builds the 3 MiB TB710FU UEFI FD image (`firmware/overlay`).

### Local Host Checks (Linux / WSL / macOS)

```sh
python3 scripts/check-tb710fu-audio-host.py
python3 scripts/check-tb710fu-input-host.py
python3 scripts/check-gop-display-abi.py
python3 scripts/check-gop-display-layout.py
```

## Key Technical Notes

- **4 KiB XNU vs. 16 KiB APFS `decmpfs`**: Never inject single-page `text-fixup` patches into compressed dyld shared cache pages on 4 KiB XNU (triggers `apfs_pagein` `error 94` `EAUTH`).
- **USB 3.0 OTG & CDC Coexistence**: `Tb710fuOtg` uses `kern.tb710fu_otg_usb3=8` (default) for 5 Gbps SuperSpeed with automatic UCSI Host/Device handoff; pass `tb710fu-otg-usb3=0` in boot-args to force USB 2.0 fallback if needed.
- **WCN7850 Coexistence**: `Tb710fuBluetoothPower.c` must not pull `WLAN_EN` (GPIO 16) low while Wi-Fi PCIe is active; QUP2 SE6 UART requires `TB_UART_IO_MACRO_CTRL (0x240) = 0x431c`, 3 Mbaud fast switch (`0xFC48`), QCA IBS, and the Apple/Broadcom VSC shim.

## Credits & References

- [Same-board peripheral measurements from progt](docs/PROGT_PERIPHERALS.md) — PL93 macOS observations, host tests, and Ubuntu hardware measurements.
- **[UniXNU](https://github.com/UniXNU/UniXNU)** — Core Darwin/XNU ARM64e framework, `GopFramebuffer`, `AppleKeyStoreState`, `SoftwareAES`, `NativeMetal`, and `UniXNU-sheng` Wi-Fi/BT architecture.
- **[breezeczz/UniXNU-caihong](https://github.com/breezeczz/UniXNU-caihong)** — SM8650 reference for WCN7850 Stage-1 SMMU, QUP2 SE6 UART, and Apple/Broadcom Bluetooth HCI VSC shim.
- **[fakerUZI/tb710fu-macos](https://github.com/fakerUZI/tb710fu-macos)** — TB710FU hardware-verified GENI SPI polling, Novatek NT36532 point-report decoding, and SY7758 GENI I2C backlight diagnostics.

## Support This Port / 赞赏

<img src="assets/sponsor/reward-qrcode.png" alt="赞赏码 · 无名" width="220">

Native macOS bring-up is paid for in spare hardware, CI time, and nights of serial-console triage — every arm64e native build, strict prelink, and GPU addon run takes time and can hit concurrency limits, and hardware claims only count after a real flash-and-boot cycle.

If this port saved you time, scan the QR code to send a tip of any amount. It is entirely voluntary: it buys no priority, no private patches, and no support, and the repository stays fully open regardless. Bug reports and hardware-verified PRs help far more than money — open an Issue instead.

扫码赞赏，金额随意；赞赏纯属自愿，不换功能排期或技术支持。完整说明见 [`docs/SPONSOR.md`](docs/SPONSOR.md)。
