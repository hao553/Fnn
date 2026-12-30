#!/system/bin/sh
# 平台描述：Qualcomm Snapdragon 480 (SM4350)
#   适配状态：**未真机验证**。以下规格来自公开资料，具体机型的频点表 / 触控节点 /
#   温控策略未知，实际表现不清楚；首次使用请先跑 `sched detect` 并自行小范围测试。
#   CPU：2× Cortex-A76 最高 2.0GHz + 6× Cortex-A55 最高 1.8GHz（2+6 双集群，与 SM4375 同拓扑）
#   GPU：Adreno 619（kgsl-3d0）
#   其他：8nm，2021 年；代号 holi；常见机型红米 Note 11 5G / 真我 Q3s 等

#   存储 / 屏幕：视机型而定（刷新率模式列表运行时从 dumpsys 解析，不写死）
#   注意：480 / 480+（SM4350-AC）/ 4 Gen 1（SM4375）共用 holi 代号。本文件只在出现
#   sm4350 / snapdragon 480 / sd480 时命中；只上报 holi 的设备落到 sm4375.sh（已真机验证的
#   同族 2+6、Adreno 619 配置），避免把 ro.soc.model=SM4375 的机器误判成 480。
#
# 本文件只描述“硬件长什么样、节点在哪”，所有模式参数都在 profiles/*.conf 里；
# 内置 CPU / GPU 参数均为百分比，自动按真机频点表缩放，不写死频率。
# policy 编号不写死：运行时按 cpuinfo_max_freq 自动把小核 policy 记为 LITTLE、大核记为 BIG。

PLATFORM_ID="sm4350"
PLATFORM_NAME="Qualcomm Snapdragon 480 (SM4350)（未真机验证）"
# 用于匹配 ro.soc.model / ro.board.platform / 设备树 model 等（扩展正则，忽略大小写）
PLATFORM_MATCH="sm4350|snapdragon 480|sd480"

CPU_LITTLE_CORES=6
CPU_BIG_CORES=2
GPU_MODEL="Adreno 619"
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
