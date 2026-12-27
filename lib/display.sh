#!/system/bin/sh
# 屏幕刷新率控制
#
# 策略（按顺序叠加，能生效几个算几个）：
#   1) Android 系统设置：settings put/get/delete system peak_refresh_rate / min_refresh_rate
#      —— AOSP 原生字段，部分厂商系统会忽略；无需改动 SurfaceFlinger 状态
#   2) SurfaceFlinger backdoor：service call SurfaceFlinger 1035 i32 <configId>
#      —— 强制把内屏切到某个显示模式（需要 root / shell 权限），-1 表示解除强制
#
# 目标值：max（最高可用刷新率，对应“拉到最高”）、auto（恢复系统默认）、<数字>（如 60/90/120）

# 解析当前设备支持的显示模式，输出 "id fps" 行（实时 dumpsys，只在缓存缺失 / detect 时调用）
display_modes() {
  local _out
  _out=$(dumpsys SurfaceFlinger 2>/dev/null)
  printf '%s\n' "$_out" | awk '
    {
      id = ""; fps = ""
      if (match($0, /id=[0-9]+/)) id = substr($0, RSTART + 3, RLENGTH - 3)
      if (match($0, /fps=[0-9]+(\.[0-9]+)?/)) fps = substr($0, RSTART + 4, RLENGTH - 4)
      if (id != "" && fps != "") printf "%s %s\n", id, fps
    }' | awk '!seen[$1]++'
}

# 重新探测并写入缓存（硬件显示模式固定，缓存后切模式/刷新页面不再 dumpsys）
refresh_display_modes_cache() {
  local _m
  _m=$(display_modes 2>/dev/null)
  [ -n "$_m" ] || return 1
  ensure_dirs 2>/dev/null || return 1
  printf '%s\n' "$_m" > "$STATE_DISPLAY_MODES" 2>/dev/null
  return 0
}

# 优先读缓存；缓存不存在时回退到实时探测
display_modes_cached() {
  if [ -s "$STATE_DISPLAY_MODES" ]; then
    cat "$STATE_DISPLAY_MODES"
  else
    display_modes
  fi
}

# 选一个显示模式 → 输出 "id fps"
#   $1 = max 或 目标 fps
pick_display_mode() {
  local _modes _want=$1
  _modes=$(display_modes_cached)
  [ -n "$_modes" ] || return 1
  printf '%s\n' "$_modes" | awk -v want="$_want" '
    {
      id = $1; fps = $2 + 0
      if (want == "max") {
        if (best == "" || fps > bestfps || (fps == bestfps && id + 0 > bestid + 0)) {
          best = id; bestfps = fps; bestid = id
        }
      } else {
        t = want + 0; d = (fps > t) ? fps - t : t - fps
        if (best == "" || d < bd || (d == bd && fps < bestfps)) {
          best = id; bestfps = fps; bestid = id; bd = d
        }
      }
    }
    END { if (best != "") printf "%s %.0f\n", best, bestfps }'
}

# 写入/删除系统刷新率设置
apply_setting() {
  command -v settings >/dev/null 2>&1 || return 1
  if [ -z "$2" ] || [ "$2" = "null" ]; then
    settings delete system "$1" >/dev/null 2>&1
  else
    settings put system "$1" "$2" >/dev/null 2>&1
  fi
}

# 按基线恢复系统设置（auto 时使用）
restore_settings_baseline() {
  local _k _v
  command -v settings >/dev/null 2>&1 || return 0
  for _k in peak_refresh_rate min_refresh_rate; do
    _v=$(baseline_get "setting" "$_k")
    apply_setting "$_k" "$_v"
  done
}

# 应用刷新率目标；结果写入全局 REFRESH_APPLIED 供摘要展示
apply_refresh() {
  local _want=${1:-max} _sel _id _fps
  REFRESH_APPLIED=""

  if [ "$_want" = "keep" ]; then
    REFRESH_APPLIED="保持现状"
    return 0
  fi

  if [ "$_want" = "auto" ]; then
    restore_settings_baseline
    if command -v service >/dev/null 2>&1; then
      service call SurfaceFlinger 1035 i32 -1 >/dev/null 2>&1
    fi
    REFRESH_APPLIED="auto（恢复系统默认）"
    log "刷新率: auto（恢复系统默认，解除 SurfaceFlinger 强制）"
    return 0
  fi

  if [ "$_want" = "off" ]; then
    restore_settings_baseline
    if command -v service >/dev/null 2>&1; then
      service call SurfaceFlinger 1035 i32 -1 >/dev/null 2>&1
    fi
    REFRESH_APPLIED="已关闭（恢复系统默认）"
    log "刷新率: 调整已关闭（恢复系统默认，解除 SurfaceFlinger 强制）"
    return 0
  fi

  _sel=$(pick_display_mode "$_want")
  if [ -n "$_sel" ]; then
    _id=$(printf '%s' "$_sel" | awk '{print $1}')
    _fps=$(printf '%s' "$_sel" | awk '{print $2}')
  else
    _id=""
    _fps=""
    case "$_want" in
      max) _fps="" ;;
      *) _fps=$_want ;;
    esac
  fi

  if [ -n "$_fps" ]; then
    if command -v settings >/dev/null 2>&1; then
      settings put system peak_refresh_rate "$_fps" >/dev/null 2>&1
      settings put system min_refresh_rate "$_fps" >/dev/null 2>&1
    fi
  fi
  if [ -n "$_id" ] && command -v service >/dev/null 2>&1; then
    service call SurfaceFlinger 1035 i32 "$_id" >/dev/null 2>&1
  fi

  if [ -n "$_fps" ]; then
    REFRESH_APPLIED="${_fps}Hz（config id=${_id:-未知}）"
  else
    REFRESH_APPLIED="未生效（未解析到显示模式，也无有效目标）"
  fi
  log "刷新率: 目标=$_want 选中=${_fps:-?}Hz config=${_id:-?}"
  return 0
}
