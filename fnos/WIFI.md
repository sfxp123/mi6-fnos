# WiFi（WCN3990 / ath10k_snoc）实现方式

状态：**可用、稳定**（2026-12-30 实测：`wlan0` 已关联 5 GHz，`192.168.123.112/24`，默认路由 `192.168.123.1`，`mi6-wifi` / `mi6-wifi-ps.timer` / `mi6-wifi-watchdog.timer` 全部 active+enabled）。
所有单元/脚本原文在 `device-units-and-configs/` 下（路径与设备一致）。

## 1. 硬件与固件

| 项 | 值 |
|---|---|
| 控制器 | `ath10k_snoc 18800000.wifi`（WCN3990，hw1.0） |
| 固件 | `/lib/firmware/ath10k/WCN3990/hw1.0/firmware-5.bin`（60 B，sha256 `5378a9d4…31b3`）、`board-2.bin`（230 KB，sha256 `44c2f932…6729`；`board-2.bin.upstream` 与之完全相同，是备份） |
| 支撑 | `rmtfs_mem` 模块 + `rmtfs` / `pd-mapper` / `tqftpserv` 服务（三者 active） |
| MPSS | `remoteproc1` = `4080000.remoteproc`，固件 `qcom/msm8998/xiaomi/{mba.mbn, modem.mdt, modem.b00…b13, modem.mbn}`（dts 里 `firmware-name = mba.mbn, modem.mbn`） |
| 驱动 | `ath10k_snoc` + `ath10k_core` + `mac80211` + `cfg80211`（均为模块，**不随开机自动加载**，由 `mi6-wifi.service` 拉起） |

`/etc/modprobe.d/mi6-nobt.conf` 明确 `blacklist ath10k_snoc`（和 `hci_uart`，蓝牙不用），防止任何 modalias/自动加载抢跑；`/etc/modprobe.d/mi6-blacklist-pdm.conf` 是 `blacklist qcom_pd_mapper`（与 cmdline `modprobe.blacklist=ipa,venus_core,qcom_pd_mapper` 一致，pd-mapper 走用户态服务）。

## 2. 根因链（为什么需要这么多单元）

1. **MPSS `dog_hb` 周期性崩溃**（约 15–18 s 一次，省电开启时更频繁）：MPSS 重启会拆掉它与 AP 之间的共享 QRTR 传输 → WCN3990 固件失去 QMI 通道 → ath10k 判固件崩溃 → mac80211 每 ~20 s 打 `ieee80211_reconfig_disconnect` WARNING，循环。NAS 不需要蜂窝 modem，所以策略是**让 MPSS 崩了就停在那里、不自动重启**，同时**把 WCN3990 省电关掉**尽量不让它崩。
2. **ath10k 早加载会输给 MPSS 启动**：`systemd-modules-load` 在 ~11.8 s 就 `modprobe ath10k_snoc`，而 MPSS 固件到 ~13.5 s 才 running → ath10k 的 QMI probe 在 MPSS 未就绪时卡住，`wlan0` 永远不出现；之后 MPSS 崩、recovery 已被禁用 → 停在 crashed，WiFi 永久消失（表现为“死机/反复重启”）。
3. **数据面静默失效**：ath10k 崩溃自愈后 mac80211 仍认为已关联，wpa_supplicant 不会重连；`wlan0` 有 IP 但 ARP FAILED / ping 全丢。

## 3. 实现：单元与脚本的分工

```
sysinit.target
  └─ mi6-mss-quiet.service         # 尽早把 4080000.remoteproc 的 recovery 写 disabled
multi-user.target
  ├─ mi6-wifi.service              # 等 MPSS running+recovery=disabled → modprobe ath10k_snoc
  │                                # → 设 MAC、关省电 → wpa_supplicant 直连 → 静态 IP+默认路由
  ├─ mi6-net-fallback.service      # NetworkManager 之后 30 s 兜底：确保 IP/默认路由
  ├─ mi6-wifi-ps.timer (8s/10s)    # 周期性 iw set power_save off
  └─ mi6-wifi-watchdog.timer (45s/30s)  # 探活失败 → wpa_cli reassociate
```

### 3.1 `mi6-mss-quiet.service` + `/usr/local/sbin/mi6-mss-quiet`
`DefaultDependencies=no`、`After=sysinit.target`、`Before=multi-user.target`、`WantedBy=sysinit.target`。脚本最多轮询 30 s，按 `name == "4080000.remoteproc"` 找到 remoteproc 后写 `disabled` 到 `recovery`。之后 MPSS 崩了不会自动重启，QRTR 传输不会被反复拆。

### 3.2 `mi6-wifi.service`（核心，`Type=simple`，`Restart=always`，`RestartSec=10`，`After=systemd-udevd.service`）
- **ExecStartPre #1（等 MPSS 再加载 ath10k）**：最多 120 次 × 1 s：`/sys/class/net/wlan0` 出现即 break；否则找 `name=4080000.remoteproc` 的 remoteproc，`state == running` 且 `recovery == disabled` 时 `modprobe ath10k_snoc`。
- **ExecStartPre #2（接口就绪）**：最多 60 次 × 1 s：`wlan0` 出现后 `ip link set wlan0 up`、`ip link set wlan0 address 4c:49:e3:5a:0b:50`（真实 MAC，来自 `/persist/wlan_bt/wlan.mac`）、`iw dev wlan0 set power_save off`，成功即退出 0。
- **ExecStart**：`/sbin/wpa_supplicant -i wlan0 -c /etc/wpa_supplicant/wpa_supplicant-wlan0.conf -D nl80211 -f /var/log/mi6-wpa.log`（**直连 wpa_supplicant，不走 NetworkManager**）。
- **ExecStartPost（地址与路由）**：等 `iw dev wlan0 link` 出现 `SSID`（最多 30 s）→ `ip addr add 192.168.123.112/24 dev wlan0` → 若没有默认路由则 `ip route add default via 192.168.123.1 dev wlan0`。

