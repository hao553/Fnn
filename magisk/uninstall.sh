#!/system/bin/sh
# Magisk 卸载时执行：恢复基线并停掉守护

MODDIR=${0%/*}

if [ -f "$MODDIR/sched" ]; then
  sh "$MODDIR/sched" restore >/dev/null 2>&1
fi

if [ -f /data/adb/perf-sched/state/daemon.pid ]; then
  _pid=$(cat /data/adb/perf-sched/state/daemon.pid 2>/dev/null)
  [ -n "$_pid" ] && kill "$_pid" 2>/dev/null
fi
