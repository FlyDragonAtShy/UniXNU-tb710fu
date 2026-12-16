# TB710FU 第二轮性能优化与 Wi-Fi 自动回连记录

本文记录 PL181 至 PL183 的历史验证结果。后续 PL184 至 PL191 的实测见 [电源与性能记录](POWER_BATTERY.md)。

## Wi-Fi 重启未自动回连：根因与修复（PL183）

### 根因（已通过 `airportd` live log 与反汇编证实）

1. **时序与初始状态**：已知网络（`/Library/Preferences/com.apple.wifi.known-networks.plist`）、System Keychain 凭据及 NVRAM 均完好，但 `launchd` 启动 `/usr/libexec/airportd`（约 `+1.5s`）早于 WCN7850 完成 MHI/QMI 固件加载与接口附着（约 `+3.8s`）。
2. **`isDriverAvailable = 0` 死锁**：`airportd` 启动时若 `en0` 已存在（例如后期热重启 `killall airportd`），`_initInterface` 传参 `w3 = 1` 将 `node->isDriverAvailable`（`[node + 0xc8]`）置 `1`；但正常冷重启时 `en0` 通过 `KEV_DL_IF_ATTACHED` -> `interfaceAdded` 延后附着，`_initInterface` 传参 `w3 = 0`，将 `node->isDriverAvailable` 初始化为 `0`。
3. **`DriverUnavailable` 中止所有 `AUTO-JOIN`**：`airportd` 的 `_bsdDriver_init` 订阅了 `PF_SYSTEM`/`SYSPROTO_EVENT`（Apple80211 类 `6` 子类 `1`）事件 `0x37`（`55`，`APPLE80211_M_DRIVER_AVAILABLE`），等待驱动上报 `available = 1`。此前 `Tb710fuWifiApple80211.cpp` 从未发送事件 `55`，导致 CoreWiFi 的 `-[CWXPCInterfaceContext __allowAutoJoinWithTrigger:reply:]` 检查 `[node + 0xc8] == 0` 后以 `NSError(NSPOSIXErrorDomain, 37, "driver not available")` / `autoJoinNotAllowedReason=5 (DriverUnavailable)` 中止全部 15 次自动加入；而手动点击 Wi-Fi 菜单直接走 `[ASSOC]` 绕过了该检查，表现为主机重启后必须人工点选一次才能联网。
4. **顺带修复的两个 Apple80211 兼容缺陷**：
   - `kScanReqMultiple`（`type 86`）：`IO80211` 在未置位 `kCardCaps` bit 73 且传入 `SSIDList`/`BSSIDList` 时传入 `5352` 字节的 `apple80211_scan_multiple_data`，不能再按 `kScanReq`（`type 10`）从 `buf + 16` 读取 `ssidLength`。
   - `kCountryCode`（`type 51`）：IOUC 调用传入 `<= 4` 字节缓冲时，UserClient 将 `req_len` 置 `0` 并置 `req_data = 0`，原 `answer_bytes()` 返回 `EINVAL (22)`；现对无 kernel/user 缓冲路径直接写入 `rq.req_val`。

### 实现与实机验证（PL183）

- 修改文件：[Tb710fuWifiApple80211.cpp](../package/Tb710fuWifi/Tb710fuWifiApple80211.cpp)
  - 新增 `kEvDriverAvailable = 55` 及 `0x9c` 字节 `driver_available_event` 布局静态断言与 `post_driver_available(true)`。
  - 在 `trafficLog` 启动早期（`second == 1 / 3 / 6` 且 `st.state < NW_STA_AUTH`）、前几次 `on_scan_done()` 以及 `kPower` 上电后投递 `kEvDriverAvailable`。
  - 限定仅 `type == kScanReq` 从 `+16` / `+0x34` 解码单 SSID 与 scanType；`kCountryCode` 兼容 `rq.req_val` 返回。
- 实机免触控验证结果（`out/pl183/boot.txt`、`out/pl183/standby.log` 与 `airportd` 日志）：
  - 全程 `contacts=0`（未触碰屏幕、停留在 `loginwindow`）：`TB710FU Wifi: nw_stage=4 sta=6 res=0 ch=101 bss=33 frames=12/160`。
  - `airportd` 日志确认收到事件 `55` 并触发自动回连与国家码查询：
    - `_bsd_80211_event_callback: Driver Availability : available. Begin autojoin`
    - `_bsd_80211_event_callback: Driver Availability : available. Determining fresh country code`
    - `Writing most recently joined networks to NVRAM` / `autoJoinDidFindCandidateCount=1, autoJoinDidJoinCount=1` / `DriverUnavailable` 计数 = `0`。
  - SSH 自动连通，`en0` 获取 `DHCP 地址`，`/usr/local/bin/tb710fu-power-mode --status` 为 `macOS=0 governor=0`。

