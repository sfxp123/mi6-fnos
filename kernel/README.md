# 6.18 内核：来源、构建与产物

## 1. 上游与基线

- 上游：`https://github.com/msm8998-mainline/linux`
- 分支：`qcom-msm8998-6.18.y`
- 基线 commit：`c061d702a8e455970eb5eb41c49905c587a238fc`（`arm64: msm8998_defconfig: Add for 6.18`），完整信息见 `UPSTREAM_COMMIT.txt`
- 运行内核：`6.18.0-mi6-618 #13`（2026-12-25 18:20 编译，gcc Alpine 15.2.0），`CONFIG_LOCALVERSION="-mi6-618"`，关闭 `LOCALVERSION_AUTO`

> 完整源码树约 1.9 GB，不入库。**已实测**：在干净基线上依次打 `0001` 与 `0003` 两个补丁，得到的 26 个文件与 Release 源码包（`mi6-fnos-kernel-src-6.18.0-mi6-618.tar.gz`）逐字节一致。

## 2. 补丁分层（已实测校验）

| 补丁 | 内容 | 是否属于运行内核 |
|---|---|---|
| `0001-mi6-618-working-tree.patch` | 相对上游基线 `c061d702a` 的 24 文件 diff，**可干净 apply** | ✅ 是 |
| `0003-new-source-files.patch` | 新增 2 个源文件：`init/mi6_boot_guard.c`（297 行）、`drivers/misc/mi6_watchdog.c`（34 行）。`0001` 改了两个 Makefile 去编它们，但 `0001` 里没有这两个文件本身 | ✅ 是 |
| `0000-local.patch` | 早期实验补丁（42 KB，18 文件：a5xx 抢占、dsi_manager、camss/IMX386、pmi8998 充电器、ext4 resize、mmcc）。**在基线上已不能 apply**（仅 3/18 文件可打，且引用了基线不存在的 `qcom_pmi8998_charger.c`、`msm8998-xiaomi-sagit-imx386.dtsi`）；其独有改动**均不在**编译树里（已逐个比对：`a5xx_gpu.c`、`a5xx_preempt.c`、`dsi_manager.c`、`camss.c`、`ext4/*`、`mmcc-msm8998.c` 与基线完全相同） | ❌ 否，仅作相机/充电器实验存档 |
| `0002-btrfs-module-without-blkcg-punt.patch` | 为「不重刷 boot.img 追加 btrfs 模块」准备的补丁（去 `select BLK_CGROUP_PUNT_BIO`、`bio.c` 直接 `submit_bio`）。**路径是 `btrfs/Kconfig`（-p0，相对 `fs/`）**，需 `cd fs && git apply -p0 ../patches/0002-...patch`（-p1 会失败） | 仅模块构建用 |

> 注：`0000` 里的 `gdsc.c` PWRSTS_RET_ON、`gcc-msm8998.c` usb_30_gdsc→PWRSTS_RET_ON 在**基线里本来就有**（上游已有），不属于任何我们的改动。`0001` 对 `gcc-msm8998.c` 只做了一件事：去掉 `gcc_mss_q6_bimc_axi_clk` 的 `CLK_IS_CRITICAL`。

### 2.1 `0001` 覆盖的 24 个文件

| 模块 | 文件 | 改动目的 |
|---|---|---|
| 设备树 | `msm8998-xiaomi-sagit.dts` | ramoops 移到 `0xb0000000`；`&venus`/`&remoteproc_adsp/slpi/mss`（固件名 `qcom/msm8998/xiaomi/{adsp,slpi_v2,mba,modem}.mbn`）；`&mdss`/`&mdss_dsi0`（jdi,fhd-r63452 面板）/`&mdss_dsi0_phy`/`&adreno_gpu`（zap-shader `a540_zap.mbn`、裁剪 opp）/`&adreno_smmu`/`&pm8005_s1`；删除 `&mdss iommus`（保住 bootloader splash 的 SID0 映射） |
| 设备树 | `msm8998.dtsi` | venus 节点补齐 14 个时钟（`sys_noc_axi` … `smmu_axi`），与 `core.c` 的 clks 列表对应 |
| 时钟 | `gcc-msm8998.c` | 去 `gcc_mss_q6_bimc_axi_clk` 的 `CLK_IS_CRITICAL` |
| 显示/GPU | `adreno_gpu.c`、`dpu_3_0_msm8998.h`、`dpu_crtc.c`、`dpu_kms.c/.h`、`dsi_phy.c`、`dsi_phy_10nm.c`、`msm_kms.c`、`msm_mdss.c` | DSI 面板点亮、模式重初始化不冻屏、DPMS、DPU 稳定性 |
| IOMMU | `arm-smmu.c` | 规避 SMMU 挂死/超时 |
| Venus | `core.c`、`core.h`、`hfi_cmds.c`、`hfi_venus.c`、`pm_helpers.c`、`vdec.c`、`venc.c` | msm8998 上永不 runtime-suspend（`core.c` 保持 PM 引用、suspend 直接返回）；`VIDC_CLKS_NUM_MAX 16`；`fwname` 改 `qcom/venus-4.4/venus.mdt`；`hfi_venus.c` 清 `WRAPPER_CLOCK_CONFIG`/`CPU_CLOCK_CONFIG`、跳过 `venus_halt_axi`、sfr 清零、每次发包前打印 `VQ:` 寄存器快照（调试用，日志量注意）；`vdec/venc` 子核不关电、等首帧 reconfig 最多 500 ms；`pm_helpers.c` 不把 power control 清 0 |
| WiFi | `ath10k/core.c`、`mac.c` | 崩溃重启前对 STA 发 `ieee80211_hw_restart_disconnect`（让 wpa 重连）；WCN3990 删成对密钥不等 3 s 完成；`reconfig_complete` 里去掉重复 disconnect |
| 构建钩子 | `drivers/misc/Makefile`（`+= mi6_watchdog.o`）、`init/Makefile`（`+= mi6_boot_guard.o`） | 编入 `0003` 的两个文件 |

