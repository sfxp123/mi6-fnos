# GPU 与影视硬解（Venus）实现方式

**一句话结论**：3D/显示 GPU（Adreno 540 / freedreno）是**可用**的；影视播放当前是 **CPU 软解**（`mediasrv.conf` 里 `gpu.enable=false`，且 `mediasrv.service.d/zz-no-venus-gpu.conf` 用 `InaccessiblePaths` 把 `/dev/video0 /dev/video1` 藏起来）；Venus 硬解**设备节点已就绪、mediasrv 能识别（日志出现过 `gpu enable: true, selected sequence list: [1]`），但端到端硬解尚未验证通过**。

## 1. GPU（Adreno 540 / msm_drm）

| 项 | 值 |
|---|---|
| 模块 | `msm`（`/etc/modules-load.d/mi6-gpu.conf` 开机加载） |
| 节点 | `/dev/dri/card0`（video）、`/dev/dri/renderD128`（render） |
| dmesg | `adreno 5000000.gpu: supply vdd/vddcx not found, using dummy regulator`、`msm_dpu c901000.display-controller: bound 5000000.gpu`、`dpu hardware revision:0x30000000`、`loaded qcom/a530_pm4.fw`、`qcom/a530_pfp.fw`、`qcom/a540_gpmu.fw2`、`fb0: msmdrmfb` |
| 固件 | `/lib/firmware/qcom/{a530_pm4.fw, a530_pfp.fw, a530v3_gpmu.fw2, a540_gpmu.fw2}`；zap shader：`/lib/firmware/qcom/msm8998/xiaomi/a540_zap.mbn`（dts `&adreno_gpu { zap-shader { firmware-name = ... } }`，保留内存 `zap_shader_region` 在 `0xf7900000`） |
| 渲染 | Mesa freedreno：`GL_RENDERER: FD540`、`OpenGL ES 3.1 Mesa 25.0.7`（6.0 阶段实测 glmark2 845–1239 FPS；6.18 下 GPU 驱动（adreno/DPU/DSI/SMMU）由 `0001` 补丁维护） |
| 与影视的关系 | mediasrv **不用 GPU 做解码**（它的硬解路径是 V4L2 mem2mem = Venus）；drop-in 注释也写了 “not misdetected as a GPU (OpenCL VPP unavailable)”——OpenCL/VPP 这条路不可用 |

dts 侧（`0001` 的 `msm8998-xiaomi-sagit.dts`）：`&mdss`/`&mdss_mdp`/`&mdss_dsi0`（`jdi,fhd-r63452` 面板）/`&mdss_dsi0_phy`/`&adreno_gpu`/`&adreno_smmu` 全部 `okay`；删了 `&mdss iommus` 保住 bootloader splash；adreno 的 opp 表删掉 4 个高频档；`&pm8005_s1` 最低 988 mV。

## 2. Venus（V4L2 mem2mem 编解码器）

### 2.1 节点与固件
- `/dev/video0` → `qcom-venus-encoder`，`/dev/video1` → `qcom-venus-decoder`（`/sys/class/video4linux/videoN/name`）。
- 固件 `/lib/firmware/qcom/venus-4.4/`（1.9 MB）：`venus.mdt`、`venus.b00`…`venus.b04`、`venus.mbn`。`0001` 把 `msm8998_res.fwname` 从 `venus.mbn` 改为 `venus.mdt`（mdt 引导分片）。
- 模块：`venus_core`、`venus_dec`、`venus_enc`（`VIDEO_QCOM_VENUS=m`）。**不随开机自动加载**：cmdline 有 `modprobe.blacklist=...,venus_core,...`。

### 2.2 为什么要晚加载
`cc00000.video-codec` 早期 probe 时 `core_clks_enable` 会返回 `-16`（EBUSY，时钟未就绪）且不再重试 → 由 **`mi6-venus.service`**（`After=multi-user.target`，oneshot，`RemainAfterExit=yes`）循环最多 20 次 × 2 s：`/dev/video1` 不在就 `rmmod venus-enc venus-dec venus-core` 再 `modprobe venus-core; venus-dec; venus-enc`。`mediasrv.service.d/mi6-venus.conf` 保证 mediasrv 在 venus 之后启动（`After=` / `Wants=mi6-venus.service`）。

