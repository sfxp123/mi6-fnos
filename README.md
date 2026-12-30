# 小米 6（sagit）运行飞牛 fnOS · 主线 6.18 内核移植归档

本仓库归档「小米 6（sagit / msm8998）刷入飞牛 fnOS（Debian 12）并换用主线 6.18 内核」这一阶段的**全部可复现材料**：内核改动补丁、构建脚本、构建配置、可烧写产物、fnOS 侧适配文件，以及**已解决 / 未解决清单**。

状态日期：2026-12-30　设备：Xiaomi Mi 6（sagit，序列号 9b99c8a5）

| 项 | 值 |
|---|---|
| 运行内核 | `6.18.0-mi6-618 #13`（2026-12-25 18:20 编译） |
| 根文件系统 | `/dev/sda17` → ext4，18 GB（已缩容，从原 52 GB 分出 sda18） |
| 系统 | Debian 12 + 飞牛 fnOS `trim 1.2.1011`（非官方硬件移植） |
| 数据分区 | `/dev/sda18`（34.6 GB，GPT `fnosdata`）——fnOS 面板真实建池用的空闲分区 |
| 存储池（**fnOS 面板真实创建**） | md0（raid1 单盘，sda18）→ LVM `trim_411b3d4b_e298_4d1e_932c_ea8e6ce698b4` → btrfs，挂 `/vol1` 35 G |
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

复现方式（三条命令即可拿到全部源码）：

```bash
git clone -b qcom-msm8998-6.18.y https://github.com/msm8998-mainline/linux
cd linux && git checkout c061d70            # 基线 commit 见 kernel/UPSTREAM_COMMIT.txt
git apply /path/to/kernel/patches/0001-mi6-618-working-tree.patch
git apply /path/to/kernel/patches/0003-new-source-files.patch
```

**完整源码包（离线备份）**：<https://github.com/sfxp123/mi6-fnos/releases/tag/v6.18.0-mi6-618>
`mi6-fnos-kernel-src-6.18.0-mi6-618.tar.gz`（310 MB）是**已应用全部改动**的最终编译树快照（含 `.config`、`System.map`、`vmlinux.unstripped`，无 `.git`），解压即可 `make`；sha256 `0da76918830c9d85bbde4fb527909deb84785778c78bb578f51909c1ceee912d`。

运行内核 = 基线 `c061d70` + `0001`（24 文件 diff，覆盖 clk、adreno/DPU/DSI、arm-smmu、venus 7 文件、ath10k、sagit 设备树、两个 Makefile 钩子）+ `0003`（新增 `init/mi6_boot_guard.c`、`drivers/misc/mi6_watchdog.c` 两个源文件；`0001` 的 Makefile 已引用它们）。**已实测**：基线上依次打这两个补丁后，26 个文件与 Release 源码包逐字节一致。`0000-local.patch` 是早期实验补丁（相机 IMX386 / 充电器 / a5xx 抢占等），在基线上已打不上、改动也不在运行内核里，仅作存档（详见 `kernel/README.md` 第 2 节）。

### 1.1 完整性清单（2026-12-30 核对）

