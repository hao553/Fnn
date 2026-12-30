#!/system/bin/sh
# Fnn 守护进程（原 perf-sched）
#   1) 轮询 mode_target 文件：外部脚本只要 `echo gaming > .../state/mode_target` 就能切模式
#   2) 跑分模式倒计时：到期自动回退 normal
#   3) 应用独立模式：每 APP_POLL_INTERVAL 秒（默认 4 秒）识别一次前台 App，按 conf/apps.conf 自动切模式
#   4) 关键节点守护：每 4 秒把被系统改回的 governor / schedutil 参数重写回去（GUARD_ENABLED=1）
#   5) 线程调度：游戏模式启用时，自动选核（角色分层 + 动态补漏，采样 /proc 线程占用、
#      大核确认换绑，线程启用时约 1s 一轮）或固定规则（按线程名）维护亲和性；
#      新线程补绑、离开目标/退出恢复
# 主循环里尽量用 shell 内建 read 读状态文件，减少子进程 fork，降低待机耗电与系统卡顿。

SCHED_ROOT=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
[ -n "$SCHED_ROOT" ] || SCHED_ROOT=$(dirname "$0")
export SCHED_ROOT

. "$SCHED_ROOT/lib/common.sh"
. "$SCHED_ROOT/lib/cpu.sh"
. "$SCHED_ROOT/lib/gpu.sh"
. "$SCHED_ROOT/lib/display.sh"
. "$SCHED_ROOT/lib/touch.sh"
. "$SCHED_ROOT/lib/mem.sh"
. "$SCHED_ROOT/lib/cpuset.sh"
. "$SCHED_ROOT/lib/threads.sh"
. "$SCHED_ROOT/lib/app.sh"
. "$SCHED_ROOT/lib/mode.sh"

guard_apply() {
  local _p _v _cur
  [ -f "$STATE_GUARD_SPEC" ] || return 0
  while IFS='|' read -r _p _v; do
    [ -n "$_p" ] || continue
    [ -e "$_p" ] || continue
    _cur=""
    IFS= read -r _cur < "$_p" 2>/dev/null || :
    [ "$_cur" = "$_v" ] || write_val "$_p" "$_v" >/dev/null
  done < "$STATE_GUARD_SPEC"
}

run_daemon() {
  local _target _applied _dl _now _last_guard=0 _last_app=0
  local _app_secs=${APP_POLL_INTERVAL:-4} _thread_cycle=0 _thread_force=0

  ensure_dirs || exit 1
  load_platform   # 预热平台探测缓存（后续各命令/WebUI 不再重复逐文件匹配）
  # 升级迁移：已有应用扫描结果时，补齐默认普通规则并缓存应用名（之后每轮不再重复）
  app_post_scan
  THREAD_IN_DAEMON=1
  printf '%s' "$$" > "$STATE_DAEMON_PID"
  trap 'rm -f "$STATE_DAEMON_PID"; exit 0' TERM INT
  log "daemon 启动 pid=$$"
  case "$_app_secs" in ''|*[!0-9]*) _app_secs=4 ;; esac
  [ "$_app_secs" -ge 1 ] || _app_secs=4

  while :; do
    _now=$(date +%s)

    # 1) 外部写入的目标模式
    _target=""
    IFS= read -r _target < "$STATE_MODE_TARGET" 2>/dev/null || :
    _applied=""
    IFS= read -r _applied < "$STATE_MODE_APPLIED" 2>/dev/null || :
    if [ -n "$_target" ] && [ "$_target" != "$_applied" ]; then
      case "$_target" in
        normal|gaming|benchmark|powersave)
          apply_mode "$_target" daemon
          _applied=""
          IFS= read -r _applied < "$STATE_MODE_APPLIED" 2>/dev/null || : ;;
        *) log "daemon 忽略未知目标模式: $_target" ;;
      esac
    fi

    # 2) 跑分超时回退
    if [ "$_applied" = "benchmark" ]; then
      _dl=""
      IFS= read -r _dl < "$STATE_BENCH_DEADLINE" 2>/dev/null || :
      if is_uint "$_dl" && [ "$_dl" -gt 0 ] && [ "$_now" -ge "$_dl" ]; then
        log "跑分模式超时，自动回退 normal"
        apply_mode normal timeout
      fi
    fi

    # 3) 应用独立模式（前台识别开销较大，按间隔降频执行）
    if [ $((_now - _last_app)) -ge "$_app_secs" ]; then
      _last_app=$_now
      app_poll
    fi

    # 4) 关键节点守护
    if [ "${GUARD_ENABLED:-1}" = "1" ] && [ -f "$STATE_GUARD_SPEC" ]; then
      if [ $((_now - _last_guard)) -ge 3 ]; then
        guard_apply
        _last_guard=$_now
      fi
    fi

    # 5) 线程调度：启用时每轮维护（约 1 秒一次，动态采样窗口 1s），每 15 轮强制重写一遍；
    #    若状态标记已被清掉但还残留绑定记录，则恢复线程到全部 CPU
    if [ -f "$STATE_THREAD_ACTIVE" ]; then
      _thread_cycle=$((_thread_cycle + 1))
      _thread_force=0
      [ $((_thread_cycle % 15)) -eq 0 ] && _thread_force=1
      thread_runtime_poll "$_thread_force"
    elif [ -s "$STATE_THREAD_APPLIED" ]; then
      thread_disable
    fi

    # 线程调度启用（仅 gaming 等启用线程的模式）时 1s 一轮；其它模式保持 2s
    if [ -f "$STATE_THREAD_ACTIVE" ]; then
      sleep 1
    else
      sleep 2
    fi
  done
}

run_daemon
