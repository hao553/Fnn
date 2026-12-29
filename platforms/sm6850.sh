#!/system/bin/sh
# 平台描述：高通 骁龙 6 Gen 5（SM6850）
#   适配状态：**未真机验证**。以下规格来自公开资料，具体机型的频点表 / 触控节点 /
#   温控策略未知，实际表现不清楚；首次使用请先跑 `sched detect` 并自行小范围测试。
#   CPU：4× Cortex-A720 @ 最高 2.6GHz（大核） + 4× Cortex-A520 @ 最高 2.0GHz（小核）
#   GPU：Adreno 812（kgsl-3d0），最高频点公开资料未给出（运行时从频点表探测）
#   屏幕：FHD+ 最高 144Hz（模式列表运行时解析，不写死）
#   存储：LPDDR5-6400 / LPDDR4X + UFS 3.1（视机型）
#   其他：台积电 4nm，2026 年 5 月发布，支持 16GB 内存
#
# 注意：该平台是 4 小核 + 4 大核（两个集群，与 SM4375 的 6+2 不同），
# 模块的大小核识别、cpuset、线程调度都按真机 cpufreq 探测结果动态计算，不依赖核数写死。
# 本文件只描述“硬件长什么样、节点在哪”，所有模式参数都在 profiles/*.conf 里，
# 且均为百分比，自动按真机频点表缩放（GPU 不再锁死某个 MHz）。
# policy 编号不写死：运行时按 cpuinfo_max_freq 自动把小核 policy 记为 LITTLE、大核记为 BIG。

PLATFORM_ID="sm6850"
PLATFORM_NAME="Qualcomm Snapdragon 6 Gen 5 (SM6850，未真机验证)"
# 用于匹配 ro.soc.model / ro.board.platform / 设备树 model 等（扩展正则，忽略大小写）
PLATFORM_MATCH="sm6850|sd6gen5|snapdragon 6 gen 5|(^|[^0-9a-z])6 gen 5"

CPU_LITTLE_CORES=4
CPU_BIG_CORES=4
GPU_MODEL="Adreno 812"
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
