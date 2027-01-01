#!/system/bin/sh
# 平台描述：高通 骁龙 625 / 626（MSM8953 / MSM8953 Pro）
#   适配状态：**未真机验证**。以下规格来自公开资料，具体机型的频点表 / 触控节点 /
#   温控策略未知，实际表现不清楚；首次使用请先跑 `sched detect` 并自行小范围测试。
#   CPU：8× Cortex-A53 @ 最高 2.0GHz（625）/ 2.2GHz（626）—— 单集群 8 核，无独立大核
#   GPU：Adreno 506（kgsl-3d0）
#   屏幕：FHD 最高 60Hz（模式列表运行时解析，不写死）
#   存储：LPDDR3 / LPDDR4 + eMMC 5.1（视机型）
#   其他：14nm，2016–2017 年发布；骁龙 6 系经典数字型号（625 / 626 同源）
#
# 注意：单集群 8 核设备没有独立大核 → gaming 的 cpuset 分组与线程调度会自动跳过，
# 仅 CPU 调频、GPU、刷新率、触控、内存控制生效；GPU 无 devfreq 时用 max_gpuclk 兜底。
#
# 本文件只描述“硬件长什么样、节点在哪”，所有模式参数都在 profiles/*.conf 里；
# 内置 CPU / GPU 参数均为百分比，自动按真机频点表缩放，不写死频率。
# policy 编号不写死：运行时按 cpuinfo_max_freq 自动把小核 policy 记为 LITTLE、大核记为 BIG。

PLATFORM_ID="msm8953"
PLATFORM_NAME="Qualcomm Snapdragon 625 / 626 (MSM8953，未真机验证)"
# 用于匹配 ro.soc.model / ro.board.platform / 设备树 model 等（扩展正则，忽略大小写）
PLATFORM_MATCH="msm8953|sdm625|sdm626|sd625|sd626|snapdragon 625|snapdragon 626"

CPU_LITTLE_CORES=8
CPU_BIG_CORES=0
GPU_MODEL="Adreno 506"
GPU_KGSL="kgsl-3d0"

# 触控采样率 / 游戏触控开关的候选节点（未真机核对，按高通常见路径预填）
#   格式："节点|激进值|默认值"，节点不存在会被自动跳过；支持通配符
#   老机型大多没有游戏触控开关，未命中属正常现象
TOUCH_NODES="
$SCHED_SYS/class/touch/touch_dev/game_mode|1|0
$SCHED_SYS/class/touch/touch_dev/touch_game_mode|1|0
$SCHED_SYS/class/touch/touch_dev/game_switch|1|0
$SCHED_SYS/class/touchscreen/*/game_mode|1|0
$SCHED_SYS/module/touchpanel/parameters/game_mode|1|0
$SCHED_SYS/devices/virtual/touch/touch_dev/game_mode|1|0
"
