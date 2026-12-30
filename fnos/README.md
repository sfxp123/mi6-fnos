# fnOS（trim 1.2.1011）在小米 6 上的现状

基础系统：Debian 12（bookworm）+ 飞牛 fnOS 组件（`trim 1.2.1011`，非官方镜像方式安装）。
根分区 `/dev/sda17`（ext4，18 G，2026-12-29 缩容），数据分区 `/dev/sda18`（34.6 G），`/vol1` 为 fnOS 面板真实创建的存储池。

## 一、存储空间（2026-12-29 已打通：面板真实建池 + 重启自动装配）

**历史现象**：应用中心安装任何应用提示"没有存储空间"；系统设置里也无法添加存储。

**历史根因**：PostgreSQL `trim` 库的 `mount` 表为空，`/vol1` 从未登记为 fnOS 存储空间，导致

- `sysinfo_service.log`：`Failed to check storage states, ret:9!`、`OnGetAllVolsInfo, failed to get vol info, id=1, ret:-1`
- 应用中心：`Code 20001`

**早期绕过**（现已由真实建池取代）：`fix-vol1-mount.sql` + `systemctl restart sysinfo_service`，报错清零，`appcenter-cli install trim.media -v 1` 可安装。

**2026-12-29 真实打通步骤**：

1. 内核侧补齐 `btrfs` 模块及依赖（主 README 第 7 条）与 `md_mod`/`raid1`/`linear`/`raid0`（第 9 条）；
2. TWRP 下清理旧 Ubuntu 根目录与 `/opt/fnos-root`、`/opt/fnos-storage.img`，`e2fsck`+`resize2fs` 缩 sda17，`sfdisk` 新增 `sda18`（GPT `fnosdata`，start 4833280）；
3. `systemctl enable --now trim_open_gateway`（否则建池向导报 errno 266240 “该App未安装或未启动”）；
4. 浏览器登录面板：系统设置→存储空间管理→创建存储空间→文件系统 Btrfs→选 sda→Basic→admin→密码→开始格式化。后端在 sda18 建 `md0`（raid1 单盘）+ LVM `trim_411b3d4b_e298_4d1e_932c_ea8e6ce698b4` + btrfs，`trim.mount` 写入真实行；
5. `mdadm --assemble --update=no-bitmap /dev/md0 /dev/sda18` 去掉 fnOS 新版 mdadm 写的 lockless bitmap（`0x02020206`，6.18 内核 `md-llbitmap` 只认 `version=6`，否则重启后 `invalid bitmap file superblock`）；
6. `systemctl enable trim_init`（此前被早期 loop 方案 disable，导致 `/vol1` 不自动挂载）；`/etc/fstab` 清掉 `/opt/fnos-vol1.img` 残留行；
7. 重启验证：md0 active、`/dev/mapper/trim_...-0` 挂 `/vol1`（35 G btrfs，子卷 1000）、`trim_init`/`trim_main`/`trim_open_gateway` active。

**残余收尾**：旧 `/opt/fnos-vol1.img`（10 G loop 镜像）已删，其 docker/应用元数据未迁；旧 `/vol1/Media` 共享文件夹记录与新卷 `/vol1/1000/视频` 不一致，影视需按新路径重新授权/建媒体库。

## 二、trim ACL 兼容 shim（2026-12-30；网页上传/授权/共享的公共根因）

详见 [trim-acl-shim/README.md](trim-acl-shim/README.md)。一句话：主线 6.18 没有 fnOS 的 trim-acl
（`system.trim_acl` xattr + 魔术 dirfd `faccessat` 协议），凡链接 `libtrimacl`/`libnperm` 的功能都会失败。
用 `LD_PRELOAD` 的 `libtrim_acl_shim.so` 在用户态翻译 xattr 命名空间并模拟魔术 dirfd，**不改内核**。

已覆盖 17 个 systemd 单元（trim_main / trim_app_center / trim_upload / filestor_service / mediasrv / smbd …）
以及 trim.photos、trim.media 两个 App 的启动脚本。

实测：