| 类别 | 仓库里有什么 | 是否完整 |
|---|---|---|
| 设备（整机适配） | 设备侧 55 个单元/脚本/配置原文：`fnos/device-units-and-configs/`（`etc/systemd/system/mi6-*.service` / `*.timer`、`mediasrv.service.d/*`、`modules-load.d/*`、`modprobe.d/*`、`wpa_supplicant/*.example`、`usr/local/sbin/mi6-*`、`usr/local/lib/mi6-*`、`usr/trim/etc/mediasrv.conf`、`fstab`、`mi6-ssh/sshd_config`）；不含 wpa psk / SSH 私钥 | ✅ 完整（密码类文件按约定不入库） |
| 设备树 | `kernel/msm8998-xiaomi-sagit.dts`（运行版，820 行，含 `0001` 的 venus/remoteproc/mdss/dsi/adreno 节点）+ 编译好的 `kernel/msm8998-xiaomi-sagit.dtb`；`msm8998.dtsi` 改动在 `0001` 内 | ✅ 完整 |
| 驱动 / 内核补丁 | `kernel/patches/0001`（24 文件）+ `0003`（2 新文件）+ `0002`（btrfs 模块）；上游基线与 commit 见 `kernel/UPSTREAM_COMMIT.txt`；完整源码树按上述命令可重建（不入库） | ✅ 完整可复现 |
| 内核配置 | `config-6.18.0-mi6-618`（运行版，与设备 `/proc/config.gz` 差 3 项）、`-with-btrfs`、`-with-btrfs-md`、`config-k618-r7` | ✅ 完整 |
| 内核产物 / 模块 | `kernel/prebuilt/`：`boot-fnos-618-gpu.img`、`Image.gz`、`modules.tar.gz`、`btrfs-modules`、`md-modules`、`dtb` | ✅ 完整 |
| 固件（/lib/firmware） | 不入库（193 MB）；清单与 sha256 见 `fnos/FIRMWARE.md`（ath10k WCN3990 `hw1.0`、venus-4.4、msm8998/xiaomi 的 SLPI/ADSP/MPSS/zap、a5xx fw） | ⚠️ 只留清单，需从原机拷贝 |
| 实现文档 | WiFi：`fnos/WIFI.md`；GPU/硬解：`fnos/GPU-HWDECODE.md`；fnOS 侧：`fnos/README.md`；内核：`kernel/README.md` | ✅ 已写清（本次补齐） |

**fnOS 侧补丁包（2026-12-30）**：<https://github.com/sfxp123/mi6-fnos/releases/tag/trimacl-shim-20261230>
`mi6-fnos-trimacl-shim-20261230.tar.gz` —— trim ACL 兼容 shim 的源码、aarch64 产物、安装/回退脚本、两个 App 的 `service-setup`、mediasrv venus drop-in。

---

## 二、已解决（已实测验证）

### 内核 / 硬件（6.18.0-mi6-618）

1. **主线 6.18 内核启动**：msm8998-mainline 源码树 + 定制 patch，UFS 根分区 `/dev/sda17` 正常挂载，8 核 5.5 G 内存。
2. **显示**：DSI 面板点亮、方向旋转、DPMS 亮屏（解决"背光亮但黑屏"）。
3. **GPU**：adreno + freedreno 正常，`/dev/dri/card0` + `renderD128`，`GL_RENDERER: FD540`、`OpenGL ES 3.1 Mesa 25.0.7`，glmark2 845–1239 FPS。
4. **WiFi**：`ath10k_snoc` + WCN3990 可用。根因链为 MPSS `dog_hb` 周期性崩溃 → remoteproc 重启 → QRTR 传输被拆 → ath10k 判固件崩溃。修复：`mi6-mss-quiet.service` 尽早禁用 recovery、固定 MAC `4c:49:e3:5a:0b:50`、关省电、watchdog 双目标探活。冷启动约 28 s 可用，公网 ping 10/10、~25 ms，长时间稳定。**完整实现机制（单元/脚本/时序/自愈/回滚/固件）见 [`fnos/WIFI.md`](fnos/WIFI.md)**。
   - **2026-12-29 开机 WiFi 不稳的根因**：`/etc/modules-load.d/mi6-wifi.conf` 里的 `ath10k_snoc` 在 11.8 s 被 `systemd-modules-load` 加载，早于 MPSS 固件 13.0 s 启动完成 → ath10k 的 QMI probe 卡住、`wlan0` 从未出现；29 s MPSS `dog_hb` 崩溃时 recovery 已被 `mi6-mss-quiet` 禁用，MPSS 停在 crashed，wlan0 永久消失（表现像“死机/反复重启”）。修法：从 `modules-load.d/mi6-wifi.conf` 去掉 `ath10k_snoc`，由 `mi6-wifi.service` 的 `ExecStartPre` 等到 `4080000.remoteproc` 处于 `running` 且 `recovery=disabled` 后再 `modprobe ath10k_snoc`；同时 `ExecStartPost` 补上默认路由。冷启动实测：14.3 s QMI chip_id 正常、21.3 s 关联成功、IP/路由就绪，开机 6 分钟内无 `dog_hb`。配置见 `scripts/mi6-wifi.service`、`scripts/mi6-wifi-modules-load.conf`（设备备份 `/opt/mi6-wifi-backup-20261229/`）。
   - **数据面静默失效**：`wlan0` 仍显示已关联+有 IP，但 ARP FAILED/ICMP 全丢（ath10k 偶发 `failed to extract amsdu: -11` 后重连但 wpa 不重协商）。自愈靠两个 timer：`mi6-wifi-ps.timer`（每 10 s `iw set power_save off`）与 `mi6-wifi-watchdog.timer`（每 30 s 探网关/公网，失败则 `wpa_cli reassociate`）。**这两个 timer 被 disable 时就会出现“WiFi 又连不上”**——重装/重写 `mi6-wifi.service` 后务必 `systemctl enable --now mi6-wifi-ps.timer mi6-wifi-watchdog.timer`。
