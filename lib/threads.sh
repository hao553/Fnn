#!/system/bin/sh
# 线程级亲和性（仅 profile 设置 THREAD_ENABLED=1 时生效，当前为 gaming）
#
# 两种模式（gaming.conf 的 THREAD_MODE）：
#   auto  自动选核（默认，v1.2.1 通用共享池）：只针对当前前台 App 的 top-app 线程，采取
#         “保守分层 + 通用角色规则 + 仅补漏动态采样”：
#           规则命中线程优先按 threads.conf 固定绑定；
#           MAIN（主线程/UnityMain/GameThread）与 RENDER（RenderThread 等）共享大核池 c3=[6,7]
#           （不再独占 6/7，交给内核负载均衡），每角色最多 1 个；WORK/LOW/UNKNOWN 默认落小核；
#           未命中规则的 UNKNOWN/WORK 线程：连续高占用均值达标，或连续短时尖峰（raw>=尖峰门槛），
#           才升共享大核 c3（默认最多 1 个，Unity 游戏放宽到 2 个）；低负载回落 + 冷却。
#           按引擎特征识别 Unity 游戏（UnityMain / UnityGfxDeviceW / FMOD / Job.Worker 等，不按包名）。
#   rules 固定规则：完全按线程规则文件绑核（v1.0.x 行为），目标为规则里的包。
#
# 规则文件（默认 profiles/threads.conf；用户可在 conf/threads.conf 覆盖）每行一条：
#   包名{线程名}=核心表达式      线程级规则（线程名支持 * ? 通配符，如 Unity*）
#   包名=核心表达式              该包其它线程的默认规则
# 核心表达式与 cpuset 相同：big / little / little:0-3 / all / 0-3,6-7 / 逗号组合
# 线程级规则优先于包默认规则；自动模式下没有命中的线程交给自动判断。
#
# 启用线程功能时，apply_mode 会把 top-app 的 cpuset 临时放开为 all，
# 否则 taskset 绑到小核的生效掩码会被 top-app cpuset 求交集挡掉。
# 切离模式 / 关闭开关 / restore 时，恢复记录过的线程到全部 CPU 并清理状态。

# 把 CPU 编号列表（空格分隔）转成 taskset 需要的十六进制掩码
# 内置线程调度总开关：state/thread_engine 优先，其次 conf/sched.conf 的 THREAD_ENGINE_ENABLED
#   开启（默认）= Fnn 自己写 cpuset 分组并绑定线程；关闭 = 不写 cpuset、不绑线程（恢复基线），
#   方便用户自行安装其他线程调度模块（CPU / GPU / 显示 / 内存仍由 Fnn 调）
thread_engine_enabled() {
  local _v=${THREAD_ENGINE_ENABLED:-0}
  [ -f "$STATE_THREAD_ENGINE" ] && _v=$(read_val "$STATE_THREAD_ENGINE")
  case "$_v" in
    1|on|true|yes) return 0 ;;
    *) return 1 ;;
  esac
}

thread_cpus_to_mask() {
  local _list _c _mask=0 _any=0
  _list=$(cpuset_expand "$1" 2>/dev/null) || _list=$1
  for _c in $_list; do
    case "$_c" in ''|*[!0-9]*) continue ;; esac
    _mask=$(( _mask | (1 << _c) ))
    _any=1
  done
  [ "$_any" = "1" ] || return 1
  printf '%x' "$_mask"
}

# 全部 CPU 的掩码（无法探测时退回 8 核 ff）
thread_all_mask() {
  local _m=""
  if cpuset_clusters 2>/dev/null; then
    _m=$(thread_cpus_to_mask "$CPUSET_LITTLE $CPUSET_BIG" 2>/dev/null) && {
      [ -n "$_m" ] && { printf '%s' "$_m"; return 0; }
    }
  fi
  printf 'ff'
}

# 解析规则文件路径：THREAD_RULES_FILE 为绝对路径时直接用；否则 conf/ 优先，再 profiles/
thread_rules_path() {
  local _f=${THREAD_RULES_FILE:-threads.conf}
  case "$_f" in
    /*)
      [ -f "$_f" ] && { printf '%s' "$_f"; return 0; }
      return 1 ;;
  esac
  if [ -f "$CONF_DIR/$_f" ]; then
    printf '%s' "$CONF_DIR/$_f"
    return 0
  fi
  if [ -f "$PROFILE_DIR/$_f" ]; then
    printf '%s' "$PROFILE_DIR/$_f"
    return 0
  fi
  return 1
}

# 读规则文件，解析为 TH_R<i>_{PKG,THR,SPEC,MASK} 与 TH_PKGS / TH_RULE_COUNT
# 同时计算 THREAD_MASK_ALL；至少一条有效规则时返回 0
thread_load_rules() {
  local _file=$1 _line _lhs _rhs _pkg _thr _mask _cpus _cr
  TH_RULE_COUNT=0
  TH_PKGS=""
  TH_ACTIVE_RULES_FILE=""
  [ -r "$_file" ] || return 1
  cpuset_clusters || return 1
  if [ "$CPUSET_LITTLE" = "$CPUSET_BIG" ]; then
    log "WARN 单一 CPU 集群（无独立大核），线程调度不启用"
    return 1
  fi
  THREAD_MASK_ALL=$(thread_cpus_to_mask "$CPUSET_LITTLE $CPUSET_BIG") || return 1
  [ -n "$THREAD_MASK_ALL" ] || return 1

  _cr=$(printf '\r')
  while IFS= read -r _line || [ -n "$_line" ]; do
    _line=${_line%"$_cr"}
    _thread_trim_set "$_line"; _line=$_TH_T
    case "$_line" in ''|\#*) continue ;; esac
    case "$_line" in
      *=*) ;;
      *) log "WARN 线程规则缺少 '=': $_line"; continue ;;
    esac
    _lhs=${_line%%=*}
    _rhs=${_line#*=}
    _thread_trim_set "$_lhs"; _lhs=$_TH_T
    _thread_trim_set "$_rhs"; _rhs=$_TH_T

    case "$_lhs" in
      *"{"*"}")
        _pkg=${_lhs%%\{*}
        _thr=${_lhs#*\{}; _thr=${_thr%\}}
        ;;
      *)
        _pkg=$_lhs
        _thr=""
        ;;
    esac
    _thread_trim_set "$_pkg"; _pkg=$_TH_T
    _thread_trim_set "$_thr"; _thr=$_TH_T

    case "$_pkg" in ''|*[!A-Za-z0-9_.]*)
      log "WARN 线程规则包名非法: $_line"; continue ;;
    esac
    # 线程名只允许字母数字、下划线、空格、冒号（binder:*）与 * ? -，避免 eval / case 注入
    case "$_thr" in *[!A-Za-z0-9_\ *?:-]*)
      log "WARN 线程名含不支持字符: $_line"; continue ;;
    esac
    case "$_rhs" in ''|*[!A-Za-z0-9_:,-]*)
      log "WARN 线程规则核心表达式非法: $_line"; continue ;;
    esac

    _cpus=$(cpuset_resolve "$_rhs" 2>/dev/null) || {
      log "WARN 线程规则核心表达式无法解析: $_line"; continue
    }
    _mask=$(thread_cpus_to_mask "$_cpus" 2>/dev/null) || {
      log "WARN 线程规则掩码计算失败: $_line"; continue
    }

    TH_RULE_COUNT=$((TH_RULE_COUNT + 1))
    eval "TH_R${TH_RULE_COUNT}_PKG=\"\$_pkg\""
    eval "TH_R${TH_RULE_COUNT}_THR=\"\$_thr\""
    eval "TH_R${TH_RULE_COUNT}_SPEC=\"\$_rhs\""
    eval "TH_R${TH_RULE_COUNT}_MASK=\"\$_mask\""
    case " $TH_PKGS " in
      *" $_pkg "*) ;;
      *) TH_PKGS="${TH_PKGS}${TH_PKGS:+ }$_pkg" ;;
    esac
  done < "$_file"

  TH_ACTIVE_RULES_FILE=$_file
  [ "$TH_RULE_COUNT" -gt 0 ]
}

# 去掉首尾空白（结果放 _TH_T）
_thread_trim_set() {
  local _x=$1
  _x=${_x#"${_x%%[![:space:]]*}"}
  _TH_T=${_x%"${_x##*[![:space:]]}"}
}

# 为某个包 + 线程名找目标掩码（结果放 TH_MATCH_MASK；命中返回 0）
# 线程级规则优先，包默认规则兜底
thread_match_mask() {
  local _pkg=$1 _comm=$2 _i=1 _rp _rt _rm _default=""
  TH_MATCH_MASK=""
  while [ "$_i" -le "${TH_RULE_COUNT:-0}" ]; do
    eval "_rp=\$TH_R${_i}_PKG; _rt=\$TH_R${_i}_THR; _rm=\$TH_R${_i}_MASK"
    if [ "$_rp" = "$_pkg" ]; then
      if [ -z "$_rt" ]; then
        [ -n "$_default" ] || _default=$_rm
      else
        case "$_comm" in
          $_rt) TH_MATCH_MASK=$_rm; return 0 ;;
        esac
      fi
    fi
    _i=$((_i + 1))
  done
  TH_MATCH_MASK=$_default
  [ -n "$TH_MATCH_MASK" ]
}

# 找规则里包名对应的运行中进程 → TH_PIDS（空格分隔）；TH_PID_PKG_<pid> 记录所属包（固定规则模式）
thread_collect_pids() {
  local _pkg _pid _list _d _cmd
  TH_PIDS=""
  if command -v pidof >/dev/null 2>&1; then
    for _pkg in $TH_PKGS; do
      _list=$(pidof "$_pkg" 2>/dev/null) || _list=""
      for _pid in $_list; do
        case "$_pid" in ''|*[!0-9]*) continue ;; esac
        [ -d "$SCHED_PROC/$_pid/task" ] || continue
        case " $TH_PIDS " in
          *" $_pid "*) ;;
          *)
            TH_PIDS="${TH_PIDS}${TH_PIDS:+ }$_pid"
            eval "TH_PID_PKG_${_pid}=\"$_pkg\""
            ;;
        esac
      done
    done
    return 0
  fi
  # 没有 pidof 时的回退：扫 /proc/*/cmdline 第一个参数（Android 应用进程 argv[0] 为包名）
  for _d in "$SCHED_PROC"/[0-9]*; do
    [ -d "$_d/task" ] || continue
    _pid=${_d##*/}
    _cmd=""
    IFS= read -r _cmd < "$_d/cmdline" 2>/dev/null || :
    for _pkg in $TH_PKGS; do
      case "$_cmd" in
        "$_pkg"|"$_pkg":*)
          case " $TH_PIDS " in
            *" $_pid "*) ;;
            *)
              TH_PIDS="${TH_PIDS}${TH_PIDS:+ }$_pid"
              eval "TH_PID_PKG_${_pid}=\"$_pkg\""
              ;;
          esac
          break ;;
      esac
    done
  done
  return 0
}

