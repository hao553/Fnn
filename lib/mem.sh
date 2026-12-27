#!/system/bin/sh
# 内存调度（轻量保守）
#
# 设计原则（针对 8GB 内存测试机，SK Hynix 颗粒）：
#   - 只调少量 /proc/sys/vm 参数，且只做小幅改动，normal 模式保持系统默认
#   - 不改 zram 容量 / 不重置 swap / 不 drop_caches / 不杀后台进程（这些要么卡顿，要么丢缓存）
#   - 内存品牌（海力士/三星/美光）不影响调参，只做展示；参数按容量档位与场景取值
#   - CPU/GPU 全部由本模块内置调度直接写入（不检测、不委托 fas-rs / Uperf / Scene 等外部管理器），内存微调独立生效
#   - 所有写入失败（节点不存在/只读）都跳过并记日志，不中断流程

# 从 /proc/meminfo 取某个字段（kB）
mem_kb_field() {
  [ -r "$SCHED_PROC/meminfo" ] || return 0
  awk -v k="$1:" '$1 == k { printf "%s", $2; exit }' "$SCHED_PROC/meminfo" 2>/dev/null
}

# kB → "7.5" 这种一位小数的 GiB 文本
mem_kb_to_gib() {
  local _kb=${1:-0}
  is_uint "$_kb" || _kb=0
  printf '%s.%s' "$((_kb / 1048576))" "$(((_kb % 1048576) * 10 / 1048576))"
}

# 容量归到常见的 GB 档位（8GB 机器 MemTotal 通常 7.3~7.8 GiB）
mem_capacity_gb() {
  local _kb=${1:-0}
  is_uint "$_kb" || { printf '0'; return 0; }
  printf '%s' "$(((_kb + 524288) / 1048576))"
}

# 去首尾空白（空格 / Tab），纯 shell
trim_ws() {
  local _s=${1:-}
  while :; do
    case "$_s" in
      ' '*|'	'*) _s=${_s#?} ;;
      *) break ;;
    esac
  done
  while :; do
    case "$_s" in
      *' '|*'	') _s=${_s%?} ;;
      *) break ;;
    esac
  done
  printf '%s' "$_s"
}

# 把厂商文本归一成中文标签；未识别返回 1
mem_vendor_label() {
  local _l
  _l=$(printf '%s' "${1:-}" | tr 'A-Z' 'a-z' 2>/dev/null)
  case "$_l" in
    *hynix*|*海力士*) printf 'SK Hynix（海力士）' ;;
    *samsung*|*三星*) printf 'Samsung（三星）' ;;
    *micron*|*美光*)  printf 'Micron（美光）' ;;
    *kioxia*|*toshiba*|*铠侠*|*东芝*) printf 'Kioxia（铠侠）' ;;
    *sandisk*|*闪迪*) printf 'SanDisk（闪迪）' ;;
    *ymtc*|*长江存储*) printf 'YMTC（长江存储）' ;;
    *western*|*wdc*|*西数*) printf 'Western Digital（西数）' ;;
    *) return 1 ;;
  esac
}

# 内存颗粒厂商：
#   1) 用户覆盖 MEM_VENDOR（conf/platform.local.sh）
#   2) /sys/block/sda/device/model 与 /sys/block/sda/device/vendor（真机实测可用）
#   3) 回退常见 boot 属性 ro.boot.ddr_*；都识别不到就留空
detect_mem_vendor() {
  local _b="" _m="" _raw="" _v="" _k _out
  if [ -n "${MEM_VENDOR:-}" ]; then
    printf '%s' "$MEM_VENDOR"
    return 0
  fi
  [ -r "$SCHED_SYS/block/sda/device/vendor" ] && IFS= read -r _b < "$SCHED_SYS/block/sda/device/vendor" 2>/dev/null || :
  [ -r "$SCHED_SYS/block/sda/device/model" ] && IFS= read -r _m < "$SCHED_SYS/block/sda/device/model" 2>/dev/null || :
  _b=$(trim_ws "$_b")
  _m=$(trim_ws "$_m")
  if [ -n "$_b" ] || [ -n "$_m" ]; then
    _raw="$_b"
    [ -n "$_m" ] && _raw="${_raw:+$_raw }$_m"
    if _out=$(mem_vendor_label "$_raw"); then
      printf '%s' "$_out"
      return 0
    fi
  fi
  if command -v getprop >/dev/null 2>&1; then
    for _k in ro.boot.ddr_manufacturer ro.boot.ddr_vendor ro.boot.mem_vendor ro.boot.dram_vendor; do
      _v=$(getprop "$_k" 2>/dev/null)
      _v=$(trim_ws "$_v")
      [ -n "$_v" ] && break
    done
  fi
  if [ -n "$_v" ]; then
    if _out=$(mem_vendor_label "$_v"); then
      printf '%s' "$_out"
    else
      printf '%s' "$_v"
    fi
    return 0
  fi
  [ -n "$_raw" ] && printf '%s' "$_raw"
}