5. **Venus 硬件编解码设备**：`/dev/video0`（encoder）、`/dev/video1`（decoder）注册成功，支持 H264/HEVC/VP9/VP8/MPEG2/MPEG4/VC1/H263/XVID。早启动会因 `core_clks_enable` 返回 `-16` 失败，用 `mi6-venus.service` 晚加载 + 重试（20 次 / 2 s）解决。**GPU 与影视硬解的实现机制、当前软解原因、再试硬解步骤见 [`fnos/GPU-HWDECODE.md`](fnos/GPU-HWDECODE.md)**。
6. **Docker**：补齐 netfilter 模块（`NETFILTER_XTABLES_LEGACY` 需 `make syncconfig`），`iptables-legacy` 后端，bridge `172.17.0.0/16` 正常。
7. **btrfs 内核模块已补齐（2026-12-29）**：为 6.18.0-mi6-618 编译并安装 `btrfs.ko` 及全部依赖（`raid6_pq`、`xor`/`xor_neon`、`zstd_compress`、`zlib_deflate`、`blake2b_generic`、`xxhash_generic`，`lzo` 原有），已 `mkfs.btrfs` + 挂载 + 写入 + 卸载重挂读取全部通过；`modprobe btrfs` 依赖链正常，`/etc/modules-load.d/mi6-btrfs.conf` 开机自动加载。
   - 注意：为保持运行内核符号 CRC 不变（避免重刷 boot.img），**未启用** `CONFIG_BLK_CGROUP_PUNT_BIO`，改用补丁 `patches/0002-btrfs-module-without-blkcg-punt.patch`（Kconfig 去掉 select + `bio.c` 直接 `submit_bio`）。`raid6_pq` 在 6.18 上加载正常（6.0 时代死机问题未复现）。
   - 产物：`kernel/prebuilt/btrfs-modules-6.18.0-mi6-618.tar.gz`，配置：`kernel/config-6.18.0-mi6-618-with-btrfs`。