### 2.2 `0003` 新增的两个文件（运行内核里已在用）

- `init/mi6_boot_guard.c`：`core_initcall` 里在 `0x17817000` 拉起 APPS 硬件 WDT（bite 10 s / deadline 150 s，模块参数 `bite_sec`/`deadline_sec`），内核线程喂狗直到用户态写 `/proc/mi6_guard` = `ok`；panic 或超时则停止喂狗让 SoC 复位，并配置 PMIC PON 为 `WARM_RESET + RECOVERY`、在受控重启时拉低 PS_HOLD，使设备自动落回 TWRP。运行态：`/proc/mi6_guard` 读出 `mi6_guard ok=1 panic=0 bite_sec=10 deadline=150`，dmesg 有 `mi6_guard: armed early boot WDT (bite=10s deadline=150s) at 0x17817000`。
- `drivers/misc/mi6_watchdog.c`：`postcore_initcall` 起 120 s hrtimer，用户态不写 `/proc/mi6_boot_ok` 就 `emergency_restart()`（bring-up 阶段的兜底，正常运行不会触发）。

## 3. 复现步骤（已在干净基线上验证 apply）

```bash
git clone -b qcom-msm8998-6.18.y https://github.com/msm8998-mainline/linux k618
cd k618
git checkout c061d702a8e455970eb5eb41c49905c587a238fc
git apply /path/to/kernel/patches/0001-mi6-618-working-tree.patch   # 24 文件
git apply /path/to/kernel/patches/0003-new-source-files.patch        # 2 个新源文件
cp /path/to/kernel/config-6.18.0-mi6-618 .config                     # 运行内核配置
make ARCH=arm64 olddefconfig
sed -i 's/^CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION="-mi6-618"/' .config
scripts/config --file .config -d LOCALVERSION_AUTO
make ARCH=arm64 olddefconfig
make ARCH=arm64 -j"$(nproc)" Image.gz dtbs modules
# boot.img：scripts/bootimg.py 把 Image.gz + msm8998-xiaomi-sagit.dtb + initramfs 打成 Android boot v0
```

关于配置：

- `config-6.18.0-mi6-618` 是运行内核 `#13` 的配置（与设备 `/proc/config.gz` 仅差 3 项：设备上 `CONFIG_NVMEM_QCOM_QFPROM=y`、`CONFIG_QCOM_TSENS` 未设、`CONFIG_ARM_QCOM_CPUFREQ_NVMEM` 未设；以设备 `/proc/config.gz` 为准即可）。
- `config-k618-r7` 是 `build_v13.sh` 使用的 base config（#13 构建时以它为基础再 `scripts/config` 覆盖：关 pstore 全系、开 EXT4_FS/USB_CONFIGFS(ECM/NCM/ACM/RNDIS)/QCOM_WDT、`VIDEO_QCOM_VENUS=m`、`VIDEO_QCOM_CAMSS=m`）。
- `build_v13.sh` 是 #13 构建的**原始脚本存档**，硬编码了当时的路径（`/tmp/k618/work`、`/Users/licy/Downloads/k618-src/.git`、`/Users/licy/Downloads/k618-r7.config`），且假设工作树**已经打过补丁**（脚本里不 apply `0001`/`0003`）；它第 2 步删除 `watchdog@17817000` 是历史遗留的防御性清理（基线 `c061d702a` 的 dts 已不含该节点，实际是空操作）。复现请用上面的命令。

## 4. 产物（prebuilt/）

