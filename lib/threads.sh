#!/system/bin/sh
# 线程级亲和性规则（按线程名绑核）
#
# 仅在 profile 设置 THREAD_ENABLED=1（当前为 gaming）时生效：
#   找到规则里的游戏进程 → 读 /proc/<pid>/task/*/comm → 按线程名用 taskset -p 设置亲和性。
#
# 规则文件（默认 profiles/threads.conf；用户可在 conf/threads.conf 覆盖）每行一条：
#   包名{线程名}=核心表达式      线程级规则（线程名支持 * ? 通配符，如 Unity*）
#   包名=核心表达式              该包其它线程的默认规则
# 核心表达式与 cpuset 相同：big / little / little:0-3 / all / 0-3,6-7 / 逗号组合
# 线程级规则优先于包默认规则；没有规则命中的线程保持原样。
#
# 启用线程规则时，apply_mode 会把 top-app 的 cpuset 临时放开为 all，
# 否则 taskset 绑到小核的生效掩码会被 top-app cpuset 求交集挡掉。
# 切离模式 / 关闭开关 / restore 时，恢复记录过的线程到全部 CPU 并清理状态。

# 把 CPU 编号列表（空格分隔）转成 taskset 需要的十六进制掩码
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
  while [ "$_i" -le "$TH_RULE_COUNT" ]; do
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

# 找规则里包名对应的运行中进程 → TH_PIDS（空格分隔）；TH_PID_PKG_<pid> 记录所属包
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

# 一轮应用：扫描游戏进程的所有线程，按规则 taskset（只对新增/变化的线程调用）
# force=1 时无视缓存重写一遍（守护进程每若干轮强制校正一次）
thread_apply_cycle() {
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

# 进入/保持启用：记录规则文件路径并立即跑一轮（force）
thread_activate() {
  [ -n "${THREAD_ACTIVE_RULES:-}" ] || return 1
  ensure_dirs || return 1
  printf '%s' "$THREAD_ACTIVE_RULES" > "$STATE_THREAD_ACTIVE"
  thread_apply_cycle 1
  return 0
}

# 关闭/降级：把所有记录过的线程恢复到全部 CPU，删除状态文件与标记
thread_disable() {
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
  rm -f "$STATE_THREAD_APPLIED" "$STATE_THREAD_APPLIED.tmp" "$STATE_THREAD_ACTIVE"
  THREAD_APPLIED_COUNT=0
  return 0
}

# apply_mode 调用：准备线程规则。成功时设置 THREAD_ACTIVE=1 / THREAD_ACTIVE_RULES
# 返回 0 表示可用；返回 1 表示未启用或不可用（调用方走原有 cpuset 行为）
thread_prepare() {
  local _file
  THREAD_ACTIVE=0
  THREAD_ACTIVE_RULES=""
  [ "${THREAD_ENABLED:-0}" = "1" ] || return 1
  if ! command -v taskset >/dev/null 2>&1; then
    log "WARN 未找到 taskset，线程规则不启用（退回 cpuset 分组）"
    return 1
  fi
  _file=$(thread_rules_path 2>/dev/null) || {
    log "WARN 线程规则文件不存在: ${THREAD_RULES_FILE:-threads.conf}"
    return 1
  }
  if ! thread_load_rules "$_file"; then
    log "WARN 线程规则为空或无法解析: $_file"
    return 1
  fi
  THREAD_ACTIVE=1
  THREAD_ACTIVE_RULES=$_file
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

# 守护进程轮询入口：以 state/thread_active 里记录的规则文件为准
thread_runtime_poll() {
  local _force=${1:-0} _file
  [ -f "$STATE_THREAD_ACTIVE" ] || return 0
  _file=$(read_val "$STATE_THREAD_ACTIVE")
  if [ -z "$_file" ]; then
    thread_disable
    return 0
  fi
  if ! command -v taskset >/dev/null 2>&1; then
    return 0
  fi
  if ! thread_load_rules "$_file"; then
    log "WARN 线程规则文件不可用，解除线程绑定: $_file"
    thread_disable
    return 0
  fi
  thread_apply_cycle "$_force"
  return 0
}

# 摘要文本（write_summary 用）；未启用返回 1
thread_summary_text() {
  local _line _file _rules=0 _pkgs="" _npkg=0 _applied=0 _pkg _lhs _cr
  [ -f "$STATE_THREAD_ACTIVE" ] || return 1
  _file=$(read_val "$STATE_THREAD_ACTIVE")
  [ -r "$_file" ] || return 1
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
  [ -s "$STATE_THREAD_APPLIED" ] && _applied=$(thread_applied_count)
  printf '已启用（%d 条规则 / %d 个应用，当前绑定 %d 个线程）' "$_rules" "$_npkg" "$_applied"
  return 0
}

# CLI: sched thread [status|apply]
cmd_thread() {
  local _sub=${1:-status} _file _active=0 _i _pkg _thr _spec _mask _tid _name _amask _n=0 _mode
  ensure_dirs || return 1
  case "$_sub" in
    status|'') ;;
    apply)
      if [ ! -f "$STATE_THREAD_ACTIVE" ]; then
        err "线程规则未启用（请先切到 gaming 等启用线程规则的模式）"
        return 1
      fi
      thread_runtime_poll 1
      say "已重新应用线程规则"
      _sub=status
      ;;
    *) err "用法: sched thread [status|apply]"; return 2 ;;
  esac

  _mode=$(read_val "$STATE_MODE_APPLIED")
  if [ -f "$STATE_THREAD_ACTIVE" ]; then
    _active=1
    _file=$(read_val "$STATE_THREAD_ACTIVE")
  else
    # 未启用时展示默认规则文件（如存在）
    THREAD_RULES_FILE=${THREAD_RULES_FILE:-threads.conf}
    _file=$(thread_rules_path 2>/dev/null) || _file=""
  fi

  say "== Fnn 线程规则 =="
  if [ "$_active" = "1" ]; then
    say "状态: 已启用（当前模式 ${_mode:-?}）"
  else
    say "状态: 未启用（当前模式 ${_mode:-?}）"
  fi
  say "规则文件: ${_file:-未找到}"
  say "taskset: $(command -v taskset 2>/dev/null || printf '未找到')"

  if [ -n "$_file" ] && [ -r "$_file" ] && thread_load_rules "$_file"; then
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
    thread_collect_pids
    say "目标进程: ${TH_PIDS:-未检测到}"
  else
    say "规则: 无法读取或没有有效规则"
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
  return 0
}
