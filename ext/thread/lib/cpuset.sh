#!/system/bin/sh
# 线程 / 任务亲和性（cpuset）管理
#
# 只在 profile 里写了 CPUSET_ENABLED=1 的模式（当前是 gaming）启用：
#   把 top-app（游戏主线程、渲染线程等重负载）绑到大核，
#   其余前台进程放到部分小核，后台进程放到剩下的小核。
# 切到其它模式 / 关闭时，把各组恢复到首次启用前记录的基线（state/cpuset_baseline）。
#
# 配置写法（profiles/*.conf，值为 CPU 选择表达式，多组用逗号组合）：
#   big            全部大核              little           全部小核
#   little:0-3     小核里第 0~3 个        big:0            大核里第 0 个
#   all            全部 CPU
#   0-3 / 6-7 / 0-3,6-7                 显式 CPU 编号 / 范围
# 例：CPUSET_TOP_APP="big"  CPUSET_FOREGROUND="little:0-3"  CPUSET_BACKGROUND="little:4-5"

CPUSET_GROUPS="top-app ui foreground background system-background restricted"
# 扩展模式由 ext.sh 预先设为 state/ext/thread/cpuset_baseline；独立 source 时回退核心状态目录
: "${CPUSET_BASELINE:=$STATE_DIR/cpuset_baseline}"

# 找到 cpuset 挂载点（优先 /dev/cpuset，老内核回退 cgroup v1 路径；可用 CPUSET_ROOT 覆盖）
cpuset_root() {
  local _r
  for _r in "${CPUSET_ROOT:-}" "$SCHED_DEV/cpuset" "$SCHED_SYS/fs/cgroup/cpuset"; do
    [ -n "$_r" ] && [ -d "$_r" ] && { printf '%s' "$_r"; return 0; }
  done
  return 1
}

# 把 "0-5" / "0 1 2" / "0,1,2-4" 展开成排序去重后的 CPU 编号列表（空格分隔）
cpuset_expand() {
  local _s _tok _a _b _i _out=""
  _s=$(printf '%s' "${1:-}" | tr ',' ' ')
  for _tok in $_s; do
    case "$_tok" in
      *-*)
        _a=${_tok%%-*}; _b=${_tok#*-}
        is_uint "$_a" && is_uint "$_b" || continue
        [ "$_a" -le "$_b" ] || continue
        _i=$_a
        while [ "$_i" -le "$_b" ]; do
          _out="${_out}${_out:+ }$_i"
          _i=$((_i + 1))
        done ;;
      *)
        is_uint "$_tok" && _out="${_out}${_out:+ }$_tok" ;;
    esac
  done
  [ -n "$_out" ] || return 0
  printf '%s\n' $_out | sort -n -u | tr '\n' ' '
}

# 探测大小核各自的 CPU 编号 → CPUSET_LITTLE / CPUSET_BIG（空格分隔，升序）
cpuset_clusters() {
  local _d _b
  detect_cpu_clusters || return 1
  CPUSET_LITTLE=$(cpuset_expand "$(read_list "$POLICY_LITTLE/related_cpus")")
  [ -n "$CPUSET_LITTLE" ] || CPUSET_LITTLE=$(cpuset_expand "$(read_list "$POLICY_LITTLE/affected_cpus")")
  CPUSET_BIG=$(cpuset_expand "$(read_list "$POLICY_BIG/related_cpus")")
  [ -n "$CPUSET_BIG" ] || CPUSET_BIG=$(cpuset_expand "$(read_list "$POLICY_BIG/affected_cpus")")
  # 多于两个集群时（如 6 Gen 4 的 1+3+4），中间集群也并入大核列表
  _b="$CPUSET_BIG"
  for _d in "$SCHED_SYS"/devices/system/cpu/cpufreq/policy*; do
    [ -d "$_d" ] || continue
    [ "$_d" = "$POLICY_LITTLE" ] && continue
    [ "$_d" = "$POLICY_BIG" ] && continue
    _b="${_b} $(cpuset_expand "$(read_list "$_d/related_cpus")")"
    _b="${_b} $(cpuset_expand "$(read_list "$_d/affected_cpus")")"
  done
  if [ -n "$CPUSET_LITTLE" ] && [ -n "$CPUSET_BIG" ]; then
    CPUSET_BIG=$(printf '%s\n' $_b | sort -n -u | tr '\n' ' ')
  fi
  [ -n "$CPUSET_LITTLE" ] && [ -n "$CPUSET_BIG" ]
}