### 2.3 内核侧改动（都在 `0001`，`drivers/media/platform/qcom/venus/`）
- `core.c`：msm8998 上 probe 后**不释放 runtime-PM 引用**、`runtime_suspend` 直接返回 0（genpd 掉电会复位 Venus wrapper/CPU，固件再也不回 HFI）；`msm8998_res.clks` 扩到 14 个（与 `msm8998.dtsi` 的 venus 时钟表一一对应）；`fwname = venus.mdt`。
- `core.h`：`VIDC_CLKS_NUM_MAX` 4 → 16。
- `hfi_venus.c`：`venus_run()` 先清 `WRAPPER_CLOCK_CONFIG` 与 `WRAPPER_CPU_CLOCK_CONFIG`（bootloader/TZ 留下的门控会让寄存器访问卡死总线）；`venus_power_off()` 在 msm8998 上**跳过 `venus_halt_axi()`**（TZ 并不真正掉电，halt 会留到下次上电把固件冻死）；每次写命令队列前打印一行 `VQ: t=… mwr=… mrd=… ist=… cc=… ccc=… ha=… hs=… vp=… a0=… a3=… sfr=[…]` 寄存器快照（调试用，正常可忽略）；sfr 缓冲清零。
- `vdec.c` / `venc.c`：`vdec_pm_put()` / `venc_pm_put()` 在 msm8998 上直接返回（子核不关电，否则下一会话“接受但不出帧”）；`vdec_check_src_change()` 在首帧前 `wait_event_timeout(reconf_wait, 500 ms)` 等固件解析出分辨率（防 ffmpeg 抢跑）。
- `pm_helpers.c`：`vdec_power_v3()` / `venc_power_v3()` 不再在开/关后把 power control 清 0。
- `hfi_cmds.c`：`pkt_session_etb_decoder()` 打印 `VETB:` 调试行；`pkt_session_set_property_3xx()` 补 `HFI_PROPERTY_PARAM_VENC_H264_TRANSFORM_8X8` 处理。

## 3. 当前“软解”的确切机制（两把锁）

1. `/usr/trim/etc/mediasrv.conf`：
```json
{"cpu":{"allowDecoding":true},"cache":"/vol1/mediasrv.transcode",
 "gpu":{"enable":false,"selectedGpuSequence":0,
        "selectedGpuList":[{"sequence":1,"vendorId":65535,"deviceId":0}]}}
```
   `gpu.enable=false`、`selectedGpuSequence=0` → 只用 CPU。
2. `/etc/systemd/system/mediasrv.service.d/zz-no-venus-gpu.conf`（2026-12-30 10:30 创建）：
```ini
[Service]
# Hide qcom-venus v4l2 mem2mem codec from mediasrv so it is not misdetected as a GPU (OpenCL VPP unavailable)
InaccessiblePaths=/dev/video0 /dev/video1
```
   实测当前 mediasrv 进程（`pgrep -x mediasrv`，12:43:10 启动）的 `/proc/<pid>/root/dev/video0` 是 `c--------- 0,0`（不可访问）→ mediasrv 在它自己的 mount namespace 里根本看不到编解码节点，即使 `gpu.enable=true` 也无法枚举。

**两把锁任一存在都不会走 Venus**；当前两者同时生效，所以是纯软解。

## 4. 日志口径（`/usr/trim/logs/mediasrv.log`，设备实测时间线）

```
[12-30 04:02:12] v4l2 mem2mem in working, decoder '/dev/video1', encoder '/dev/video0', dec 0x7f, enc 0x37
[12-30 04:02:12] gpu in working, device_id 0, device 'Mem2Mem Video Codec', vendor 'Generic V4L2', card_path '/dev/video0'
[12-30 04:02:12] gpu enable: true, selected sequence list: [1]
[12-30 05:22:37] ... gpu enable: true, selected sequence list: [1]
[12-30 10:30:09] gpu enable: false, selected sequence list: []          # zz-no-venus-gpu.conf 生效后
[12-30 12:39:31] gpu enable: false, selected sequence list: [1]
[12-30 12:42:10] gpu enable: true, selected sequence list: [1]
[12-30 12:43:10] gpu enable: false, selected sequence list: []          # 当前进程，纯软解
```
含义：
- `v4l2 mem2mem in working ... dec 0x7f, enc 0x37`：mediasrv 打开 `/dev/video1` 做 `VIDIOC_QUERYCAP` 成功，`dec/enc` 是设备能力位掩码（0x7f/0x37 来自 Venus v4l2 驱动上报）。
- `gpu in working, ... vendor 'Generic V4L2', card_path '/dev/video0'`：把 Venus 认成 “Generic V4L2” GPU（`vendorId=65535, deviceId=0` 就是它的标识）。
- `gpu enable: true/false, selected sequence list: [...]`：**只代表 mediasrv 的硬解开关与设备枚举结果，不代表真的走了硬件解码**（README 第三节第 3 条）。