# 当前前台 App 是否适合作为自动选核目标（排除桌面 / SystemUI / 系统界面）
thread_fg_pkg() {
  local _fg=""
  if type foreground_pkg >/dev/null 2>&1; then
    _fg=$(foreground_pkg 2>/dev/null)
  fi
  [ -n "$_fg" ] || return 1
  case "$_fg" in *[!A-Za-z0-9_.]*) return 1 ;; esac
  case "$_fg" in
    android|com.android.systemui|com.android.launcher*|*launcher*|*Launcher*|\
    com.miui.home|com.miui.securitycenter|com.lbe.security.miui|\
    com.android.settings|com.android.permissioncontroller|com.google.android.permissioncontroller|\
    com.android.providers.*|com.android.phone|com.android.server.*|com.android.keyguard)
      return 1 ;;
  esac
  printf '%s' "$_fg"
  return 0
}

# 收集某个包的运行中进程 → TH_PIDS（空格分隔）；TH_PID_PKG_<pid> 记录所属包
thread_collect_pkg_pids() {
  local _pkg=$1 _pid _list _d _cmd
  TH_PIDS=""
  if [ -z "$_pkg" ]; then
    return 0
  fi
  if command -v pidof >/dev/null 2>&1; then
    _list=$(pidof "$_pkg" 2>/dev/null) || _list=""
    for _pid in $_list; do
      case "$_pid" in ''|*[!0-9]*) continue ;; esac
      [ -d "$SCHED_PROC/$_pid/task" ] || continue
      case " $TH_PIDS " in
        *" $_pid "*) ;;
        *)
          TH_PIDS="${TH_PIDS}${TH_PIDS:+ }$_pid"
          eval "TH_PID_PKG_${_pid}=\"$_pkg\""
          ;;
      esac
    done
    return 0
  fi
  for _d in "$SCHED_PROC"/[0-9]*; do
    [ -d "$_d/task" ] || continue
    _pid=${_d##*/}
    _cmd=""
    IFS= read -r _cmd < "$_d/cmdline" 2>/dev/null || :
    case "$_cmd" in
      "$_pkg"|"$_pkg":*)
        case " $TH_PIDS " in
          *" $_pid "*) ;;
          *)
            TH_PIDS="${TH_PIDS}${TH_PIDS:+ }$_pid"
            eval "TH_PID_PKG_${_pid}=\"$_pkg\""
            ;;
        esac ;;
    esac
  done
  return 0
}

# 自动选核模式：只取当前前台 App 的进程；TH_AUTO_TARGET 为空表示当前没有可调度目标
# 守护进程每轮都会调用，前台识别（dumpsys）较重，因此守护进程内缓存 THREAD_FG_TTL 秒（默认 4s），
# 与 app_poll 的 4 秒节奏一致；命令行 / 切模式时直接实时识别并刷新缓存。
thread_collect_auto_pids() {
  local _fg="" _now _ts _cached _hit=0
  TH_PIDS=""
  TH_AUTO_TARGET=""
  if [ "${THREAD_IN_DAEMON:-0}" = "1" ] && [ -s "$STATE_THREAD_FG" ]; then
    IFS='|' read -r _ts _cached < "$STATE_THREAD_FG"
    _now=$(date +%s)
    case "$_ts" in ''|*[!0-9]*) _ts=0 ;; esac
    if [ "$_ts" -gt 0 ] && [ "$_now" -ge "$_ts" ] && [ $((_now - _ts)) -le "${THREAD_FG_TTL:-4}" ]; then
      _hit=1
      [ "$_cached" = "-" ] && _cached=""
      _fg=$_cached
    fi
  fi
  if [ "$_hit" = "0" ]; then
    _fg=$(thread_fg_pkg 2>/dev/null) || _fg=""
    _now=$(date +%s)
    if [ -n "$_fg" ]; then
      printf '%s|%s' "$_now" "$_fg" > "$STATE_THREAD_FG" 2>/dev/null
    else
      printf '%s|-' "$_now" > "$STATE_THREAD_FG" 2>/dev/null
    fi
  fi
  [ -n "$_fg" ] || return 0
  TH_AUTO_TARGET=$_fg
  thread_collect_pkg_pids "$_fg"
  return 0
}

thread_set_affinity() {
  taskset -p "$2" "$1" >/dev/null 2>&1
}

# 载入上次已绑定的线程：TH_OLD_TIDS 与 TH_OLD_MASK_<tid>
thread_state_load() {
  local _tid _mask _name
  TH_OLD_TIDS=""
  [ -s "$STATE_THREAD_APPLIED" ] || return 0
  while IFS='|' read -r _tid _mask _name || [ -n "$_tid" ]; do
    case "$_tid" in ''|*[!0-9]*) continue ;; esac
    eval "TH_OLD_MASK_${_tid}=\"$_mask\""
    TH_OLD_TIDS="${TH_OLD_TIDS}${TH_OLD_TIDS:+ }$_tid"
  done < "$STATE_THREAD_APPLIED"
  return 0
}

thread_applied_count() {
  local _l _n=0
  [ -s "$STATE_THREAD_APPLIED" ] || { printf '0'; return 0; }
  while IFS= read -r _l || [ -n "$_l" ]; do
    [ -n "$_l" ] && _n=$((_n + 1))
  done < "$STATE_THREAD_APPLIED"
  printf '%s' "$_n"
}

# ================= 固定规则模式（THREAD_MODE=rules，v1.0.x 行为） =================

# 一轮应用：扫描规则包的所有线程，按规则 taskset（只对新增/变化的线程调用）
# force=1 时无视缓存重写一遍（守护进程每若干轮强制校正一次）
thread_rules_cycle() {
  local _force=${1:-0} _pid _pkg _td _tid _comm _mask _old _prev
  local _seen="" _tmp="$STATE_THREAD_APPLIED.tmp" _fail=0 _live=0 _had_old=0
  ensure_dirs || return 1
  [ -f "$STATE_THREAD_ACTIVE" ] || return 1
  [ -n "${THREAD_MASK_ALL:-}" ] || THREAD_MASK_ALL=$(thread_all_mask)

  thread_state_load
  [ -n "$TH_OLD_TIDS" ] && _had_old=1
  thread_collect_pids
  : > "$_tmp" 2>/dev/null || return 1

  for _pid in $TH_PIDS; do
    eval "_pkg=\${TH_PID_PKG_${_pid}:-}"
    [ -n "$_pkg" ] || continue
    for _td in "$SCHED_PROC/$_pid/task"/*; do
      [ -r "$_td/comm" ] || continue
      _tid=${_td##*/}
      case "$_tid" in ''|*[!0-9]*) continue ;; esac
      _comm=""
      IFS= read -r _comm < "$_td/comm" 2>/dev/null || :
      thread_match_mask "$_pkg" "$_comm" || continue
      _mask=$TH_MATCH_MASK
      eval "_prev=\${TH_OLD_MASK_${_tid}:-}"
      _old=$_prev
      [ "$_force" = "1" ] && _old=""
      if [ "$_old" = "$_mask" ]; then
        printf '%s|%s|%s\n' "$_tid" "$_mask" "$_comm" >> "$_tmp"
        _seen="${_seen}${_seen:+ }$_tid"
        _live=$((_live + 1))
        continue
      fi
      if thread_set_affinity "$_tid" "$_mask"; then
        printf '%s|%s|%s\n' "$_tid" "$_mask" "$_comm" >> "$_tmp"
        _seen="${_seen}${_seen:+ }$_tid"
        _live=$((_live + 1))
        [ "$_prev" = "$_mask" ] || log "THREAD 绑定 tid=$_tid comm=$_comm mask=$_mask"
      else
        _fail=$((_fail + 1))
        # 失败时保留旧记录（如果有），下一轮重试
        if [ -n "$_prev" ]; then
          printf '%s|%s|%s\n' "$_tid" "$_prev" "$_comm" >> "$_tmp"
          _seen="${_seen}${_seen:+ }$_tid"
          _live=$((_live + 1))
        fi
      fi
    done
  done

  # 旧绑定里不再属于目标（游戏退出 / 规则变化 / 线程改名）：恢复全部 CPU
  for _tid in $TH_OLD_TIDS; do
    case " $_seen " in *" $_tid "*) continue ;; esac
    if [ -d "$SCHED_PROC/$_tid" ]; then
      if thread_set_affinity "$_tid" "$THREAD_MASK_ALL"; then
        log "THREAD 恢复 tid=$_tid mask=$THREAD_MASK_ALL"
      fi
    fi
  done

  if [ -s "$_tmp" ]; then
    mv -f "$_tmp" "$STATE_THREAD_APPLIED" 2>/dev/null
  else
    rm -f "$_tmp" "$STATE_THREAD_APPLIED"
    [ "$_had_old" = "1" ] && log "THREAD 目标进程未运行，已清理绑定状态"
  fi
  THREAD_APPLIED_COUNT=$_live

  if [ "$_fail" -gt 0 ]; then
    if [ "${THREAD_LAST_FAIL:-0}" != "1" ]; then
      log "WARN 本轮有 $_fail 个线程设置亲和性失败（taskset 权限/参数？）"
    fi
    THREAD_LAST_FAIL=1
  else
    THREAD_LAST_FAIL=0
  fi
  return 0
}

# ================= 自动选核模式（THREAD_MODE=auto） =================

# 解析 STATE_THREAD_ACTIVE：
#   auto|规则文件或-|大核名额|活跃门槛|确认轮数|渲染保护
#   rules|规则文件
#   旧版 v1.0.x 直接存规则文件路径（按 rules 处理）
thread_active_parse() {
  local _v _tag _a _b _c _d _e _f _g _h _i _j _k _l _m _n
  TH_ACTIVE_MODE=""
  TH_ACTIVE_RULES=""
  TH_ACTIVE_TOP=2
  TH_ACTIVE_PCT=5
  TH_ACTIVE_CONFIRM=2
  TH_ACTIVE_GUARD=1
  TH_ACTIVE_DYN_WIN=3
  TH_ACTIVE_DYN_WIN_PCT=25
  TH_ACTIVE_DYN_AVG_PCT=35
  TH_ACTIVE_MIGRATE=3
  TH_ACTIVE_DYN_DOWN_PCT=10
  TH_ACTIVE_DYN_DOWN_WIN=2
  TH_ACTIVE_DYN_MAX=1
  TH_ACTIVE_SPIKE_PCT=60
  TH_ACTIVE_SPIKE_WINDOWS=2
  [ -f "$STATE_THREAD_ACTIVE" ] || return 1
  _v=$(read_val "$STATE_THREAD_ACTIVE")
  [ -n "$_v" ] || return 1
  case "$_v" in
    auto\|*)
      IFS='|' read -r _tag _a _b _c _d _e _f _g _h _i _j _k _l _m _n <<EOF
