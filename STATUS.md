# TB710FU Clean-Room Status

> Authoritative compact status (hard limit: <= 80 lines; enforced by `.githooks/pre-commit`).
> `main` is the release branch; active hardware bring-up is on `dev`.

## Hardware-Verified Subsystems on `dev` (Updated 2026-12-16)

- **USB 3.0 5 Gbps OTG Host & Instant Auto-Mount (`3b791c1`, `6c782e5`)**: SM8650 QMP USB3 PHY (165 DTB settings, Type-C GPIO orientation, PM8550B rail, QSCRATCH/DWC3 PIPE clock switch), `site.AppleUSBXHCI` (`0xf88`) balanced Host↔CDC teardown, per-attempt early-U3 resume (`kern.tb710fu_otg_usb3=8` default, `tb710fu-otg-usb3=0` USB2 fallback), and `LU3LFPSRXTIM` (~300 ns U3 exit) + `snps,dis-u1/u2-entry-quirk`. B-slot `otg-v22-als-signed` (`242C5A91-703F-3000-9ACC-34DC72AE8146`) verified in both Type-C orientations: 5 Gbps enumeration in 254 ms, auto-mount `/Volumes/Ventoy`, 89.3–90.1 MB/s read with 0 link errors, clean return to `COM5` CDC.
- **Sensors, Gravity/Accel & Native Auto-Brightness (`48c978a`, `tb710fu-als=1`)**: `Tb710fuSensors` + `sensors.pack` (`288,793` bytes) over ADSP FastRPC (`opens=424`, `reads=603`) and QRTR SSC (`5:21`). Subscribes to STK6B9X ALS (`sub=1/1`), `accel` (20 Hz), and `gravity` (10 Hz) with native `IOHIDDevice` (`0x20/0x41` & `0x20/0x73`) and sysctls (`kern.tb710fu_accel`, `kern.tb710fu_gravity`, `kern.tb710fu_orientation`). Prelinked `AppleHIDALSService` + built-in HID Feature `0x0830` (`VID=0x05ac`, `PID=0x8262`, no `kUSBContainerID`) enables native macOS CoreBrightness auto-brightness and working System Settings toggle (`DisplayServices` `1->0->1` verified).
- **Camera + Virtual UVC 1.1 (Auto-Enabled at Boot + Iris33 Coexistence)**: Pre-reserves 2×6 MiB contiguous DMA at `+3s` and brings up CCI/SMMU + Virtual UVC automatically at `+18s` after Iris33 settles (disable via `tb710fu-cam=0`). Verified live on fresh boot with zero manual steps: Front GC13A2 (`id=0x13a2`) & Rear OV13B10 (`id=0x560d42`) online (`stage=13 err=0`, `uvc: stage=10`, both visible in `SPCameraDataType`) while Iris33 HW decode runs cleanly (`phase=2 stage=6 err=0 fault=0 sessions=19`).
- **Menu Bar & Auto-Rotate Controls (`tools/tb710fu-controls/`)**: Native macOS 26+ `TB710FUControls.app` (`MenuBarExtra` + `WidgetKit` `ControlWidget` extension) + `tb710fu-autorotate` Aqua LaunchAgent providing one-click Auto-Brightness (`DisplayServices`) and Gravity-driven Auto-Rotate (`MPDisplayMgr` 0°/90°/180°/270°).
- **Iris33 HW Video Decode (`9f516e9`)**: SM8650 Iris33 VPU (`vpu33_4v.mbn`) + Apps SMMU + `VtParavirt` (`phase=2 stage=6 err=0 fault=0 vtpv_rc=1`); `VTDecompressionSession` hardware H.264 & HEVC decode verified (`DecCreate=0 usingHW=1`).
- **Adreno 750 NativeMetal, Thermal/DVFS & 60/120/144 Hz Display (`417d310`, `84cc04e`, `86b8382`, `13a6cde`)**:
  - Zero-copy 4-pipe DPU direct scanout (`VIG0..3`) with stride/32 MiB bounds checks and flash-free 60/120/144 Hz same-frame HFP-DFPS + HS DCS switching (including 144 Hz boot).
  - NativeMetal fixes: AIR vertex attribute float reflection (fixed inverted models), `fs_kill` `A6XX_LATE_Z` + `fs_prefetch` fix (fixed alpha-cutout leaf flicker), `CADisplayLink` high-refresh unlock without PAC crash, and `IOGLBundleName=AppleMetalOpenGLRenderer` on `AGXAccelerator` (hardware OpenGL 4.1 Core `4.1 Metal - 91.7` + MoltenVK Java Minecraft 26.4 verified).
  - Coordinated CPU/GPU thermal DVFS (`Tb710fuCpuFreq` + `Tb710fuA750`, 84–91°C soft taper, 578 MHz floor) + dynamic refresh-aligned touch HID coalescing (`touch_hid` −86%); PlayCover Minecraft PE runs up to 120 FPS (avg `gpuwait` 1.68 ms, 0 faults).
