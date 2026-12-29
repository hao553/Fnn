#!/system/bin/sh
# GPU（Adreno / kgsl）调频控制

# 定位 GPU 节点：GPU_BASE = /sys/class/kgsl/kgsl-3d0，GPU_DEVFREQ = 其 devfreq 目录（或独立 devfreq 设备）
find_gpu() {
  GPU_BASE=""
  GPU_DEVFREQ=""
  local _d
  [ -d "$SCHED_SYS/class/kgsl/kgsl-3d0" ] && GPU_BASE="$SCHED_SYS/class/kgsl/kgsl-3d0"
  if [ -n "$GPU_BASE" ] && [ -d "$GPU_BASE/devfreq" ]; then
    GPU_DEVFREQ="$GPU_BASE/devfreq"
  fi
  if [ -z "$GPU_DEVFREQ" ]; then
    for _d in "$SCHED_SYS"/class/devfreq/*kgsl* "$SCHED_SYS"/class/devfreq/*gpu*; do
      if [ -d "$_d" ]; then GPU_DEVFREQ="$_d"; break; fi
    done
  fi
  [ -n "$GPU_BASE" ] || [ -n "$GPU_DEVFREQ" ]
}

# GPU 可用频点（优先 devfreq 自己的列表，保证与 min_freq/max_freq 同单位）
gpu_freq_list() {
  local _l=""
  if [ -n "${GPU_DEVFREQ:-}" ]; then
    _l=$(read_list "$GPU_DEVFREQ/available_frequencies")
    [ -n "$_l" ] && { printf '%s' "$_l"; return 0; }
  fi
  if [ -n "${GPU_BASE:-}" ]; then
    _l=$(read_list "$GPU_BASE/gpu_available_frequencies")
    [ -n "$_l" ] && { printf '%s' "$_l"; return 0; }
  fi
  printf '%s %s' "$(read_val "${GPU_DEVFREQ:-}/min_freq")" "$(read_val "${GPU_DEVFREQ:-}/max_freq")"
}

pick_gpu_governor() {
  local _want=$1 _avail _g _dir
  _dir="${GPU_DEVFREQ:-}"
  if [ -z "$_dir" ] && [ -n "${GPU_BASE:-}" ] && [ -r "$GPU_BASE/available_governors" ]; then
    _dir="$GPU_BASE"
  fi
  [ -n "$_dir" ] || { printf '%s' "$_want"; return 0; }
  _avail=$(read_list "$_dir/available_governors")
  if [ -n "$_avail" ]; then
    for _g in $_want msm-adreno-tz simple_ondemand performance powersave; do
      case " $_avail " in
        *" $_g "*) printf '%s' "$_g"; return 0 ;;
      esac
    done
    printf '%s' "$_avail" | awk '{print $1}'
    return 0
  fi
  printf '%s' "$_want"
}

# 在频点表里按 MHz 目标挑频点（$1 列表 $2 目标 Hz $3 up|down）
#   up   = 取 >= 目标的最低档（用于下限 min_freq）
#   down = 取 <= 目标的最高档（用于上限 max_freq，保证不高于目标；
#          目标低于全部频点时取最低档）
pick_gpu_mhz() {
  printf '%s\n' "$1" | tr ' ' '\n' | awk -v t="$2" -v d="$3" '
    /^[0-9]+$/ {
      v = $1 + 0
      if (d == "up") {
        if (v >= t && (best == "" || v < best)) best = v
      } else {
        if (v <= t && (best == "" || v > best)) best = v
        if (lo == "" || v < lo) lo = v
      }
    }
    END {
      if (best != "") printf "%.0f\n", best
      else if (d != "up" && lo != "") printf "%.0f\n", lo
    }'
}

# 按当前 profile：GPU_GOVERNOR / GPU_MIN_PCT / GPU_MAX_PCT / GPU_MIN_MHZ / GPU_MAX_MHZ /
#                ADRENOBOOST / GPU_FORCE_ON
#   GPU_MIN_MHZ / GPU_MAX_MHZ 显式 MHz 目标（优先于百分比）：
#     min 取 >= 目标的最低档；max 取 <= 目标的最高档（目标低于全部频点时取最低档）
apply_gpu() {
  local _list _lo _hi _min _max _gov _f _t _m _gdir _kmin _kmax _kgov
  if ! find_gpu; then
    log "WARN 未发现 GPU 节点，跳过 GPU 调频"
    return 1
  fi
  _list=$(gpu_freq_list)
  _lo=$(printf '%s\n' "$_list" | tr ' ' '\n' | grep -E '^[0-9]+$' | sort -n | head -1)
  _hi=$(printf '%s\n' "$_list" | tr ' ' '\n' | grep -E '^[0-9]+$' | sort -n | tail -1)
  # 目标节点：优先 devfreq；老 kgsl（无 devfreq）退回 max_gpuclk / min_gpuclk
  if [ -n "${GPU_DEVFREQ:-}" ]; then
    _gdir="$GPU_DEVFREQ"; _kmin="min_freq"; _kmax="max_freq"; _kgov="governor"
  elif [ -n "${GPU_BASE:-}" ] && [ -e "$GPU_BASE/max_gpuclk" ]; then
    _gdir="$GPU_BASE"; _kmin="min_gpuclk"; _kmax="max_gpuclk"; _kgov="governor"
  else
    log "WARN GPU 缺少 devfreq / max_gpuclk 节点，跳过 GPU 调频"
    return 1
  fi
  if [ -z "$_lo" ] || [ -z "$_hi" ]; then
    log "WARN GPU 频点信息不完整（lo=$_lo hi=$_hi dir=$_gdir），跳过"
    return 1
  fi
  _min=$(pick_freq "$_list" "$_lo" "$_hi" "$GPU_MIN_PCT" up)
  _max=$(pick_freq "$_list" "$_lo" "$_hi" "$GPU_MAX_PCT" down)
  [ -n "$_min" ] || _min=$_lo
  [ -n "$_max" ] || _max=$_hi

  # 显式 MHz 目标覆盖百分比结果；没有精确档位时取相邻档
  if is_uint "${GPU_MIN_MHZ:-}" && [ "${GPU_MIN_MHZ:-0}" -gt 0 ]; then
    _t=$((GPU_MIN_MHZ * 1000000))
    _m=$(pick_gpu_mhz "$_list" "$_t" up)
    if [ -n "$_m" ]; then
      _min=$_m
    else
      log "WARN GPU_MIN_MHZ=$GPU_MIN_MHZ 高于所有可用频点，改用最高档 $_hi"
      _min=$_hi
    fi
  fi
  if is_uint "${GPU_MAX_MHZ:-}" && [ "${GPU_MAX_MHZ:-0}" -gt 0 ]; then
    _t=$((GPU_MAX_MHZ * 1000000))
    _m=$(pick_gpu_mhz "$_list" "$_t" down)
    if [ -n "$_m" ]; then
      _max=$_m
      [ "$_m" = "$((GPU_MAX_MHZ * 1000000))" ] || log "GPU 上限目标 ${GPU_MAX_MHZ}MHz 无精确档，落到可用档 $((_m / 1000000))MHz"
    else
      log "WARN GPU_MAX_MHZ=$GPU_MAX_MHZ 无法匹配频点，沿用百分比结果 $_max"
    fi
  fi
  if [ "$_min" -gt "$_max" ] 2>/dev/null; then _min=$_max; fi

  _gov=$(pick_gpu_governor "$GPU_GOVERNOR")
  if [ -e "$_gdir/$_kgov" ]; then
    write_val "$_gdir/$_kgov" "$_gov" && guard_record "$_gdir/$_kgov" "$_gov"
  fi
  # 安全顺序：min 放最低 → 写 max → 写目标 min（老 kgsl 可能只有 max_gpuclk，缺的节点跳过）
  if [ -e "$_gdir/$_kmin" ]; then
    write_val "$_gdir/$_kmin" "$_lo" >/dev/null
  fi
  if [ -e "$_gdir/$_kmax" ]; then
    write_val "$_gdir/$_kmax" "$_max" >/dev/null
  fi
  if [ -e "$_gdir/$_kmin" ]; then
    write_val "$_gdir/$_kmin" "$_min" >/dev/null
  fi
  if [ "${GUARD_LOCK_FREQ:-0}" = "1" ]; then
    [ -e "$_gdir/$_kmin" ] && guard_record "$_gdir/$_kmin" "$_min"
    [ -e "$_gdir/$_kmax" ] && guard_record "$_gdir/$_kmax" "$_max"
  fi

  # adrenoboost（高通 GPU boost 档位 0~3）
  _f=$(first_existing "${GPU_DEVFREQ:+$GPU_DEVFREQ/adrenoboost}" "${GPU_BASE:+$GPU_BASE/adrenoboost}" "${GPU_BASE:+$GPU_BASE/devfreq/adrenoboost}") || _f=""
  if [ -n "$_f" ] && [ -n "${ADRENOBOOST:-}" ]; then
    write_val "$_f" "$ADRENOBOOST" && guard_record "$_f" "$ADRENOBOOST"
  fi

  # 跑分模式可选的“强制上电”三件套
  if [ "${GPU_FORCE_ON:-0}" = "1" ]; then
    for _f in "${GPU_BASE:-}/force_clk_on" "${GPU_BASE:-}/force_bus_on" "${GPU_BASE:-}/force_rail_on"; do
      [ -n "$_f" ] && [ -e "$_f" ] && write_val "$_f" 1 >/dev/null
    done
  elif [ "${GPU_FORCE_ON:-0}" = "0" ]; then
    for _f in "${GPU_BASE:-}/force_clk_on" "${GPU_BASE:-}/force_bus_on" "${GPU_BASE:-}/force_rail_on"; do
      [ -n "$_f" ] && [ -e "$_f" ] && write_val "$_f" 0 >/dev/null
    done
  fi

  log "GPU: governor=$_gov min=$_min max=$_max boost=${ADRENOBOOST:-} force_on=${GPU_FORCE_ON:-}"
  return 0
}
