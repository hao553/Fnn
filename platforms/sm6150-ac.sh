#!/system/bin/sh
# 平台描述：高通 骁龙 678（SM6150-AC / SDM678）
#   适配状态：**未真机验证**。以下规格来自公开资料，具体机型的频点表 / 触控节点 /
#   温控策略未知，实际表现不清楚；首次使用请先跑 `sched detect` 并自行小范围测试。
#   CPU：2× Kryo 460 Gold（Cortex-A76）@ 最高 2.2GHz（大核）
#        + 6× Kryo 460 Silver（Cortex-A55）@ 最高 1.7GHz（小核）
#   GPU：Adreno 612（kgsl-3d0）
#   屏幕：FHD+ 最高 60Hz（模式列表运行时解析，不写死）
#   存储：LPDDR4X + UFS 2.1（视机型）
#   其他：11nm，2019/2020 年发布；骁龙 6 系经典数字型号（骁龙 675 的升频版）
#
# 注意：678 与 675（SM6150）同源，仅大核频率更高；部分整机只上报 SM6150 且不带 -AC，
# 会落到 sm6150.sh（调度行为一致，频率以真机频点表为准）。
#
# 本文件只描述“硬件长什么样、节点在哪”，所有模式参数都在 profiles/*.conf 里；
# 内置 CPU / GPU 参数均为百分比，自动按真机频点表缩放，不写死频率。
# policy 编号不写死：运行时按 cpuinfo_max_freq 自动把小核 policy 记为 LITTLE、大核记为 BIG。

PLATFORM_ID="sm6150-ac"
PLATFORM_NAME="Qualcomm Snapdragon 678 (SM6150-AC，未真机验证)"
# 用于匹配 ro.soc.model / ro.board.platform / 设备树 model 等（扩展正则，忽略大小写）
PLATFORM_MATCH="sm6150-ac|sm6150_ac|sm6150ac|sdm678|sd678|snapdragon 678"

CPU_LITTLE_CORES=6
CPU_BIG_CORES=2
GPU_MODEL="Adreno 612"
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
