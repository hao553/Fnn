#!/system/bin/sh
# 平台描述：高通 骁龙 4 Gen 1（SM4375）
#   适配机型：Redmi Note 12 5G（红米 Note 12 5G）
#     - 屏幕：6.67 英寸三星 GOLED 直屏，2400×1080，120Hz 刷新率，全局 240Hz 触控采样
#     - 存储：8GB LPDDR4X（海力士）+ 256GB UFS 2.2（海力士）
#   CPU：2× Cortex-A78 @ 最高 2.0GHz（大核） + 6× Cortex-A55 @ 最高 1.8GHz（小核）
#   GPU：Adreno 619（kgsl-3d0），最高约 700MHz
#   其他：代号 holi（与 SM4350 / SM4350-AC 共用；具体型号 sm4350* 优先命中对应文件，只报 holi 时落到本文件）
#   GPU 驱动：kgsl / devfreq，调速器 msm-adreno-tz
#   屏幕：FHD+ @ 最高 120Hz（具体模式列表运行时从 dumpsys 解析，不写死）
#
# 本文件只描述“硬件长什么样、节点在哪”，所有模式参数都在 profiles/*.conf 里。
# policy 编号不写死：运行时按 cpuinfo_max_freq 自动把小核 policy 记为 LITTLE、大核记为 BIG。

PLATFORM_ID="sm4375"
PLATFORM_NAME="Qualcomm Snapdragon 4 Gen 1 (SM4375)"
# 用于匹配 ro.soc.model / ro.board.platform / 设备树 model 等（扩展正则，忽略大小写）
PLATFORM_MATCH="sm4375|sd4gen1|snapdragon 4 gen 1|4 gen 1|holi"

CPU_LITTLE_CORES=6
CPU_BIG_CORES=2
GPU_MODEL="Adreno 619"
GPU_KGSL="kgsl-3d0"

# 触控采样率 / 游戏触控开关的候选节点
#   格式："节点|激进值|默认值"，节点不存在会被自动跳过；支持通配符
#   机型差异很大，这里给的是高通常见节点；请用 `sched detect` 确认命中情况，
#   缺的话在 $SCHED_HOME/conf/platform.local.sh 里追加（写法相同，直接写 TOUCH_NODES="..."）
TOUCH_NODES="
$SCHED_SYS/class/touch/touch_dev/game_mode|1|0
$SCHED_SYS/class/touch/touch_dev/touch_game_mode|1|0
$SCHED_SYS/class/touch/touch_dev/game_switch|1|0
$SCHED_SYS/class/touchscreen/*/game_mode|1|0
$SCHED_SYS/module/touchpanel/parameters/game_mode|1|0
$SCHED_SYS/devices/virtual/touch/touch_dev/game_mode|1|0
"