$_v
EOF
      TH_ACTIVE_MODE=auto
      [ "$_a" = "-" ] && _a=""
      TH_ACTIVE_RULES=$_a
      case "$_b" in ''|*[!0-9]*) ;; *) TH_ACTIVE_TOP=$_b ;; esac
      case "$_c" in ''|*[!0-9]*) ;; *) TH_ACTIVE_PCT=$_c ;; esac
      case "$_d" in ''|*[!0-9]*) ;; *) TH_ACTIVE_CONFIRM=$_d ;; esac
      case "$_e" in 0|1) TH_ACTIVE_GUARD=$_e ;; esac
      case "$_f" in ''|*[!0-9]*) ;; *) TH_ACTIVE_DYN_WIN=$_f ;; esac
      case "$_g" in ''|*[!0-9]*) ;; *) TH_ACTIVE_DYN_WIN_PCT=$_g ;; esac
      case "$_h" in ''|*[!0-9]*) ;; *) TH_ACTIVE_DYN_AVG_PCT=$_h ;; esac
      case "$_i" in ''|*[!0-9]*) ;; *) TH_ACTIVE_MIGRATE=$_i ;; esac
      case "$_j" in ''|*[!0-9]*) ;; *) TH_ACTIVE_DYN_DOWN_PCT=$_j ;; esac
      case "$_k" in ''|*[!0-9]*) ;; *) TH_ACTIVE_DYN_DOWN_WIN=$_k ;; esac
      case "$_l" in ''|*[!0-9]*) ;; *) TH_ACTIVE_DYN_MAX=$_l ;; esac
      case "$_m" in ''|*[!0-9]*) ;; *) TH_ACTIVE_SPIKE_PCT=$_m ;; esac
      case "$_n" in ''|*[!0-9]*) ;; *) TH_ACTIVE_SPIKE_WINDOWS=$_n ;; esac
      ;;
    rules\|*)
      TH_ACTIVE_MODE=rules
      TH_ACTIVE_RULES=${_v#rules|}
      ;;
    *)
      TH_ACTIVE_MODE=rules
      TH_ACTIVE_RULES=$_v
      ;;
  esac
  return 0
}

# 把当前配置写成 STATE_THREAD_ACTIVE（使用 thread_prepare 准备好的全局值）
thread_active_write() {
  local _rules=${THREAD_ACTIVE_RULES:-}
  [ -n "$_rules" ] || _rules="-"
  if [ "${THREAD_ACTIVE_MODE:-rules}" = "auto" ]; then
    printf 'auto|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s' "$_rules" \
      "${THREAD_ACTIVE_TOP:-2}" "${THREAD_ACTIVE_PCT:-5}" "${THREAD_ACTIVE_CONFIRM:-2}" "${THREAD_ACTIVE_GUARD:-1}" \
      "${THREAD_ACTIVE_DYN_WIN:-3}" "${THREAD_ACTIVE_DYN_WIN_PCT:-25}" "${THREAD_ACTIVE_DYN_AVG_PCT:-35}" \
      "${THREAD_ACTIVE_MIGRATE:-3}" "${THREAD_ACTIVE_DYN_DOWN_PCT:-10}" "${THREAD_ACTIVE_DYN_DOWN_WIN:-2}" \
      "${THREAD_ACTIVE_DYN_MAX:-1}" "${THREAD_ACTIVE_SPIKE_PCT:-60}" "${THREAD_ACTIVE_SPIKE_WINDOWS:-2}" > "$STATE_THREAD_ACTIVE.tmp"
  else
    printf 'rules|%s' "$_rules" > "$STATE_THREAD_ACTIVE.tmp"
  fi
  mv -f "$STATE_THREAD_ACTIVE.tmp" "$STATE_THREAD_ACTIVE"
  return 0
}

# 准备好大小核掩码与 CPU 数量（自动选核用）
thread_auto_prepare_masks() {
  local _c _m
  cpuset_clusters || return 1
  if [ "$CPUSET_LITTLE" = "$CPUSET_BIG" ]; then
    log "WARN 单一 CPU 集群（无独立大核），线程调度不启用"
    return 1
  fi
  THREAD_MASK_ALL=$(thread_cpus_to_mask "$CPUSET_LITTLE $CPUSET_BIG") || return 1
  THREAD_MASK_LITTLE=$(thread_cpus_to_mask "$CPUSET_LITTLE") || return 1
  [ -n "$THREAD_MASK_ALL" ] && [ -n "$THREAD_MASK_LITTLE" ] || return 1
  THREAD_MASK_LITTLE_DEC=$((0x$THREAD_MASK_LITTLE))
  TH_NCPU=0
  for _c in $CPUSET_LITTLE $CPUSET_BIG; do
    TH_NCPU=$((TH_NCPU + 1))
  done
  [ "$TH_NCPU" -gt 0 ] || return 1
  TH_BIG_ORDER=""
  for _c in $CPUSET_BIG; do
    TH_BIG_ORDER="$_c $TH_BIG_ORDER"
    _m=$(thread_cpus_to_mask "$_c") || return 1
    eval "TH_BIG_MASK_${_c}=\"$_m\""
  done
  # 校验为大核数值降序：第 1 个=最高核（MAIN），第 2 个=次高核（RENDER）
  _m=""
  for _c in $TH_BIG_ORDER; do
    if [ -n "$_m" ] && [ "$_m" -le "$_c" ]; then
      log "WARN 大核顺序异常: $TH_BIG_ORDER（期望数值降序）"
      return 1
    fi
    _m=$_c
  done
  THREAD_MASK_BIG=$(thread_cpus_to_mask "$CPUSET_BIG") || return 1
  _m=$(thread_list_nth "$TH_BIG_ORDER" 1) || return 1
  THREAD_MASK_BIG_MAIN=$(thread_cpus_to_mask "$_m") || return 1
  _m=$(thread_list_nth "$TH_BIG_ORDER" 2) || _m=""
  if [ -n "$_m" ]; then
    THREAD_MASK_BIG_RENDER=$(thread_cpus_to_mask "$_m") || return 1
  else
    THREAD_MASK_BIG_RENDER=$THREAD_MASK_BIG_MAIN
  fi
  return 0
}

# 读 /proc/<pid>/task/<tid>/stat 的 utime+stime（第 14、15 字段；comm 可能含空格与右括号）
thread_read_ticks() {
  local _f=$1 _line="" _rest _ut _st
  [ -r "$_f" ] || return 1
  IFS= read -r _line < "$_f" || [ -n "$_line" ] || return 1
  case "$_line" in
    *") "*) _rest=${_line##*) } ;;
    *) return 1 ;;
  esac
  # shellcheck disable=SC2086
  set -- $_rest
  _ut=${12:-}
  _st=${13:-}
  case "$_ut" in ''|*[!0-9]*) return 1 ;; esac
  case "$_st" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s' "$((_ut + _st))"
}

# 读 /proc/stat 首行 cpu 的累计总 tick（user..steal 前 8 项，不含 guest）
thread_read_cpu_total() {
  local _f="$SCHED_PROC/stat" _line="" _i=0 _total=0 _v
  [ -r "$_f" ] || return 1
  while IFS= read -r _line || [ -n "$_line" ]; do
    case "$_line" in
      "cpu "*) break ;;
    esac
  done < "$_f"
  case "$_line" in
    "cpu "*) ;;
    *) return 1 ;;
  esac
  # shellcheck disable=SC2086
  set -- $_line
  [ "${1:-}" = "cpu" ] || return 1
  shift
  for _v in "$@"; do
    _i=$((_i + 1))
    [ "$_i" -le 8 ] || break
    case "$_v" in ''|*[!0-9]*) continue ;; esac
    _total=$((_total + _v))
  done
  [ "$_total" -gt 0 ] || return 1
  printf '%s' "$_total"
}

# 渲染相关线程：至少保留一个大核名额（防止全落小核造成 fence 超时 / 掉帧）
thread_is_render() {
  case "${1:-}" in
    Render*|*RenderThread*|Gfx*|*GfxDevice*|UnityGfxDeviceW|Vulkan*|RHI*|GLThread*|*RHIThread*)
      return 0 ;;
  esac
  return 1
}

# 取空格分隔列表的第 N 项（1 基）
thread_list_nth() {
  local _list=$1 _n=$2 _i=0 _x
  for _x in $_list; do
    _i=$((_i + 1))
    if [ "$_i" -eq "$_n" ]; then
      printf '%s' "$_x"
      return 0
    fi
  done
  return 1
}

# 引擎特征识别（不按包名枚举）：Unity 游戏进程会出现的线程名特征
thread_comm_is_unity() {
  case "${1:-}" in
    UnityMain*|*UnityGfxDeviceW*|*FMOD*|*Job.Worker*|UnityChoreograph*|*UnityChoreographer*)
      return 0 ;;
  esac
  return 1
}