# zram 设备与容量，如 "zram0:3072MB"（多个用空格分隔）
zram_info() {
  local _d _ds _mb _out=""
  for _d in "$SCHED_SYS"/block/zram[0-9]*; do
    [ -d "$_d" ] || continue
    _ds=$(read_val "$_d/disksize")
    is_uint "$_ds" || _ds=0
    _mb=$((_ds / 1024 / 1024))
    [ "$_mb" -gt 0 ] || continue
    _out="${_out}${_out:+ }$(basename "$_d"):${_mb}MB"
  done
  printf '%s' "$_out"
}

# 所有 vm 节点的当前值，单行 "k=v k=v ..."
vm_current_line() {
  local _k _v _out=""
  for _k in $VM_KNOBS; do
    _v=$(read_val "$SCHED_PROC/sys/vm/$_k")
    _out="${_out}${_out:+ }$_k=${_v:--}"
  done
  printf '%s' "$_out"
}

# 内存概况一句话（用于摘要 / detect）
mem_summary_text() {
  local _t _a _gb _v _z _out
  _t=$(mem_kb_field MemTotal)
  [ -n "$_t" ] || { printf '未读到 /proc/meminfo'; return 0; }
  _a=$(mem_kb_field MemAvailable)
  [ -n "$_a" ] || _a=$(mem_kb_field MemFree)
  _gb=$(mem_capacity_gb "$_t")
  _v=$(detect_mem_vendor)
  _z=$(zram_info)
  _out="$(mem_kb_to_gib "$_t") GiB（${_gb}GB 档） 可用 $(mem_kb_to_gib "${_a:-0}") GiB"
  [ -n "$_v" ] && _out="${_out} 颗粒=${_v}"
  [ -n "$_z" ] && _out="${_out} zram=${_z}"
  printf '%s' "$_out"
}

# profile 变量 → 节点名
mem_var_for_knob() {
  case "$1" in
    swappiness)               printf 'VM_SWAPPINESS' ;;
    dirty_ratio)              printf 'VM_DIRTY_RATIO' ;;
    dirty_background_ratio)   printf 'VM_DIRTY_BACKGROUND_RATIO' ;;
    dirty_writeback_centisecs) printf 'VM_DIRTY_WRITEBACK_CENTISECS' ;;
    dirty_expire_centisecs)   printf 'VM_DIRTY_EXPIRE_CENTISECS' ;;
    vfs_cache_pressure)       printf 'VM_VFS_CACHE_PRESSURE' ;;
  esac
}

# 把 profile 里非空的 vm 参数写到 /proc/sys/vm；留空的参数恢复基线原值（系统默认）
# 结果放进 MEM_APPLIED（尽在 profile 显式指定并成功写入时记录）
apply_mem() {
  local _k _var _val _f _cur _base _explicit=0 _ok=0 _restored=0 _line=""
  for _k in $VM_KNOBS; do
    _var=$(mem_var_for_knob "$_k")
    _f="$SCHED_PROC/sys/vm/$_k"
    eval "_val=\${$_var:-}"

    # 留空 = 恢复系统默认（基线值）；基线里没有该节点就保持现状
    if [ -z "$_val" ]; then
      _base=$(baseline_get "vm" "$_f")
      [ -n "$_base" ] || continue
      _cur=$(read_val "$_f")
      [ "$_cur" = "$_base" ] && continue
      if write_val "$_f" "$_base" >/dev/null; then
        _restored=$((_restored + 1))
      fi
      continue
    fi

    if ! is_uint "$_val"; then
      log "WARN 内存参数 $_var=$_val 不是非负整数，跳过"
      continue
    fi
    # 范围保护：越界值内核会拒绝，这里先挡掉，避免写入日志刷屏
    case "$_k" in
      swappiness)                [ "$_val" -le 200 ] || { log "WARN $_var=$_val 超出 0~200，跳过"; continue; } ;;
      dirty_ratio|dirty_background_ratio) [ "$_val" -le 100 ] || { log "WARN $_var=$_val 超出 0~100，跳过"; continue; } ;;
      vfs_cache_pressure)        [ "$_val" -le 1000 ] || { log "WARN $_var=$_val 超出 0~1000，跳过"; continue; } ;;
      *)                         [ "$_val" -le 60000 ] || { log "WARN $_var=$_val 超出 0~60000，跳过"; continue; } ;;
    esac
    _explicit=$((_explicit + 1))
    if write_val "$_f" "$_val" >/dev/null; then
      _ok=$((_ok + 1))
      guard_record "$_f" "$_val"
      _line="${_line}${_line:+ }$_var=$_val"
    fi
  done

  if [ "$_explicit" -gt 0 ]; then
    if [ "$_ok" -gt 0 ]; then
      MEM_APPLIED="$_line"
    else
      MEM_APPLIED="未生效（vm 节点不可写）"
    fi
  elif [ "$_restored" -gt 0 ]; then
    MEM_APPLIED="已恢复系统默认"
  else
    MEM_APPLIED="保持系统默认"
  fi
  log "内存: ${MEM_APPLIED}"
  return 0
}