`/etc/modules-load.d/mi6-wifi.conf` **只放 `rmtfs_mem` 和 `sunrpc`**（文件里有注释说明不要把 `ath10k_snoc` 放进来）。`/etc/wpa_supplicant/wpa_supplicant-wlan0.conf` 含 psk，不入库，模板见 `device-units-and-configs/etc/wpa_supplicant/wpa_supplicant-wlan0.conf.example`。

### 3.3 自愈（现役两套 timer）
- **`mi6-wifi-ps.timer`**（`OnBootSec=8`，`OnUnitActiveSec=10`）→ `mi6-wifi-ps.service`（oneshot，static）→ `/usr/local/sbin/mi6-wifi-ps`：`iw dev wlan0 set power_save off`。省电一开，MPSS 固件就会饿死并撞 `dog_hb`。
- **`mi6-wifi-watchdog.timer`**（`OnBootSec=45s`，`OnUnitActiveSec=30s`）→ `mi6-wifi-watchdog.service`（oneshot）→ `/usr/local/sbin/mi6-wifi-watchdog`：从默认路由取网关，`ping -I wlan0` 网关失败再试 `223.5.5.5`，**两者都失败**才 `wpa_cli -i wlan0 reassociate`（避免路由器禁 ICMP 时误判），并 `logger -t mi6-wifi-wd`。

**不是现役、容易误会的文件**：
- `/usr/local/sbin/mi6-wifi-guard`：早期自愈脚本（12 s 循环、失败 2 次且冷却 75 s 后 reassociate 或重启 `mi6-wifi`+`mi6-wifi-ip`，注释强调**绝不 rmmod ath10k_snoc**）。设备上**没有对应的 systemd unit**，未运行，保留作参考/手动应急。
- `mi6-wifi-ip.service`：旧的静态 IP 单元，**已 disabled**（现在由 `mi6-wifi.service` 的 ExecStartPost 和 `mi6-net-fallback.service` 负责）。
- `mi6-wifi-late.timer`（`OnBootSec=75`，`Unit=mi6-wifi.service`）：旧的“延迟 75 s 再起 WiFi”方案，**已 disabled**，被 ExecStartPre 轮询取代。
- `mi6-net-fallback.service`（enabled）：`After=NetworkManager.service`，sleep 30 后确保 `192.168.123.112/24` 与默认路由存在，纯兜底。
- `mi6-wifi-debug.service`（enabled）：开机 60 s 后把 dmesg/单元状态快照写日志，排障用。

### 3.4 内核侧配套（`kernel/patches/0001-mi6-618-working-tree.patch`）
- `drivers/net/wireless/ath/ath10k/core.c`：`ath10k_core_restart` 在 `ieee80211_restart_hw()` 之前对 STA vif 调 `ieee80211_hw_restart_disconnect()`，让 wpa 能感知并重连。
- `ath10k/mac.c`：WCN3990 上删成对密钥（`DISABLE_KEY` 非 group key）不发完成事件，直接返回，不等 3 s 超时；`ath10k_reconfig_complete` 去掉重复的 disconnect 循环。
- dts `&wifi`：`vdd-0.8-cx-mx`、`vdd-1.8-xo`、`vdd-1.3-rfa`、`vdd-3.3-ch0` 供电；dmesg 里 `vdd-3.3-ch1 not found, using dummy regulator` 属正常（板级无此路）。

## 4. 运行态核对清单

```bash
systemctl is-active mi6-wifi mi6-mss-quiet mi6-wifi-ps.timer mi6-wifi-watchdog.timer
# 期望：active ×4；is-enabled 均为 enabled（mi6-mss-quiet/wifi 为 enabled，两个 timer 为 enabled）
cat /sys/class/remoteproc/remoteproc1/{name,state,recovery}
# 期望：4080000.remoteproc / running / disabled
iw dev wlan0 link | head -3        # 期望：Connected to xx:xx (on wlan0) / SSID / freq
ip -br addr show wlan0             # 期望：192.168.123.112/24
lsmod | grep -E 'ath10k|mac80211'  # 期望：ath10k_snoc、ath10k_core、mac80211
ping -c3 223.5.5.5
dmesg | grep -E 'ath10k_snoc|q6v5-mss'   # 期望 qmi chip_id 0x30214；MPSS 13.5 s 左右 up；ath10k 14.3 s 左右 probe
```
冷启动时间线（设备实测 dmesg）：7.8 s slpi up → 11.1 s MPSS powering up → 13.5 s MPSS up → 14.3 s ath10k QMI `chip_id 0x30214`、`fw_version 0x100382c4`（`WLAN.HL.1.0.c5-00462`）→ 16.8 s `wcn3990 hw1.0` → 关联后由 ExecStartPost 配 IP/路由，整机约 21–28 s 可用。

## 5. 回滚 / 应急

```bash
# 停掉全部 WiFi 自愈并恢复 MPSS 自动重启（注意 MPSS 是 remoteproc1，不是 remoteproc0）
systemctl disable --now mi6-wifi mi6-wifi-ps.timer mi6-wifi-watchdog.timer mi6-mss-quiet
echo enabled > /sys/class/remoteproc/remoteproc1/recovery
# 若要让 ath10k 回到开机自动加载（不推荐）：删掉 /etc/modprobe.d/mi6-nobt.conf 里的 blacklist ath10k_snoc
# 手动重连（不重启服务）：
wpa_cli -i wlan0 reassociate
# 原设备备份：/opt/mi6-wifi-backup-20261229/{mi6-wifi.service,mi6-wifi.conf}
```