# 扫描 TH_PIDS 各进程的线程名，命中 Unity 特征返回 0
thread_detect_unity_pids() {
  local _pid _td _comm
  for _pid in $TH_PIDS; do
    for _td in "$SCHED_PROC/$_pid/task"/*; do
      [ -r "$_td/comm" ] || continue
      _comm=""
      IFS= read -r _comm < "$_td/comm" 2>/dev/null || :
      thread_comm_is_unity "$_comm" && return 0
    done
  done
  return 1
}

# 线程名角色分类（不按 App 名写死；POSIX case 等价正则，避免每线程 fork）
#   MAIN: 主线程/引擎主线程；RENDER: 渲染/图形线程；WORK: 工作/IO/加载；
#   LOW: GC/音频/反作弊/系统线程（只落小核：不 kill / 不改 nice / 不迁 cgroup）
thread_role() {
  case "${1:-}" in
    MAIN_THREAD|*UnityMain*|GameThread|*GameThread*)
      TH_ROLE=MAIN ;;
    Render*|*RenderThread*|RHI*|*RHIThread*|UnityGfxDeviceW|GLThread*|Vulkan*|Gfx*|*GfxDevice*)
      TH_ROLE=RENDER ;;
    *Worker*|*Pool*|*Job.Worker*|*TaskGraph*|*Loading*|*Async*|*Download*|IO*|*IOThread*)
      TH_ROLE=WORK ;;
    HeapTaskDaemon|*HeapTaskDaemon*|*"Jit thread pool"*|*Finalizer*|*ReferenceQueue*|\
    AudioTrack*|*AudioTrack*|FastMixer*|AudioOut*|AAudio*|AGC*|binder*|*binder*|Bugly*|*Bugly*)
      TH_ROLE=LOW ;;
    *)
      TH_ROLE=UNKNOWN ;;
  esac
}

# 线程级 cgroup 校验：仅 top-app 允许上大核/动态。
# cgroup 可读 → 逐行精确匹配 /top-app（多行、嵌套 /top-app/xx 均可，/top-app2 不算）；
# cgroup 不可读 → 退回 oom_score_adj（<=0 视为前台）；都不可读按允许（兼容旧内核）
thread_tid_topapp() { # $1=tid $2=pid
  local _f _line
  for _f in "$SCHED_PROC/$2/task/$1/cgroup" "$SCHED_PROC/$2/cgroup"; do
    [ -r "$_f" ] || continue
    while IFS= read -r _line; do
      case "$_line" in
        *:/top-app|*:/top-app/*) return 0 ;;
      esac
    done < "$_f"
    return 1
  done
  if [ -r "$SCHED_PROC/$2/oom_score_adj" ]; then
    _line=""
    IFS= read -r _line < "$SCHED_PROC/$2/oom_score_adj" 2>/dev/null || :
    case "$_line" in
      ''|*[!0-9-]*) return 0 ;;
      *) [ "$_line" -le 0 ] && return 0 || return 1 ;;
    esac
  fi
  return 0
}

# 从空格分隔列表删除一项
thread_list_remove() {
  local _item=$1 _x _out=""
  for _x in $2; do
    [ "$_x" = "$_item" ] || _out="${_out}${_out:+ }$_x"
  done
  printf '%s' "$_out"
}

# 优先取期望大核，不在空闲列表则取空闲列表第一颗；无空闲返回 1
thread_alloc_core() {
  local _want=$1 _x
  for _x in $2; do
    [ "$_x" = "$_want" ] && { printf '%s' "$_want"; return 0; }
  done
  for _x in $2; do
    printf '%s' "$_x"; return 0
  done
  return 1
}

# 线程调度轻量互斥锁（独立于全局 LOCK_DIR，避免与 apply_mode 的锁重入冲突）
THREAD_LOCK_DIR="$SCHED_HOME/.lock-thread"
thread_lock() {
  local _i=0
  while ! mkdir "$THREAD_LOCK_DIR" 2>/dev/null; do
    _i=$((_i + 1))
    if [ "$_i" -ge 40 ]; then
      rmdir "$THREAD_LOCK_DIR" 2>/dev/null
      mkdir "$THREAD_LOCK_DIR" 2>/dev/null && return 0
      return 1
    fi
    sleep 0.05 2>/dev/null || sleep 1
  done
  return 0
}
thread_unlock() { rmdir "$THREAD_LOCK_DIR" 2>/dev/null; return 0; }

# 恢复 state/thread_applied 里记录的全部线程到全核（不删除 active/sample）
thread_release_all() {
  local _tid _all="${THREAD_MASK_ALL:-}"
  if [ -s "$STATE_THREAD_APPLIED" ]; then
    [ -n "$_all" ] || _all=$(thread_all_mask 2>/dev/null)
    [ -n "$_all" ] || _all=ff
    thread_state_load
    for _tid in $TH_OLD_TIDS; do
      if [ -d "$SCHED_PROC/$_tid" ]; then
        thread_set_affinity "$_tid" "$_all" && log "THREAD 恢复 tid=$_tid mask=$_all"
      fi
    done
    log "THREAD 已解除全部线程绑定（恢复 mask=$_all）"
  fi
  rm -f "$STATE_THREAD_APPLIED" "$STATE_THREAD_APPLIED.tmp"
  THREAD_APPLIED_COUNT=0
  return 0
}

thread_auto_cycle() {
  local _force=${1:-0} _pid _pkg _td _tid _comm _ticks _i _raw _ct
  local _target="" _prev_total=0 _prev_target="" _prev_ts=0 _cur_total=0 _now=0 _dtotal=0
  local _tchanged=0 _confirmed=0 _fail=0
  local _tmp_applied="$STATE_THREAD_APPLIED.tmp" _tmp_sample="$STATE_THREAD_SAMPLE.tmp"
  local _seen="" _live=0 _had_old=0
  local _reserved="" _free="" _c="" _m="" _w=""
  local _cur_main="" _cur_main_s=-1 _cur_render="" _cur_render_s=-1
  local _keep_dyn="" _cand_dyn="" _cand_avg=-1 _dyn_tid=""
  local _role _cg _up _usum _dn _lchg _pcomm _avg _app _rm _sm _rest _prev_ticks _prev_sm _newbig _oldbig
  local _dwin _dwp _dap _ddp _ddw _dmig _dmax _spk_pct _spk_win _spk _keep_list _keep_n _cand_ids _slots _best _best_s _score _cand _new _s

  ensure_dirs || return 1
  [ -f "$STATE_THREAD_ACTIVE" ] || return 1
  thread_auto_prepare_masks || { log "WARN 自动线程选核：无法探测大小核"; return 1; }
  thread_collect_auto_pids
  _target=$TH_AUTO_TARGET
  TH_UNITY_MODE=0

  # 按应用「不接管线程」：该应用在前台时释放全部绑定，线程交还系统默认调度，不写 affinity
  if [ -n "$_target" ] && type app_thread_is_nothread >/dev/null 2>&1 && app_thread_is_nothread "$_target"; then
    thread_release_all
    rm -f "$STATE_THREAD_SAMPLE" "$STATE_THREAD_SAMPLE.tmp" "$STATE_THREAD_PENDING" "$STATE_THREAD_PENDING.tmp"
    return 0
  fi

  if [ -z "$_target" ] || [ -z "$TH_PIDS" ]; then
    thread_release_all
    rm -f "$STATE_THREAD_SAMPLE" "$STATE_THREAD_SAMPLE.tmp" "$STATE_THREAD_PENDING" "$STATE_THREAD_PENDING.tmp" "$STATE_THREAD_PENDING.tmp"
    return 0
  fi

  # 1) 收集当前目标进程的所有线程（记录 pid 与 top-app cgroup 门控）
  TH_CUR_TIDS=""
  for _pid in $TH_PIDS; do
    eval "_pkg=\${TH_PID_PKG_${_pid}:-}"
    [ -n "$_pkg" ] || continue
    for _td in "$SCHED_PROC/$_pid/task"/*; do
      [ -d "$_td" ] || continue
      _tid=${_td##*/}
      case "$_tid" in ''|*[!0-9]*) continue ;; esac
      [ -r "$_td/comm" ] || continue
      _comm=""
      IFS= read -r _comm < "$_td/comm" 2>/dev/null || :
      _ticks=$(thread_read_ticks "$_td/stat" 2>/dev/null) || _ticks=0
      eval "TH_CUR_TICKS_${_tid}=\"$_ticks\""
      eval "TH_CUR_COMM_${_tid}=\"$_comm\""
      eval "TH_CUR_PKG_${_tid}=\"$_pkg\""
      eval "TH_CUR_PID_${_tid}=\"$_pid\""
      if thread_tid_topapp "$_tid" "$_pid"; then
        eval "TH_CG_${_tid}=0"
      else
        eval "TH_CG_${_tid}=1"
      fi
      TH_CUR_TIDS="${TH_CUR_TIDS}${TH_CUR_TIDS:+ }$_tid"
    done
  done
  if [ -z "$TH_CUR_TIDS" ]; then
    thread_release_all
    rm -f "$STATE_THREAD_SAMPLE" "$STATE_THREAD_SAMPLE.tmp" "$STATE_THREAD_PENDING" "$STATE_THREAD_PENDING.tmp"
    return 0
  fi

  # 1.2) 引擎特征：线程名出现 UnityMain / UnityGfxDeviceW / FMOD / Job.Worker 等 → Unity 游戏（不按包名）
  for _tid in $TH_CUR_TIDS; do
    eval "_comm=\${TH_CUR_COMM_${_tid}}"
    if thread_comm_is_unity "$_comm"; then TH_UNITY_MODE=1; break; fi
  done

  # 1.5) 清理当前 tid 的旧缓存：daemon 常驻时防止 tid 复用 / 线程退出后残留变量污染
  for _tid in $TH_CUR_TIDS; do
    eval "TH_PREV_TICKS_${_tid}=\"\"; TH_PREV_SMOOTH_${_tid}=0; TH_PREV_COMM_${_tid}=\"\""
    eval "TH_PREV_UP_${_tid}=0; TH_PREV_USUM_${_tid}=0; TH_PREV_DN_${_tid}=0; TH_PREV_LCHG_${_tid}=0; TH_PREV_SPK_${_tid}=0"
    eval "TH_APP_${_tid}=\"\"; TH_APPCOMM_${_tid}=\"\""
  done

  # 2) 读上一轮采样（首行 total|target|ts；随后 tid|ticks|smooth|comm|role|up|usum|dn|lchg）
  TH_PREV_TIDS=""
  if [ -s "$STATE_THREAD_SAMPLE" ]; then
    {
      IFS='|' read -r _prev_total _prev_target _prev_ts
      while IFS='|' read -r _tid _ticks _i _comm _role _up _usum _dn _lchg _spk || [ -n "$_tid" ]; do
        case "$_tid" in ''|*[!0-9]*) continue ;; esac
        eval "TH_PREV_TICKS_${_tid}=\"$_ticks\""
        eval "TH_PREV_SMOOTH_${_tid}=\"${_i:-0}\""
        eval "TH_PREV_COMM_${_tid}=\"$_comm\""
        eval "TH_PREV_UP_${_tid}=\"${_up:-0}\""
        eval "TH_PREV_USUM_${_tid}=\"${_usum:-0}\""
        eval "TH_PREV_DN_${_tid}=\"${_dn:-0}\""
        eval "TH_PREV_LCHG_${_tid}=\"${_lchg:-0}\""
        eval "TH_PREV_SPK_${_tid}=\"${_spk:-0}\""
        TH_PREV_TIDS="${TH_PREV_TIDS}${TH_PREV_TIDS:+ }$_tid"
      done
    } < "$STATE_THREAD_SAMPLE"
  fi
  case "$_prev_total" in ''|*[!0-9]*) _prev_total=0 ;; esac
  case "$_prev_ts" in ''|*[!0-9]*) _prev_ts=0 ;; esac
  if [ "$_prev_target" != "$_target" ]; then
    _tchanged=1
    TH_PREV_TIDS=""
    _prev_total=0
    _prev_ts=0
    # 目标切换：上一目标的窗口计数 / 平滑全部作废
    for _tid in $TH_CUR_TIDS; do
      eval "TH_PREV_TICKS_${_tid}=\"\"; TH_PREV_SMOOTH_${_tid}=0; TH_PREV_COMM_${_tid}=\"\""
      eval "TH_PREV_UP_${_tid}=0; TH_PREV_USUM_${_tid}=0; TH_PREV_DN_${_tid}=0; TH_PREV_LCHG_${_tid}=0"
    done
  fi

  _now=$(date +%s)
  [ -n "${THREAD_NOW:-}" ] && _now=$THREAD_NOW   # 测试用时间钩子；真机不设置
  _cur_total=$(thread_read_cpu_total 2>/dev/null) || _cur_total=0
  case "$_cur_total" in ''|*[!0-9]*) _cur_total=0 ;; esac
  if [ "$_tchanged" = "0" ] && [ "$_prev_total" -gt 0 ] && [ "$_cur_total" -gt "$_prev_total" ]; then
    _dtotal=$((_cur_total - _prev_total))
  elif [ "$_tchanged" = "0" ] && [ "$_now" -gt "$_prev_ts" ] && [ "$_prev_ts" -gt 0 ]; then
    _dtotal=$(((_now - _prev_ts) * 100 * TH_NCPU))
  fi

  # 3) 计算占用：raw=单轮窗口占单核百分比；smooth=(2*旧+3*新)/5
  for _tid in $TH_CUR_TIDS; do
    _i=0; _raw=0
    if [ "$_tchanged" = "0" ]; then
      eval "_prev_ticks=\${TH_PREV_TICKS_${_tid}:-}"
      eval "_prev_sm=\${TH_PREV_SMOOTH_${_tid}:-}"
      case "$_prev_ticks" in ''|*[!0-9]*) _prev_ticks="" ;; esac
      case "$_prev_sm" in ''|*[!0-9]*) _prev_sm=0 ;; esac
      if [ -n "$_prev_ticks" ]; then
        if [ "$_dtotal" -gt 0 ]; then
          eval "_ct=\${TH_CUR_TICKS_${_tid}:-0}"
          case "$_ct" in ''|*[!0-9]*) _ct=0 ;; esac
          if [ "$_ct" -gt "$_prev_ticks" ]; then
            _raw=$(( (_ct - _prev_ticks) * 100 * TH_NCPU / _dtotal ))
            [ "$_raw" -gt 100 ] && _raw=100
          fi
          _i=$(( (_prev_sm * 2 + _raw * 3) / 5 ))
        else
          _i=$_prev_sm
        fi
      fi
    fi
    eval "TH_SMOOTH_${_tid}=\"$_i\""
    eval "TH_RAW_${_tid}=\"$_raw\""
  done

  # 4) 已绑定记录（角色保留与动态迟滞需要读取，必须在分配前加载）
  TH_APP_TIDS=""
  if [ -s "$STATE_THREAD_APPLIED" ]; then
    while IFS='|' read -r _tid _i _comm || [ -n "$_tid" ]; do
      case "$_tid" in ''|*[!0-9]*) continue ;; esac
      eval "TH_APP_${_tid}=\"$_i\""
      eval "TH_APPCOMM_${_tid}=\"$_comm\""
      TH_APP_TIDS="${TH_APP_TIDS}${TH_APP_TIDS:+ }$_tid"
    done < "$STATE_THREAD_APPLIED"
    _had_old=1
  fi

  # 5) 规则 / 角色 / 默认期望掩码（默认小核）
  for _tid in $TH_CUR_TIDS; do
    eval "_pkg=\${TH_CUR_PKG_${_tid}}; _comm=\${TH_CUR_COMM_${_tid}}"
    _m=""
    if [ "${TH_RULE_COUNT:-0}" -gt 0 ] && thread_match_mask "$_pkg" "$_comm"; then
      _m=$TH_MATCH_MASK
    fi
    eval "TH_RULEMASK_${_tid}=\"$_m\""
    thread_role "$_comm"
    eval "_pid=\${TH_CUR_PID_${_tid}:-}"
    [ -n "$_pid" ] && [ "$_tid" = "$_pid" ] && TH_ROLE=MAIN
    eval "TH_ROLE_${_tid}=\"$TH_ROLE\""
    eval "TH_WANT_${_tid}=\"$THREAD_MASK_LITTLE\""
    eval "TH_DYN_UP_${_tid}=0; TH_DYN_USUM_${_tid}=0; TH_DYN_DN_${_tid}=0; TH_LCHG_${_tid}=0"
  done

  # 6) 规则已独占的大核保留；剩余大核按 TH_BIG_ORDER（最高 → 次高）
  _reserved=""
  if [ "${TH_RULE_COUNT:-0}" -gt 0 ]; then
    for _tid in $TH_CUR_TIDS; do
      eval "_m=\${TH_RULEMASK_${_tid}:-}"
      [ -n "$_m" ] || continue
      case "$_m" in ''|*[!0-9a-fA-F]*) continue ;; esac
      [ $((0x$_m)) -ne 0 ] || continue
      if [ $((0x$_m & THREAD_MASK_LITTLE_DEC)) -eq 0 ]; then
        for _c in $TH_BIG_ORDER; do
          eval "_i=\${TH_BIG_MASK_${_c}}"
          if [ $((0x$_m & 0x$_i)) -ne 0 ]; then
            case " $_reserved " in *" $_c "*) ;; *) _reserved="${_reserved}${_reserved:+ }$_c" ;; esac
          fi
        done
      fi
    done
  fi
  _free=""
  for _c in $TH_BIG_ORDER; do
    case " $_reserved " in *" $_c "*) ;; *) _free="${_free}${_free:+ }$_c" ;; esac
  done

  # 7) 高角色（仅未命中规则且 cgroup=top-app）：MAIN / RENDER 共享大核池 c3=[6,7]，
  #    不再各自独占单核 6/7（交给内核负载均衡）；每角色最多 1 个，防止其它线程污染大核
  _cur_main="" _cur_main_s=-1
  for _tid in $TH_CUR_TIDS; do
    eval "_rm=\${TH_RULEMASK_${_tid}:-}; _role=\${TH_ROLE_${_tid}}; _sm=\${TH_SMOOTH_${_tid}:-0}; _app=\${TH_APP_${_tid}:-}; _cg=\${TH_CG_${_tid}:-1}"
    [ -z "$_rm" ] && [ "$_role" = "MAIN" ] && [ "$_cg" = "0" ] || continue
    case "$_app" in
      ''|*[!0-9a-fA-F]*) ;;
      *)
        if [ "$_app" = "$THREAD_MASK_BIG" ] || { [ "$_app" != "$THREAD_MASK_LITTLE" ] && [ $((0x$_app)) -ne 0 ] && [ $((0x$_app & THREAD_MASK_LITTLE_DEC)) -eq 0 ]; }; then
          _cur_main=$_tid; break
        fi ;;
    esac
    if [ "$_sm" -gt "$_cur_main_s" ] || { [ "$_sm" -eq "$_cur_main_s" ] && { [ -z "$_cur_main" ] || [ "$_tid" -lt "$_cur_main" ]; }; }; then
      _cur_main=$_tid; _cur_main_s=$_sm
    fi
  done
  if [ -n "$_cur_main" ]; then
    eval "TH_WANT_${_cur_main}=\"$THREAD_MASK_BIG\""
  fi

  if [ "${TH_ACTIVE_GUARD:-1}" = "1" ]; then
    _cur_render="" _cur_render_s=-1
    for _tid in $TH_CUR_TIDS; do
      eval "_rm=\${TH_RULEMASK_${_tid}:-}; _role=\${TH_ROLE_${_tid}}; _sm=\${TH_SMOOTH_${_tid}:-0}; _app=\${TH_APP_${_tid}:-}; _cg=\${TH_CG_${_tid}:-1}"
      [ -z "$_rm" ] && [ "$_role" = "RENDER" ] && [ "$_cg" = "0" ] || continue
      case "$_app" in
        ''|*[!0-9a-fA-F]*) ;;
        *)
          if [ "$_app" = "$THREAD_MASK_BIG" ] || { [ "$_app" != "$THREAD_MASK_LITTLE" ] && [ $((0x$_app)) -ne 0 ] && [ $((0x$_app & THREAD_MASK_LITTLE_DEC)) -eq 0 ]; }; then
            _cur_render=$_tid; break
          fi ;;
      esac
      if [ "$_sm" -gt "$_cur_render_s" ] || { [ "$_sm" -eq "$_cur_render_s" ] && { [ -z "$_cur_render" ] || [ "$_tid" -lt "$_cur_render" ]; }; }; then
        _cur_render=$_tid; _cur_render_s=$_sm
      fi
    done
    if [ -n "$_cur_render" ]; then
      eval "TH_WANT_${_cur_render}=\"$THREAD_MASK_BIG\""
    fi
  fi

  # 8) 动态补漏：未命中规则 + 角色 UNKNOWN/WORK + cgroup=top-app
  #    常规：连续 DYN_WIN 窗 raw>=WIN_PCT 且均值>=AVG_PCT 才升共享大核 c3；
  #    尖峰：连续 SPIKE_WIN 窗 raw>=SPIKE_PCT 也可临时升 c3（WORK 只走尖峰路径，UNKNOWN 两者均可）；
  #    已升者低负载连续 DOWN_WIN 窗且冷却到期才收回；最多 DYN_MAX 个（Unity 游戏共享池放宽到 2）
  _dwin=${TH_ACTIVE_DYN_WIN:-3}
  _dwp=${TH_ACTIVE_DYN_WIN_PCT:-25}
  _dap=${TH_ACTIVE_DYN_AVG_PCT:-35}
  _ddp=${TH_ACTIVE_DYN_DOWN_PCT:-10}
  _ddw=${TH_ACTIVE_DYN_DOWN_WIN:-2}
  _dmig=${TH_ACTIVE_MIGRATE:-3}
  _dmax=${TH_ACTIVE_DYN_MAX:-1}
  _spk_pct=${TH_ACTIVE_SPIKE_PCT:-60}
  _spk_win=${TH_ACTIVE_SPIKE_WINDOWS:-2}
  [ "$_dmax" -ge 1 ] || _dmax=1
  [ "$_dmax" -le 2 ] || _dmax=2
  if [ "${TH_UNITY_MODE:-0}" = "1" ] && [ "$_dmax" -lt 2 ]; then _dmax=2; fi
  _keep_list="" _keep_n=0 _cand_ids=" "
  for _tid in $TH_CUR_TIDS; do
    eval "_rm=\${TH_RULEMASK_${_tid}:-}; _role=\${TH_ROLE_${_tid}}; _raw=\${TH_RAW_${_tid}:-0}; _comm=\${TH_CUR_COMM_${_tid}}; _app=\${TH_APP_${_tid}:-}; _cg=\${TH_CG_${_tid}:-1}"
    [ -z "$_rm" ] && { [ "$_role" = "UNKNOWN" ] || [ "$_role" = "WORK" ]; } && [ "$_cg" = "0" ] || continue
    case "$_raw" in ''|*[!0-9]*) _raw=0 ;; esac
    eval "_up=\${TH_PREV_UP_${_tid}:-0}; _usum=\${TH_PREV_USUM_${_tid}:-0}; _dn=\${TH_PREV_DN_${_tid}:-0}; _lchg=\${TH_PREV_LCHG_${_tid}:-0}; _spk=\${TH_PREV_SPK_${_tid}:-0}"
    eval "_pcomm=\${TH_PREV_COMM_${_tid}:-}"
    case "$_up" in ''|*[!0-9]*) _up=0 ;; esac
    case "$_usum" in ''|*[!0-9]*) _usum=0 ;; esac
    case "$_dn" in ''|*[!0-9]*) _dn=0 ;; esac
    case "$_lchg" in ''|*[!0-9]*) _lchg=0 ;; esac
    case "$_spk" in ''|*[!0-9]*) _spk=0 ;; esac
    [ "$_pcomm" = "$_comm" ] || { _up=0; _usum=0; _dn=0; _lchg=0; _spk=0; }
    if [ "$_raw" -ge "$_dwp" ]; then
      _up=$((_up + 1)); _usum=$((_usum + _raw))
      if [ "$_up" -gt "$_dwin" ]; then
        _up=$_dwin; _usum=$((_raw * _up))
      fi
    else
      _up=0; _usum=0
    fi
    if [ "$_raw" -ge "$_spk_pct" ]; then
      _spk=$((_spk + 1))
      [ "$_spk" -le 30 ] || _spk=30
    else
      _spk=0
    fi
    _avg=0; [ "$_up" -gt 0 ] && _avg=$((_usum / _up))
    if [ "$_raw" -lt "$_ddp" ]; then _dn=$((_dn + 1)); else _dn=0; fi
    eval "TH_DYN_UP_${_tid}=\"$_up\"; TH_DYN_USUM_${_tid}=\"$_usum\"; TH_DYN_DN_${_tid}=\"$_dn\"; TH_LCHG_${_tid}=\"$_lchg\"; TH_DYN_SPK_${_tid}=\"$_spk\""
    if [ "$_app" = "$THREAD_MASK_BIG" ]; then
      if [ "$_dn" -ge "$_ddw" ] && [ $((_now - _lchg)) -ge "$_dmig" ]; then
        :   # 持续低占用 + 冷却到期：保持默认小核（确认后收回）
      elif [ "$_keep_n" -lt "$_dmax" ]; then
        _keep_list="${_keep_list}${_keep_list:+ }$_tid"
        _keep_n=$((_keep_n + 1))
      fi
    else
      _cand=0 _score=0
      if [ "$_spk" -ge "$_spk_win" ]; then
        _cand=1; _score=$_raw
      elif [ "$_role" = "UNKNOWN" ] && [ "$_up" -ge "$_dwin" ] && [ "$_avg" -ge "$_dap" ]; then
        _cand=1; _score=$_avg
      fi
      if [ "$_cand" = "1" ] && [ $((_now - _lchg)) -ge "$_dmig" ]; then
        _cand_ids="${_cand_ids}${_tid} "
        eval "TH_CSCORE_${_tid}=\"$_score\""
      fi
    fi
  done
  # 候选中按分数（同分取小 tid）补满剩余名额
  _slots=$((_dmax - _keep_n))
  while [ "$_slots" -gt 0 ]; do
    _best="" _best_s=-1
    for _tid in $_cand_ids; do
      eval "_s=\${TH_CSCORE_${_tid}:-0}"
      case "$_s" in ''|*[!0-9]*) _s=0 ;; esac
      if [ "$_s" -gt "$_best_s" ] || { [ "$_s" -eq "$_best_s" ] && { [ -z "$_best" ] || [ "$_tid" -lt "$_best" ]; }; }; then
        _best=$_tid; _best_s=$_s
      fi
    done
    [ -n "$_best" ] || break
    eval "TH_WANT_${_best}=\"$THREAD_MASK_BIG\""
    _new=" "
    for _tid in $_cand_ids; do
      [ "$_tid" = "$_best" ] || _new="${_new}${_tid} "
    done
    _cand_ids=$_new
    _slots=$((_slots - 1))
  done
  for _tid in $_keep_list; do
    eval "TH_WANT_${_tid}=\"$THREAD_MASK_BIG\""
  done

  # 9) 规则最终覆盖（规则 > 角色 > 动态 > 小核）
  for _tid in $TH_CUR_TIDS; do
    eval "_rm=\${TH_RULEMASK_${_tid}:-}"
    [ -n "$_rm" ] && eval "TH_WANT_${_tid}=\"$_rm\""
  done

  # 期望大核归属 key（非规则、WANT 为纯大核的线程，排序后比较）
  _pkg=""
  for _tid in $TH_CUR_TIDS; do
    eval "_rm=\${TH_RULEMASK_${_tid}:-}; _w=\${TH_WANT_${_tid}:-}"
    [ -z "$_rm" ] || continue
    case "$_w" in ''|*[!0-9a-fA-F]*) continue ;; esac
    [ $((0x$_w)) -ne 0 ] || continue
    if [ "$_w" != "$THREAD_MASK_LITTLE" ] && [ $((0x$_w & THREAD_MASK_LITTLE_DEC)) -eq 0 ]; then
      _pkg="${_pkg}${_pkg:+ }${_tid}:${_w}"
    fi
  done
  if [ -n "$_pkg" ]; then
    # shellcheck disable=SC2086
    TH_DESIRED_BIG_KEY=$(printf '%s\n' $_pkg | LC_ALL=C sort | tr '\n' ',')
  else
    TH_DESIRED_BIG_KEY=""
  fi

  # 已绑定的非规则大核归属 key
  _pkg=""
  for _tid in $TH_APP_TIDS; do
    case " $TH_CUR_TIDS " in *" $_tid "*) ;; *) continue ;; esac
    eval "_i=\${TH_APP_${_tid}:-}; _w=\${TH_RULEMASK_${_tid}:-}"
    [ -z "$_w" ] || continue
    [ -n "$_i" ] || continue
    [ "$_i" = "$THREAD_MASK_LITTLE" ] && continue
    case "$_i" in ''|*[!0-9a-fA-F]*) continue ;; esac
    if [ $((0x$_i & THREAD_MASK_LITTLE_DEC)) -eq 0 ] && [ $((0x$_i)) -ne 0 ]; then
      _pkg="${_pkg}${_pkg:+ }${_tid}:${_i}"
    fi
  done
  if [ -n "$_pkg" ]; then
    # shellcheck disable=SC2086
    TH_APPLIED_BIG_KEY=$(printf '%s\n' $_pkg | LC_ALL=C sort | tr '\n' ',')
  else
    TH_APPLIED_BIG_KEY=""
  fi

  # 10) 是否确认换绑
  if [ "$_tchanged" = "1" ]; then
    _confirmed=1
    rm -f "$STATE_THREAD_PENDING" "$STATE_THREAD_PENDING.tmp"
  elif [ "$TH_DESIRED_BIG_KEY" = "$TH_APPLIED_BIG_KEY" ]; then
    _confirmed=1
    rm -f "$STATE_THREAD_PENDING" "$STATE_THREAD_PENDING.tmp"
  else
    _pkg=0; _i=""
    if [ -s "$STATE_THREAD_PENDING" ]; then
      IFS='|' read -r _pkg _i < "$STATE_THREAD_PENDING"
    fi
    case "$_pkg" in ''|*[!0-9]*) _pkg=0 ;; esac
    if [ "$_i" = "$TH_DESIRED_BIG_KEY" ]; then
      _pkg=$((_pkg + 1))
    else
      _pkg=1
      _i=$TH_DESIRED_BIG_KEY
    fi
    if [ "$_pkg" -ge "${TH_ACTIVE_CONFIRM:-2}" ]; then
      _confirmed=1
      rm -f "$STATE_THREAD_PENDING" "$STATE_THREAD_PENDING.tmp"
    else
      printf '%s|%s' "$_pkg" "$_i" > "$STATE_THREAD_PENDING.tmp" \
        && mv -f "$STATE_THREAD_PENDING.tmp" "$STATE_THREAD_PENDING"
    fi
  fi

  # 11) 写入亲和性
  : > "$_tmp_applied" 2>/dev/null || return 1
  for _tid in $TH_CUR_TIDS; do
    eval "_w=\${TH_RULEMASK_${_tid}:-}; _ticks=\${TH_WANT_${_tid}}; _i=\${TH_APP_${_tid}:-}; _comm=\${TH_CUR_COMM_${_tid}}"
    case "$_i" in ''|*[!0-9a-fA-F]*) _i="" ;; esac
    _rest=""   # 本轮实际写入的掩码
    if [ -n "$_w" ]; then
      _rest=$_w
    elif [ "$_confirmed" = "1" ]; then
      _rest=$_ticks
    elif [ -z "$_i" ]; then
      # 新线程先落小核，下一轮再根据占用上调
      _rest=$THREAD_MASK_LITTLE
    elif [ "$_i" = "$THREAD_MASK_LITTLE" ]; then
      _rest=$_i
    elif [ $((0x$_i & THREAD_MASK_LITTLE_DEC)) -eq 0 ]; then
      # 当前占着大核：等确认后再换绑，先保持
      _rest=$_i
    else
      # 规则变更残留（如 all / c0）：直接收回小核
      [ "$_confirmed" = "1" ] || _rest=$THREAD_MASK_LITTLE
      [ -n "$_rest" ] || _rest=$THREAD_MASK_LITTLE
    fi

    _pkg="ok"
    if [ -n "$_rest" ]; then
      if [ "$_force" = "1" ] || [ "$_i" != "$_rest" ]; then
        if thread_set_affinity "$_tid" "$_rest"; then
          if [ "$_i" != "$_rest" ]; then
            log "THREAD 绑定 tid=$_tid comm=$_comm mask=$_rest"
            eval "_role=\${TH_ROLE_${_tid}:-UNKNOWN}"
            if [ "$_role" = "UNKNOWN" ]; then
              # 只记录涉及大核的换绑（升/降）；首次落小核不算，否则冷却会挡住正常升级
              _newbig=0; _oldbig=0
              case "$_rest" in ''|*[!0-9a-fA-F]*) ;; *)
                [ $((0x$_rest & THREAD_MASK_LITTLE_DEC)) -eq 0 ] && [ $((0x$_rest)) -ne 0 ] && _newbig=1 ;;
              esac
              case "$_i" in ''|*[!0-9a-fA-F]*) ;; *)
                [ $((0x$_i & THREAD_MASK_LITTLE_DEC)) -eq 0 ] && [ $((0x$_i)) -ne 0 ] && _oldbig=1 ;;
              esac
              if [ "$_newbig" = "1" ] || [ "$_oldbig" = "1" ]; then
                eval "TH_LCHG_${_tid}=\"$_now\""
              fi
            fi
          fi
        else
          _pkg="fail"
          _fail=$((_fail + 1))
        fi
      fi
    fi
    if [ "$_pkg" = "ok" ] && [ -n "$_rest" ]; then
      printf '%s|%s|%s\n' "$_tid" "$_rest" "$_comm" >> "$_tmp_applied"
      _seen="${_seen}${_seen:+ }$_tid"
      _live=$((_live + 1))
    elif [ -n "$_i" ]; then
      printf '%s|%s|%s\n' "$_tid" "$_i" "$_comm" >> "$_tmp_applied"
      _seen="${_seen}${_seen:+ }$_tid"
      _live=$((_live + 1))
    fi
  done

  # 12) 不再属于目标的旧绑定：恢复全核
  for _tid in $TH_APP_TIDS; do
    case " $_seen " in *" $_tid "*) continue ;; esac
    if [ -d "$SCHED_PROC/$_tid" ]; then
      if thread_set_affinity "$_tid" "$THREAD_MASK_ALL"; then
        log "THREAD 恢复 tid=$_tid mask=$THREAD_MASK_ALL"
      fi
    fi
  done

  if [ -s "$_tmp_applied" ]; then
    mv -f "$_tmp_applied" "$STATE_THREAD_APPLIED" 2>/dev/null
  else
    rm -f "$_tmp_applied" "$STATE_THREAD_APPLIED"
    [ "$_had_old" = "1" ] && log "THREAD 目标进程未运行，已清理绑定状态"
  fi
  THREAD_APPLIED_COUNT=$_live

  # 13) 保存本轮采样（含角色/动态窗口计数；前 4 字段保持兼容）
  {
    printf '%s|%s|%s\n' "${_cur_total:-0}" "$_target" "$_now"
    for _tid in $TH_CUR_TIDS; do
      eval "_ticks=\${TH_CUR_TICKS_${_tid}}; _i=\${TH_SMOOTH_${_tid}}; _comm=\${TH_CUR_COMM_${_tid}}"
      eval "_role=\${TH_ROLE_${_tid}:-UNKNOWN}; _up=\${TH_DYN_UP_${_tid}:-0}; _usum=\${TH_DYN_USUM_${_tid}:-0}"
      eval "_dn=\${TH_DYN_DN_${_tid}:-0}; _lchg=\${TH_LCHG_${_tid}:-0}; _spk=\${TH_DYN_SPK_${_tid}:-0}"
      printf '%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$_tid" "$_ticks" "$_i" "$_comm" "$_role" "$_up" "$_usum" "$_dn" "$_lchg" "$_spk"
    done
  } > "$_tmp_sample" 2>/dev/null && mv -f "$_tmp_sample" "$STATE_THREAD_SAMPLE"

  if [ "$_fail" -gt 0 ]; then
    if [ "${THREAD_LAST_FAIL:-0}" != "1" ]; then
      log "WARN 本轮有 $_fail 个线程设置亲和性失败（taskset 权限/参数？）"
    fi
    THREAD_LAST_FAIL=1
  else
    THREAD_LAST_FAIL=0
  fi
  return 0
}

