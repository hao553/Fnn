#!/system/bin/sh
# 平台描述：Qualcomm Snapdragon 410 / 412 (MSM8916)
#   适配状态：**未真机验证**。以下规格来自公开资料，具体机型的频点表 / 触控节点 /
#   温控策略未知，实际表现不清楚；首次使用请先跑 `sched detect` 并自行小范围测试。
#   CPU：4× Cortex-A53（骁龙 410 最高 1.2GHz / 412 最高 1.4GHz，单集群，无独立大核）
#   GPU：Adreno 306（kgsl-3d0）
#   其他：28nm，2014–2015 年；常见机型红米 2 / 红米 Note（4G）等，Android 5–6 年代

#   存储 / 屏幕：视机型而定（刷新率模式列表运行时从 dumpsys 解析，不写死）
#   注意：单集群 4 核设备没有独立大核 → gaming 的 cpuset 分组与线程调度会自动跳过，
#   仅 CPU 调频、GPU、刷新率、触控、内存控制生效；GPU 无 devfreq 时用 max_gpuclk 兜底。
#
# 本文件只描述“硬件长什么样、节点在哪”，所有模式参数都在 profiles/*.conf 里；
# 内置 CPU / GPU 参数均为百分比，自动按真机频点表缩放，不写死频率。
# policy 编号不写死：运行时按 cpuinfo_max_freq 自动把小核 policy 记为 LITTLE、大核记为 BIG。

PLATFORM_ID="msm8916"
PLATFORM_NAME="Qualcomm Snapdragon 410 / 412 (MSM8916)（未真机验证）"
# 用于匹配 ro.soc.model / ro.board.platform / 设备树 model 等（扩展正则，忽略大小写）
PLATFORM_MATCH="msm8916|snapdragon 410|snapdragon 412|sd410|sd412"

CPU_LITTLE_CORES=4
CPU_BIG_CORES=0
GPU_MODEL="Adreno 306"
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