- 应用中心保存授权目录：`POST /app-center/v2/config/app/authorization-path` → **200**（此前 500 + panic），
  `/vol1/1000/视频` 写入 `user.trim_acl`（allow admin rwx），error.log 的 `bad file number` 不再新增；
- `trim-media` 的 `GET /v/api/v1/server/getAppAuthorizedDir` 能返回授权目录（此前超时/为空）；
- 网页上传路径（trim_upload / filestor / trim.photos）的 ACL 判定不再报 `hasFileWriteAccess`。

## 三、影视（trim.media 0.9.9）

- 安装/启动正常，后端 `trim-media` 监听 8005，数据库在 `/usr/local/apps/@appdata/trim.media/database/`。
- 授权目录已打通（见上节），影视界面可列出 `/vol1/1000/视频`。
- **播放：已由使用者自行绕通，走 CPU 软解**（`mediasrv.conf` 中 `gpu.enable=false`、`selectedGpuSequence=0`）。
  性能/功耗按软解预期；硬解参数保留在下一节，供后续实验。
- **遗留**：`PUT /v/api/v1/mdb/create`（建媒体库）仍返回 `{"code":-5,"msg":"Permission Error"}`。
  strace 证明 trim-media 在拿到 `GET /rpc/v1/sysconfig/app/auth-path?...&notCheckPermission=true`
  的正确返回（`list=[/vol1/1000/视频]`）后**没有再发生任何失败的文件系统调用**就直接返回 -5，
  因此卡点不在 trim-acl，而在影视自身的判权分支，待后续逆向确认。
- 相关表：`appcenter.app_authorization_path(app_id,path)`、`appcenter.app_user_authorization_path(...)`、
  `trim.fileshare(...)`、`trimmedia.db` 的 `user` / `user_permission` / `user_source`。

## 四、mediasrv 硬解参数（保留，当前实际用软解）

> 完整机制（GPU 驱动、Venus 节点/固件/内核改动、日志口径、再试硬解的步骤与回滚）见 [`GPU-HWDECODE.md`](GPU-HWDECODE.md)。
> 当前软解有**两把锁**：下面的 `gpu.enable=false` / `selectedGpuSequence=0`，以及 `mediasrv.service.d/zz-no-venus-gpu.conf` 的 `InaccessiblePaths=/dev/video0 /dev/video1`。

**当前生效配置**（软解）：

```json
{"cpu":{"allowDecoding":true},
 "cache":"/vol1/mediasrv.transcode",
 "gpu":{"enable":false,"selectedGpuSequence":0,
        "selectedGpuList":[{"sequence":1,"vendorId":65535,"deviceId":0}]}}
```

**硬解验证过的配置**（想再试硬解时改回去）：

```json
{"cpu":{"allowDecoding":true},
 "cache":"/vol1/mediasrv.transcode",
 "gpu":{"enable":true,"selectedGpuSequence":1,
        "selectedGpuList":[{"sequence":1,"vendorId":65535,"deviceId":0}]}}
```

要点：

- 只写 `gpu.enable=true` 会被启动流程回写为 `false`；`selectedGpuList` 必须是含 `vendorId/deviceId/sequence` 的对象数组。
- Generic V4L2（Qualcomm Venus）的标识为 `vendorId=65535, deviceId=0`。
- 硬解被识别时的日志（已实测出现过）：

```
v4l2 mem2mem in working, decoder '/dev/video1', encoder '/dev/video0', dec 0x7f, enc 0x37
gpu in working, device_id 0, device 'Mem2Mem Video Codec', vendor 'Generic V4L2', card_path '/dev/video0'
gpu enable: true, selected sequence list: [1]
```

- `mediasrv` 需要 venus 先加载：`/etc/systemd/system/mediasrv.service.d/mi6-venus.conf`
  （`After=` / `Wants=mi6-venus.service`，归档在 `trim-acl-shim/systemd/`）。
- Venus v4l2 同一时刻只允许一个进程打开；调硬解时先关掉面板里的「硬件加速」，避免与 mediasrv 抢占。
- 监控脚本 `../scripts/hwmon.sh`，或 `tail -F /usr/trim/logs/mediasrv.log` 观察 `gpu enable` 行。

## 五、共享文件夹与授权

