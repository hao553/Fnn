#!/system/bin/sh
# 平台描述：Qualcomm Snapdragon 460 (SM4250)
#   适配状态：**未真机验证**。以下规格来自公开资料，具体机型的频点表 / 触控节点 /
#   温控策略未知，实际表现不清楚；首次使用请先跑 `sched detect` 并自行小范围测试。
#   CPU：8× Kryo 240（4× Cortex-A73 最高 1.8GHz + 4× Cortex-A53 最高 1.8GHz，4+4 双集群）
#   GPU：Adreno 610（kgsl-3d0）
#   其他：11nm，2020 年；代号 atoll / atollp；常见机型红米 9A / 联想乐檬 K12 等

#   存储 / 屏幕：视机型而定（刷新率模式列表运行时从 dumpsys 解析，不写死）
#   注意：4+4 拓扑，大小核按两集群频率 / 核心类型区分；gaming 的 background=little:4-5
#   在只有 4 个小核时无法解析会自动跳过（后台组保持系统默认），其余分组正常。
#
# 本文件只描述“硬件长什么样、节点在哪”，所有模式参数都在 profiles/*.conf 里；
# 内置 CPU / GPU 参数均为百分比，自动按真机频点表缩放，不写死频率。
# policy 编号不写死：运行时按 cpuinfo_max_freq 自动把小核 policy 记为 LITTLE、大核记为 BIG。

PLATFORM_ID="sm4250"
PLATFORM_NAME="Qualcomm Snapdragon 460 (SM4250)（未真机验证）"
# 用于匹配 ro.soc.model / ro.board.platform / 设备树 model 等（扩展正则，忽略大小写）
PLATFORM_MATCH="sm4250|snapdragon 460|sd460|atoll"

CPU_LITTLE_CORES=4
CPU_BIG_CORES=4
GPU_MODEL="Adreno 610"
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