8. **无按键运维链路**：USB ECM `10.55.0.1` + SSH 2022（key-only），`systemctl reboot bootloader` 与 TWRP/OEM fastboot boot 均可无按键进入，固件只通过 `fastboot boot` 在 RAM 运行，**未改写任何分区**。
9. **MD 内核模块补齐（2026-12-29）**：fnOS 面板建存储池后端用 `mdadm` 建 Basic（单盘 RAID1），需要 `md_mod`/`raid1`/`linear`/`raid0`。已用 `scripts/config --module BLK_DEV_MD --enable MD_BITMAP --enable MD_LLBITMAP --module MD_RAID1 --module MD_LINEAR --module MD_RAID0` 编出模块并安装到 `/lib/modules/6.18.0-mi6-618/kernel/drivers/md/`，`/etc/modules-load.d/mi6-md.conf` 开机自动加载；产物 `kernel/prebuilt/md-modules-6.18.0-mi6-618.tar.gz`，配置 `kernel/config-6.18.0-mi6-618-with-btrfs-md`。
10. **根分区缩容 + 新增数据分区**：TWRP 下清理 sda17 上遗留的旧 Ubuntu 根目录/旧 fnOS 根 `/opt/fnos-root`/`/opt/fnos-storage.img`，`e2fsck`+`resize2fs` 后 `sfdisk` 把 sda17 缩到 18 G、新增 `sda18`（start 4833280，34.6 G，GPT `fnosdata`）；两次重启正常。GPT 备份：设备 `/opt/sda-gpt-20261229.bak`、仓库 `sda-gpt-20261229.bak`。
11. **fnOS 面板真实建池成功并重启自动装配（2026-12-29）**：在浏览器登录面板走完「系统设置→存储空间管理→创建存储空间」（Btrfs / 选 sda / Basic / admin / 密码 → 开始格式化），后端在 sda18 上建 md0 + LVM + btrfs，`trim.mount` 表写入 `uuid=trim_411b3d4b_e298_4d1e_932c_ea8e6ce698b4-0`，挂载 `/vol1`（35 G，子卷 1000）。重启后 md0、`/vol1` 均自动装配挂载。
   - **关键坑 1**：`trim_open_gateway` 未启动时建池向导报 errno 266240（前端“该App未安装或未启动”），`systemctl enable --now trim_open_gateway` 解决。
   - **关键坑 2**：重启后 md0 装配失败 `invalid bitmap file superblock`——fnOS 自带新版 mdadm 写出的内部 bitmap 是 lockless 格式（`0x02020206`），6.18 内核 `md-llbitmap` 只认 `version=6`。修复：`mdadm --assemble --update=no-bitmap /dev/md0 /dev/sda18` 去掉内部 bitmap（持久化改盘），之后 `--scan`/开机自动装配正常。
   - **关键坑 3**：`trim_init.service` 此前被 disable（早期 loop 方案遗留），导致 `/vol1` 不自动挂载；`systemctl enable trim_init` 后由 fnOS 自己挂载 `/vol1`。
   - 旧 `/opt/fnos-vol1.img`（10 G loop 镜像）已停用并删除，测试视频已迁到 `/vol1/1000`。

### fnOS（trim 1.2.1011）

12. **面板可用**：`nginx` + `trim_*` 服务、PostgreSQL 15、`network_service`、`accountsrv`、`trim_license` 等启动正常，5666 可登录、可进初始化向导。
13. **应用中心可用（早期曾靠手工登记）**：早期 `mount` 表为空导致 `sysinfo_service` 报 `Failed to check storage states, ret:9`、应用中心 `Code 20001`，曾用 `fnos/fix-vol1-mount.sql` 手工 INSERT 绕过；现在 `mount` 表由 fnOS 真实建池写入，`appcenter-cli install trim.media -v 1` 已正常安装。
14. **影视应用安装运行**：`trim.media 0.9.9` 状态 running，媒体服务 `trim-media` 监听 8005。
15. **mediasrv 硬解开关真正生效**：`/usr/trim/etc/mediasrv.conf` 必须写完整结构才会被接受：
    `gpu.selectedGpuList:[{"sequence":1,"vendorId":65535,"deviceId":0}]`（Generic V4L2 设备标识）。
    日志验证：`v4l2 mem2mem in working, decoder '/dev/video1', encoder '/dev/video0'` + `gpu enable: true, selected sequence list: [1]`。
16. **共享文件夹与应用授权打通**：手工建立 `/vol1/Media` 共享文件夹（`trim.fileshare` + POSIX ACL），并给影视（uid 994）授权；影视"添加媒体库"界面已能列出并选中文件夹。
17. **「网络设置」「SSH」页面不可用已修（2026-12-29）**：根因是 `/etc/systemd/system/network_service.service` 被 mask 成 `/dev/null`（早期移植遗留），`/run/trim_app_cgi/network` 套接字缺失，面板 `appcgi.network.net.list` 请求 30s 超时。恢复单元（`ExecStart=/usr/trim/bin/network_service`）并 `systemctl enable --now network_service` 后套接字恢复、页面可用。备份：设备 `/opt/network_service.service.masked-20261227`。
18. **trim ACL 兼容 shim（2026-12-30，关键补丁）**：主线 6.18 没有 fnOS 的 trim-acl（`system.trim_acl` xattr + 魔术 dirfd `faccessat` 协议），凡链接 `libtrimacl`/`libnperm` 的进程一碰权限即失败（`errno 95` / `bad file number`）。
    用单文件 `LD_PRELOAD` shim 在用户态翻译 xattr 命名空间（`system.trim*`→`user.trim*`）并模拟 `-21586/-21582/-21576/-21575` 魔术 dirfd，**不改内核**。
    已覆盖 17 个 systemd 单元（trim_main / trim_app_center / trim_upload / filestor_service / mediasrv / smbd …）+ trim.photos、trim.media 两个 App 的 `service-setup`。
    源码/安装脚本/产物：[`fnos/trim-acl-shim/`](fnos/trim-acl-shim/)，Release `trimacl-shim-20261230`。
