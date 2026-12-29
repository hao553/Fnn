#!/system/bin/sh
# 平台描述：高通 骁龙 4 Gen 4（SM4450-AF）
#   适配状态：**未真机验证**。以下规格来自公开资料，具体机型的频点表 / 触控节点 /
#   温控策略未知，实际表现不清楚；首次使用请先跑 `sched detect` 并自行小范围测试。
#   CPU：2× Cortex-A78 @ 最高 2.3GHz（大核） + 6× Cortex-A55 @ 最高 2.0GHz（小核；部分整机 1.95GHz）
#   GPU：Adreno 613（kgsl-3d0；公开资料约 955MHz，部分资料写 1010MHz，以真机频点表为准）
#   屏幕：FHD+ 最高 120Hz / HD+ 最高 120Hz（模式列表运行时解析，不写死）
#   存储：LPDDR5-3200 / LPDDR4X-2133 + UFS 3.1（部分机型 UFS 2.2）
#   其他：三星 4nm，2025 年 12 月发布；与 4 Gen 2 同属 SM4450 家族（板级平台代号同为 parrot）；
#         常见整机 Redmi Note 17 5G / POCO M8 Power 等
#
# 注意：部分 4 Gen 4 整机 ro.soc.model 只上报 SM4450（不带 -AF）、也不带 “4 Gen 4” 字样，
# 此时会落到 sm4450.sh；两者同为 6+2、Adreno 613，实际调度行为一致。
# 能读到 SM4450-AF / 4 Gen 4 / Accelerated Edition 时优先识别为本平台（本文件按文件名排在 sm4450.sh 前）。
#
# 本文件只描述“硬件长什么样、节点在哪”，所有模式参数都在 profiles/*.conf 里，
# 且均为百分比，自动按真机频点表缩放（GPU 不再锁死某个 MHz）。
# policy 编号不写死：运行时按 cpuinfo_max_freq 自动把小核 policy 记为 LITTLE、大核记为 BIG。

PLATFORM_ID="sm4450-af"
PLATFORM_NAME="Qualcomm Snapdragon 4 Gen 4 (SM4450-AF，未真机验证)"
# 用于匹配 ro.soc.model / ro.board.platform / 设备树 model 等（扩展正则，忽略大小写）
PLATFORM_MATCH="sm4450-af|sm4450af|sd4gen4|snapdragon 4 gen 4|4 gen 4|4gen4|accelerated edition"

CPU_LITTLE_CORES=6
CPU_BIG_CORES=2
GPU_MODEL="Adreno 613"
GPU_KGSL="kgsl-3d0"

# 触控采样率 / 游戏触控开关的候选节点（未真机核对，按高通常见路径预填）
#   格式："节点|激进值|默认值"，节点不存在会被自动跳过；支持通配符
#   机型差异很大，请用 `sched detect` 确认命中情况；
#   缺的话在 $SCHED_HOME/conf/platform.local.sh 里追加（写法相同，直接写 TOUCH_NODES="..."）
TOUCH_NODES="
$SCHED_SYS/class/touch/touch_dev/game_mode|1|0
$SCHED_SYS/class/touch/touch_dev/touch_game_mode|1|0
$SCHED_SYS/class/touch/touch_dev/game_switch|1|0
$SCHED_SYS/class/touchscreen/*/game_mode|1|0
$SCHED_SYS/module/touchpanel/parameters/game_mode|1|0
$SCHED_SYS/devices/virtual/touch/touch_dev/game_mode|1|0
"
