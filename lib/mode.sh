#!/system/bin/sh
# 模式加载 / 应用 / CLI 子命令

MODE_NAMES="normal gaming benchmark powersave"
STATE_BENCH_TIMER_PID="$STATE_DIR/bench_timer.pid"

mode_is_valid() {
  case "${1:-}" in
    normal|gaming|benchmark|powersave) return 0 ;;
    *) return 1 ;;
  esac
}

mode_label() {
  case "${1:-}" in
    normal) printf 'normal（普通模式）' ;;
    gaming) printf 'gaming（游戏模式）' ;;
    benchmark) printf 'benchmark（跑分模式）' ;;
    powersave) printf 'powersave（省电模式）' ;;
    *) printf '%s' "${1:-?}" ;;
  esac
}

# 读入模式配置（先把全部字段重置为默认，再覆盖，防止上一个模式残留）
load_profile() {
  local _mode=$1 _pf
  _pf="$PROFILE_DIR/$_mode.conf"
  [ -f "$_pf" ] || return 1

  LITTLE_GOVERNOR=schedutil; LITTLE_MIN_PCT=15; LITTLE_MAX_PCT=70
  BIG_GOVERNOR=schedutil;    BIG_MIN_PCT=20;    BIG_MAX_PCT=75
  SCHEDUTIL_UP_LIMIT_US=""
  SCHEDUTIL_DOWN_LIMIT_US=""
  SCHEDUTIL_HISPEED_PCT=""
  SCHEDUTIL_BOOST=""
  GPU_GOVERNOR=msm-adreno-tz; GPU_MIN_PCT=0; GPU_MAX_PCT=55
  GPU_MIN_MHZ=""; GPU_MAX_MHZ=""
  ADRENOBOOST=0; GPU_FORCE_ON=0
  REFRESH=max; TOUCH=normal; BENCHMARK_TIMEOUT=0
  VM_SWAPPINESS=""; VM_DIRTY_RATIO=""; VM_DIRTY_BACKGROUND_RATIO=""
  VM_DIRTY_WRITEBACK_CENTISECS=""; VM_DIRTY_EXPIRE_CENTISECS=""; VM_VFS_CACHE_PRESSURE=""
  # 线程亲和性（cpuset）默认关闭，只有 profile 里显式 CPUSET_ENABLED=1 才启用
  CPUSET_ENABLED=0
  CPUSET_TOP_APP=""; CPUSET_UI=""; CPUSET_FOREGROUND=""; CPUSET_BACKGROUND=""
  CPUSET_SYSTEM_BACKGROUND=""; CPUSET_RESTRICTED=""
  # 线程级调度默认关闭，profile 里显式 THREAD_ENABLED=1 才启用
  THREAD_ENABLED=0
  THREAD_MODE="auto"        # auto=前台 App 按占用自动选核；rules=按线程名固定规则
  THREAD_RULES_FILE="threads.conf"
  THREAD_TOP_N=2            # 自动模式下上大核的线程名额（按占用排名）
  THREAD_ACTIVE_PCT=5       # 活跃门槛：平滑占用达到该百分比才参与大核排名
  THREAD_CONFIRM_ROUNDS=2   # 大核归属变化需连续确认的轮数（每轮约 2 秒）
  THREAD_RENDER_GUARD=1     # 1=渲染类线程至少保留一个大核名额
  THREAD_DYN_WINDOWS=3; THREAD_DYN_WIN_PCT=25; THREAD_DYN_AVG_PCT=35
  THREAD_DYN_DOWN_PCT=10; THREAD_DYN_DOWN_WINDOWS=2; THREAD_MIGRATE_MIN=3
  THREAD_DYN_MAX=1; THREAD_SPIKE_PCT=60; THREAD_SPIKE_WINDOWS=1; THREAD_SPIKE_WAKE=20
  THREAD_SAMPLE_MS=500; THREAD_OBSERVE_MS=2000; THREAD_OBS_SAMPLE_MS=250
  THREAD_OBS_PEAK_PCT=60; THREAD_OBS_AVG_PCT=30
  THREAD_COMPILE_MAX_MS=300000; THREAD_COMPILE_EXIT_CORES=1; THREAD_COMPILE_EXIT_WINDOWS=5

  . "$_pf"
  return 0
}

refresh_override() {
  [ -f "$STATE_REFRESH_OVERRIDE" ] && read_val "$STATE_REFRESH_OVERRIDE"
  return 0
}

