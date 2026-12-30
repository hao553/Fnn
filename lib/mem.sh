#!/system/bin/sh
# 内存基础信息（设备信息，属于核心）
#
# v2.0 起内存 vm 参数优化迁出为独立扩展 Fnn 内存优化模块（ext/mem）；
# 核心只保留容量 / 可用 / 颗粒 / zram 的只读展示，供 sched status / detect / mem 与 WebUI 使用。
# 核心不写任何 /proc/sys/vm 节点，vm 写入与基线恢复由内存扩展负责。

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