## 本轮改动（PL181 / PL182 / PL183）

- CPU、GPU 与触控空闲线程在收到首个输入或 GPU fence 时会被唤醒；频率投票仍由原 governor 持有，原来的温控限制仍生效。三档策略分别控制交互保持时间、空闲采样间隔、CPU/DDR 预算和 GPU 下限。
- 触控采样按 60、120、144 Hz 屏幕刷新率节奏发送，累积误差最多半个刷新周期；触点按下、抬起和刷新率变化会重置节奏。
- 显示 latch 使用真实 vblank 时间安排两段等待，保留双接口完成条件和超时回退。可用 `gop-latch-2stage=0` 关闭两段等待。
- NativeMetal 复用了上游队列优先级与 scheduled present，并把 profiler 文件检查移出设备全局锁，减少提交路径持锁工作。
- Wi-Fi（PL183）在接口附着/上电及初始扫描阶段投递 `APPLE80211_M_DRIVER_AVAILABLE` (`0x37`) 事件并修复 `kScanReqMultiple` / `kCountryCode`，解决延迟加载 `en0` 时 `airportd` 将驱动标为不可用导致重启不自动回连的问题。

主要文件包括 [CPU 与三档策略](../package/Tb710fuCpuFreq.cpp)、[GPU 驱动](../package/Tb710fuA750/Tb710fuA750Driver.cpp)、[Wi-Fi Apple80211 适配](../package/Tb710fuWifi/Tb710fuWifiApple80211.cpp)、[显示构建脚本](../scripts/build-tb710fu-gop-display.py)、[NativeMetal 构建脚本](../scripts/build-tb710fu-native-metal-v2.py)、[功耗模式服务](../tools/tb710fu-controls/) 和 [负载测试说明](POWER_BATTERY.md)。上游来源与差异见 `patches/native-metal/0015-upstream-queue-priorities-and-present.patch`、`0016-upstream-shorten-submit-lock.patch` 及显示脚本中的 `UniXNU/GopFramebuffer` 引用。

## 三档实测

在 144 Hz、接交流电和相同的合成图形工作负载下，各档重复测量。滚动和切换阶段各 12 秒，持续负载阶段 75 秒。下表的帧率来自 DPU 完成的 scanout swap 计数；“低窗帧率”是约 1.2 秒窗口中的最低平均值。

| 构建 | 模式 | 滚动 FPS | 切换 FPS | 重载 FPS | 重载低窗 FPS | GPU 最高温度 | 重载估计输入功率* |
|---|---|---:|---:|---:|---:|---:|---:|
| PL181 | 自动 | 143.78 | 133.46 | 69.78 | 59.27 | 83.3°C | 10.71 W |
| PL182 | 自动 | 143.23 | 132.85 | 69.11 | 68.07 | 84.5°C | 11.18 W |
| PL181 | 低电量 | 143.94 | 130.61 | 64.23 | 63.44 | 70.9°C | 8.97 W |
| PL182 | 低电量 | 143.62 | 130.04 | 63.33 | 60.00 | 80.2°C | 9.62 W |
| PL181 | 高电量 | 143.88 | 133.65 | 69.60 | 68.50 | 84.1°C | 11.38 W |
| PL182 | 高电量 | 143.41 | 133.90 | 69.81 | 68.73 | 83.7°C | 11.41 W |

PL182 自动档的重载帧率波动小于 PL181，本轮低窗最低值提高；高电量档持续帧率相近，低窗最低值略高。低电量档重载吞吐略降，实测温度仍触及 GPU 平滑限频区间。滚动帧率没有明显变化。

应用切换期间在原 `tb710fu-desktop-load.m` 中约为 130–134 FPS，20 次前台切换中超过 25 ms 的帧间隔约 17–21 次。后续已使用独立隔离程序（`out/pl182/focus.m` / `out/pl182/focus.sh`，数据见 `out/pl182/focus.csv` 与 `out/pl182/focus.log`）对比“外部进程触发切换”与“主线程 `CADisplayLink` 回调内直接调用 `[NSRunningApplication activateWithOptions:]`”：