touch_override() {
  [ -f "$STATE_TOUCH_OVERRIDE" ] && read_val "$STATE_TOUCH_OVERRIDE"
  return 0
}

kill_bench_timer() {
  local _tp _p
  if [ -f "$STATE_BENCH_TIMER_PID" ]; then
    for _p in $(cat "$STATE_BENCH_TIMER_PID" 2>/dev/null); do
      kill "$_p" 2>/dev/null
    done
    rm -f "$STATE_BENCH_TIMER_PID"
  fi
  return 0
}

# 跑分模式超时回退：没有守护进程时自己起一个定时器
# 定时器是独立脚本进程（lib/timer.sh），不继承调用方的管道 fd，
# 在 $(sched mode benchmark) 这种命令替换里调用也不会被挂住。
spawn_benchmark_timer() {
  local _secs=$1 _dp
  is_uint "$_secs" && [ "$_secs" -gt 0 ] 2>/dev/null || return 0
  _dp=$(read_val "$STATE_DAEMON_PID")
  if [ -n "$_dp" ] && kill -0 "$_dp" 2>/dev/null; then
    return 0   # 守护进程在跑，由它负责超时
  fi
  sh "$SCHED_ROOT/lib/timer.sh" "$_secs" "$STATE_BENCH_TIMER_PID" "$SCHED_ROOT/sched" >/dev/null 2>&1 &
  return 0
}

# 应用一个模式：加载配置 → 探测环境 → 写 CPU/GPU → 显示层 → 内存微调 → 状态
apply_mode() {
  local _mode=$1 _src=${2:-cli} _rf _tf _now _pd _th_off=0

  mode_is_valid "$_mode" || { err "未知模式: $_mode"; return 1; }
  load_profile "$_mode" || { err "缺少配置文件: $PROFILE_DIR/$_mode.conf"; return 1; }
  ensure_dirs || return 1
  acquire_lock

  ensure_baseline
  load_platform
  detect_cpu_clusters || log "WARN 未探测到 cpufreq policy"
  find_gpu || log "WARN 未探测到 GPU 节点"

  # 守护规格随本次 apply 重建（所有 guard_record 完成后统一固化）
  : > "$STATE_GUARD_TMP"

  # CPU / GPU 始终由本模块直接调频（内置调度，不依赖外部管理器）
  apply_cpu_role LITTLE "$POLICY_LITTLE"
  apply_cpu_role BIG "$POLICY_BIG"
  # 多于两个集群时（如 6 Gen 4 的 1+3+4），中间集群也套用大核参数
  for _pd in "$SCHED_SYS"/devices/system/cpu/cpufreq/policy*; do
    [ -d "$_pd" ] || continue
    [ "$_pd" = "$POLICY_LITTLE" ] && continue
    [ "$_pd" = "$POLICY_BIG" ] && continue
    apply_cpu_role BIG "$_pd"
  done
  apply_gpu

  # 显示层：刷新率（覆盖值优先，其次模式配置；开关关闭时恢复系统默认并跳过该层）
  _rf=$(refresh_override)
  [ -n "$_rf" ] || _rf="$REFRESH"
  [ "${REFRESH_ENABLED:-1}" = "1" ] || _rf=off
  apply_refresh "$_rf"

  # 触控采样率（覆盖值优先；开关关闭时恢复基线并跳过该层）
  _tf=$(touch_override)
  [ -n "$_tf" ] || _tf="$TOUCH"
  [ "${TOUCH_ENABLED:-1}" = "1" ] || _tf=off
  apply_touch "$_tf"

  # 内存轻量调度
  apply_mem

  # 线程级调度（自动选核 / 固定规则）：可用时把 top-app 组级限制放开为 all，
  # 否则保留 profile 的 CPUSET_TOP_APP（退回原来的 cpuset 分组行为）
  THREAD_ACTIVE=0
  THREAD_ACTIVE_RULES=""
  if thread_engine_enabled; then
    if thread_prepare; then
      CPUSET_TOP_APP="all"
    fi
  else
    # 内置线程调度总开关已关闭：不写 cpuset、不绑定线程，交给用户自己的线程调度模块
    CPUSET_ENABLED=0
    THREAD_ACTIVE_MODE=""
    _th_off=1
  fi

  # 线程亲和性（cpuset）：profile 启用时写入，否则恢复基线
  cpuset_sync

  # 线程级调度：启用则记录并开始绑定 / 采样；否则恢复之前绑定
  thread_sync_mode
  if [ "${_th_off:-0}" = "1" ]; then
    log "内置线程调度已关闭：跳过 cpuset 分组与线程绑定（使用外部线程模块）"
  fi

  # 固化守护规格
  if [ "${GUARD_ENABLED:-1}" = "1" ] && [ -s "$STATE_GUARD_TMP" ]; then
    cp "$STATE_GUARD_TMP" "$STATE_GUARD_SPEC" 2>/dev/null
  else
    : > "$STATE_GUARD_SPEC"
  fi

  # 状态落盘
  printf '%s' "$_mode" > "$STATE_MODE_APPLIED"
  printf '%s' "$_mode" > "$STATE_MODE_TARGET"

  # 跑分模式超时回退
  kill_bench_timer
  if [ "$_mode" = "benchmark" ] && [ "${BENCH_NO_TIMEOUT:-0}" != "1" ] \
     && is_uint "${BENCHMARK_TIMEOUT}" && [ "${BENCHMARK_TIMEOUT}" -gt 0 ]; then
    _now=$(date +%s)
    printf '%s' "$((_now + BENCHMARK_TIMEOUT))" > "$STATE_BENCH_DEADLINE"
    spawn_benchmark_timer "$BENCHMARK_TIMEOUT"
  else
    rm -f "$STATE_BENCH_DEADLINE"
  fi

  write_summary "$_mode"
  log "apply_mode mode=$_mode src=$_src"
  release_lock
  return 0
}