| 文件 | 说明 |
|---|---|
| `boot-fnos-618-gpu.img` | Android boot v0（kernel+dtb+initramfs），`fastboot boot` 直接验证；sha256 见同名 `.sha256` |
| `Image.gz` | k618-v14 构建的内核镜像（7.6 MB） |
| `modules.tar.gz` | 模块集合（含 `venus` 系列、`ath10k` 等） |
| `btrfs-modules-6.18.0-mi6-618.tar.gz` | btrfs 及依赖（2026-12-29） |
| `md-modules-6.18.0-mi6-618.tar.gz` | `md-mod`/`raid1`/`linear`/`raid0`（2026-12-29，fnOS 建池后端用） |
| `msm8998-xiaomi-sagit.dtb` | 设备树二进制（`ramoops@b0000000`，与运行版一致） |
| `flash-verification.txt` | 刷写/启动验证记录 |
| `kernelrelease.txt` | `6.18.0-mi6-618` |

**Release 源码包** `mi6-fnos-kernel-src-6.18.0-mi6-618.tar.gz`（310 MB，99,776 文件）：是**最终编译树快照**，已含 `0001`+`0003` 的全部改动（`init/mi6_boot_guard.c`、`drivers/misc/mi6_watchdog.c` 都在内），并带 `.config`、`System.map`、`vmlinux.unstripped`；**没有 `.git`**，所以在它上面 `git apply` 会报 "patch does not apply"（属预期，改动已在里面），适合当离线参考或直接在里面增量编模块。注意它的 `.config` 来自后续构建，与运行内核配置差 43 项（例如 `NETFILTER_XTABLES_LEGACY=y`、btrfs/md 已开），要复现运行内核请用 `config-6.18.0-mi6-618`。

## 4.1 为运行中的 vmlinux 追加模块（不重刷 boot.img）

运行内核不可更换，新编模块只能引用 vmlinux 已有导出符号（符号 CRC 必须不变）。做法：

```bash
# btrfs：先打补丁去掉 BLK_CGROUP_PUNT_BIO 依赖（会改 vmlinux 符号集）
# 注意 0002 是 -p0、路径相对 fs/
(cd fs && git apply -p0 /path/to/kernel/patches/0002-btrfs-module-without-blkcg-punt.patch)
cp config-6.18.0-mi6-618-with-btrfs .config && make ARCH=arm64 olddefconfig
make ARCH=arm64 -j"$(nproc)" M=fs/btrfs modules   # 及 lib/raid6、crypto/xor、arch/arm64/lib/xor-neon 等依赖

# md：在含 btrfs 的 .config 上追加（见 config-6.18.0-mi6-618-with-btrfs-md）
scripts/config --file .config --module BLK_DEV_MD --enable MD_BITMAP \
  --enable MD_LLBITMAP --module MD_RAID1 --module MD_LINEAR --module MD_RAID0
make ARCH=arm64 olddefconfig && make ARCH=arm64 -j"$(nproc)" modules
```

设备端：把 `.ko` 按 `/lib/modules/6.18.0-mi6-618/kernel/...` 子目录安装后 `depmod -a 6.18.0-mi6-618`，并在 `/etc/modules-load.d/` 写 `mi6-btrfs.conf`（`btrfs`）、`mi6-md.conf`（`md_mod`、`raid1`）。

## 5. 已知坑

- **venus 早加载失败**：`cc00000.video-codec` 早期 probe 会因 `core_clks_enable` 返回 `-16` 失败且不再重试 → cmdline `modprobe.blacklist=...,venus_core,...` 屏蔽自动加载，由 `mi6-venus.service` 晚加载并重试（详见 `fnos/GPU-HWDECODE.md`）。
- **ath10k 崩溃循环**：MPSS `dog_hb` 崩溃后 remoteproc 会自动重启并拆掉 QRTR → 必须尽早 `disabled` recovery（`mi6-mss-quiet.service`）并让 `ath10k_snoc` 晚于 MPSS running 再加载（详见 `fnos/WIFI.md`）。
- **btrfs 需补丁**：`BTRFS_FS` 默认 select `BLK_CGROUP_PUNT_BIO`，会改变运行内核符号 CRC → 用 `0002` 绕过；`raid6_pq` 在 6.18 上加载稳定。
- **MD lockless bitmap 不兼容**：6.18 的 `md-llbitmap` 只认 bitmap superblock `version=6`，fnOS 自带新版 mdadm 写出的是 `0x02020206`（lockless new-major）→ 重启后 `mdadm --assemble` 报 `invalid bitmap file superblock`；用 `mdadm --assemble --update=no-bitmap /dev/md0 /dev/sda18` 去掉内部 bitmap 即可（单盘 raid1 本来也不需要 bitmap）。
- **`0000-local.patch` 不要再当作构建前置步骤**：它在基线上已打不上，且其改动不在运行内核里（见第 2 节）。
