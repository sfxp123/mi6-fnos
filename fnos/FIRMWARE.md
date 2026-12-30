# 设备固件清单（/lib/firmware，不入库）

设备上 `/lib/firmware` 共约 193 MB，体积大且部分为厂商版权固件，**不放进 Git**。新设备复现时从原机 `/lib/firmware`（或本机备份 `/opt/mods-6.18.0-mi6-618.backup-20261229.tar.gz` 之外的固件目录）拷回。以下是运行所需的关键条目与实测 sha256（2026-12-30）。

## WiFi（WCN3990）

| 路径 | 大小 | sha256 |
|---|---|---|
| `ath10k/WCN3990/hw1.0/firmware-5.bin` | 60 B | `5378a9d4621363806b51d96a4211144d321b766a270039981faa6d330d8a31b3` |
| `ath10k/WCN3990/hw1.0/board-2.bin` | 230440 B | `44c2f932c0647de9344ba0c6d3db2262b6b72b505ff812369613903ac8c66729` |
| `ath10k/WCN3990/hw1.0/board-2.bin.upstream` | 230440 B | 与 `board-2.bin` 相同（备份） |

注意目录是 **`hw1.0`**，不是 `hw3.0`。

## 显示 / GPU（Adreno 540）

| 路径 | 说明 |
|---|---|
| `qcom/a530_pm4.fw` | sha256 `6419f359…3d1f` |
| `qcom/a530_pfp.fw` | sha256 `7ab3cd91…e286` |
| `qcom/a530v3_gpmu.fw2` | 兼容保留 |
| `qcom/a540_gpmu.fw2` | sha256 `57d7653c…f535` |
| `qcom/msm8998/xiaomi/a540_zap.mbn` | 17204 B，sha256 `bddc06814c76158f6bd014c665aa870f0976e2eda6614d92e15bc4982d24fc91` |

## 远端处理器（SLPI / ADSP / MPSS）

目录 `qcom/msm8998/xiaomi/`（40 个文件，184 MB）：

| 文件 | 用途 | sha256 |
|---|---|---|
| `slpi_v2.mbn` | SLPI 固件（dts `&remoteproc_slpi`） | `06f6ea747024c4f15a83df451d5c186aba9394cfb9f63ded0ddb9041703e6e0a` |
| `adsp.mbn` | ADSP 固件（`&remoteproc_adsp`） | `c87e8285c662143c4b15fbececd4e06e8cc4ae82bfd33802f304f790564fe9d6` |
| `mba.mbn` | MPSS 引导（`&remoteproc_mss` 第一段） | `7ed89074fcede91b40657bfadd4d2adb9c5b883f157270ed3cd95f1654296646` |
| `modem.mdt` + `modem.b00`…`modem.b13` + `modem.mbn` | MPSS 主体（分段格式） | `modem.mdt` `426bf7ef…57b7`；`modem.b00` `569fd48b…5b0d`；`modem.b12` `53d944f4…6a31`；`modem.mbn` `380248bc…6eb1` |
| `ipa_fws.mbn`、`adspua.jsn`、`slpius.jsn` | IPA/JSON 辅助（ipa 已 blacklist） | — |

另有 `mi6-audio/`（tfa98xx 计数文件）、`mi6-imu-stock-test/`（SLPI 分段备份，实验用），运行不需要。

## Venus 硬解

目录 `qcom/venus-4.4/`（1.9 MB）：

| 文件 | sha256 |
|---|---|
| `venus.mdt` | `7b00dd4edf88f921864281d071991c8186e844ea44884c25648fb9e36de87b37` |
| `venus.b00` | `26fd597d20a0b5d4046a95d0d87476ad8e3e19cd5402240229b3de60f4213092` |
| `venus.b01` | `b2fd56554721f206c11736c2b485e580bbd0b075002092caa8715edbdf97cbf0` |
| `venus.b02` | `f5bd39783407a7d3e725ab188f0284b7bface86437aabb67dc652ca45f1a54da` |
| `venus.b03` | `40bf6e4d5f03d87990d9a2adc864dce9f0e3c23a240b203b22a548a8a9d40bd7` |
| `venus.b04` | `43b09596e1496809aaa964b34c146580f0566c86bc9d7218a1288fd15fb93424` |
| `venus.mbn` | `c4c86100ae9a5cc959e8eccd12b3b743bd31fa1ba7f33f2f95598cb2bbb4694b`（`0001` 后驱动改加载 `venus.mdt`，此文件保留） |

## 其它

- `regulatory.db` / `regulatory.db.p7s`（WiFi 监管域）、`qca/`（蓝牙等，未使用）。
- 设备 `/etc/wpa_supplicant/wpa_supplicant-wlan0.conf` 含 psk，**不入库**（模板见 `device-units-and-configs/etc/wpa_supplicant/wpa_supplicant-wlan0.conf.example`）。
