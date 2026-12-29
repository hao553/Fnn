#!/system/bin/sh
# 平台描述：高通 骁龙 6 Gen 4（SM6650）
#   适配状态：**未真机验证**。以下规格来自公开资料，具体机型的频点表 / 触控节点 /
#   温控策略未知，实际表现不清楚；首次使用请先跑 `sched detect` 并自行小范围测试。
#   CPU：1× Cortex-A720 @ 最高 2.3GHz + 3× Cortex-A720 @ 最高 2.2GHz（大核）
#        + 4× Cortex-A520 @ 最高 1.8GHz（小核）—— 1+3+4 三集群结构
#   GPU：Adreno 810（官方未公布具体型号，公开资料多记为 Adreno 810；kgsl-3d0）
#   屏幕：FHD+ 最高 144Hz（模式列表运行时解析，不写死）
#   存储：LPDDR5-3200 / LPDDR4X + UFS 3.1（视机型）
#   其他：台积电 4nm，2025 年 2 月发布；首次引入 ARMv9（A720 / A520）与 Adreno 810；
#         常见整机 荣耀 X70 / realme Neo7x 等
#
# 注意：该平台是 1+3+4 三集群（中间 3×A720@2.2GHz + 最高 1×A720@2.3GHz），
# 模块运行时会把最低频集群当小核、其余集群都当大核：
#   - CPU 调频：小核套用小核百分比，中间集群与最高集群都套用大核百分比；
#   - cpuset / 线程调度：大核列表包含中间与最高两个集群的全部核心（主核取最高频核心）。
# 实际频点与温控以真机为准，首次使用请先跑 `sched detect` 核对。
#
# 本文件只描述“硬件长什么样、节点在哪”，所有模式参数都在 profiles/*.conf 里；
# 内置 CPU / GPU 参数均为百分比，自动按真机频点表缩放，不写死频率。
# policy 编号不写死：运行时按 cpuinfo_max_freq 自动把小核 policy 记为 LITTLE、大核记为 BIG。

PLATFORM_ID="sm6650"
PLATFORM_NAME="Qualcomm Snapdragon 6 Gen 4 (SM6650，未真机验证)"
# 用于匹配 ro.soc.model / ro.board.platform / 设备树 model 等（扩展正则，忽略大小写）
PLATFORM_MATCH="sm6650|sd6gen4|snapdragon 6 gen 4|(^|[^0-9a-z])6 gen 4"

CPU_LITTLE_CORES=4
CPU_BIG_CORES=4
GPU_MODEL="Adreno 810"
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