# 按当前生效模式分派一轮
thread_apply_cycle() {
  thread_lock || return 0
  if [ "${TH_ACTIVE_MODE:-${THREAD_ACTIVE_MODE:-rules}}" = "auto" ]; then
    thread_auto_cycle "${1:-0}"
  else
    thread_rules_cycle "${1:-0}"
  fi
  _th_rc=$?
  thread_unlock
  return $_th_rc
}

# ================= 启用 / 关闭 / 轮询 =================

# 进入/保持启用：写入生效标记并立即跑一轮（force）
thread_activate() {
  local _old_mode="" _old_rules=""
  [ -n "${THREAD_ACTIVE_MODE:-}" ] || return 1
  ensure_dirs || return 1
  if [ -f "$STATE_THREAD_ACTIVE" ]; then
    if thread_active_parse; then
      _old_mode=$TH_ACTIVE_MODE
      _old_rules=$TH_ACTIVE_RULES
    fi
  fi
  thread_active_write
  # 模式 / 规则文件变化，或首次启用：重新开始采样与确认
  if [ "$_old_mode" != "${THREAD_ACTIVE_MODE:-}" ] || [ "$_old_rules" != "${THREAD_ACTIVE_RULES:-}" ]; then
    rm -f "$STATE_THREAD_SAMPLE" "$STATE_THREAD_SAMPLE.tmp" "$STATE_THREAD_PENDING"
  fi
  thread_apply_cycle 1
  return 0
}