# 从 sysfs 现场重读并生成摘要
write_summary() {
  local _mode=$1 _out _p _gov _min _max _d _cs _ts

  detect_cpu_clusters >/dev/null 2>&1
  find_gpu >/dev/null 2>&1

  _out="模式: $(mode_label "$_mode")
平台: ${PLATFORM_ID:-generic} - ${PLATFORM_NAME:-未知}"

  _p=${POLICY_LITTLE:-}
  if [ -n "$_p" ]; then
    _gov=$(read_val "$_p/scaling_governor")
    _min=$(read_val "$_p/scaling_min_freq")
    _max=$(read_val "$_p/scaling_max_freq")
    _out="${_out}
CPU $(basename "$_p") (LITTLE): ${_gov:-?}  ${_min:-?} ~ ${_max:-?} kHz"
  fi
  _p=${POLICY_BIG:-}
  if [ -n "$_p" ] && [ "$_p" != "${POLICY_LITTLE:-}" ]; then
    _gov=$(read_val "$_p/scaling_governor")
    _min=$(read_val "$_p/scaling_min_freq")
    _max=$(read_val "$_p/scaling_max_freq")
    _out="${_out}
CPU $(basename "$_p") (BIG): ${_gov:-?}  ${_min:-?} ~ ${_max:-?} kHz"
  fi

  if [ -n "${GPU_DEVFREQ:-}" ]; then
    _out="${_out}
GPU: $(read_val "$GPU_DEVFREQ/governor")  $(read_val "$GPU_DEVFREQ/min_freq") ~ $(read_val "$GPU_DEVFREQ/max_freq")"
  fi
  _out="${_out}
刷新率: ${REFRESH_APPLIED:-未变更}
触控采样率: ${TOUCH_APPLIED:-未变更}
内存: $(mem_summary_text)
内存调度: ${MEM_APPLIED:-保持系统默认}"

  _cs=$(cpuset_current_line 2>/dev/null) && _out="${_out}
线程亲和性: $_cs"

  if thread_engine_enabled; then
    _ts=$(thread_summary_text 2>/dev/null) && _out="${_out}
线程调度: $_ts"
  else
    _out="${_out}
线程调度: 已关闭（内置线程调度关闭，使用外部线程模块）"
  fi

  printf '%s\n' "$_out" > "$STATE_SUMMARY"
}

# ---------- 子命令 ----------

