# 小米 6（sagit）运行飞牛 fnOS · 主线 6.18 内核移植归档

本仓库归档「小米 6（sagit / msm8998）刷入飞牛 fnOS（Debian 12）并换用主线 6.18 内核」这一阶段的**全部可复现材料**：内核改动补丁、构建脚本、构建配置、可烧写产物、fnOS 侧适配文件，以及**已解决 / 未解决清单**。

状态日期：2026-12-29　设备：Xiaomi Mi 6（sagit，序列号 9b99c8a5）

| 项 | 值 |
|---|---|
| 运行内核 | `6.18.0-mi6-618 #13`（2026-12-25 18:20 编译） |
| 根文件系统 | `/dev/sda17` → ext4，52 GB |
| 系统 | Debian 12 + 飞牛 fnOS `trim 1.2.1011`（非官方硬件移植） |
| 存储池（**临时伪装，未真正解决**） | `/dev/loop0` → `/opt/fnos-vol1.img`（10 G ext4），挂 `/vol1` |
| 面板 | `http://192.168.123.112:5666`（WiFi）/ `http://10.55.0.1:5666`（USB ECM） |
| 管理 | `ssh -p 2022 -i ~/.ssh/id_ed25519_mi6 admin@10.55.0.1` |
| 编解码 | `/dev/video0` = Venus encoder，`/dev/video1` = Venus decoder |

---

## 一、仓库内容说明（重要）

完整 6.18 内核源码树约 1.9 GB，不放入 Git。本仓库保存的是**可完整复现这一版内核的全部输入**：

```
docs/     三份原始记录（Debian12+6.18 阶段总结、fnOS 移植阶段总结、venus 攻关取证）
kernel/   上游基线说明、我们的全部内核改动 patch、构建脚本、config、dts/dtb、可烧写产物
scripts/  内核打包/刷写辅助脚本、WiFi 单元、硬解监控脚本
fnos/     设备侧 systemd 单元、mediasrv 配置、存储空间修复 SQL、移植现状说明
```

复现方式（两条命令即可拿到全部源码）：

```bash
git clone -b qcom-msm8998-6.18.y https://github.com/msm8998-mainline/linux
cd linux && git checkout c061d70            # 基线 commit 见 kernel/UPSTREAM_COMMIT.txt
git apply /path/to/kernel/patches/0001-mi6-618-working-tree.patch
```

**完整源码包（离线备份）**：<https://github.com/sfxp123/mi6-fnos/releases/tag/v6.18.0-mi6-618>
`mi6-fnos-kernel-src-6.18.0-mi6-618.tar.gz`（296 MB）是**已应用全部改动**的完整 6.18 源码树（排除 `.git` 与编译产物），解压即可 `make`；sha256 `0da76918830c9d85bbde4fb527909deb84785778c78bb578f51909c1ceee912d`。

`0001-mi6-618-working-tree.patch` 是从**实际参与编译的源码树**（`/tmp/k618/work`）相对上游基线导出的完整 diff，共 24 个文件，覆盖 clk / gdsc、adreno / DPU / DSI、arm-smmu、venus（7 个文件）、ath10k、sagit 设备树等。

---

## 二、已解决（已实测验证）

### 内核 / 硬件（6.18.0-mi6-618）