# 关闭/降级：恢复全部已绑定线程到全核，删除全部线程状态
thread_disable() {
  thread_lock
  thread_release_all
  rm -f "$STATE_THREAD_ACTIVE" "$STATE_THREAD_ACTIVE.tmp" "$STATE_THREAD_PENDING" "$STATE_THREAD_PENDING.tmp" "$STATE_THREAD_FG" \
        "$STATE_THREAD_SAMPLE" "$STATE_THREAD_SAMPLE.tmp" "$STATE_THREAD_APPLIED.tmp"
  THREAD_APPLIED_COUNT=0
  thread_unlock
  return 0
}

# apply_mode 调用：读取配置、准备线程功能
# 成功时设置 THREAD_ACTIVE=1 及 THREAD_ACTIVE_* 全局值；返回 1 表示未启用或不可用
thread_prepare() {
  local _file _mode _top _pct _conf _guard _dwin _dwp _dap _mig _ddp _ddw _dmax _spk_pct _spk_win
  THREAD_ACTIVE=0
  THREAD_ACTIVE_MODE=""
  THREAD_ACTIVE_RULES=""
  TH_ACTIVE_MODE=""
  TH_ACTIVE_RULES=""
  if ! thread_engine_enabled; then
    log "内置线程调度已关闭（使用外部线程模块），跳过线程准备"
    return 1
  fi
  [ "${THREAD_ENABLED:-0}" = "1" ] || return 1
  if ! command -v taskset >/dev/null 2>&1; then
    log "WARN 未找到 taskset，线程功能不启用（退回 cpuset 分组）"
    return 1
  fi
  if ! thread_auto_prepare_masks; then
    log "WARN 无法探测大小核 CPU，线程功能不启用（退回 cpuset 分组）"
    return 1
  fi

  _mode=${THREAD_MODE:-auto}
  case "$_mode" in
    auto|rules) ;;
    *) log "WARN 未知 THREAD_MODE=$_mode，回退 auto"; _mode=auto ;;
  esac
  _top=${THREAD_TOP_N:-2}
  case "$_top" in ''|*[!0-9]*) _top=2 ;; esac
  [ "$_top" -ge 1 ] || _top=2
  _pct=${THREAD_ACTIVE_PCT:-5}
  case "$_pct" in ''|*[!0-9]*) _pct=5 ;; esac
  [ "$_pct" -le 100 ] || _pct=100
  _conf=${THREAD_CONFIRM_ROUNDS:-2}
  case "$_conf" in ''|*[!0-9]*) _conf=2 ;; esac
  [ "$_conf" -ge 1 ] || _conf=1
  _guard=${THREAD_RENDER_GUARD:-1}
  case "$_guard" in 0|1) ;; *) _guard=1 ;; esac
  _dwin=${THREAD_DYN_WINDOWS:-3}
  case "$_dwin" in ''|*[!0-9]*) _dwin=3 ;; esac
  [ "$_dwin" -ge 2 ] || _dwin=3
  [ "$_dwin" -le 30 ] || _dwin=30
  _dwp=${THREAD_DYN_WIN_PCT:-25}
  case "$_dwp" in ''|*[!0-9]*) _dwp=25 ;; esac
  [ "$_dwp" -le 100 ] || _dwp=25
  _dap=${THREAD_DYN_AVG_PCT:-35}
  case "$_dap" in ''|*[!0-9]*) _dap=35 ;; esac
  [ "$_dap" -le 100 ] || _dap=35
  _mig=${THREAD_MIGRATE_MIN:-3}
  case "$_mig" in ''|*[!0-9]*) _mig=3 ;; esac
  [ "$_mig" -ge 1 ] || _mig=3
  _ddp=${THREAD_DYN_DOWN_PCT:-10}
  case "$_ddp" in ''|*[!0-9]*) _ddp=10 ;; esac
  [ "$_ddp" -le 100 ] || _ddp=10
  _ddw=${THREAD_DYN_DOWN_WINDOWS:-2}
  case "$_ddw" in ''|*[!0-9]*) _ddw=2 ;; esac
  [ "$_ddw" -ge 1 ] || _ddw=2
  _dmax=${THREAD_DYN_MAX:-1}
  case "$_dmax" in ''|*[!0-9]*) _dmax=1 ;; esac
  [ "$_dmax" -ge 1 ] || _dmax=1
  [ "$_dmax" -le 2 ] || _dmax=2
  _spk_pct=${THREAD_SPIKE_PCT:-60}
  case "$_spk_pct" in ''|*[!0-9]*) _spk_pct=60 ;; esac
  [ "$_spk_pct" -le 100 ] || _spk_pct=60
  _spk_win=${THREAD_SPIKE_WINDOWS:-2}
  case "$_spk_win" in ''|*[!0-9]*) _spk_win=2 ;; esac
  [ "$_spk_win" -ge 1 ] || _spk_win=2
  [ "$_spk_win" -le 10 ] || _spk_win=2

  if [ "$_mode" = "rules" ]; then
    _file=$(thread_rules_path 2>/dev/null) || {
      log "WARN 线程规则文件不存在: ${THREAD_RULES_FILE:-threads.conf}"
      return 1
    }
    if ! thread_load_rules "$_file"; then
      log "WARN 线程规则为空或无法解析: $_file"
      return 1
    fi
    THREAD_ACTIVE_RULES=$_file
  else
    # 自动选核：手动规则文件可选（"none"/空 表示纯自动）
    case "${THREAD_RULES_FILE:-threads.conf}" in
      ''|none|off|0)
        THREAD_ACTIVE_RULES="" ;;
      *)
        _file=$(thread_rules_path 2>/dev/null) || _file=""
        if [ -n "$_file" ]; then
          if thread_load_rules "$_file"; then
            THREAD_ACTIVE_RULES=$_file
          else
            log "WARN 自动选核：固定规则文件无法解析，仅使用自动选核: $_file"
            TH_RULE_COUNT=0
            TH_PKGS=""
            THREAD_ACTIVE_RULES=""
          fi
        fi ;;
    esac
  fi

  THREAD_ACTIVE_MODE=$_mode
  THREAD_ACTIVE_TOP=$_top
  THREAD_ACTIVE_PCT=$_pct
  THREAD_ACTIVE_CONFIRM=$_conf
  THREAD_ACTIVE_GUARD=$_guard
  THREAD_ACTIVE_DYN_WIN=$_dwin
  THREAD_ACTIVE_DYN_WIN_PCT=$_dwp
  THREAD_ACTIVE_DYN_AVG_PCT=$_dap
  THREAD_ACTIVE_MIGRATE=$_mig
  THREAD_ACTIVE_DYN_DOWN_PCT=$_ddp
  THREAD_ACTIVE_DYN_DOWN_WIN=$_ddw
  THREAD_ACTIVE_DYN_MAX=$_dmax
  THREAD_ACTIVE_SPIKE_PCT=$_spk_pct
  THREAD_ACTIVE_SPIKE_WINDOWS=$_spk_win
  THREAD_ACTIVE=1
  # 让 activate 识别模式
  TH_ACTIVE_MODE=$_mode
  TH_ACTIVE_RULES=$THREAD_ACTIVE_RULES
  return 0
}

