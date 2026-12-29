#!/system/bin/sh
# CPU 调频控制（不写死 policy 编号：运行时按 cpuinfo_max_freq 自动区分大小核集群）

# 探测 CPU 集群 → 设置全局 POLICY_LITTLE / POLICY_BIG（均为 policy 目录的绝对路径）
detect_cpu_clusters() {
  POLICY_LITTLE=""
  POLICY_BIG=""
  local _d _f _out
  _out=""
  for _d in "$SCHED_SYS"/devices/system/cpu/cpufreq/policy*; do
    [ -d "$_d" ] || continue
    _f=$(read_val "$_d/cpuinfo_max_freq")
    [ -n "$_f" ] || _f=$(read_val "$_d/scaling_max_freq")
    is_uint "$_f" || _f=0
    _out="${_out}${_f} ${_d}
"
  done
  [ -n "$_out" ] || return 1
  POLICY_LITTLE=$(printf '%s' "$_out" | sort -n | head -1 | awk '{print $2}')
  POLICY_BIG=$(printf '%s' "$_out" | sort -n | tail -1 | awk '{print $2}')
  [ -n "$POLICY_LITTLE" ] && [ -n "$POLICY_BIG" ]
}

# 在可用频点列表里按百分比挑频点
#   $1 频率列表（空格分隔） $2 最低频 $3 最高频 $4 百分比 $5 up|down
#   up   = 取 >= 目标的最低档（用于 min_freq，保证不低于目标）
#   down = 取 <= 目标的最高档（用于 max_freq，保证不高于目标）
pick_freq() {
  printf '%s\n' "$1" | tr ' ' '\n' | awk -v p="$4" -v lo="$2" -v hi="$3" -v d="$5" '
    BEGIN { t = lo + (hi - lo) * p / 100; best = "" }
    /^[0-9]+$/ {
      v = $1 + 0
      if (d == "up") {
        if (v >= t - 0.5 && (best == "" || v < best)) best = v
      } else {
        if (v <= t + 0.5 && (best == "" || v > best)) best = v
      }
    }
    END { if (best != "") printf "%.0f\n", best }'
}

# policy 目录 + 百分比 → 频点（kHz）
freq_for_pct() {
  local _dir=$1 _pct=$2 _dirn=$3 _avail _lo _hi
  is_uint "$_pct" || { _pct=${_pct%%.*}; is_uint "$_pct" || _pct=0; }
  _avail=$(read_list "$_dir/scaling_available_frequencies")
  _lo=$(read_val "$_dir/cpuinfo_min_freq")
  [ -n "$_lo" ] || _lo=$(read_val "$_dir/scaling_min_freq")
  _hi=$(read_val "$_dir/cpuinfo_max_freq")
  [ -n "$_hi" ] || _hi=$(read_val "$_dir/scaling_max_freq")
  is_uint "$_lo" && is_uint "$_hi" || return 1
  [ -n "$_avail" ] || _avail="$_lo $_hi"
  pick_freq "$_avail" "$_lo" "$_hi" "$_pct" "$_dirn"
}

# 选一个真的在 available_governors 里的调速器（优先用户要的，其次 schedutil，再次第一个）
pick_governor() {
  local _dir=$1 _want=$2 _avail _g
  _avail=$(read_list "$_dir/scaling_available_governors")
  if [ -n "$_avail" ]; then
    for _g in $_want schedutil interactive conservative ondemand performance powersave; do
      case " $_avail " in
        *" $_g "*) printf '%s' "$_g"; return 0 ;;
      esac
    done
    printf '%s' "$_avail" | awk '{print $1}'
    return 0
  fi
  printf '%s' "$_want"
}

# 找到该 policy 对应的 schedutil 参数目录
find_schedutil_dir() {
  local _dir=$1 _cpu
  if [ -d "$_dir/schedutil" ]; then
    printf '%s' "$_dir/schedutil"
    return 0
  fi
  _cpu=$(read_list "$_dir/related_cpus" | awk "{print \$1}")
  [ -n "$_cpu" ] || _cpu=$(read_list "$_dir/affected_cpus" | awk "{print \$1}")
  if [ -n "$_cpu" ] && [ -d "$SCHED_SYS/devices/system/cpu/cpu$_cpu/cpufreq/schedutil" ]; then
    printf '%s' "$SCHED_SYS/devices/system/cpu/cpu$_cpu/cpufreq/schedutil"
    return 0
  fi
  return 1
}

