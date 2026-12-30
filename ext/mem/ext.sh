#!/system/bin/sh
# Fnn 内存优化模块 1.0（mem 扩展）
#
# 接口（EXT_API=1）：ext_apply / ext_poll / ext_status / ext_json / ext_cmd / ext_restore / ext_on_app_change
# 可选：ext_interval / ext_detect
# 状态目录：$EXT_STATE_ROOT/mem/（state/ext/mem；vm_baseline 保存系统默认值，applied 保存当前生效结果）
# 用户配置：$EXT_CONF_ROOT/mem/（conf/ext/mem，覆盖扩展内 profiles/<mode>.conf）
#
# 策略与 v1.2.2 内置实现一致（针对 8GB 内存，改动幅度刻意保守）：
#   - 只调少量 /proc/sys/vm 参数，normal / powersave 保持系统默认
#   - 不改 zram 容量 / 不重置 swap / 不 drop_caches / 不杀后台进程
#   - 所有写入失败（节点不存在/只读）都跳过并记日志，不中断流程

[ -n "${EXT_DIR:-}" ] || EXT_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
EXT_STATE_DIR="$EXT_STATE_ROOT/${EXT_ID:-mem}"
EXT_CONF_DIR="$EXT_CONF_ROOT/${EXT_ID:-mem}"
EXT_PROFILE_DIR="$EXT_DIR/profiles"

VM_KNOBS="swappiness dirty_ratio dirty_background_ratio dirty_writeback_centisecs dirty_expire_centisecs vfs_cache_pressure"
VM_BASELINE="$EXT_STATE_DIR/vm_baseline"
VM_APPLIED_FILE="$EXT_STATE_DIR/applied"

mem_ext_dirs() {
  mkdir -p "$EXT_STATE_DIR" "$EXT_CONF_DIR" 2>/dev/null
}

# 首次启用时建立 / 读取系统默认值基线：
#   - 已存在 state/ext/mem/vm_baseline 直接沿用
#   - 从 v1.2.2 升级：核心基线文件里可能还有 vm|path|value 行，迁移进来
#   - 全新安装：直接抓当前 /proc/sys/vm 值
mem_baseline_init() {
  local _k _f _v _tmp
  [ -s "$VM_BASELINE" ] && return 0
  mem_ext_dirs
  _tmp="$VM_BASELINE.tmp"
  : > "$_tmp" 2>/dev/null || return 0
  if [ -f "$BASELINE_FILE" ] && grep -q '^vm|' "$BASELINE_FILE" 2>/dev/null; then
    awk -F'|' '$1 == "vm" { print $2 "|" $3 }' "$BASELINE_FILE" > "$_tmp" 2>/dev/null
  fi
  if [ ! -s "$_tmp" ]; then
    for _k in $VM_KNOBS; do
      _f="$SCHED_PROC/sys/vm/$_k"
      [ -e "$_f" ] || continue
      _v=$(read_val "$_f")
      [ -n "$_v" ] && printf '%s|%s\n' "$_f" "$_v" >> "$_tmp"
    done
  fi
  mv -f "$_tmp" "$VM_BASELINE" 2>/dev/null
  return 0
}

