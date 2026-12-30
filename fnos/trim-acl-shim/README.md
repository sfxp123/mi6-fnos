# trim ACL 兼容 shim（主线内核跑 fnOS 的关键补丁）

小米 6 上跑的是主线 6.18 内核，而 fnOS（trim 1.2.1011）的文件权限体系依赖 **trim-acl**：
内核 `fs/trimacl` + `system.trim_acl` xattr + 一组**魔术 dirfd** 的 `faccessat()` 协议。
主线内核两者都没有，结果是「能装、能跑，但一碰权限就废」：

| 现象 | 真实报错 |
|---|---|
| 应用中心保存授权目录 500 / panic | `system.trim_acl` 返回 `errno 95 (EOPNOTSUPP)` |
| 网页上传文件失败 | photos/filestor `hasFileWriteAccess nasUid :1000` 判定走 ACL 分支直接失败 |
| 影视添加媒体库「添加」按钮无反应 | appcenter `ConfigAppService.saveAuthorizationPaths` panic |
| 系统设置/共享/备份等偶发权限错误 | 同上，凡链接 `libtrimacl`/`libnperm` 的进程都会踩 |

本目录是**用户态补丁**：用 `LD_PRELOAD` 拦截 libc 的 xattr 与 `faccessat`，把 trim-acl 语义在用户态补齐。**不需要改内核**。

## 一、原理

### 1. xattr 命名空间翻译

`system.trim_acl` / `system.trim_flags` → `user.trim_acl` / `user.trim_flags`。
btrfs/ext4 都支持 `user.*`，因此 ACL 数据可以真实落盘、随快照/备份一起走。

### 2. 魔术 dirfd 模拟

`libtrimacl.so` / `libnperm.so` 用 `faccessat(-NNNNN, req, ...)` 调内核私有接口，`pathname` 参数其实是一个结构体指针：

| dirfd | 语义 | 状态 |
|---|---|---|
| `-21586` | `trim_access`（`struct trim_access_req{path,type,uid,extra,pad,group_ptr}`） | 已实现 |
| `-21582` | `is_support_trimacl` | 已实现 |
| `-21576` | `__trimacl_get_file_all`（`struct trim_get_trimacl_xattr_t`） | 已实现 |
| `-21575` | `get_posix_mode` | 已实现 |
| `-21579` | `trim_get_perm` | **未实现**（返回 ENOSYS，目前无调用路径触发） |
| `-21577` | `trim_may_delete` | **未实现**（同上） |

### 3. 权限判定

`check_perm()` 的返回值是**权限位掩码**（r=4, w=2, x=1），不是布尔值，这一点很容易写错。
shim 内部先解析 `user.trim_acl`：

```
4 字节头 (a_version u16=1, a_unused u16)
+ 20 字节 packed entry × N
  e_tag u16      bit0=allow, bit1=deny, bit2=user, bit3=group, bit4=everyone, bit0x20=owner
  e_unused1 u16
  e_perm u32     r=4 w=2 x=1（另有 d/D/a/A/e/E/c/C/o 等扩展位）
  e_inherit u16  s/f/d 继承
  e_unused2 u16
  e_id u32       uid/gid
  e_level u32
```

命中 `user` 条目就直接判定 allow/deny；未命中再按 POSIX 位回退（目录还要给 `W_OK` 补 `X_OK`）。
当目标 uid 与当前进程 uid 不同时，`fork()` 子进程 `setgroups/setresgid/setresuid` 后再 `faccessat2`，保证语义与内核一致。

## 二、覆盖范围

必须覆盖**所有链接 `libtrimacl`/`libnperm` 的进程**，漏一个就会在对应功能上复现原始报错。

systemd drop-in（`/etc/systemd/system/<unit>.service.d/trimacl-compat.conf`）：

```
trim_main  trim_app_center  trim_upload  filestor_service  backup_service
dlcenter   eventlogger_service  finder_service  imagesrv  multiple-downloads
share_service  sysinfo_service  sysrestore  trim_open_gateway  trim_sharelink
mediasrv   smbd
```

两个 App 由 app-center 的 `service-setup` 启动，不走 systemd，需要在脚本里注入：

```bash
export LD_PRELOAD=/usr/trim/lib/libtrim_acl_shim.so
```

- [service-setup/trim.photos.service-setup](service-setup/trim.photos.service-setup)
- [service-setup/trim.media.service-setup](service-setup/trim.media.service-setup)

## 三、安装 / 回退