cmd_mode() {
  local _arg=${1:-} _no_timeout=0 _no_lock=0
  [ $# -gt 0 ] && shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-timeout) _no_timeout=1 ;;
      --no-lock) _no_lock=1 ;;
      *) err "未知参数: $1"; return 2 ;;
    esac
    shift
  done

  if [ -z "$_arg" ]; then
    if [ -f "$STATE_SUMMARY" ]; then cat "$STATE_SUMMARY"; else say "尚未初始化（运行: sched mode normal）"; fi
    return 0
  fi

  mode_is_valid "$_arg" || { err "未知模式: $_arg（可用: normal | gaming | benchmark | powersave）"; return 2; }
  ensure_dirs || return 1
  BENCH_NO_TIMEOUT=$_no_timeout
  printf '%s' "$_arg" > "$STATE_MODE_TARGET"
  apply_mode "$_arg" cli || { err "应用模式失败"; return 1; }
  # 手动切模式：暂停应用规则自动接管（state/app_skip=*），避免打开管理器 / WebUI 宿主 /
  # 其它默认 normal 应用时被规则切回普通模式；在应用页修改规则或重开应用独立模式开关后恢复。
  # --no-lock：开机初始化 / 跑分超时回退等内部调用，不写入全局锁定。
  if [ "$_no_lock" != "1" ]; then
    rm -f "$STATE_APP_ACTIVE" "$STATE_APP_RETURN"
    printf '%s' '*' > "$STATE_APP_SKIP"
  fi
  say "已切换到: $(mode_label "$_arg")"
  cat "$STATE_SUMMARY"
  return 0
}

# 用当前已激活的模式重新走一遍 apply（覆盖项/开关变更后调用）
reapply_current() {
  local _m
  _m=$(read_val "$STATE_MODE_APPLIED")
  mode_is_valid "$_m" || return 1
  apply_mode "$_m" reapply >/dev/null 2>&1
}

# 刷新率 / 触控采样率共用：设置覆盖值、开关，然后重新应用当前模式
#   $1 = refresh | touch   $2 = 参数（空 / on / off / reset / 值）
cmd_override() {
  local _kind=$1 _arg=${2:-}
  local _name _enabled _cfg _file _ov _pref _key
  case "$_kind" in
    refresh)
      _name="刷新率"; _enabled=${REFRESH_ENABLED:-1}; _cfg="REFRESH_ENABLED"
      _file="$STATE_REFRESH_OVERRIDE"; _pref="刷新率"; _key="刷新率" ;;
    touch)
      _name="触控采样率"; _enabled=${TOUCH_ENABLED:-1}; _cfg="TOUCH_ENABLED"
      _file="$STATE_TOUCH_OVERRIDE"; _pref="触控"; _key="触控" ;;
    *) return 2 ;;
  esac
  ensure_dirs || return 1
  _ov=$(read_val "$_file")

  case "$_arg" in
    '')
      if [ "$_enabled" = "1" ]; then
        say "${_name}调整开关: 开"
      else
        say "${_name}调整开关: 关（conf/sched.conf 中 ${_cfg}=0）"
      fi
      if [ -n "$_ov" ]; then
        say "${_pref}覆盖: $_ov（优先于模式配置）"
      else
        say "${_pref}覆盖: 未设置（跟随当前模式配置）"
      fi
      return 0 ;;

    off)
      printf '%s' off > "$_file"
      if reapply_current; then
        say "${_pref}调整已关闭:"
        grep "$_key" "$STATE_SUMMARY" 2>/dev/null
      elif [ "$_kind" = "refresh" ]; then
        say "刷新率开关已关闭（还没有激活任何模式，切一次模式后生效并恢复系统默认）"
      else
        say "触控开关已关闭（还没有激活任何模式，切一次模式后生效并恢复基线）"
      fi
      return 0 ;;

    on)
      rm -f "$_file"
      if [ "$_enabled" != "1" ]; then
        if [ "$_kind" = "refresh" ]; then
          say "已清除 off 覆盖，但 conf/sched.conf 里 REFRESH_ENABLED=0，开关仍为关闭（需把该值改为 1）"
        else
          say "已清除 off 覆盖，但 conf/sched.conf 里 TOUCH_ENABLED=0，开关仍为关闭（需把该值改为 1）"
        fi
        return 0
      fi
      if reapply_current; then
        say "${_pref}调整已开启:"
        grep "$_key" "$STATE_SUMMARY" 2>/dev/null
      elif [ "$_kind" = "refresh" ]; then
        say "刷新率开关已开启（还没有激活任何模式，切一次模式后生效）"
      else
        say "触控开关已开启（还没有激活任何模式，切一次模式后生效）"
      fi
      return 0 ;;

    reset)
      rm -f "$_file" ;;

    *)
      if [ "$_kind" = "refresh" ]; then
        case "$_arg" in
          auto|max)
            printf '%s' "$_arg" > "$_file" ;;
          *)
            if is_uint "$_arg" && [ "$_arg" -ge 30 ] && [ "$_arg" -le 240 ]; then
              printf '%s' "$_arg" > "$_file"
            else
              err "无效刷新率: $_arg（可用: on | off | auto | max | 30~240 的数字 | reset）"
              return 2
            fi ;;
        esac
      else
        case "$_arg" in
          max|normal) printf '%s' "$_arg" > "$_file" ;;
          *) err "无效触控参数: $_arg（可用: on | off | max | normal | reset）"; return 2 ;;
        esac
      fi ;;
  esac

  if [ "$_enabled" != "1" ]; then
    say "${_pref}覆盖已保存，但配置 ${_cfg}=0 为关闭状态，需改为 1 才能生效"
    return 0
  fi
  if reapply_current; then
    say "${_pref}设置已应用:"
    grep "$_key" "$STATE_SUMMARY" 2>/dev/null
  else
    say "${_pref}覆盖已保存（还没有激活任何模式，切一次模式后生效）"
  fi
  return 0
}