- 共享文件夹：`/vol1/Media`（`trim.fileshare` 一行），另有面板真实目录 `/vol1/1000/视频`。
- 影视授权：`appcenter.app_authorization_path` / `authorization-paths` 接口
  已能保存 `/vol1/1000/视频`（`perm=1`，`status=0`），ACL 由 shim 落到 `user.trim_acl`。
- 旧的「保存授权 500 + appcenter panic」已随 shim 消失；剩下的只是影视自身建媒体库的判断（见第三节）。

## 六、归档文件

`device-units-and-configs/`（设备导出原文，目录结构与设备 `/` 下一致；2026-12-30 补齐为全部 55 个文件）：

| 文件 | 作用 |
|---|---|
| `etc/systemd/system/mi6-venus.service` | Venus 晚加载 + 重试（绕 `-16` EBUSY） |
| `etc/systemd/system/mediasrv.service.d/{mi6-venus,trimacl-compat,zz-no-venus-gpu}.conf` | mediasrv 依赖 venus / LD_PRELOAD shim / 隐藏 `/dev/video0`、`/dev/video1`（软解原因） |
| `etc/systemd/system/mi6-mss-quiet.service` | 关闭 MPSS remoteproc 自动恢复，止住 WiFi 崩溃循环 |
| `etc/systemd/system/mi6-wifi*.service/.timer` | WiFi 连接、IP 兜底、省电、watchdog（含未启用的 late.timer/ip.service） |
| `etc/modules-load.d/mi6-{wifi,gpu,btrfs,md,loop}.conf`、`etc/modprobe.d/mi6-{nobt,blacklist-pdm}.conf` | 模块加载/屏蔽（`ath10k_snoc` 被屏蔽、由 mi6-wifi.service 显式加载） |
| `etc/systemd/system/mi6-{boot-ok,boot-reason,guard-bite,guard-ok,ok-boot,diag,devwatch,sshd,usb-gadget,usb-net,charger-data-mode,debug-telnet,network-screen-key,modem-halt,net-fallback,wifi-debug}.service` | 启动守卫、诊断、USB 网络、SSH、充电/数据仲裁等（多数 enabled，`boot-ok`/`devwatch`/`guard-ok`/`ok-boot` 为 disabled 的旧件） |
| `usr/local/sbin/mi6-*`、`usr/local/lib/mi6-*` | 上述单元调用的脚本（含未启用的 `mi6-wifi-guard`） |
| `etc/mi6-ssh/sshd_config` | 管理用 sshd（2022，key-only，无 PAM；`authorized_keys` 不入库） |
| `etc/wpa_supplicant/wpa_supplicant-wlan0.conf.example` | WiFi 配置模板（真实文件含 psk，不入库） |
| `opt/mi6-diag/hwmon.sh` | 硬解监控（记录 `/dev/video0`、`/dev/video1` 占用） |
| `usr/trim/etc/mediasrv.conf` | 当前生效配置（`gpu.enable=false`，软解） |
| `opt/mediasrv.conf.rollback-20261229` | 原始配置备份 |
| `etc/fstab` | 现行极简 fstab（`/vol1` 由 fnOS `trim_init` 挂载，不再有 loop 记录） |
| `etc/systemd/system/mi6-vol1.service` | **过时遗留**：仍描述 `losetup /opt/fnos-vol1.img`（旧 loop 方案），已 disabled，现行 `/vol1` 由 `trim_init` 挂载 |

WiFi 与 GPU/硬解的完整实现说明另见 [`WIFI.md`](WIFI.md)、[`GPU-HWDECODE.md`](GPU-HWDECODE.md)，固件清单见 [`FIRMWARE.md`](FIRMWARE.md)。

## 七、备份位置（设备上）

- `/opt/trim-db-backup-20261229.sql`（`pg_dump trim`）
- `/opt/appcenter-backup-20261229.sql`（`pg_dump appcenter`）
- `/opt/mediasrv.conf.rollback-20261229`
- `/opt/shim-backup-20261230/`（shim 安装前的 so / drop-in / service-setup 原文件）
- `/data/backup/`（面板配置与数据库全量）