mem_baseline_get() {
  [ -s "$VM_BASELINE" ] || return 0
  awk -F'|' -v p="$1" '$1 == p { print $2; exit }' "$VM_BASELINE" 2>/dev/null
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

mem_profile_load() {
  local _mode=$1 _pf
  VM_SWAPPINESS=""; VM_DIRTY_RATIO=""; VM_DIRTY_BACKGROUND_RATIO=""
  VM_DIRTY_WRITEBACK_CENTISECS=""; VM_DIRTY_EXPIRE_CENTISECS=""; VM_VFS_CACHE_PRESSURE=""
  for _pf in "$EXT_CONF_DIR/$_mode.conf" "$EXT_PROFILE_DIR/$_mode.conf"; do
    [ -f "$_pf" ] && { . "$_pf"; break; }
  done
  return 0
}

# 把 profile 里非空的 vm 参数写到 /proc/sys/vm；留空的参数恢复基线原值（系统默认）
# 结果放进 MEM_APPLIED（仅在 profile 显式指定并成功写入时记录）
apply_mem() {
  local _k _var _val _f _cur _base _explicit=0 _ok=0 _restored=0 _line=""
  for _k in $VM_KNOBS; do
    _var=$(mem_var_for_knob "$_k")
    _f="$SCHED_PROC/sys/vm/$_k"
    eval "_val=\${$_var:-}"

    # 留空 = 恢复系统默认（基线值）；基线里没有该节点就保持现状
    if [ -z "$_val" ]; then
      _base=$(mem_baseline_get "$_f")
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

# cmd: sched mem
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
  [ -n "$_applied" ] || _applied=$(read_val "$VM_APPLIED_FILE")

  say "== 内存状态（Fnn 内存优化模块 v${EXT_VERSION:-1.0.0}）=="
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

# ---------------- 扩展接口 ----------------
ext_apply() {
  local _mode=${1:-}
  ensure_dirs || return 1
  mem_ext_dirs
  mem_profile_load "$_mode"
  mem_baseline_init
  MEM_APPLIED=""
  apply_mem
  printf '%s' "$MEM_APPLIED" > "$VM_APPLIED_FILE.tmp" 2>/dev/null && mv -f "$VM_APPLIED_FILE.tmp" "$VM_APPLIED_FILE" 2>/dev/null
  return 0
}

ext_poll() {
  return 0
}

ext_interval() {
  printf '2'
}

ext_status() {
  local _v=""
  [ -f "$VM_APPLIED_FILE" ] && _v=$(read_val "$VM_APPLIED_FILE")
  [ -n "$_v" ] && printf '内存调度: %s\n' "$_v"
  return 0
}

ext_detect() {
  local _v=""
  printf '    vm: %s\n' "$(vm_current_line)"
  [ -f "$VM_APPLIED_FILE" ] && _v=$(read_val "$VM_APPLIED_FILE")
  printf '    vm 目标(当前模式): %s\n' "${_v:-未应用}"
  return 0
}

ext_json() {
  local _t _a _gb _v _z _applied _k _val _cur="" _first=1
  _t=$(mem_kb_field MemTotal)
  _a=$(mem_kb_field MemAvailable)
  [ -n "$_a" ] || _a=$(mem_kb_field MemFree)
  is_uint "$_a" || _a=0
  is_uint "$_t" || _t=0
  _gb=$(mem_capacity_gb "$_t")
  _v=$(detect_mem_vendor)
  _z=$(zram_info)
  _applied=$(read_val "$VM_APPLIED_FILE")
  for _k in $VM_KNOBS; do
    _val=$(read_val "$SCHED_PROC/sys/vm/$_k")
    if [ "$_first" = "1" ]; then
      _cur="\"$_k\":\"$(json_escape "$_val")\""
      _first=0
    else
      _cur="${_cur},\"$_k\":\"$(json_escape "$_val")\""
    fi
  done
  printf '{"total_kb":%s,"available_kb":%s,"total_gib":"%s","capacity_gb":%s,"vendor":"%s","zram":"%s","applied":"%s","current":{%s}}' \
    "$_t" "$_a" "$(mem_kb_to_gib "$_t")" "$_gb" \
    "$(json_escape "$_v")" "$(json_escape "$_z")" "$(json_escape "$_applied")" "$_cur"
}

ext_cmd() {
  local _sub=${1:-}
  case "$_sub" in
    mem)
      shift
      mem_ext_dirs
      cmd_mem "$@" ;;
    *)
      err "内存扩展未知子命令: $_sub"
      return 2 ;;
  esac
}

ext_restore() {
  local _path _val
  mem_ext_dirs
  mem_baseline_init
  if [ -s "$VM_BASELINE" ]; then
    while IFS='|' read -r _path _val || [ -n "$_path" ]; do
      [ -n "$_path" ] || continue
      [ -e "$_path" ] && write_val "$_path" "$_val" >/dev/null
    done < "$VM_BASELINE"
  fi
  rm -f "$VM_APPLIED_FILE" "$VM_APPLIED_FILE.tmp" 2>/dev/null
  return 0
}

ext_on_app_change() {
  return 0
}
