#!/system/bin/sh
# 平台描述：高通 骁龙 615 / 616（MSM8939 / MSM8939 v2）
#   适配状态：**未真机验证**。以下规格来自公开资料，具体机型的频点表 / 触控节点 /
#   温控策略未知，实际表现不清楚；首次使用请先跑 `sched detect` 并自行小范围测试。
#   CPU：4× Cortex-A53 @ 最高 1.7GHz（大核）+ 4× Cortex-A53 @ 最高 1.0GHz（615，小核）/
#        1.2GHz（616，小核）—— 4+4 双集群（同构 A53，按频率分大小核）
#   GPU：Adreno 405（kgsl-3d0）
#   屏幕：FHD 最高 60Hz（模式列表运行时解析，不写死）
#   存储：LPDDR3 / LPDDR4 + eMMC 5.1（视机型）
#   其他：28nm，615 于 2014 年、616 于 2015 年发布；骁龙 6 系经典数字型号
#
# 注意：板级平台代号 msm8939 同时被骁龙 415（MSM8929）整机上报；415 较少见，
# 本文件按更常见的 615 / 616 识别（415 明确上报 MSM8929 / SD415 时仍落到 msm8929.sh）。
# 两个集群均按真机频点自动分大小核，频率上限以真机频点表为准。
#
# 本文件只描述“硬件长什么样、节点在哪”，所有模式参数都在 profiles/*.conf 里；
# 内置 CPU / GPU 参数均为百分比，自动按真机频点表缩放，不写死频率。
# policy 编号不写死：运行时按 cpuinfo_max_freq 自动把小核 policy 记为 LITTLE、大核记为 BIG。

PLATFORM_ID="msm8939"
PLATFORM_NAME="Qualcomm Snapdragon 615 / 616 (MSM8939，未真机验证)"
# 用于匹配 ro.soc.model / ro.board.platform / 设备树 model 等（扩展正则，忽略大小写）
PLATFORM_MATCH="msm8939|sd615|sd616|snapdragon 615|snapdragon 616"

CPU_LITTLE_CORES=4
CPU_BIG_CORES=4
GPU_MODEL="Adreno 405"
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
