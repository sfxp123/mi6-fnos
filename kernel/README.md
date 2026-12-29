# 6.18 内核：来源、构建与产物

## 1. 上游与基线

- 上游：`https://github.com/msm8998-mainline/linux`
- 分支：`qcom-msm8998-6.18.y`
- 基线 commit：`c061d702a`（`arm64: msm8998_defconfig: Add for 6.18`），完整信息见 `UPSTREAM_COMMIT.txt`
- 版本串：`6.18.0-mi6-618`（`CONFIG_LOCALVERSION="-mi6-618"`，关闭 `LOCALVERSION_AUTO`）

> 完整源码树约 1.9 GB，不入库。按 README 第一节的命令 clone 后打 `patches/0001-mi6-618-working-tree.patch` 即得到编译树。

## 2. 改动清单（0001 补丁，24 个文件）

| 模块 | 文件 | 改动目的 |
|---|---|---|
| 设备树 | `arch/arm64/boot/dts/qcom/msm8998-xiaomi-sagit.dts`、`msm8998.dtsi` | sagit 节点、venus/watchdog 调整 |
| 时钟/电源域 | `drivers/clk/qcom/gcc-msm8998.c`（另见 0000-local.patch 的 `gdsc.c`） | `usb_30_gdsc` 改 `PWRSTS_RET_ON`、GDSC 相关修补，规避 USB/时钟 suspend 问题 |
| 显示 GPU | `adreno_gpu.c`、`dpu_3_0_msm8998.h`、`dpu_crtc.c`、`dpu_kms.c/.h`、`dsi_phy.c`、`dsi_phy_10nm.c`、`msm_kms.c`、`msm_mdss.c` | DSI 面板点亮、模式重初始化不冻屏、DPMS、DPU 稳定性 |
| IOMMU | `arm-smmu.c` | 规避 SMMU 相关挂死/超时 |
| Venus | `venus/core.c`、`core.h`、`hfi_cmds.c`、`hfi_venus.c`、`pm_helpers.c`、`vdec.c`、`venc.c` | probe 顺序、时钟/电源、HFI 命令与 vdec/venc 能力 |
| WiFi | `ath10k/core.c`、`mac.c` | WCN3990 崩溃后的重连稳定性 |
| 杂项 | `drivers/misc/Makefile`、`init/Makefile` | 构建钩子 |

`patches/0000-local.patch`（42 KB）是构建时**先打**的手工补丁（clk/gdsc 等），`0001` 是编译树相对上游的最终全量 diff，两者有重叠，复现时以 `0001` 为准即可。

## 3. 构建步骤（已在 aarch64 Ubuntu（Lima）上验证）

`build_v13.sh` 是 #13 内核的真实构建脚本，主要步骤：

1. 若源码树有缺失文件（macOS 与 Linux 之间同步过会丢符号链接/文件名），用 `git ls-tree` 从 `.git` 对象逐个恢复；
2. 清理 sagit dts 中冲突的 `watchdog@17817000` 节点（保留 `&venus`）；
3. 用 `config-k618-r7` 作 base，`make ARCH=arm64 olddefconfig`，再覆盖关键项：
   - `CONFIG_LOCALVERSION="-mi6-618"`，关 `LOCALVERSION_AUTO`
   - 关闭 pstore 全系（`PSTORE*`），避免与 fnOS 根分区冲突
   - `CONFIG_EXT4_FS=y`
   - 打开 USB gadget 组合（`USB_CONFIGFS`、`ECM`、`NCM`、`ACM`、`RNDIS`）、`QCOM_WDT`
   - `CONFIG_VIDEO_QCOM_VENUS=m`、`CONFIG_VIDEO_QCOM_CAMSS=m`
4. `make ARCH=arm64 -j$(nproc) Image.gz dtbs modules`
5. 用 `scripts/bootimg.py` 把 `Image.gz` + `msm8998-xiaomi-sagit.dtb` + initramfs 打成 Android boot v0 镜像。

