#!/system/bin/sh
# Fnn 超时定时器（由 spawn_benchmark_timer 以独立进程启动）
# 用法: sh lib/timer.sh <秒数> <pid文件> <sched脚本路径>
#
# 被 kill_bench_timer 取消时：pid 文件里的 sleep 被杀 → wait 返回非 0 → 直接退出，不会误切模式

_secs=$1
_pidfile=$2
_sched=$3

trap '' HUP
sleep "$_secs" &
_sp=$!
printf '%s %s' "$_sp" "$$" > "$_pidfile"
wait "$_sp"
[ "$?" -eq 0 ] || exit 0
sh "$_sched" mode normal --no-lock >/dev/null 2>&1