cmd_refresh() { cmd_override refresh "${1:-}"; }

cmd_touch() { cmd_override touch "${1:-}"; }

cmd_mem() {
  local _t _a _gb _v _z _k _applied
  _t=$(mem_kb_field MemTotal)
  if [ -z "$_t" ]; then
    say "内存: 未读到 $SCHED_PROC/meminfo（无权限或路径不同）"
    return 0
  fi
  _a=$(mem_kb_field MemAvailable)
  [ -n "$_a" ] || _a=$(mem_kb_field MemFree)
  _gb=$(mem_capacity_gb "$_t")
  _v=$(detect_mem_vendor)
  [ -n "$_v" ] || _v="未检测到（品牌不影响参数，可按容量档调；可用 conf/platform.local.sh 的 MEM_VENDOR 标注）"
  _z=$(zram_info)
  _applied=$(grep '^内存调度: ' "$STATE_SUMMARY" 2>/dev/null | head -1 | sed 's/^内存调度: //')

  say "== 内存状态 =="
  say "总容量 : $(mem_kb_to_gib "$_t") GiB（${_gb}GB 档）"
  say "可用   : $(mem_kb_to_gib "${_a:-0}") GiB"
  say "zram   : ${_z:-未检测到}"
  say "颗粒   : $_v"
  say "当前 /proc/sys/vm:"
  for _k in $VM_KNOBS; do
    say "    $_k=$(read_val "$SCHED_PROC/sys/vm/$_k")"
  done
  say "当前模式内存调度: ${_applied:-未记录（切一次模式后生成）}"
  say "说明: 只做轻量 vm 参数微调（不改 zram 容量、不清缓存、不杀后台）；normal 保持系统默认。"
  return 0
}

cmd_status() {
  local _aa _dl _now _left _dp _applied _tgt
  if [ -f "$STATE_SUMMARY" ]; then
    cat "$STATE_SUMMARY"
  else
    say "尚未初始化（运行: sched mode normal）"
  fi
  printf '\n'
  _tgt=$(read_val "$STATE_MODE_TARGET"); [ -n "$_tgt" ] || _tgt="-"
  _applied=$(read_val "$STATE_MODE_APPLIED"); [ -n "$_applied" ] || _applied="-"
  say "目标模式: $_tgt    已应用: $_applied"

  if [ -f "$STATE_REFRESH_OVERRIDE" ]; then
    say "刷新率覆盖: $(read_val "$STATE_REFRESH_OVERRIDE")"
  else
    say "刷新率覆盖: 无（跟随模式配置）"
  fi
  if [ -f "$STATE_TOUCH_OVERRIDE" ]; then
    say "触控覆盖: $(read_val "$STATE_TOUCH_OVERRIDE")"
  else
    say "触控覆盖: 无（跟随模式配置）"
  fi
  [ "${REFRESH_ENABLED:-1}" = "1" ] || say "刷新率调整开关: 关（REFRESH_ENABLED=0）"
  [ "${TOUCH_ENABLED:-1}" = "1" ] || say "触控调整开关: 关（TOUCH_ENABLED=0）"
  if app_auto_effective; then
    _aa=$(read_val "$STATE_APP_ACTIVE")
    say "应用独立模式: 开启${_aa:+（当前规则接管: $_aa）}"
  else
    say "应用独立模式: 关闭"
  fi
  if thread_engine_enabled; then
    say "内置线程调度: 开"
  else
    say "内置线程调度: 关（使用外部线程模块，不写 cpuset / 不绑定线程）"
  fi

  _dl=$(read_val "$STATE_BENCH_DEADLINE")
  if [ -n "$_dl" ] && is_uint "$_dl"; then
    _now=$(date +%s)
    _left=$((_dl - _now))
    [ "$_left" -lt 0 ] && _left=0
    say "跑分模式剩余: ${_left}s（到期自动回退 normal）"
  fi

  _dp=$(read_val "$STATE_DAEMON_PID")
  if [ -n "$_dp" ] && kill -0 "$_dp" 2>/dev/null; then
    say "守护进程: 运行中 (pid $_dp)"
  else
    say "守护进程: 未运行"
  fi
  say "日志: $LOG_FILE"
  return 0
}