```bash
# 缩写版
git clone -b qcom-msm8998-6.18.y https://github.com/msm8998-mainline/linux k618 && cd k618
git checkout c061d70
git apply ../kernel/patches/0001-mi6-618-working-tree.patch
cp ../kernel/config-k618-r7 .config
make ARCH=arm64 olddefconfig
sed -i 's/^CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION="-mi6-618"/' .config
scripts/config --file .config -d LOCALVERSION_AUTO --enable EXT4_FS \
  --module VIDEO_QCOM_VENUS --module VIDEO_QCOM_CAMSS
make ARCH=arm64 olddefconfig && make ARCH=arm64 -j"$(nproc)" Image.gz dtbs modules
```

## 4. 产物（prebuilt/）

| 文件 | 说明 |
|---|---|
| `boot-fnos-618-gpu.img` | Android boot v0（kernel+dtb+initramfs），`fastboot boot` 直接验证；sha256 见同名 `.sha256` |
| `Image.gz` | k618-v14 构建的内核镜像（7.6 MB） |
| `modules.tar.gz` | 模块集合（含 `venus` 系列，6.1 MB） |
| `btrfs-modules-6.18.0-mi6-618.tar.gz` | btrfs 及依赖（2026-12-29，见下） |
| `md-modules-6.18.0-mi6-618.tar.gz` | `md-mod`/`raid1`/`linear`/`raid0`（2026-12-29，fnOS 建池后端用） |
| `msm8998-xiaomi-sagit.dtb` | 运行版设备树 |
| `flash-verification.txt` | 刷写/启动验证记录 |

## 4.1 为运行中的 vmlinux 追加模块（不重刷 boot.img）

运行内核不可更换，新编模块只能引用 vmlinux 已有导出符号（符号 CRC 必须不变）。做法：

```bash
# btrfs：先打补丁去掉 BLK_CGROUP_PUNT_BIO 依赖（会改 vmlinux 符号集）
git apply patches/0002-btrfs-module-without-blkcg-punt.patch
cp config-6.18.0-mi6-618-with-btrfs .config && make ARCH=arm64 olddefconfig
make ARCH=arm64 -j"$(nproc)" M=fs/btrfs modules   # 及 lib/raid6、crypto/xor、arch/arm64/lib/xor-neon 等依赖

# md：在含 btrfs 的 .config 上追加（见 config-6.18.0-mi6-618-with-btrfs-md）
scripts/config --file .config --module BLK_DEV_MD --enable MD_BITMAP \
  --enable MD_LLBITMAP --module MD_RAID1 --module MD_LINEAR --module MD_RAID0
make ARCH=arm64 olddefconfig && make ARCH=arm64 -j"$(nproc)" modules
```

设备端：把 `.ko` 按 `/lib/modules/6.18.0-mi6-618/kernel/...` 子目录安装后 `depmod -a 6.18.0-mi6-618`，并在 `/etc/modules-load.d/` 写 `mi6-btrfs.conf`（`btrfs`）、`mi6-md.conf`（`md_mod`、`raid1`）。

## 5. 已知坑

- **venus 早加载失败**：`cc00000.video-codec` 早期 probe 会因 `core_clks_enable` 返回 `-16` 失败且不再重试 → 必须由 `mi6-venus.service` 晚加载并重试。
- **ath10k 崩溃循环**：MPSS `dog_hb` 崩溃后 remoteproc 会自动重启并拆掉 QRTR → 必须尽早 `disabled` recovery（`mi6-mss-quiet.service`），否则 WiFi 每 20 s 断一次。
- **dts watchdog 节点冲突**：sagit dts 自带 `watchdog@17817000` 与上游冲突，构建前需删除（见 `build_v13.sh` 第 2 步）。
- **btrfs 需补丁**：`BTRFS_FS` 默认 select `BLK_CGROUP_PUNT_BIO`，会改变运行内核符号 CRC → 用 `0002-btrfs-module-without-blkcg-punt.patch` 绕过；`raid6_pq` 在 6.18 上加载稳定（6.0 时代的死机未复现）。
- **MD lockless bitmap 不兼容**：6.18 的 `md-llbitmap` 只认 bitmap superblock `version=6`，fnOS 自带新版 mdadm 写出的是 `0x02020206`（lockless new-major）→ 重启后 `mdadm --assemble` 报 `invalid bitmap file superblock`；用 `mdadm --assemble --update=no-bitmap /dev/md0 /dev/sda18` 去掉内部 bitmap 即可（单盘 raid1 本来也不需要 bitmap）。
