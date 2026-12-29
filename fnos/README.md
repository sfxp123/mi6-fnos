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

## 二、影视（trim.media 0.9.9）

- 安装/启动正常（`appcenter-cli list` → running），后端 `trim-media` 监听 8005，SQLite 数据库在 `/usr/local/apps/@appdata/trim.media/database/`。
- **阻塞**：添加媒体库时点"添加"无反应。
  - 前端实际调用 `POST /app-center/v1/config` → 500；
  - `trim_app_center` panic：`ConfigAppService.saveAuthorizationPaths` @ `app/core/service/appconfig.go:208`；
  - 已试过并排除：授权列表为空（插入 `appcenter.app_authorization_path` 后界面可选文件夹）、缺少共享文件夹（已建 `/vol1/Media` 并登记 `trim.fileshare` + ACL）。
- 相关表：`appcenter.app_authorization_path(app_id,path)`、`appcenter.app_user_authorization_path(app_id,uid,path,perm,trimacl_perm)`、`trim.fileshare(id,path,name,uid,share_id)`。

## 三、mediasrv 硬解配置（已生效）

文件：`/usr/trim/etc/mediasrv.conf`

```json
{"cpu":{"allowDecoding":true},
 "cache":"/vol1/mediasrv.transcode",
 "gpu":{"enable":true,"selectedGpuSequence":1,
        "selectedGpuList":[{"sequence":1,"vendorId":65535,"deviceId":0}]}}
```

要点：

- 只写 `gpu.enable=true` 会被启动流程回写为 `false`；`selectedGpuList` 必须是与 `vendorId/deviceId/sequence` 的对象数组。
- Generic V4L2（Qualcomm Venus）的标识为 `vendorId=65535, deviceId=0`。
- 生效日志：

```
v4l2 mem2mem in working, decoder '/dev/video1', encoder '/dev/video0', dec 0x7f, enc 0x37
gpu in working, device_id 0, device 'Mem2Mem Video Codec', vendor 'Generic V4L2', card_path '/dev/video0'
gpu enable: true, selected sequence list: [1]
```

- 回滚备份：`/opt/mediasrv.conf.rollback-20261229`（`gpu.enable=false`、cache 在 `/tmp`）。
- 注意：Venus v4l2 设备同一时刻只允许一个进程打开，调试硬解时请关闭 fnOS「硬件加速」开关，避免与 mediasrv 抢占。
- 端到端（真实播放触发转码）尚未验证，监控脚本见 `../scripts/hwmon.sh`（同时可 `tail -F /usr/trim/logs/mediasrv.log`）。

## 四、共享文件夹与授权（已建立，仍有阻塞）

- 共享文件夹：`/vol1/Media`（`trim.fileshare` 一行，`share_id=eb4bf977f00d48359b105829fd510803`），内含测试视频 `hwtest_720p.mp4`；ACL：`user:admin:rwx`、`user:trim-media:r-x`、`group:Users:r-x`。
- 影视授权：`appcenter.app_authorization_path` 一行 `app_id=1, path=/vol1/Media`。
- 现状：影视界面已能列出并选中该文件夹，但保存时触发上面的 appcenter panic。

## 五、归档文件

`device-units-and-configs.tar.gz`（绝对路径打包，解包后位于 `etc/`、`opt/`、`usr/` 下）：

| 文件 | 作用 |
|---|---|
| `/etc/systemd/system/mi6-venus.service` | Venus 晚加载 + 重试（绕 `-16` EBUSY） |
| `/etc/systemd/system/mi6-vol1.service` | `losetup` + `mount` 拉起 `/opt/fnos-vol1.img` |
| `/etc/systemd/system/mi6-mss-quiet.service` | 关闭 MPSS remoteproc 自动恢复，止住 WiFi 崩溃循环 |
| `/etc/systemd/system/mi6-wifi*.service/.timer` | WiFi 连接、IP、省电、watchdog |
| `/opt/mi6-diag/hwmon.sh` | 硬解监控（记录 `/dev/video0|1` 占用） |
| `/usr/trim/etc/mediasrv.conf` | 当前生效的硬解配置 |
| `/opt/mediasrv.conf.rollback-20261229` | 原始配置备份 |
| `/etc/fstab` | 含 `/vol1` 的 `noauto` 记录 |

## 六、备份位置（设备上）

- `/opt/trim-db-backup-20261229.sql`（`pg_dump trim`）
- `/opt/appcenter-backup-20261229.sql`（`pg_dump appcenter`）
- `/opt/mediasrv.conf.rollback-20261229`
- `/data/backup/`（面板配置与数据库全量）
