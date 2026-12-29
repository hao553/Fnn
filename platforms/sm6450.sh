#!/system/bin/sh
# 平台描述：高通 骁龙 6 Gen 1（SM6450）
#   适配状态：**未真机验证**。以下规格来自公开资料，具体机型的频点表 / 触控节点 /
#   温控策略未知，实际表现不清楚；首次使用请先跑 `sched detect` 并自行小范围测试。
#   CPU：4× Cortex-A78 @ 最高 2.2GHz（大核） + 4× Cortex-A55 @ 最高 1.8GHz（小核）
#   GPU：Adreno 710（kgsl-3d0）
#   屏幕：FHD+ 最高 120Hz（模式列表运行时解析，不写死）
#   存储：LPDDR5-3200 + UFS 3.1（视机型）
#   其他：三星 4nm，2022 年 9 月发布；板级平台代号 parrot（与 SM4450 / 4 Gen 2 等共用，
#         因此不用作识别关键字）；常见整机 荣耀 X50 / 荣耀 X60 Pro / iQOO Z9x 等
#
# 本文件只描述“硬件长什么样、节点在哪”，所有模式参数都在 profiles/*.conf 里；
# 内置 CPU / GPU 参数均为百分比，自动按真机频点表缩放，不写死频率。
# policy 编号不写死：运行时按 cpuinfo_max_freq 自动把小核 policy 记为 LITTLE、大核记为 BIG。

PLATFORM_ID="sm6450"
PLATFORM_NAME="Qualcomm Snapdragon 6 Gen 1 (SM6450，未真机验证)"
# 用于匹配 ro.soc.model / ro.board.platform / 设备树 model 等（扩展正则，忽略大小写）
PLATFORM_MATCH="sm6450|sd6gen1|snapdragon 6 gen 1|(^|[^0-9a-z])6 gen 1"

CPU_LITTLE_CORES=4
CPU_BIG_CORES=4
GPU_MODEL="Adreno 710"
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