1. **主线 6.18 内核启动**：msm8998-mainline 源码树 + 定制 patch，UFS 根分区 `/dev/sda17` 正常挂载，8 核 5.5 G 内存。
2. **显示**：DSI 面板点亮、方向旋转、DPMS 亮屏（解决"背光亮但黑屏"）。
3. **GPU**：adreno + freedreno 正常，`/dev/dri/card0` + `renderD128`，`GL_RENDERER: FD540`、`OpenGL ES 3.1 Mesa 25.0.7`，glmark2 845–1239 FPS。
4. **WiFi**：`ath10k_snoc` + WCN3990 可用。根因链为 MPSS `dog_hb` 周期性崩溃 → remoteproc 重启 → QRTR 传输被拆 → ath10k 判固件崩溃。修复：`mi6-mss-quiet.service` 尽早禁用 recovery、固定 MAC `4c:49:e3:5a:0b:50`、关省电、watchdog 双目标探活。冷启动约 28 s 可用，公网 ping 10/10、~25 ms，长时间稳定。
5. **Venus 硬件编解码设备**：`/dev/video0`（encoder）、`/dev/video1`（decoder）注册成功，支持 H264/HEVC/VP9/VP8/MPEG2/MPEG4/VC1/H263/XVID。早启动会因 `core_clks_enable` 返回 `-16` 失败，用 `mi6-venus.service` 晚加载 + 重试（20 次 / 2 s）解决。
6. **Docker**：补齐 netfilter 模块（`NETFILTER_XTABLES_LEGACY` 需 `make syncconfig`），`iptables-legacy` 后端，bridge `172.17.0.0/16` 正常。
7. **btrfs 内核模块已补齐（2026-12-29）**：为 6.18.0-mi6-618 编译并安装 `btrfs.ko` 及全部依赖（`raid6_pq`、`xor`/`xor_neon`、`zstd_compress`、`zlib_deflate`、`blake2b_generic`、`xxhash_generic`，`lzo` 原有），已 `mkfs.btrfs` + 挂载 + 写入 + 卸载重挂读取全部通过；`modprobe btrfs` 依赖链正常，`/etc/modules-load.d/mi6-btrfs.conf` 开机自动加载。
   - 注意：为保持运行内核符号 CRC 不变（避免重刷 boot.img），**未启用** `CONFIG_BLK_CGROUP_PUNT_BIO`，改用补丁 `patches/0002-btrfs-module-without-blkcg-punt.patch`（Kconfig 去掉 select + `bio.c` 直接 `submit_bio`）。`raid6_pq` 在 6.18 上加载正常（6.0 时代死机问题未复现）。
   - 产物：`kernel/prebuilt/btrfs-modules-6.18.0-mi6-618.tar.gz`，配置：`kernel/config-6.18.0-mi6-618-with-btrfs`。
8. **无按键运维链路**：USB ECM `10.55.0.1` + SSH 2022（key-only），`systemctl reboot bootloader` 与 TWRP/OEM fastboot boot 均可无按键进入，固件只通过 `fastboot boot` 在 RAM 运行，**未改写任何分区**。

### fnOS（trim 1.2.1011）

9. **面板可用**：`nginx` + `trim_*` 服务、PostgreSQL 15、`network_service`、`accountsrv`、`trim_license` 等启动正常，5666 可登录、可进初始化向导。
10. **应用中心恢复可用（存储仅为绕过，见"未解决"第 1 条）**：根因是 PostgreSQL `trim` 库 `mount` 表为空（`/vol1` 未登记），导致 `sysinfo_service` 报 `Failed to check storage states, ret:9`、应用中心 `Code 20001`。插入 `mount` 记录 + 重启 `sysinfo_service` 后（SQL 见 `fnos/fix-vol1-mount.sql`）报错消失，`appcenter-cli install trim.media -v 1` 成功——**但这只是骗过应用中心，fnOS 仍不具备真实的存储池管理能力**。
11. **影视应用安装运行**：`trim.media 0.9.9` 状态 running，媒体服务 `trim-media` 监听 8005。
12. **mediasrv 硬解开关真正生效**：`/usr/trim/etc/mediasrv.conf` 必须写完整结构才会被接受：
    `gpu.selectedGpuList:[{"sequence":1,"vendorId":65535,"deviceId":0}]`（Generic V4L2 设备标识）。
    日志验证：`v4l2 mem2mem in working, decoder '/dev/video1', encoder '/dev/video0'` + `gpu enable: true, selected sequence list: [1]`。
13. **共享文件夹与应用授权打通**：手工建立 `/vol1/Media` 共享文件夹（`trim.fileshare` + POSIX ACL），并给影视（uid 994）授权；影视"添加媒体库"界面已能列出并选中文件夹。

---

## 三、未解决（当前阻塞点）

1. **存储空间未解决（内核 btrfs 已补齐，fnOS 建池/管理仍未打通）**
   - 真实现状：fnOS 面板「添加存储空间」仍然不可用，无法建立、扩容、管理任何存储池；`/vol1` 是 `/opt/fnos-vol1.img`（10 G ext4 镜像文件）+ `losetup` + `mi6-vol1.service` 手工挂载，`/etc/fstab` 中为 `noauto`、系统自带 `vol1.mount` 已 mask，`trim.mount` 里的记录也是手工插入的。
   - 已补齐：6.18 内核的 btrfs 模块及依赖已编译安装并验证可用（见"已解决"第 7 条），`mkfs.btrfs` 与挂载读写正常。
   - 待办：验证/打通 fnOS 面板的新建存储池流程（需要空闲块设备或分区；设备 eMMC 分区已全部分配，下一步可评估用 loop 文件模拟块设备、或缩小/重排分区给 fnOS 做数据盘）。

