#!/system/bin/sh
# Fnn 线程模块 1.0（thread 扩展）
#
# 接口（EXT_API=1，由核心在隔离子进程中 source 后调用）：
#   ext_apply / ext_poll / ext_status / ext_json / ext_cmd / ext_restore / ext_on_app_change
#   可选：ext_interval / ext_detect
# 状态目录：$EXT_STATE_ROOT/thread/（state/ext/thread）
# 用户配置：$EXT_CONF_ROOT/thread/（conf/ext/thread，覆盖扩展内 profiles/<mode>.conf 与 threads.conf）
# 线程策略与 v1.2.2 内置实现完全一致：
#   两级分级（小核簇 vs 共享大核池 c3）、关键线程即时共享大核、未知线程 2s 观察（250ms 采样）、
#   500ms 短窗尖峰补漏、LOW 永不升大核、编译窗口（自动识别着色器编译默认开 + 手动，300s）、按应用 nothread。

[ -n "${EXT_DIR:-}" ] || EXT_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
EXT_STATE_DIR="$EXT_STATE_ROOT/${EXT_ID:-thread}"
EXT_CONF_DIR="$EXT_CONF_ROOT/${EXT_ID:-thread}"
EXT_PROFILE_DIR="$EXT_DIR/profiles"

# 扩展状态文件路径（覆盖核心旧变量；与 v1.2.2 格式保持兼容）
STATE_THREAD_ACTIVE="$EXT_STATE_DIR/thread_active"
STATE_THREAD_APPLIED="$EXT_STATE_DIR/thread_applied"
STATE_THREAD_SAMPLE="$EXT_STATE_DIR/thread_sample"
STATE_THREAD_OBS="$EXT_STATE_DIR/thread_obs"
STATE_THREAD_COMPILE="$EXT_STATE_DIR/thread_compile"
STATE_THREAD_COMPILE_AUTO="$EXT_STATE_DIR/thread_compile_auto"
STATE_THREAD_COMPILE_END="$EXT_STATE_DIR/thread_compile_end"
STATE_THREAD_COMPILE_SUPPRESS="$EXT_STATE_DIR/thread_compile_suppress"
STATE_THREAD_PENDING="$EXT_STATE_DIR/thread_pending"
STATE_THREAD_FG="$EXT_STATE_DIR/thread_fg"
STATE_THREAD_ENGINE="$EXT_STATE_DIR/thread_engine"
CPUSET_BASELINE="$EXT_STATE_DIR/cpuset_baseline"

: "${THREAD_ENGINE_ENABLED:=0}"

. "$EXT_DIR/lib/cpuset.sh"
. "$EXT_DIR/lib/threads.sh"

thread_ext_dirs() {
  mkdir -p "$EXT_STATE_DIR" "$EXT_CONF_DIR" 2>/dev/null
}

# 从 v1.2.2 升级迁移：旧 state/thread_*、state/cpuset_baseline、conf/threads.conf 迁到扩展目录（不丢当前分类/窗口）
thread_migrate_legacy() {
  local _f
  if [ -d "$STATE_DIR" ] && { [ -f "$STATE_DIR/thread_active" ] || [ -f "$STATE_DIR/thread_engine" ] \
       || [ -f "$STATE_DIR/cpuset_baseline" ]; }; then
    mkdir -p "$EXT_STATE_DIR" 2>/dev/null
    for _f in thread_active thread_applied thread_sample thread_obs thread_compile thread_pending thread_fg thread_engine cpuset_baseline; do
      if [ -f "$STATE_DIR/$_f" ] && [ ! -f "$EXT_STATE_DIR/$_f" ]; then
        mv -f "$STATE_DIR/$_f" "$EXT_STATE_DIR/$_f" 2>/dev/null
      fi
    done
  fi
  if [ -f "$CONF_DIR/threads.conf" ] && [ ! -f "$EXT_CONF_DIR/threads.conf" ]; then
    mkdir -p "$EXT_CONF_DIR" 2>/dev/null
    cp -f "$CONF_DIR/threads.conf" "$EXT_CONF_DIR/threads.conf" 2>/dev/null
  fi
}