## 5. 想再试硬解时的操作路径（未端到端验证）

```bash
# 1) 备份并摘掉“藏节点”的 drop-in
sudo cp /etc/systemd/system/mediasrv.service.d/zz-no-venus-gpu.conf /opt/zz-no-venus-gpu.conf.bak
sudo rm /etc/systemd/system/mediasrv.service.d/zz-no-venus-gpu.conf
sudo systemctl daemon-reload

# 2) 打开 mediasrv 硬解（必须写完整结构，只写 gpu.enable=true 会被回写 false）
sudo cp /usr/trim/etc/mediasrv.conf /opt/mediasrv.conf.before-hw
sudo tee /usr/trim/etc/mediasrv.conf >/dev/null <<'JSON'
{"cpu":{"allowDecoding":true},"cache":"/vol1/mediasrv.transcode",
 "gpu":{"enable":true,"selectedGpuSequence":1,
        "selectedGpuList":[{"sequence":1,"vendorId":65535,"deviceId":0}]}}
JSON
sudo systemctl restart mediasrv
grep -E 'v4l2 mem2mem|gpu in working|gpu enable' /usr/trim/logs/mediasrv.log | tail -3
# 期望看到 gpu enable: true, selected sequence list: [1]

# 3) 验证是否真在硬解：另开一个终端跑监控，再在影视里播放一个视频
sudo /opt/mi6-diag/hwmon.sh &     # 每秒把 lsof /dev/video0 /dev/video1 与 top CPU 写 /tmp/hwmon.log
tail -f /tmp/hwmon.log            # 期望出现 mediasrv -> /dev/video0|1，且 CPU 占用明显低于软解
```

注意事项 / 未解风险：
- Venus v4l2 mem2mem **同一时刻只允许一个进程打开**；调硬解时关掉其它占用 `/dev/video0|1` 的进程。
- `docs/venus-NOTES-20261226.txt` 记录了 12-26 的取证：当时固件停在 `SESSION_INIT` 之前（debug 队列 wr=91~114 只有版本横幅，H2A 软中断唤醒是未验证假设）。`0001` 里后来加的“永不休眠 / 跳过 halt_axi / 子核不关电 / 清时钟门控”可能改变这个结论，但**没有重新取证验证**。
- 若硬解导致卡死/花屏/mediasrv 崩：`sudo cp /opt/mediasrv.conf.before-hw /usr/trim/etc/mediasrv.conf`、恢复 `zz-no-venus-gpu.conf`、`daemon-reload && restart mediasrv` 即回到软解。原始备份：`/opt/mediasrv.conf.rollback-20261229`、`/opt/mediasrv.conf.bak-040211`。
- 硬解参数/日志的早期记录见 `fnos/README.md` 第四节与根 `README.md` 第 15 条。

## 6. 相关文件

| 文件 | 说明 |
|---|---|
| `device-units-and-configs/etc/modules-load.d/mi6-gpu.conf` | `msm` |
| `device-units-and-configs/etc/systemd/system/mi6-venus.service` | Venus 晚加载 + 重试 |
| `device-units-and-configs/etc/systemd/system/mediasrv.service.d/mi6-venus.conf` | mediasrv 依赖 mi6-venus |
| `device-units-and-configs/etc/systemd/system/mediasrv.service.d/zz-no-venus-gpu.conf` | 隐藏 `/dev/video0`、`/dev/video1`（软解原因之一） |
| `device-units-and-configs/usr/trim/etc/mediasrv.conf` | 当前生效配置（`gpu.enable=false`） |
| `device-units-and-configs/opt/mediasrv.conf.rollback-20261229` | 原始配置备份 |
| `device-units-and-configs/opt/mi6-diag/hwmon.sh` | 硬解监控（`lsof` + top） |
| `kernel/patches/0001-mi6-618-working-tree.patch` | venus 7 个文件 + dts + adreno/dpu/dsi 改动 |
| `docs/venus-NOTES-20261226.txt` | 12-26 HFI 取证记录 |
