#!/system/bin/sh
# 通用平台（兜底）：不认识具体 SoC 时使用
# 只要系统有标准的 cpufreq / kgsl devfreq 节点就能工作：
#   集群按 cpuinfo_max_freq 自动分大小核，参数全部用百分比，不依赖具体频点表
PLATFORM_ID="generic"
PLATFORM_NAME="通用平台（自动探测，未做针对性调参）"
PLATFORM_MATCH=""

GPU_MODEL="未知"
GPU_KGSL=""

TOUCH_NODES="
$SCHED_SYS/class/touch/touch_dev/game_mode|1|0
$SCHED_SYS/class/touch/touch_dev/touch_game_mode|1|0
$SCHED_SYS/class/touch/touch_dev/game_switch|1|0
$SCHED_SYS/class/touchscreen/*/game_mode|1|0
$SCHED_SYS/module/touchpanel/parameters/game_mode|1|0
"