- **Four-Speaker & Built-In Dual-Mic Audio (`c3a1945`, `a23ac2b`)**: Four AW88461 amps (`0x34`–`0x37`) + WCD9395 dual analog mics (`AMIC1`/`AMIC3` over `swr2`, LPASS VA/TX macro 75 Hz HPF, +18 dB analog / +18 dB digital gain) + full-duplex isolated ADSP AudioReach 48 kHz stereo DMA (serialized `tb710fu_apps_smmu_lock` with self-allocated VA64 identity context bank fallback) + `Tb710fuAudio.driver` HAL with real-time bandpass/noise-gate DSP and input volume control (`kObjInVolume`).
- **Root `/` Capacity Forwarding (`021d240`)**: `0024-tb710fu-root-data-space.patch` forwards `/System/Volumes/Data` capacity in `vfs_getattr("/")`, fixing apps reporting insufficient disk space on the sealed root volume.
- **Wi-Fi 7 & Bluetooth (WCN7850)**: `wifi=5` native `IO80211Controller` + `unixnu-wpa_supplicant` (>1 GB traffic, 0 drops); `bt=4` 3 Mbaud UART + QCA IBS + Apple/Broadcom VSC shim + native `bluetoothd`/`BlueTool` online in macOS Control Center.
- **Core Platform**: Internal UFS APFS boot + persistent Data volume, NT36532 SPI multi-touch, dual SY7758 backlight slider & auto-sleep, ADSP GLINK battery + PMIC-GLINK `AppleSMC`, Mac App Store / FairPlay (`acm_fastsim=1`, `vmm-hide`), and ad-hoc iOS app launch (`no-lc=1`).

- **Desktop performance and connectivity (PL181–191)**: Verified Wi-Fi autojoin after cold boot, power-mode switching, touch pacing, single-ring fence reporting and A750 GMEM composition. PL191 reduced CPU time for the 480-draw PM4 fixture by 32–33%. Desktop heavy runs measured 99.17–101.65 FPS against a 105.69 FPS PL190 recheck. See [test conditions and limitations](docs/POWER_BATTERY.md).

- **Platform Standby & Single-Press Wake (`platform-sleep=1` default)**: `0025-tb710fu-platform-sleep.patch` + `Tb710fuArmCpu` (`071fc8e`, 20 ms PON standby tick matching `Tb710fuWakeFilter`, LPI EOIR1/storm handling) + `Tb710fuInput` PON/Hall-cover wake with immediate `DarkWake → FullWake` `requestUserActive` promotion on `gKeyResume` (single power-button press wakes display directly; pass `platform-sleep=0` to disable).

## Open / Disabled by Default

- **Minor Polish**: dynamic lock-screen green-block investigation; occasional 200 ms frame spikes under heavy 3D camera pans.

## Branch & Release Baseline

- **`main`** (`fa3f7b0`): Release baseline with four-speaker playback (`c3a1945`, CI `48120321586`) and sponsor/CI documentation.
- **`dev`**: Active integration branch including USB3 5 Gbps OTG, ALS auto-brightness, Iris33 HW decode, and A750/DVFS optimizations.
