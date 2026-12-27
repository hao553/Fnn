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

# 开机重置为默认模式：不算手动切模式，不写入全局锁定；上一次的手动锁定与接管状态一并清理
rm -f "$SCHED_HOME/state/app_skip" "$SCHED_HOME/state/app_active" "$SCHED_HOME/state/app_return_mode"
sh "$SCHED" mode "${PERF_SCHED_BOOT_MODE:-normal}" --no-lock >/dev/null 2>&1

# 停掉可能残留的旧守护
if [ -f "$SCHED_HOME/state/daemon.pid" ]; then
  _old=$(cat "$SCHED_HOME/state/daemon.pid" 2>/dev/null)
  [ -n "$_old" ] && kill "$_old" 2>/dev/null
  sleep 1
fi

sh "$MODDIR/daemon.sh" >/dev/null 2>&1 &