# 从集群 CPU 列表里按 0 基下标切一段（a..b，含端点）
cpuset_slice() {
  local _list=$1 _a=$2 _b=$3 _i=0 _c _out=""
  [ "$_a" -le "$_b" ] || return 0
  for _c in $_list; do
    if [ "$_i" -ge "$_a" ] && [ "$_i" -le "$_b" ]; then
      _out="${_out}${_out:+ }$_c"
    fi
    _i=$((_i + 1))
  done
  printf '%s' "$_out"
}

# CPU 编号列表（已排序去重）→ cpus 文件格式，如 "0-3,6-7"
cpuset_compress() {
  local _out="" _start="" _prev="" _c
  for _c in "$@"; do
    if [ -z "$_start" ]; then
      _start=$_c; _prev=$_c
    elif [ "$_c" -eq $((_prev + 1)) ]; then
      _prev=$_c
    else
      if [ "$_start" = "$_prev" ]; then _out="${_out}${_out:+,}$_start"
      else _out="${_out}${_out:+,}$_start-$_prev"; fi
      _start=$_c; _prev=$_c
    fi
  done
  if [ -n "$_start" ]; then
    if [ "$_start" = "$_prev" ]; then _out="${_out}${_out:+,}$_start"
    else _out="${_out}${_out:+,}$_start-$_prev"; fi
  fi
  printf '%s' "$_out"
}

# 配置表达式 → cpus 文件格式（如 "6-7"），解析失败返回非 0
cpuset_resolve() {
  local _spec _tok _base _rng _a _b _cpus _all=""
  _spec=$(printf '%s' "${1:-}" | tr -d ' \t')
  [ -n "$_spec" ] || return 1
  while IFS= read -r _tok; do
    [ -n "$_tok" ] || continue
    _cpus=""
    case "$_tok" in
      all) _cpus="$CPUSET_LITTLE $CPUSET_BIG" ;;
      big) _cpus="$CPUSET_BIG" ;;
      little) _cpus="$CPUSET_LITTLE" ;;
      big:*|little:*)
        _base=${_tok%%:*}; _rng=${_tok#*:}
        case "$_rng" in
          *-*) _a=${_rng%%-*}; _b=${_rng#*-} ;;
          *)   _a=$_rng; _b=$_rng ;;
        esac
        if is_uint "$_a" && is_uint "$_b"; then
          if [ "$_base" = "big" ]; then
            _cpus=$(cpuset_slice "$CPUSET_BIG" "$_a" "$_b")
          else
            _cpus=$(cpuset_slice "$CPUSET_LITTLE" "$_a" "$_b")
          fi
        fi ;;
      *) _cpus=$(cpuset_expand "$_tok") ;;
    esac
    _all="${_all}${_all:+ }$_cpus"
  done <<EOF
$(printf '%s' "$_spec" | tr ',' '\n')
EOF
  [ -n "$_all" ] || return 1
  _all=$(printf '%s\n' $_all | sort -n -u | tr '\n' ' ')
  # shellcheck disable=SC2086
  cpuset_compress $_all
}

# 取某个 cgroup 对应的 profile 配置值（空 = 不改该组）
cpuset_group_spec() {
  case "$1" in
    top-app)           printf '%s' "${CPUSET_TOP_APP:-}" ;;
    ui)                printf '%s' "${CPUSET_UI:-}" ;;
    foreground)        printf '%s' "${CPUSET_FOREGROUND:-}" ;;
    background)        printf '%s' "${CPUSET_BACKGROUND:-}" ;;
    system-background) printf '%s' "${CPUSET_SYSTEM_BACKGROUND:-}" ;;
    restricted)        printf '%s' "${CPUSET_RESTRICTED:-}" ;;
    *)                 printf '' ;;
  esac
}