2. **影视添加媒体库最终失败**（当前最大阻塞）
   - 现象：能选中文件夹，点"添加"无任何反应。
   - 证据：`POST /app-center/v1/config` 返回 **500**；`trim_app_center` 抛 panic：
     `ConfigAppService.saveAuthorizationPaths` @ `app/core/service/appconfig.go:208`。
   - 已排除：授权列表为空（已插入授权记录后界面可选）、没有共享文件夹（已建 `/vol1/Media`）。
   - 下一步：反编译 `trim_app_center` 看 `saveAuthorizationPaths` 在等待哪类数据（很可能是共享文件夹/用户组 ACL 的配套记录不完整）。

3. **Venus 转码链路未端到端验证**：mediasrv 已识别并启用 Venus，但尚未用真实播放触发转码来确认 `/dev/video0|1` 被占用（`docs/venus-NOTES-20261226.txt` 记录了 12-26 对 Venus HFI 的取证：固件曾停在 SESSION_INIT 之前，属更深层问题；当前的 `gpu enable:true` 只证明编码器被识别，不等于转码一定走硬件）。

4. **fnOS 面板局部功能未验证 / 已知瑕疵**：应用入口图标与权限（`users/groups.permset` 全 0）、RAID、风扇与温度、UPS、快照等；`/etc/passwd` 存在 uid 1000 重复（admin 与 sagit）历史遗留。

5. **6.18 内核的休眠/唤醒未验证**（6.0 时代有 `6.0.0-mi6-suspend1`，6.18 尚未回归验证）。

6. **尚未正式写入真机分区**：所有启动均通过 `fastboot boot` 在 RAM 中完成；`boot-fnos-618-gpu.img` 已备好但按"bug 清零前不刷入"的原则未落盘。

---

## 四、目录结构

```
README.md
docs/
  mi6-debian618-阶段总结-20261227.md    Debian12 + 6.18 阶段总结（WiFi/venus/GPU/Docker）
  mi6-fnos移植-阶段总结-20261228.md     fnOS 移植方案、N1 参考包分析、RAM/TWRP 流程
  venus-NOTES-20261226.txt              Venus 硬解攻关取证（固件队列/寄存器证据）
kernel/
  README.md                             复现构建步骤、产物说明、已知坑
  UPSTREAM_COMMIT.txt                   上游仓库与基线 commit
  build_v13.sh                          #13 内核构建脚本（每一步都可读）
  config-k618-r7                       构建用 base config
  config-6.18.0-mi6-618                /boot 里运行内核实测配置
  msm8998-xiaomi-sagit.dts             设备树源码（运行版）
  msm8998-xiaomi-sagit.dtb             设备树二进制
  patches/0000-local.patch             clk/gdsc/venus 等手工补丁（构建前先打）
  patches/0001-mi6-618-working-tree.patch
                                       编译树相对上游的完整 diff（24 文件，推仓库主体）
  prebuilt/boot-fnos-618-gpu.img       Android boot v0，kernel+dtb+initramfs，fastboot boot 用
  prebuilt/Image.gz                    Image.gz（k618-v14 构建）
  prebuilt/modules.tar.gz              内核模块集合（含 venus 等）
scripts/
  bootimg.py / repack_kernel.py        boot.img 解包/重打包
  check_build.sh                       构建结果自检
  hwmon.sh                             硬解验证：每秒记录 /dev/video0|1 占用与 CPU 占用
  mi6-wifi.service / mi6-wifi-late.timer
fnos/
  README.md                            fnOS 侧现状、修复动作与已知问题
  fix-vol1-mount.sql                   存储空间登记修复（"没有存储空间"）
  device-units-and-configs.tar.gz      设备导出的 mi6-* 单元、mediasrv.conf、fstab
```

---

## 五、安全与回滚

- 设备全程 RAM 运行：`fastboot boot` 不改分区；TWRP 作为救援环境已验证可无按键进入。
- 备份位置（设备）：`/opt/boot-pre-v6/v7/v8.img`、`/data/backup/*`、`/opt/trim-db-backup-20261229.sql`、`/opt/appcenter-backup-20261229.sql`、`/opt/mediasrv.conf.rollback-20261229`。
- WiFi 回滚：`systemctl disable mi6-mss-quiet mi6-wifi-watchdog.timer`，`echo enabled > /sys/class/remoteproc/remoteproc0/recovery`。
- 仓库内**不含**任何 WiFi 密码、SSH 私钥、fnOS 账号口令。

## 六、相关仓库

- [sfxp123/mi6-sagit-kernel](https://github.com/sfxp123/mi6-sagit-kernel) —— 早期 6.18 补丁/设备树/配置归档
- [sfxp123/mi6-ubuntu-mods](https://github.com/sfxp123/mi6-ubuntu-mods) —— Ubuntu 22.04 手机化改造（6.0 内核补丁、Sunshine v4l2m2m）
