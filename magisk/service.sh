#!/system/bin/sh
# Magisk late_start service：开机后初始化默认模式并拉起守护进程

MODDIR=${0%/*}
export SCHED_HOME=/data/adb/perf-sched
SCHED="$MODDIR/sched"

# 等系统启动完成，避免开机阶段与系统服务抢 sysfs
_i=0
while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ] && [ "$_i" -lt 300 ]; do
  sleep 2
  _i=$((_i + 1))
done
sleep 5

# 初始化数据目录 + 抓取基线（基线只在第一次抓）
sh "$SCHED" init >/dev/null 2>&1

# 应用开机默认模式（可用 PERF_SCHED_BOOT_MODE 环境或改这里）
sh "$SCHED" mode "${PERF_SCHED_BOOT_MODE:-normal}" >/dev/null 2>&1

# 停掉可能残留的旧守护
if [ -f "$SCHED_HOME/state/daemon.pid" ]; then
  _old=$(cat "$SCHED_HOME/state/daemon.pid" 2>/dev/null)
  [ -n "$_old" ] && kill "$_old" 2>/dev/null
  sleep 1
fi

sh "$MODDIR/daemon.sh" >/dev/null 2>&1 &