# 重置线程参数默认值（与 v1.2.2 load_profile 一致），再加载扩展 profile
thread_profile_load() {
  local _mode=$1 _pf
  THREAD_ENABLED=0
  THREAD_MODE="auto"
  THREAD_RULES_FILE="threads.conf"
  THREAD_TOP_N=2
  THREAD_ACTIVE_PCT=5
  THREAD_CONFIRM_ROUNDS=2
  THREAD_RENDER_GUARD=1
  THREAD_DYN_WINDOWS=3; THREAD_DYN_WIN_PCT=25; THREAD_DYN_AVG_PCT=35
  THREAD_DYN_DOWN_PCT=10; THREAD_DYN_DOWN_WINDOWS=2; THREAD_MIGRATE_MIN=3
  THREAD_DYN_MAX=1; THREAD_SPIKE_PCT=60; THREAD_SPIKE_WINDOWS=1; THREAD_SPIKE_WAKE=20
  THREAD_SAMPLE_MS=500; THREAD_OBSERVE_MS=2000; THREAD_OBS_SAMPLE_MS=250
  THREAD_OBS_PEAK_PCT=60; THREAD_OBS_AVG_PCT=30
  THREAD_COMPILE_MAX_MS=300000; THREAD_COMPILE_EXIT_CORES=1; THREAD_COMPILE_EXIT_WINDOWS=5
  THREAD_COMPILE_AUTO=1
  THREAD_COMPILE_AUTO_HINTS="shader compil spirv llvm clang glsl hlsl dxc pipeline pso"
  THREAD_COMPILE_AUTO_HINT_PCT=25
  THREAD_COMPILE_AUTO_BURST=3
  THREAD_COMPILE_AUTO_BURST_PCT=60
  THREAD_COMPILE_AUTO_SUSTAIN=2
  THREAD_COMPILE_AUTO_COOLDOWN=10
  CPUSET_ENABLED=0
  CPUSET_TOP_APP=""; CPUSET_UI=""; CPUSET_FOREGROUND=""; CPUSET_BACKGROUND=""
  CPUSET_SYSTEM_BACKGROUND=""; CPUSET_RESTRICTED=""
  for _pf in "$EXT_CONF_DIR/$_mode.conf" "$EXT_PROFILE_DIR/$_mode.conf"; do
    [ -f "$_pf" ] && { . "$_pf"; break; }
  done
  return 0
}

# ---------------- 扩展接口 ----------------
ext_apply() {
  local _mode=${1:-} _th_off=0
  ensure_dirs || return 1
  thread_ext_dirs
  thread_migrate_legacy
  thread_profile_load "$_mode"

  THREAD_ACTIVE=0
  THREAD_ACTIVE_RULES=""
  THREAD_ACTIVE_MODE=""
  TH_ACTIVE_MODE=""
  TH_ACTIVE_RULES=""
  if thread_engine_enabled; then
    if thread_prepare; then
      CPUSET_TOP_APP="all"
    fi
  else
    CPUSET_ENABLED=0
    THREAD_ACTIVE_MODE=""
    _th_off=1
  fi

  cpuset_sync
  thread_sync_mode
  if [ "$_th_off" = "1" ]; then
    log "线程调度扩展已关闭：跳过 cpuset 分组与线程绑定（使用外部线程模块）"
  fi
  return 0
}

ext_poll() {
  local _force=${1:-0}
  [ -f "$STATE_THREAD_ACTIVE" ] || {
    [ -s "$STATE_THREAD_APPLIED" ] && thread_disable
    return 0
  }
  thread_runtime_poll "$_force"
  return 0
}

ext_interval() {
  if [ -f "$STATE_THREAD_ACTIVE" ]; then
    printf '1'
  else
    printf '2'
  fi
}

ext_status() {
  local _cs _ts
  _cs=$(cpuset_current_line 2>/dev/null) && printf '线程亲和性: %s\n' "$_cs"
  if thread_engine_enabled; then
    _ts=$(thread_summary_text 2>/dev/null) && printf '线程调度: %s\n' "$_ts"
  else
    printf '线程调度: 已关闭（线程扩展总开关关闭，使用外部线程模块）\n'
  fi
  return 0
}