# 首次启用前把各组 cpus 的原始值记到 state/cpuset_baseline（只记一次）
cpuset_baseline_save() {
  local _root=$1 _g _p _v _tmp="$CPUSET_BASELINE.tmp"
  [ -s "$CPUSET_BASELINE" ] && return 0
  : > "$_tmp" 2>/dev/null || return 0
  for _g in $CPUSET_GROUPS; do
    _p="$_root/$_g/cpus"
    [ -e "$_p" ] || continue
    _v=$(read_val "$_p")
    [ -n "$_v" ] && printf '%s|%s\n' "$_g" "$_v" >> "$_tmp"
  done
  mv "$_tmp" "$CPUSET_BASELINE" 2>/dev/null
  log "CPUSET 已记录基线: $CPUSET_BASELINE"
  return 0
}

# 恢复单个 cgroup 到基线
cpuset_restore_group() {
  local _g=$1 _root=$2 _base="" _path _cur _n _v
  [ -s "$CPUSET_BASELINE" ] || return 0
  while IFS='|' read -r _n _v; do
    if [ "$_n" = "$_g" ]; then _base=$_v; break; fi
  done < "$CPUSET_BASELINE"
  [ -n "$_base" ] || return 0
  _path="$_root/$_g/cpus"
  [ -e "$_path" ] || return 0
  _cur=$(read_val "$_path")
  [ "$_cur" = "$_base" ] && return 0
  if write_val "$_path" "$_base"; then
    log "CPUSET $_g 恢复基线 = $_base"
  fi
  return 0
}

# 全部恢复到基线（非 cpuset 模式 / 关闭时调用）
cpuset_restore() {
  local _root _g
  [ -s "$CPUSET_BASELINE" ] || return 0
  _root=$(cpuset_root) || return 0
  for _g in $CPUSET_GROUPS; do
    cpuset_restore_group "$_g" "$_root"
  done
  return 0
}

# 按当前 profile 写入 cpuset，并把节点登记进守护规格（guard_record）
cpuset_apply() {
  local _root _g _spec _path _cpus _cur
  _root=$(cpuset_root) || { log "WARN 未找到 cpuset 目录，跳过线程亲和性调整"; return 1; }
  cpuset_clusters || { log "WARN 未探测到大小核 CPU 列表，跳过线程亲和性调整"; return 1; }
  if [ "$CPUSET_LITTLE" = "$CPUSET_BIG" ]; then
    log "WARN 单一 CPU 集群（无独立大核），跳过 cpuset 分组"
    return 0
  fi
  cpuset_baseline_save "$_root"

  for _g in $CPUSET_GROUPS; do
    _path="$_root/$_g/cpus"
    [ -e "$_path" ] || continue
    _spec=$(cpuset_group_spec "$_g")
    if [ -z "$_spec" ]; then
      # 该组没配置：回到基线，避免上一份配置残留
      cpuset_restore_group "$_g" "$_root"
      continue
    fi
    _cpus=$(cpuset_resolve "$_spec")
    if [ -z "$_cpus" ]; then
      log "WARN CPUSET $_g 配置无法解析: $_spec"
      continue
    fi
    _cur=$(read_val "$_path")
    if [ "$_cur" = "$_cpus" ]; then
      guard_record "$_path" "$_cpus"
    elif write_val "$_path" "$_cpus"; then
      guard_record "$_path" "$_cpus"
      log "CPUSET $_g = $_cpus"
    else
      log "WARN CPUSET $_g 写入失败: $_path"
    fi
  done
  return 0
}

# apply_mode 统一入口：配置启用就写 cpuset，否则恢复基线
cpuset_sync() {
  if [ "${CPUSET_ENABLED:-0}" = "1" ]; then
    cpuset_apply
  else
    cpuset_restore
  fi
  return 0
}

# 当前各组 cpus 值（一行，用于摘要 / 探测展示）
cpuset_current_line() {
  local _root _g _p _cur="" _v
  _root=$(cpuset_root) || return 1
  for _g in $CPUSET_GROUPS; do
    _p="$_root/$_g/cpus"
    [ -e "$_p" ] || continue
    _v=$(read_val "$_p")
    _cur="${_cur}${_cur:+  }$_g=$_v"
  done
  [ -n "$_cur" ] || return 1
  printf '%s' "$_cur"
}