19. **网页上传 / 应用授权恢复正常（2026-12-30）**：shim 生效后 `POST /app-center/v2/config/app/authorization-path` 由 500+panic 变为 **200**，`/vol1/1000/视频` 写入 `user.trim_acl`，`trim_upload`/`filestor_service`/`trim.photos` 的 ACL 判定不再报 `hasFileWriteAccess`；`trim-media` 的 `GET /v/api/v1/server/getAppAuthorizedDir` 能返回授权目录。
20. **影视播放可用（2026-12-30，CPU 软解）**：由设备使用者自行绕通。当前软解由两把锁保证：`mediasrv.conf` 为 `gpu.enable=false` / `selectedGpuSequence=0`，且 `mediasrv.service.d/zz-no-venus-gpu.conf` 用 `InaccessiblePaths=/dev/video0 /dev/video1` 把 Venus 节点从 mediasrv 的 namespace 里隐藏。硬解参数、日志口径与再试硬解的操作路径见 [`fnos/GPU-HWDECODE.md`](fnos/GPU-HWDECODE.md) 与 `fnos/README.md` 第四节。
21. **FN Connect 正常使用（2026-12-30）**：面板远程访问（fnOS 官方中转）已可用，无需公网端口映射。

---

## 三、未解决（当前阻塞点）

1. **存储空间：内核与建池已打通，仅剩“新卷里旧应用数据缺失”的收尾**
   - 已打通：btrfs + md 模块补齐（第 7、9 条）→ sda17 缩容 + sda18 空闲分区（第 10 条）→ 面板向导真实建池成功、重启后 md0 与 `/vol1` 自动装配挂载（第 11 条）。当前 `/vol1` 是 md0 上 LVM+btrfs（35 G），非 loop 镜像。
   - 残余：旧 `/opt/fnos-vol1.img`（已删）里的 docker/应用元数据未迁移，旧 `/vol1/Media` 共享文件夹记录与新卷 `/vol1/1000/视频` 不一致；影视等应用需按新路径重新授权/建媒体库。
   - 已知瑕疵：md0 的 lockless bitmap 被 `--update=no-bitmap` 去掉（该尺寸单盘阵列无需 bitmap）；`vol1.mount` 曾被 mask 现已 unmask，目前由 `trim_init.service` 挂 `/vol1`。

2. **影视「建媒体库」API 仍被服务端判权拒绝**（当前唯一硬阻塞）
   - 现象：界面能选目录；直接调 `PUT /v/api/v1/mdb/create` 返回 `{"code":-5,"msg":"Permission Error"}`。
   - 已排除：授权目录（appcenter 已返回 `list=[/vol1/1000/视频], perm=1`）、trim-acl（xattr 已落盘、`check_perm` 语义正确）。
   - 证据：strace `trim-media` 收到请求后只做 `faccessat(AT_FDCWD,"/vol1/1000/视频",F_OK)=0`，向 rpc_broker 取
     `GET /rpc/v1/sysconfig/app/auth-path?appName=trim.media&notCheckPermission=true` 并正常拿到目录列表，
     **此后没有任何失败的文件系统调用**就直接返回 -5 → 卡点在影视自身判权分支（`user_permission`/`user_source`/媒体库权限模型）。
   - 影响面：仅是「建库」这一步；播放已由使用者用其它方式绕通（见第 20 条）。