```bash
# 1) 设备上编译（不要在 macOS 编译，头文件结构体会冲突）
bash build.sh

# 2) 安装（幂等；自动备份到 /opt/shim-backup-<date>）
bash install.sh

# 3) 自检
bash install.sh --rollback   # 需要撤销时
```

## 四、验证

```bash
# shim 是否真的注入
pid=$(systemctl show -p MainPID --value trim_app_center)
tr '\0' '\n' < /proc/$pid/environ | grep LD_PRELOAD
grep -c libtrim_acl_shim /proc/$pid/maps

# check_perm 语义（noacl→4，allow rwx→7，deny rw→0）
LD_PRELOAD=/usr/trim/lib/libtrim_acl_shim.so python3 - <<'PY'
import ctypes
n = ctypes.CDLL('/usr/trim/lib/libnperm.so', use_errno=True)
n.check_perm.restype = ctypes.c_int
n.check_perm.argtypes = [ctypes.c_char_p, ctypes.c_uint, ctypes.c_int]
for uid in (994, 1000):
    for mode in (4, 2, 1, 7):
        print(uid, mode, n.check_perm(b'/vol1/1000', uid, mode))
PY

# 授权目录写入后 xattr 应出现 user.trim_acl
python3 -c "import os;p='/vol1/1000/视频';print({x:os.getxattr(p,x).hex() for x in os.listxattr(p)})"

# appcenter 不再报 ACL 错误
grep -a 'trim access stat error' /var/log/trim_app_center/error.log | tail -3
```

## 五、实测结果（2026-12-30）

- `trim_app_center`：`POST /app-center/v2/config/app/authorization-path` 由 **500/panic** 变为 **200**，
  `GET /app-center/v1/config/authorization-paths` 返回 `{"path":"/vol1/1000/视频","perm":1,...}`，
  `/vol1/1000/视频` 上写入 `user.trim_acl`（`perm=7`，allow admin），error.log 中 `bad file number` 不再新增。
- `trim-media`：`GET /v/api/v1/server/getAppAuthorizedDir` 已返回授权目录（此前为空/超时）。
- `trim_photos` / `trim_upload` / `filestor_service` / `smbd`：`LD_PRELOAD` 已生效，权限判定走 shim。

## 六、已知限制

1. **影视 `PUT /v/api/v1/mdb/create` 仍返回 `{"code":-5,"msg":"Permission Error"}`**。
   strace 显示 trim-media 收到请求后只做了一次 `faccessat(AT_FDCWD, "/vol1/1000/视频", F_OK)=0`，
   随后向 `unix:///var/run/rpc_broker` 发 `GET /rpc/v1/sysconfig/app/auth-path?appName=trim.media&notCheckPermission=true`
   并正确拿到 `list=[/vol1/1000/视频]`，之后**没有任何文件系统错误调用**却直接返回 -5。
   说明卡点不在 trim-acl，而在影视自身对 `notCheckPermission=true` 结果的使用（或 `user_permission`/`user_source` 判权）。
   待查：trim-media 二进制内 `Permission Error` 字符串附近的分支。
2. `-21579 trim_get_perm` / `-21577 trim_may_delete` 未实现。当前调用路径没有触发（已用 `TRIM_ACL_SHIM_LOG=1` 观察 unhandled dirfd），
   若后续某功能报 `ENOSYS` 需要按下面布局补：

   ```
   trim_may_delete:  faccessat(-21577, req, 0, flag)
     req: +0 path, +8 w22, +12 uid, +16 w25, +24 x4
   trim_get_perm:    同构（libnperm 0x4a7c / 0x4adc）
   ```
3. 本 shim 只做「权限判定 + xattr 翻译」，不实现内核 trim-acl 的**继承传播**（新建子文件自动继承父目录 ACE）。
   fnOS 侧目前是每次判定时向上读父目录 ACL，实测够用；若以后遇到继承缺失，需要额外在 `open`/`creat` 时补写 xattr。

## 七、文件

| 文件 | 说明 |
|---|---|
| `src/trim_acl_shim.c` | shim 源码（单文件，无外部依赖） |
| `dist/libtrim_acl_shim.so` | 已编译的 aarch64 产物（md5 见 Release 说明） |
| `build.sh` | 设备上编译 |
| `install.sh` | 安装/回退（drop-in + service-setup + 重启 + 自检） |
| `service-setup/*.service-setup` | 已注入 `LD_PRELOAD` 的两个 App 启动脚本 |
| `systemd/mediasrv-mi6-venus.conf` | mediasrv 依赖 mi6-venus（硬解时 venus 必须先加载） |