# 给一个集群应用当前 profile（profile 变量：${ROLE}_GOVERNOR / _MIN_PCT / _MAX_PCT）
apply_cpu_role() {
  local _role=$1 _dir=$2
  local _gov _minpct _maxpct _used _min _max _floor _su _hf
  [ -n "$_dir" ] && [ -d "$_dir" ] || { log "WARN CPU 集群($_role) 不存在，跳过"; return 1; }

  case "$_role" in
    LITTLE)
      _gov=$LITTLE_GOVERNOR; _minpct=$LITTLE_MIN_PCT; _maxpct=$LITTLE_MAX_PCT ;;
    BIG)
      _gov=$BIG_GOVERNOR; _minpct=$BIG_MIN_PCT; _maxpct=$BIG_MAX_PCT ;;
    *) return 1 ;;
  esac

  _used=$(pick_governor "$_dir" "$_gov")
  write_val "$_dir/scaling_governor" "$_used" && guard_record "$_dir/scaling_governor" "$_used"

  _min=$(freq_for_pct "$_dir" "$_minpct" up)
  _max=$(freq_for_pct "$_dir" "$_maxpct" down)
  [ -n "$_max" ] || _max=$(read_val "$_dir/cpuinfo_max_freq")
  [ -n "$_min" ] || _min=$(read_val "$_dir/cpuinfo_min_freq")
  if [ -n "$_min" ] && [ -n "$_max" ] && [ "$_min" -gt "$_max" ] 2>/dev/null; then
    _min=$_max
  fi

  # 安全顺序：先放开下限 → 写上限 → 写目标下限
  _floor=$(read_val "$_dir/cpuinfo_min_freq")
  [ -n "$_floor" ] || _floor=$(read_val "$_dir/scaling_min_freq")
  [ -n "$_floor" ] && write_val "$_dir/scaling_min_freq" "$_floor" >/dev/null
  [ -n "$_max" ] && write_val "$_dir/scaling_max_freq" "$_max" >/dev/null
  [ -n "$_min" ] && write_val "$_dir/scaling_min_freq" "$_min" >/dev/null

  if [ "${GUARD_LOCK_FREQ:-0}" = "1" ]; then
    [ -n "$_max" ] && guard_record "$_dir/scaling_max_freq" "$_max"
    [ -n "$_min" ] && guard_record "$_dir/scaling_min_freq" "$_min"
  fi

  # schedutil 参数（可选）
  _su=$(find_schedutil_dir "$_dir")
  if [ -n "$_su" ]; then
    if [ -n "${SCHEDUTIL_UP_LIMIT_US:-}" ]; then
      write_val "$_su/up_rate_limit_us" "$SCHEDUTIL_UP_LIMIT_US" && guard_record "$_su/up_rate_limit_us" "$SCHEDUTIL_UP_LIMIT_US"
    fi
    if [ -n "${SCHEDUTIL_DOWN_LIMIT_US:-}" ]; then
      write_val "$_su/down_rate_limit_us" "$SCHEDUTIL_DOWN_LIMIT_US" && guard_record "$_su/down_rate_limit_us" "$SCHEDUTIL_DOWN_LIMIT_US"
    fi
    if [ -n "${SCHEDUTIL_BOOST:-}" ]; then
      write_val "$_su/boost" "$SCHEDUTIL_BOOST" && guard_record "$_su/boost" "$SCHEDUTIL_BOOST"
    fi
    if [ -n "${SCHEDUTIL_HISPEED_PCT:-}" ]; then
      _hf=$(freq_for_pct "$_dir" "$SCHEDUTIL_HISPEED_PCT" up)
      if [ -n "$_hf" ]; then
        write_val "$_su/hispeed_freq" "$_hf" && guard_record "$_su/hispeed_freq" "$_hf"
      fi
    fi
  fi
  log "CPU $_role ($_dir): governor=$_used min=$_min max=$_max"
  return 0
}
