# fnOS（trim 1.2.1011）在小米 6 上的现状

基础系统：Debian 12（bookworm）+ 飞牛 fnOS 组件（`trim 1.2.1011`，非官方镜像方式安装）。
根分区 `/dev/sda17`（ext4，52 G），存储池为镜像文件伪装的 `/vol1`。

## 一、存储空间（**未解决，当前仅为绕过**）

**现象**：应用中心安装任何应用提示"没有存储空间"；系统设置里也无法添加存储。

**根因**：PostgreSQL `trim` 库的 `mount` 表为空，`/vol1` 从未登记为 fnOS 存储空间，导致

- `sysinfo_service.log`：`Failed to check storage states, ret:9!`、`OnGetAllVolsInfo, failed to get vol info, id=1, ret:-1`
- 应用中心：`Code 20001`

**已做的绕过**：`fix-vol1-mount.sql` + `systemctl restart sysinfo_service`，报错清零，`appcenter-cli install trim.media -v 1` 可安装。

**为什么不算解决**：

- fnOS 面板「添加存储空间」依旧不可用，无法新建/扩容/管理存储池、快照、RAID；
- `/vol1` 是 `/opt/fnos-vol1.img`（10 G ext4 镜像文件），由 `mi6-vol1.service` 用 `losetup` + `mount` 手工拉起，`/etc/fstab` 中为 `noauto`，系统自带 `vol1.mount` 已 mask；`trim.mount` 的记录是手工 INSERT 的，并非 fnOS 正常建池产物；
- 直接障碍：6.18 内核没有编译 btrfs，而 fnOS 建池流程依赖 `mkfs.btrfs`。

**待办**：6.18 内核的 btrfs 及依赖模块已补齐并验证（见主 README“已解决”第 7 条，`config-6.18.0-mi6-618-with-btrfs`）；但 fnOS 面板建池/管理流程仍未打通，需要空闲块设备或分区（eMMC 分区已全部分配）。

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
