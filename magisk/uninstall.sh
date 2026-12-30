#!/system/bin/sh
# Magisk 卸载时执行：恢复基线（含已装扩展基线）并停掉守护
# 说明：/data/adb/fnn-ext 与 conf/state 下用户数据默认保留，重装 Fnn 后可直接复用；
#       如要彻底清除请手动删除 /data/adb/fnn-ext 与 /data/adb/perf-sched。

MODDIR=${0%/*}

if [ -f "$MODDIR/sched" ]; then
  sh "$MODDIR/sched" restore >/dev/null 2>&1
fi

if [ -f /data/adb/perf-sched/state/daemon.pid ]; then
  _pid=$(cat /data/adb/perf-sched/state/daemon.pid 2>/dev/null)
  [ -n "$_pid" ] && kill "$_pid" 2>/dev/null
fi