- `external`（外部助手切换前后台）：`143.95 Hz`，`p99=7.245 ms`，`over25=0`，`duration_ms_p50=4.83`，`foreground_ms_p50=7.03`（`switches=10/20`，非前台助手激活另一窗口在半数切换中被 AppKit 焦点策略拦截，`call_ms_max=92.73` 由外部进程承担而非占用 `CADisplayLink` 主线程）。
- `direct`（`CADisplayLink` 回调内同步激活）：`133.12 Hz`，`p99=33.296 ms`，`over25=18`，`duration_ms_p50=10.67`，`foreground_ms_p50=52.64`（`switches=20/20`）。

这组结果显示，主线程同步激活应用会延长回调间隔。外部助手只有一半切换成功，尚不能排除调度和显示链路对切换延迟的影响。

*功率按 PMIC 的 USB 输入减去电池有符号功率估算，只对重载开始 25 秒后的稀疏样本取均值。电池会在充电和补电间切换，样本数量每档 2–4 个；数字可作同类负载下的粗略参考，不能代表电池续航或精确墙上功率。三档重载对比都在交流电下完成，尚未拔电测试电池供电时的性能策略和续航。各次测试起始温度和系统后台任务也不完全相同。

详细分阶段数据见 `out/pl182/measurements.csv`、`out/pl182/sustained.csv`；原始采集位于 `out/pl181/` 和 `out/pl182/`。合成程序使用八层透明卡片动画、三个 `USER_INITIATED` CPU 工作线程和两个测试窗口，不等同于实际应用、游戏或真实手指触控延迟。

## 日常切换三档

macOS 图形界面可在“系统设置 → 电池 → 能量模式”中切换。也可在平板的 SSH 终端执行：

```sh
# 交流电供电时，依次为自动、低电量、高电量
sudo pmset -c powermode 0
sudo pmset -c powermode 1
sudo pmset -c powermode 2

# 电池供电时设置相同的三档
sudo pmset -b powermode 0
sudo pmset -b powermode 1
sudo pmset -b powermode 2

# 查看当前菜单模式和内核 governor 是否一致
/usr/local/bin/tb710fu-power-mode --status
sysctl kern.tb710fu_power_mode
pmset -g custom
```

系统菜单名称对应关系为“低电量=1，自动=0，高电量=2”。模式服务在登录前由系统 LaunchDaemon 运行，会同步 `pmset` 选择到内核。修改后以 `--status` 显示的 `macOS` 和 `governor` 数值为准。

## 验证记录

- **PL183（当时的 B 槽版本）**：本机编译并 prelink 通过，21 个归档无未解析符号或 stub；`kernel.macho` SHA-256 为 `73184e4cae9ef0b0a3b542811a3e0a612fd3952848c800ff25e8c6f6ebf19871`，沿用 PL182 NativeMetal CDHash `f53069079201c0e307cf3a535513bed59a86569f`。构建清单见 `out/pl183/signed/build-receipt.json`，刷前 B 槽配对备份与 GPT 只读快照在 `out/pl183/backup`（`vendor_boot_b` 读回校验 `9e6193922c13b3dee085343d0c4980488d899717c9e1cfa758a3b2b2b72453c2`，`vbmeta_b` 4K 对齐读回校验 `49e04156bf645ef786cec34a5b886b9a60d5de5790b09d18d2c455529b3e171f`）。
- **PL182 基线验证**：`kernel.macho` SHA-256 为 `a301c9574d790a28079150e5aa75144bfe04fc5dae5b1b29ae53b1ad583607d8`，构建清单见 `out/pl182/signed/build-receipt.json`，PL181 B 槽备份在 `out/pl182/backup`。
- **主机与单元测试**：`tests/test_tb710fu_energy_adt.py`（OK）、`tools/verify/verify_adt.py --require-model Mac14,6`（PASS）、显示布局检查 39 项通过、触控节奏 60/120/144 Hz 合成测试通过、上游 `NativeLatchSchedule` 测试通过、功率策略主机测试通过。
- **平板实机状态**：三档切换、`pmset`/`tb710fu-power-mode --status` 一致性及重负载无 GPU/GMU 故障均已验证；PL183 免触控重启（`contacts=0`）`en0` 自动联网与 SSH 上线已验证。