# apply_mode 调用：启用则写入并开始绑定，否则恢复旧绑定
thread_sync_mode() {
  if [ "${THREAD_ACTIVE:-0}" = "1" ]; then
    thread_activate
  else
    thread_disable
  fi
  return 0
}

# 守护进程轮询入口：以 state/thread_active 记录的配置为准
thread_runtime_poll() {
  local _force=${1:-0}
  if ! thread_engine_enabled; then
    thread_disable
    return 0
  fi
  [ -f "$STATE_THREAD_ACTIVE" ] || return 0
  thread_active_parse || { thread_disable; return 0; }
  if ! command -v taskset >/dev/null 2>&1; then
    return 0
  fi
  if [ "$TH_ACTIVE_MODE" = "rules" ]; then
    if [ -z "$TH_ACTIVE_RULES" ] || ! thread_load_rules "$TH_ACTIVE_RULES"; then
      log "WARN 线程规则文件不可用，解除线程绑定: ${TH_ACTIVE_RULES:-未指定}"
      thread_disable
      return 0
    fi
  else
    if [ -n "$TH_ACTIVE_RULES" ] && [ -r "$TH_ACTIVE_RULES" ]; then
      if ! thread_load_rules "$TH_ACTIVE_RULES"; then
        log "WARN 自动选核：固定规则文件不可用，仅自动选核: $TH_ACTIVE_RULES"
        TH_RULE_COUNT=0
        TH_PKGS=""
      fi
    else
      TH_RULE_COUNT=0
      TH_PKGS=""
    fi
    if ! thread_auto_prepare_masks; then
      log "WARN 自动线程选核：无法探测大小核"
      return 0
    fi
  fi
  thread_apply_cycle "$_force"
  return 0
}