3. **硬解（Venus 转码）未端到端验证**：mediasrv 能识别并启用 Venus（`gpu enable: true, selected sequence list: [1]`），
   但当前实际播放走 CPU 软解（`gpu.enable=false`）。`docs/venus-NOTES-20261226.txt` 记录了 12-26 对 Venus HFI 的取证：
   固件曾停在 SESSION_INIT 之前，属更深层问题；`gpu enable:true` 只证明编解码器被识别，不等于转码走硬件。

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
  msm8998-xiaomi-sagit.dts             设备树源码（运行版，含 0001 改动，820 行）
  msm8998-xiaomi-sagit.dtb             设备树二进制
  patches/0001-mi6-618-working-tree.patch
                                       相对上游基线的 24 文件 diff（运行内核主体）
  patches/0003-new-source-files.patch  新增 init/mi6_boot_guard.c、drivers/misc/mi6_watchdog.c
  patches/0002-btrfs-module-without-blkcg-punt.patch
                                       追加 btrfs 模块用（-p0，相对 fs/）
  patches/0000-local.patch             早期实验补丁存档（相机/充电器/a5xx 抢占，未进运行内核）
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
  WIFI.md                              ★ WiFi（WCN3990）完整实现：单元分工/时序/自愈/回滚
  GPU-HWDECODE.md                      ★ GPU 与 Venus 硬解实现：当前软解机制、日志口径、再试硬解步骤
  FIRMWARE.md                          /lib/firmware 固件清单与 sha256（固件本身不入库）
  fix-vol1-mount.sql                   存储空间登记修复（"没有存储空间"）
  device-units-and-configs/            设备导出的全部单元/脚本/配置（55 文件，路径与设备一致）
  trim-acl-shim/                       ★ trim ACL 用户态兼容 shim（上传/授权/共享的公共根因）
    README.md                          原理、魔术 dirfd 表、安装/回退、验证、已知限制
    src/trim_acl_shim.c                单文件源码（xattr 翻译 + acl_check + dirfd 模拟）
    dist/libtrim_acl_shim.so           已编译 aarch64 产物
    build.sh / install.sh              设备上编译 / 安装（17 个 drop-in + 2 个 App 启动脚本）
    service-setup/*.service-setup      已注入 LD_PRELOAD 的 photos/media 启动脚本
    systemd/mediasrv-mi6-venus.conf    mediasrv 依赖 venus（硬解时用）
```

---

## 五、安全与回滚

- 设备全程 RAM 运行：`fastboot boot` 不改分区；TWRP 作为救援环境已验证可无按键进入。
- trim ACL shim 回退：`cd fnos/trim-acl-shim && bash install.sh --rollback`（删除 drop-in 并还原两个 App 的 `service-setup`），原始文件在设备 `/opt/shim-backup-20261230/`。
- 备份位置（设备）：`/opt/boot-pre-v6/v7/v8.img`、`/data/backup/*`、`/opt/trim-db-backup-20261229.sql`、`/opt/appcenter-backup-20261229.sql`、`/opt/mediasrv.conf.rollback-20261229`、`/opt/shim-backup-20261230/`。
- WiFi 回滚：`systemctl disable --now mi6-wifi mi6-wifi-ps.timer mi6-wifi-watchdog.timer mi6-mss-quiet`，`echo enabled > /sys/class/remoteproc/remoteproc1/recovery`（MPSS 是 remoteproc1；详见 `fnos/WIFI.md` 第 5 节）。
- 硬解回滚：恢复 `mediasrv.service.d/zz-no-venus-gpu.conf` 与 `gpu.enable=false`，`systemctl daemon-reload && systemctl restart mediasrv`（详见 `fnos/GPU-HWDECODE.md` 第 5 节）。
- 仓库内**不含**任何 WiFi 密码、SSH 私钥、fnOS 账号口令、面板 token。

## 六、相关仓库

- [sfxp123/mi6-sagit-kernel](https://github.com/sfxp123/mi6-sagit-kernel) —— 早期 6.18 补丁/设备树/配置归档
- [sfxp123/mi6-ubuntu-mods](https://github.com/sfxp123/mi6-ubuntu-mods) —— Ubuntu 22.04 手机化改造（6.0 内核补丁、Sunshine v4l2m2m）
