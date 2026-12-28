#!/system/bin/sh
# 平台描述：高通 骁龙 4s Gen 2（SM4635）
#   适配状态：**未真机验证**。以下规格来自公开资料，具体机型的频点表 / 触控节点 /
#   温控策略未知，实际表现不清楚；首次使用请先跑 `sched detect` 并自行小范围测试。
#   CPU：2× Cortex-A78 @ 最高 2.0GHz（大核） + 6× Cortex-A55 @ 最高 1.8GHz（小核）
#   GPU：官方未公布型号（kgsl-3d0），公开资料有 Adreno 611 / 619L 两种说法，频率未知（以真机频点表为准）
#   屏幕：FHD+ 最高 90Hz（模式列表运行时解析，不写死）
#   存储：LPDDR4X-2133 + UFS 3.1
#   其他：三星 4nm，2024 年 7 月发布；代号 pitti；常见整机 POCO C75 5G 等
#
# 本文件只描述“硬件长什么样、节点在哪”，所有模式参数都在 profiles/*.conf 里，
# 且均为百分比，自动按真机频点表缩放（GPU 不再锁死某个 MHz）。
# policy 编号不写死：运行时按 cpuinfo_max_freq 自动把小核 policy 记为 LITTLE、大核记为 BIG。

PLATFORM_ID="sm4635"
PLATFORM_NAME="Qualcomm Snapdragon 4s Gen 2 (SM4635，未真机验证)"
# 用于匹配 ro.soc.model / ro.board.platform / 设备树 model 等（扩展正则，忽略大小写）
PLATFORM_MATCH="sm4635|sd4sgen2|snapdragon 4s gen 2|4s gen 2|4sgen2|pitti"

CPU_LITTLE_CORES=6
CPU_BIG_CORES=2
GPU_MODEL="Adreno 6xx（官方未公布）"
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