cmd_detect() {
  local _r _d _m _i _f _found _p _path _hot _def _g _tf

  # 诊断命令：绕过平台探测缓存，始终按当前硬件重新匹配
  SCHED_PLATFORM_NOCACHE=1 load_platform
  say "== Fnn 环境探测 =="
  say "平台: ${PLATFORM_ID:-generic} - ${PLATFORM_NAME:-未知}"

  if detect_cpu_clusters; then
    for _r in LITTLE BIG; do
      eval "_d=\${POLICY_$_r}"
      say "CPU $_r: $_d"
      say "    governor=$(read_val "$_d/scaling_governor")  min=$(read_val "$_d/scaling_min_freq")  max=$(read_val "$_d/scaling_max_freq")  cores=[$(read_list "$_d/related_cpus")]"
      say "    available=[$(read_list "$_d/scaling_available_frequencies")]"
      say "    governors=[$(read_list "$_d/scaling_available_governors")]"
    done
  else
    say "CPU: 未探测到 cpufreq policy"
  fi

  if find_gpu; then
    say "GPU: base=${GPU_BASE:-无}  devfreq=${GPU_DEVFREQ:-无}"
    say "    governor=$(read_val "${GPU_DEVFREQ:-}/governor")  min=$(read_val "${GPU_DEVFREQ:-}/min_freq")  max=$(read_val "${GPU_DEVFREQ:-}/max_freq")"
    say "    available=[$(gpu_freq_list)]"
    say "    governors=[$(read_list "${GPU_DEVFREQ:-}/available_governors")]"
  else
    say "GPU: 未探测到 kgsl/devfreq 节点"
  fi

  if refresh_display_modes_cache; then
    _m=$(cat "$STATE_DISPLAY_MODES")
    say "显示模式（id fps）:"
    printf '%s\n' "$_m" | while read -r _i _f; do say "    id=$_i  fps=$_f"; done
  else
    say "显示模式: 未解析到（dumpsys SurfaceFlinger 无输出或格式不同）"
  fi

  say "触控候选节点:"
  if [ -n "${TOUCH_NODES:-}" ]; then
    for _p in $TOUCH_NODES; do
      _hot=${_p#*|}; _def=${_hot#*|}; _hot=${_hot%%|*}
      _path=${_p%%|*}
      case "$_path" in ''|\#*) continue ;; esac
      _found=0
      for _f in $_path; do
        if [ -e "$_f" ]; then
          say "    [命中] $_f  (当前值 $(read_val "$_f")；max→$_hot / normal→$_def)"
          _found=1
        fi
      done
      [ "$_found" = "0" ] && say "    [无]   $_path"
    done
  fi

  say "内存: $(mem_summary_text)"
  say "    vm: $(vm_current_line)"
  say "    vm 目标(当前模式): ${MEM_APPLIED:-未应用}"

  if _r=$(cpuset_root); then
    say "cpuset: $_r"
    for _g in $CPUSET_GROUPS; do
      _f="$_r/$_g/cpus"
      [ -e "$_f" ] && say "    $_g: cpus=$(read_val "$_f")"
    done
    say "    当前线程亲和性: $(cpuset_current_line 2>/dev/null)"
  else
    say "cpuset: 未找到 cpuset 目录（跳过线程亲和性）"
  fi

  if ! thread_engine_enabled; then
    say "线程调度: 已关闭（内置线程调度关闭，使用外部线程模块）"
  elif [ -f "$STATE_THREAD_ACTIVE" ] && thread_active_parse; then
    if [ "$TH_ACTIVE_MODE" = "auto" ]; then
      if [ -n "$TH_ACTIVE_RULES" ]; then
        say "线程调度: 已启用（自动选核，已绑定 $(thread_applied_count) 个线程；固定规则 $TH_ACTIVE_RULES）"
      else
        say "线程调度: 已启用（自动选核（纯自动），已绑定 $(thread_applied_count) 个线程）"
      fi
    else
      say "线程调度: 已启用（固定规则 ${TH_ACTIVE_RULES:-?}，已绑定 $(thread_applied_count) 个线程）"
    fi
  elif _tf=$(thread_rules_path 2>/dev/null); then
    say "线程调度: 未启用（可用规则文件 $_tf）"
  else
    say "线程调度: 未启用（默认 profiles/threads.conf）"
  fi

  if thread_engine_enabled; then
    say "调度引擎: 内置（不依赖 fas-rs / Uperf / Scene）"
  else
    say "调度引擎: 内置调频（CPU / GPU / 显示 / 内存）+ 外部线程模块（内置线程调度已关闭）"
  fi
  say "GUARD_ENABLED=${GUARD_ENABLED}  GUARD_LOCK_FREQ=${GUARD_LOCK_FREQ}  BENCHMARK_TIMEOUT=${BENCHMARK_TIMEOUT}"
  return 0
}

cmd_restore() {
  local _type _key _val

  ensure_dirs || return 1
  if [ ! -f "$BASELINE_FILE" ]; then
    say "没有基线快照，无需恢复"
    return 0
  fi
  acquire_lock
  ensure_dirs
  # 先解除线程级绑定（恢复全部 CPU），再还原其它节点
  thread_disable

  # 先解除 SurfaceFlinger 的强制模式覆盖
  command -v service >/dev/null 2>&1 && service call SurfaceFlinger 1035 i32 -1 >/dev/null 2>&1

  while IFS='|' read -r _type _key _val; do
    [ -n "$_type" ] || continue
    case "$_type" in
      cpu|gpu|touch|vm)
        write_val "$_key" "$_val" ;;
      setting)
        apply_setting "$_key" "$_val" ;;
    esac
  done < "$BASELINE_FILE"

  # 线程亲和性（cpuset）恢复基线并清掉基线记录（下次启用时重新抓取）
  cpuset_restore
  rm -f "$CPUSET_BASELINE"

  kill_bench_timer
  rm -f "$STATE_MODE_TARGET" "$STATE_MODE_APPLIED" "$STATE_REFRESH_OVERRIDE" \
        "$STATE_TOUCH_OVERRIDE" "$STATE_GUARD_SPEC" "$STATE_GUARD_TMP" \
        "$STATE_BENCH_DEADLINE" "$STATE_SUMMARY" \
        "$STATE_APP_AUTO" "$STATE_APP_ACTIVE" "$STATE_APP_RETURN" \
        "$STATE_APP_FG" "$STATE_APP_SKIP" \
        "$STATE_THREAD_ACTIVE" "$STATE_THREAD_ACTIVE.tmp" "$STATE_THREAD_APPLIED" \
        "$STATE_THREAD_SAMPLE" "$STATE_THREAD_SAMPLE.tmp" \
        "$STATE_THREAD_PENDING" "$STATE_THREAD_PENDING.tmp" \
        "$STATE_THREAD_OBS" "$STATE_THREAD_OBS.tmp" \
        "$STATE_THREAD_COMPILE" "$STATE_THREAD_COMPILE.tmp" \
        "$STATE_THREAD_APPLIED.tmp" "$STATE_THREAD_FG" "$STATE_THREAD_ENGINE"
  release_lock
  say "已恢复基线（CPU / GPU / 刷新率 / 触控 / 内存 vm / 线程亲和性 / 线程调度 / 应用接管状态）"
  say "提示：跑分等模式下改过的 governor 已切回，守护进程若在运行请手动停掉"
  return 0
}

cmd_init() {
  ensure_dirs || return 1
  load_platform
  ensure_baseline
  # 已有扫描结果时补默认普通规则 + 应用名缓存（升级迁移；无扫描结果时为空操作）
  app_post_scan
  say "初始化完成: 平台=${PLATFORM_ID:-generic}  基线=$BASELINE_FILE"
  return 0
}
