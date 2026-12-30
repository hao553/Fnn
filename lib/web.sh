#!/system/bin/sh
# WebUI 数据接口：sched json
#
# 给模块内置页面 webroot/index.html 用：一次调用返回全部状态（JSON 单对象）。
# 只读：不写 sysfs、不改状态文件、不写日志。
# 本文件只准备只读数据并设置 PS_* 环境变量；频点换算与 JSON 输出由 lib/web.awk
# 在单个 awk 进程内完成（避免每次刷新 fork 上百个子进程）。

cmd_json() {
  local _now _dp _daemon=0 _model _brand _vendor _zram _f _line _path _thit=0 _tcand=0
  local _modes="" _logtail=""

  # json 保持只读：只读取平台探测缓存，不写缓存/状态/日志
  SCHED_PLATFORM_READONLY=1
  load_platform
  detect_cpu_clusters >/dev/null 2>&1
  find_gpu >/dev/null 2>&1

  _now=$(date +%s)
  _dp=""
  if [ -r "$STATE_DAEMON_PID" ]; then
    IFS= read -r _dp < "$STATE_DAEMON_PID" 2>/dev/null || :
    if [ -n "$_dp" ] && kill -0 "$_dp" 2>/dev/null; then _daemon=1; fi
  fi

  # 机型名：优先厂商市场名（MIUI/HyperOS 的 ro.product.marketname），退回型号
  _model=$(getprop ro.product.marketname 2>/dev/null)
  [ -n "$_model" ] || _model=$(getprop ro.product.model 2>/dev/null)
  _brand=$(getprop ro.product.brand 2>/dev/null)

  _vendor=$(detect_mem_vendor)
  _zram=$(zram_info)

  # 触控候选节点命中统计（纯 shell 判断存在性，不 fork）
  if [ -n "${TOUCH_NODES:-}" ]; then
    set -f
    for _line in $TOUCH_NODES; do
      _path=${_line%%|*}
      case "$_path" in ''|\#*) continue ;; esac
      set +f
      for _f in $_path; do
        _tcand=$((_tcand + 1))
        if [ -e "$_f" ]; then _thit=$((_thit + 1)); fi
      done
      set -f
    done
    set +f
  fi

  # 显示模式：优先读缓存；缓存缺失时才回退一次实时探测（不写文件，保持只读）
  if [ ! -s "$STATE_DISPLAY_MODES" ]; then
    _modes=$(display_modes 2>/dev/null)
  fi

  if [ -r "$LOG_FILE" ]; then
    _logtail=$(tail -n 12 "$LOG_FILE" 2>/dev/null)
  fi

  PS_VER="$SCHED_VERSION"
  PS_PLATFORM_ID="${PLATFORM_ID:-generic}"
  PS_PLATFORM_NAME="${PLATFORM_NAME:-未知}"
  PS_MODEL="$_model"
  PS_BRAND="$_brand"
  PS_VENDOR="$_vendor"
  PS_ZRAM="$_zram"
  PS_NOW="$_now"
  PS_DPID="$_dp"
  PS_DAEMON="$_daemon"
  PS_HITS="$_thit"
  PS_CANDS="$_tcand"
  PS_MODES="$_modes"
  PS_LOGTAIL="$_logtail"
  PS_LITTLE="${POLICY_LITTLE:-}"
  PS_BIG="${POLICY_BIG:-}"
  PS_GPU_BASE="${GPU_BASE:-}"
  PS_GPU_DEV="${GPU_DEVFREQ:-}"
  PS_SYS="$SCHED_SYS"
  PS_PROC="$SCHED_PROC"
  PS_STATE="$STATE_DIR"
  PS_PROFILES="$PROFILE_DIR"
  PS_APPS="$APP_RULES_FILE"
  PS_CPUSET=$(cpuset_root 2>/dev/null)
  PS_THREAD_ACTIVE="$STATE_THREAD_ACTIVE"
  PS_THREAD_APPLIED="$STATE_THREAD_APPLIED"
  PS_THREAD_SAMPLE="$STATE_THREAD_SAMPLE"
  PS_THREAD_COMPILE="$STATE_THREAD_COMPILE"
  PS_INSTALLED="$STATE_APP_INSTALLED"
  PS_LABELS="$STATE_APP_LABELS"
  PS_INSTALLED_TS=$(read_val "$STATE_APP_INSTALLED_TS")
  PS_GUARD="${GUARD_ENABLED:-1}"
  PS_GLOCK="${GUARD_LOCK_FREQ:-0}"
  PS_REF_ON="${REFRESH_ENABLED:-1}"
  PS_TOUCH_ON="${TOUCH_ENABLED:-1}"
  PS_APP_ON="${APP_MODE_ENABLED:-1}"
  PS_THREAD_ON="${THREAD_ENGINE_ENABLED:-0}"
  export PS_VER PS_PLATFORM_ID PS_PLATFORM_NAME PS_MODEL PS_BRAND PS_VENDOR PS_ZRAM
  export PS_NOW PS_DPID PS_DAEMON PS_HITS PS_CANDS PS_MODES PS_LOGTAIL
  export PS_LITTLE PS_BIG PS_GPU_BASE PS_GPU_DEV PS_SYS PS_PROC PS_STATE PS_PROFILES PS_APPS PS_INSTALLED PS_LABELS PS_INSTALLED_TS
  export PS_GUARD PS_GLOCK PS_REF_ON PS_TOUCH_ON PS_APP_ON PS_THREAD_ON PS_CPUSET PS_THREAD_ACTIVE PS_THREAD_APPLIED PS_THREAD_SAMPLE PS_THREAD_COMPILE

  awk -f "$SCHED_ROOT/lib/web.awk" </dev/null
}