# 统计规则文件里的有效规则 / 包数量（不依赖全局规则数组，摘要与展示用）
# 输出: 规则数 包数；first_pkg 不返回，只计数
thread_count_rules_file() {
  local _file=$1 _line _lhs _pkg _cr _rules=0 _pkgs="" _npkg=0
  [ -r "$_file" ] || { printf '0 0'; return 0; }
  _cr=$(printf '\r')
  while IFS= read -r _line || [ -n "$_line" ]; do
    _line=${_line%"$_cr"}
    _thread_trim_set "$_line"; _line=$_TH_T
    case "$_line" in ''|\#*) continue ;; esac
    case "$_line" in *=*) ;; *) continue ;; esac
    _lhs=${_line%%=*}
    _lhs=${_lhs%%\{*}
    _thread_trim_set "$_lhs"; _pkg=$_TH_T
    case "$_pkg" in ''|*[!A-Za-z0-9_.]*) continue ;; esac
    _rules=$((_rules + 1))
    case " $_pkgs " in
      *" $_pkg "*) ;;
      *) _pkgs="${_pkgs}${_pkgs:+ }$_pkg"; _npkg=$((_npkg + 1)) ;;
    esac
  done < "$_file"
  printf '%s %s' "$_rules" "$_npkg"
}

# 摘要文本（write_summary 用）；未启用返回 1
thread_summary_text() {
  local _res _rules=0 _npkg=0 _target="" _ticks=0 _applied=0 _file _v
  [ -f "$STATE_THREAD_ACTIVE" ] || return 1
  thread_active_parse || return 1
  _file=$TH_ACTIVE_RULES
  if [ -n "$_file" ] && [ -r "$_file" ]; then
    _res=$(thread_count_rules_file "$_file")
    _rules=${_res%% *}
    _npkg=${_res#* }
  fi
  [ -s "$STATE_THREAD_APPLIED" ] && _applied=$(thread_applied_count)

  if [ "$TH_ACTIVE_MODE" = "auto" ]; then
    if [ -s "$STATE_THREAD_SAMPLE" ]; then
      IFS='|' read -r _ticks _target _v < "$STATE_THREAD_SAMPLE"
    fi
    case "$_target" in ''|*[!A-Za-z0-9_.]*) _target="未识别" ;; esac
    if [ "$_rules" -gt 0 ]; then
      printf '已启用（自动选核 / %d 条固定规则 · 前台 %s，当前绑定 %d 个线程）' "$_rules" "$_target" "$_applied"
    else
      printf '已启用（自动选核 · 前台 %s，当前绑定 %d 个线程）' "$_target" "$_applied"
    fi
    return 0
  fi
  printf '已启用（%d 条规则 / %d 个应用，当前绑定 %d 个线程）' "$_rules" "$_npkg" "$_applied"
  return 0
}

# CLI: sched thread [status|apply]
cmd_thread() {
  local _sub=${1:-status} _file _active=0 _i _pkg _thr _spec _mask _tid _name _amask _n=0 _mode
  local _mactive="" _target="" _ticks=0 _rloaded=0 _tcount _applied_show=0
  ensure_dirs || return 1
  case "$_sub" in
    status|'') ;;
    apply)
      if ! thread_engine_enabled; then
        err "内置线程调度已关闭（可用 sched thread on 重新开启）"
        return 1
      fi
      if [ ! -f "$STATE_THREAD_ACTIVE" ]; then
        err "线程功能未启用（请先切到 gaming 等启用线程调节的模式）"
        return 1
      fi
      thread_runtime_poll 1
      say "已重新应用线程调度"
      _sub=status
      ;;
    on|off)
      if [ "$_sub" = "on" ]; then
        printf '%s' 1 > "$STATE_THREAD_ENGINE"
        if reapply_current; then
          say "内置线程调度: 已开启"
          grep '^线程' "$STATE_SUMMARY" 2>/dev/null
        else
          say "内置线程调度: 已开启（还没有激活任何模式，切一次模式后生效）"
        fi
      else
        printf '%s' 0 > "$STATE_THREAD_ENGINE"
        # 立即解除已绑定线程并恢复 cpuset 基线，不等下一次切模式
        thread_disable
        cpuset_restore
        if reapply_current; then
          say "内置线程调度: 已关闭（使用外部线程模块；cpuset 与线程绑定已恢复）"
          grep '^线程' "$STATE_SUMMARY" 2>/dev/null
        else
          say "内置线程调度: 已关闭（使用外部线程模块；cpuset 与线程绑定已恢复，切模式后也不会再写入）"
        fi
      fi
      return 0 ;;
    *) err "用法: sched thread [status|apply|on|off]"; return 2 ;;
  esac

  _mode=$(read_val "$STATE_MODE_APPLIED")
  if [ -f "$STATE_THREAD_ACTIVE" ] && thread_active_parse; then
    _active=1
    _mactive=$TH_ACTIVE_MODE
    _file=$TH_ACTIVE_RULES
  else
    _mactive=""
    # 未启用时展示默认规则文件（如存在）
    THREAD_RULES_FILE=${THREAD_RULES_FILE:-threads.conf}
    _file=$(thread_rules_path 2>/dev/null) || _file=""
  fi

  say "== Fnn 线程调度 =="
  if thread_engine_enabled; then
    say "线程调度引擎: 内置（开）"
  else
    say "线程调度引擎: 已关闭（使用外部线程模块；不写 cpuset、不绑定线程）"
  fi
  if [ "$_active" = "1" ]; then
    say "状态: 已启用（当前模式 ${_mode:-?}）"
  else
    say "状态: 未启用（当前模式 ${_mode:-?}）"
  fi
  if [ "$_mactive" = "auto" ]; then
    say "模式: 自动选核"
    if [ "$_active" = "1" ]; then
      say "自动参数: 采样 1s · 角色规则 开 · 动态 ${TH_ACTIVE_DYN_WIN}窗/单窗≥${TH_ACTIVE_DYN_WIN_PCT}%/均值≥${TH_ACTIVE_DYN_AVG_PCT}% · 尖峰≥${TH_ACTIVE_SPIKE_PCT:-60}%×${TH_ACTIVE_SPIKE_WINDOWS:-2}窗 → 共享大核 c3 · 降级 ${TH_ACTIVE_DYN_DOWN_WIN}窗 · 迁移冷却 ${TH_ACTIVE_MIGRATE}s · 动态上限 ${TH_ACTIVE_DYN_MAX}（Unity 2） · 渲染保护 $([ "$TH_ACTIVE_GUARD" = "1" ] && printf '开' || printf '关')"
      if thread_auto_prepare_masks 2>/dev/null; then
        say "大核共享池: CPU $(printf '%s' "$CPUSET_BIG" | awk '{for(i=NF;i>=1;i--) printf "%s%s", (i<NF?" ":""), $i}') (mask $THREAD_MASK_BIG)（MAIN/RENDER 共享，不再独占 6/7）"
      fi
      if [ -s "$STATE_THREAD_SAMPLE" ]; then
        IFS='|' read -r _ticks _target _i < "$STATE_THREAD_SAMPLE"
        case "$_target" in ''|*[!A-Za-z0-9_.]*) _target="" ;; esac
      fi
      say "前台: ${_target:-未识别}"
    fi
  elif [ "$_mactive" = "rules" ]; then
    say "模式: 固定规则（按线程名）"
  fi
  if [ -n "$_file" ]; then
    say "规则文件: $_file"
  elif [ "$_mactive" = "auto" ]; then
    say "规则文件: 未使用（纯自动选核）"
  else
    say "规则文件: 未找到"
  fi
  say "taskset: $(command -v taskset 2>/dev/null || printf '未找到')"

  if [ -n "$_file" ] && [ -r "$_file" ] && thread_load_rules "$_file"; then
    _rloaded=1
    say "规则 ($TH_RULE_COUNT):"
    _i=1
    while [ "$_i" -le "$TH_RULE_COUNT" ]; do
      eval "_pkg=\$TH_R${_i}_PKG; _thr=\$TH_R${_i}_THR; _spec=\$TH_R${_i}_SPEC; _mask=\$TH_R${_i}_MASK"
      if [ -n "$_thr" ]; then
        say "    ${_pkg}{${_thr}} = ${_spec} (mask ${_mask})"
      else
        say "    ${_pkg} = ${_spec} (mask ${_mask})"
      fi
      _i=$((_i + 1))
    done
  elif [ "$_mactive" = "auto" ]; then
    say "规则: 无（纯自动选核）"
  else
    say "规则: 无法读取或没有有效规则"
  fi

  if [ "$_active" = "1" ] && [ "$_mactive" = "auto" ]; then
    thread_collect_auto_pids
    if [ -n "$TH_PIDS" ]; then
      say "目标进程: $TH_PIDS"
      if thread_detect_unity_pids; then
        say "引擎特征: Unity（游戏共享池 c3，动态上限 2）"
      fi
    else
      say "目标进程: 未检测到"
    fi
  elif [ "$_rloaded" = "1" ]; then
    thread_collect_pids
    say "目标进程: ${TH_PIDS:-未检测到}"
  fi

  if [ -s "$STATE_THREAD_APPLIED" ]; then
    while IFS='|' read -r _tid _amask _name || [ -n "$_tid" ]; do
      [ -n "$_tid" ] && _n=$((_n + 1))
    done < "$STATE_THREAD_APPLIED"
    say "已绑定线程 ($_n):"
    while IFS='|' read -r _tid _amask _name || [ -n "$_tid" ]; do
      [ -n "$_tid" ] || continue
      say "    tid=${_tid}  mask=${_amask}  ${_name}"
    done < "$STATE_THREAD_APPLIED"
  else
    say "已绑定线程: 0"
  fi

  # 自动选核：展示平滑占用前 5（线程名 / 平滑占用 / 当前掩码）
  if [ "$_active" = "1" ] && [ "$_mactive" = "auto" ] && [ -s "$STATE_THREAD_SAMPLE" ]; then
    _n=$(wc -l < "$STATE_THREAD_SAMPLE" 2>/dev/null | tr -d ' ')
    if [ "${_n:-0}" -gt 1 ]; then
      say "占用（平滑，前 5）:"
      tail -n +2 "$STATE_THREAD_SAMPLE" 2>/dev/null | sort -t'|' -k3,3nr | head -n 5 | while IFS='|' read -r _tid _ticks _amask _name _rest; do
        [ -n "$_tid" ] || continue
        say "    tid=${_tid}  平滑=${_amask}%  ${_name}"
      done
    fi
  fi
  return 0
}