ext_detect() {
  local _r _g _tf
  if _r=$(cpuset_root); then
    printf 'cpuset: %s\n' "$_r"
    for _g in $CPUSET_GROUPS; do
      [ -e "$_r/$_g/cpus" ] && printf '    %s: cpus=%s\n' "$_g" "$(read_val "$_r/$_g/cpus")"
    done
    printf '    当前线程亲和性: %s\n' "$(cpuset_current_line 2>/dev/null)"
  else
    printf 'cpuset: 未找到 cpuset 目录（跳过线程亲和性）\n'
  fi
  if ! thread_engine_enabled; then
    printf '线程调度: 已关闭（线程扩展总开关关闭，使用外部线程模块）\n'
  elif [ -f "$STATE_THREAD_ACTIVE" ] && thread_active_parse; then
    if [ "$TH_ACTIVE_MODE" = "auto" ]; then
      if [ -n "$TH_ACTIVE_RULES" ]; then
        printf '线程调度: 已启用（自动选核，已绑定 %s 个线程；固定规则 %s）\n' "$(thread_applied_count)" "$TH_ACTIVE_RULES"
      else
        printf '线程调度: 已启用（自动选核（纯自动），已绑定 %s 个线程）\n' "$(thread_applied_count)"
      fi
    else
      printf '线程调度: 已启用（固定规则 %s，已绑定 %s 个线程）\n' "${TH_ACTIVE_RULES:-?}" "$(thread_applied_count)"
    fi
  elif _tf=$(thread_rules_path 2>/dev/null); then
    printf '线程调度: 未启用（可用规则文件 %s）\n' "$_tf"
  else
    printf '线程调度: 未启用（默认扩展内 profiles/threads.conf）\n'
  fi
  if thread_engine_enabled; then
    printf '调度引擎: 内置（不依赖 fas-rs / Uperf / Scene）\n'
  else
    printf '调度引擎: 核心内置调频（CPU / GPU / 显示 / 触控）+ 外部线程模块（线程扩展开关已关闭）\n'
  fi
  return 0
}

ext_json() {
  PS_THREAD_ACTIVE="$STATE_THREAD_ACTIVE" \
  PS_THREAD_APPLIED="$STATE_THREAD_APPLIED" \
  PS_THREAD_SAMPLE="$STATE_THREAD_SAMPLE" \
  PS_THREAD_COMPILE="$STATE_THREAD_COMPILE" \
  awk -f "$EXT_DIR/lib/thread_json.awk" </dev/null
}

ext_cmd() {
  local _sub=${1:-}
  case "$_sub" in
    thread)
      shift
      thread_ext_dirs
      thread_migrate_legacy
      cmd_thread "$@" ;;
    compile)
      shift
      thread_ext_dirs
      thread_migrate_legacy
      cmd_compile "$@" ;;
    *)
      err "线程扩展未知子命令: $_sub"
      return 2 ;;
  esac
}

ext_restore() {
  thread_disable
  cpuset_restore
  rm -f "$CPUSET_BASELINE" \
        "$STATE_THREAD_ACTIVE" "$STATE_THREAD_ACTIVE.tmp" "$STATE_THREAD_APPLIED" \
        "$STATE_THREAD_APPLIED.tmp" "$STATE_THREAD_SAMPLE" "$STATE_THREAD_SAMPLE.tmp" \
        "$STATE_THREAD_OBS" "$STATE_THREAD_OBS.tmp" "$STATE_THREAD_COMPILE" "$STATE_THREAD_COMPILE.tmp" \
        "$STATE_THREAD_COMPILE_AUTO" "$STATE_THREAD_COMPILE_AUTO.tmp" \
        "$STATE_THREAD_COMPILE_END" "$STATE_THREAD_COMPILE_END.tmp" \
        "$STATE_THREAD_COMPILE_SUPPRESS" "$STATE_THREAD_COMPILE_SUPPRESS.tmp" \
        "$STATE_THREAD_PENDING" "$STATE_THREAD_PENDING.tmp" "$STATE_THREAD_FG" "$STATE_THREAD_ENGINE" 2>/dev/null
  # 清理 v1.2.2 旧路径残留
  rm -f "$STATE_DIR"/thread_* "$STATE_DIR/cpuset_baseline" 2>/dev/null
  return 0
}

ext_on_app_change() {
  local _ev=${1:-} _pkg=${2:-} _mode=${3:-}
  case "$_ev" in
    nothread)
      # 当前前台被设为不接管线程：立即释放绑定（保留线程配置，下次轮询/apply 仍按规则判断）
      [ -f "$STATE_THREAD_ACTIVE" ] && thread_runtime_poll 1 ;;
    leave)
      : ;;
    enter|target-change)
      : ;;
  esac
  return 0
}
