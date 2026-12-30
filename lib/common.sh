#!/system/bin/sh
# Fnn（前身 perf-sched）—— 公共库：常量、日志、sysfs 读写、平台探测、基线快照
#
# 所有路径都支持通过环境变量重定向，方便在非安卓环境下用模拟 sysfs 做测试：
#   SCHED_HOME          数据目录（默认 /data/adb/perf-sched）
#   SCHED_SYS_ROOT      sysfs 根（默认 /sys）
#   SCHED_PROC_ROOT      proc 根（默认 /proc）
#   SCHED_DEV_ROOT      dev 根（默认 /dev）
#   SCHED_SDCARD        外置存储根（默认 /sdcard）
#   SCHED_MODULES_DIR   Magisk 模块目录（默认 /data/adb/modules）

SCHED_VERSION="1.2.2"

SCHED_HOME="${SCHED_HOME:-/data/adb/perf-sched}"
SCHED_SYS="${SCHED_SYS_ROOT:-/sys}"
SCHED_PROC="${SCHED_PROC_ROOT:-/proc}"
SCHED_DEV="${SCHED_DEV_ROOT:-/dev}"
SCHED_SDCARD="${SCHED_SDCARD:-/sdcard}"
SCHED_MODULES="${SCHED_MODULES_DIR:-/data/adb/modules}"
SCHED_ROOT="${SCHED_ROOT:-$(cd "$(dirname "$0")" 2>/dev/null && pwd)}"
PLAT_DIR="$SCHED_ROOT/platforms"
PROFILE_DIR="${SCHED_PROFILE_DIR:-$SCHED_ROOT/profiles}"

STATE_DIR="$SCHED_HOME/state"
LOG_DIR="$SCHED_HOME/log"
CONF_DIR="$SCHED_HOME/conf"
LOG_FILE="$LOG_DIR/sched.log"
BASELINE_FILE="$STATE_DIR/baseline.txt"

STATE_MODE_TARGET="$STATE_DIR/mode_target"
STATE_MODE_APPLIED="$STATE_DIR/mode_applied"
STATE_REFRESH_OVERRIDE="$STATE_DIR/refresh_override"
STATE_TOUCH_OVERRIDE="$STATE_DIR/touch_override"
STATE_GUARD_SPEC="$STATE_DIR/guard.spec"
STATE_GUARD_TMP="$STATE_DIR/guard.spec.tmp"
STATE_BENCH_DEADLINE="$STATE_DIR/benchmark_deadline"
STATE_SUMMARY="$STATE_DIR/summary.txt"
STATE_DAEMON_PID="$STATE_DIR/daemon.pid"
STATE_THREAD_ACTIVE="$STATE_DIR/thread_active"   # 生效配置：auto|规则|名额|门槛|确认|保护|动态窗口... 或 rules|规则文件
STATE_THREAD_APPLIED="$STATE_DIR/thread_applied" # 每行 tid|mask|comm（已绑定的线程）
STATE_THREAD_SAMPLE="$STATE_DIR/thread_sample"   # 自动选核采样：首行 total|target|ts，随后 tid|ticks|smooth|comm|role|up|usum|dn|lchg|spk
STATE_THREAD_OBS="$STATE_DIR/thread_obs"         # 未知线程观察结果：每行 tid|comm|big/small（已分类不重审）
STATE_THREAD_COMPILE="$STATE_DIR/thread_compile" # 手动编译窗口：目标包|开始时间戳|截止时间戳|连续低载计数
STATE_THREAD_PENDING="$STATE_DIR/thread_pending" # 待确认的大核归属：轮数|tid:mask,...
STATE_THREAD_FG="$STATE_DIR/thread_fg"           # 守护进程复用前台识别：时间戳|包名（- 表示无目标）
STATE_THREAD_ENGINE="$STATE_DIR/thread_engine"   # 内置线程调度总开关：1=内置 0=关闭（交给外部线程模块）
LOCK_DIR="$SCHED_HOME/.lock"

# 应用独立模式管理的状态文件与规则文件
APP_RULES_FILE="$CONF_DIR/apps.conf"
STATE_APP_AUTO="$STATE_DIR/app_auto"
STATE_APP_ACTIVE="$STATE_DIR/app_active"
STATE_APP_RETURN="$STATE_DIR/app_return_mode"
STATE_APP_FG="$STATE_DIR/app_fg"
STATE_APP_SKIP="$STATE_DIR/app_skip"
STATE_APP_INSTALLED="$STATE_DIR/app_installed"       # 扫描到的用户层应用包名（每行一个）
STATE_APP_INSTALLED_TS="$STATE_DIR/app_installed_ts" # 上次扫描时间戳
STATE_APP_LABELS="$STATE_DIR/app_labels"              # 应用名缓存：每行 包名<TAB>应用名
STATE_DISPLAY_MODES="$STATE_DIR/display_modes"   # dumpsys SurfaceFlinger 解析后的显示模式缓存

# 内存调度涉及的 /proc/sys/vm 节点（轻量集合，只读展示 + 可选微调）
VM_KNOBS="swappiness dirty_ratio dirty_background_ratio dirty_writeback_centisecs dirty_expire_centisecs vfs_cache_pressure"

# ---------------- 默认开关（可被 $SCHED_HOME/conf/sched.conf 覆盖） ----------------
# CPU / GPU / 刷新率 / 触控 / 内存全部由本模块自己调度，不检测也不委托外部性能管理器。
: "${GUARD_ENABLED:=1}"      # 守护进程定期重写 governor / schedutil 参数，防止被系统服务改回
: "${GUARD_LOCK_FREQ:=0}"     # 1 = 连 min/max 频率也一起守护（对抗系统限频，有一定过热风险）
: "${BENCHMARK_TIMEOUT:=600}" # 跑分模式自动回退时间（秒），0 = 不回退
: "${REFRESH_ENABLED:=1}"    # 刷新率调整开关（1 开 / 0 关）；关时恢复系统默认并跳过该层
: "${TOUCH_ENABLED:=1}"      # 触控采样率调整开关（1 开 / 0 关）；关时恢复基线并跳过该层
: "${APP_MODE_ENABLED:=1}"   # 应用独立模式管理开关（1 开 / 0 关），也可用 sched app on|off 临时覆盖
: "${APP_SCAN_TTL:=300}"     # 已安装应用列表缓存有效期（秒），过期后页面 / sched app scan 会重新扫描
: "${THREAD_ENGINE_ENABLED:=0}" # 内置线程调度总开关（1 开 / 0 关，默认关：实验性，未适配所有游戏）；关时跳过 cpuset 与线程绑核，可改用外部线程模块

[ -f "$CONF_DIR/sched.conf" ] && . "$CONF_DIR/sched.conf"

# ---------------- 基础工具 ----------------
is_uint() {
  case "${1:-}" in
    ''|*[!0-9]*) return 1 ;;
    *) return 0 ;;
  esac
}

ensure_dirs() {
  mkdir -p "$STATE_DIR" "$LOG_DIR" "$CONF_DIR" 2>/dev/null
  [ -d "$STATE_DIR" ] || { printf '错误: 无法创建目录 %s\n' "$STATE_DIR" >&2; return 1; }
  return 0
}

log() {
  [ -d "$LOG_DIR" ] || mkdir -p "$LOG_DIR" 2>/dev/null
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "$*" >> "$LOG_FILE" 2>/dev/null
  return 0
}

say() {
  printf '%s\n' "$*"
  log "$*"
}

err() {
  printf '错误: %s\n' "$*" >&2
  log "ERROR $*"
}

# 读单值节点：用 shell 内建 read，不 fork tr（守护进程每轮要读几十次）
read_val() {
  local _v=""
  [ -r "$1" ] || return 0
  IFS= read -r _v < "$1" 2>/dev/null || :
  printf '%s' "$_v"
}

# 读多值列表节点（如 scaling_available_frequencies），归一化为单空格分隔；纯 shell 实现
read_list() {
  local _line _x _out=""
  [ -r "$1" ] || return 0
  while IFS= read -r _line || [ -n "$_line" ]; do
    for _x in $_line; do
      _out="${_out}${_out:+ }$_x"
    done
  done < "$1"
  printf '%s' "$_out"
}

# 写 sysfs 节点：节点不存在 / 不可写 / 写入失败都会返回非 0 并记日志，不会中断脚本
write_val() {
  local _f=$1 _v=$2
  if [ ! -e "$_f" ]; then
    log "SKIP 节点不存在: $_f"
    return 2
  fi
  if [ ! -w "$_f" ]; then
    log "WARN 节点不可写: $_f"
    return 1
  fi
  if printf '%s' "$_v" > "$_f" 2>/dev/null; then
    log "SET $_f = $_v"
    return 0
  fi
  log "WARN 写入失败: $_f = $_v"
  return 1
}

first_existing() {
  local _f
  for _f in "$@"; do
    [ -n "$_f" ] && [ -e "$_f" ] && { printf '%s' "$_f"; return 0; }
  done
  return 1
}

# ---------------- 互斥锁（mkdir 原子性） ----------------
acquire_lock() {
  local _i=0
  while ! mkdir "$LOCK_DIR" 2>/dev/null; do
    _i=$((_i + 1))
    if [ "$_i" -ge 60 ]; then
      # 疑似残留锁，清掉重试一次
      rmdir "$LOCK_DIR" 2>/dev/null
      mkdir "$LOCK_DIR" 2>/dev/null && break
      log "WARN 无法获取锁，继续执行"
      break
    fi
    sleep 0.1 2>/dev/null || sleep 1
  done
  return 0
}

release_lock() {
  rmdir "$LOCK_DIR" 2>/dev/null
  return 0
}

# 平台探测结果缓存：key 带版本号，平台文件缺失或版本变化时自动失效
#   SCHED_PLATFORM_NOCACHE=1   完全绕过缓存读写（sched detect 用，保证总是按当前硬件重新探测）
#   SCHED_PLATFORM_READONLY=1  只读缓存、不写（sched json 用，保持只读契约）
_platform_cache_put() { # $1=平台文件名（不含 .sh）
  [ -n "${1:-}" ] || return 0
  [ "${SCHED_PLATFORM_NOCACHE:-0}" = "1" ] && return 0
  [ "${SCHED_PLATFORM_READONLY:-0}" = "1" ] && return 0
  [ -d "$STATE_DIR" ] || return 0
  if printf '%s|%s\n' "$SCHED_VERSION" "$1" > "$STATE_DIR/platform.cache.tmp" 2>/dev/null; then
    mv -f "$STATE_DIR/platform.cache.tmp" "$STATE_DIR/platform.cache" 2>/dev/null
  else
    rm -f "$STATE_DIR/platform.cache.tmp" 2>/dev/null
  fi
  return 0
}

# ---------------- 平台探测 ----------------
# 依次用 ro.soc.model / ro.board.platform / 设备树 model 等去匹配 platforms/*.sh 里的 PLATFORM_MATCH
# 匹配不到则回退到通用平台（generic.sh，按频率自动分大小核，同样可用）
detect_platform() {
  local _hint="" _k _v _f _p _pat _pf _line _cver _cid
  if [ -n "${SCHED_PLATFORM:-}" ] && [ -f "$PLAT_DIR/$SCHED_PLATFORM.sh" ]; then
    . "$PLAT_DIR/$SCHED_PLATFORM.sh"
    return 0
  fi
  if [ "${SCHED_PLATFORM_NOCACHE:-0}" != "1" ] && [ -r "$STATE_DIR/platform.cache" ]; then
    IFS='|' read -r _cver _cid < "$STATE_DIR/platform.cache" 2>/dev/null || :
    if [ "$_cver" = "$SCHED_VERSION" ] && [ -n "${_cid:-}" ] && [ -f "$PLAT_DIR/$_cid.sh" ]; then
      . "$PLAT_DIR/$_cid.sh"
      return 0
    fi
  fi
  for _k in ro.soc.model ro.board.platform ro.product.board ro.hardware ro.boot.hardware; do
    _v=$(getprop "$_k" 2>/dev/null) || _v=""
    _hint="$_hint $_v"
  done
  for _f in "$SCHED_SYS/devices/soc0/machine" "$SCHED_PROC/device-tree/model" "$SCHED_SYS/firmware/devicetree/base/model"; do
    if [ -r "$_f" ]; then
      _hint="$_hint $(tr -d '\0' < "$_f" 2>/dev/null)"
    fi
  done
  _hint=$(printf '%s' "$_hint" | tr 'A-Z' 'a-z')
  for _p in "$PLAT_DIR"/*.sh; do
    [ -f "$_p" ] || continue
    _pf=${_p##*/}; _pf=${_pf%.sh}
    [ "$_pf" = "generic" ] && continue
    _pat=""
    while IFS= read -r _line; do
      case "$_line" in
        PLATFORM_MATCH=*) _pat=${_line#PLATFORM_MATCH=}; break ;;
      esac
    done < "$_p" 2>/dev/null
    case "$_pat" in
      \"*\") _pat=${_pat#\"}; _pat=${_pat%\"} ;;
      \'*\') _pat=${_pat#\'}; _pat=${_pat%\'} ;;
    esac
    [ -n "$_pat" ] || continue
    if printf '%s' "$_hint" | grep -Eq "$_pat" 2>/dev/null; then
      . "$_p"
      _platform_cache_put "$_pf"
      return 0
    fi
  done
  . "$PLAT_DIR/generic.sh"
  _platform_cache_put generic
  return 0
}

# 用户本地覆盖（用于补充机型专属节点、覆盖平台变量）
load_local_conf() {
  [ -f "$CONF_DIR/platform.local.sh" ] && . "$CONF_DIR/platform.local.sh"
  return 0
}

# 加载平台描述 + 用户本地覆盖（各命令统一入口）
load_platform() {
  detect_platform
  load_local_conf
  return 0
}

# ---------------- 守护记录 ----------------
# 把需要被守护的 节点路径|目标值 追加到临时规格，apply_mode 结束时固化为 guard.spec
guard_record() {
  [ "${GUARD_ENABLED:-0}" = "1" ] || return 0
  printf '%s|%s\n' "$1" "$2" >> "$STATE_GUARD_TMP"
  return 0
}

# ---------------- 基线快照 ----------------
baseline_get() {
  [ -f "$BASELINE_FILE" ] || return 0
  awk -F'|' -v t="$1" -v k="$2" '$1 == t && $2 == k { print $3; exit }' "$BASELINE_FILE"
}

# 第一次应用前调用：把 CPU/GPU/刷新率设置/触控节点/内存 vm 的原始值存盘
ensure_baseline() {
  [ -f "$BASELINE_FILE" ] && return 0
  ensure_dirs || return 1
  load_platform
  detect_cpu_clusters >/dev/null 2>&1
  find_gpu >/dev/null 2>&1

  local _tmp="$BASELINE_FILE.tmp" _d _k _v _f _p _path _hot _normal
  : > "$_tmp"

  # CPU：每个 policy 的 governor / min / max
  for _d in "$SCHED_SYS"/devices/system/cpu/cpufreq/policy*; do
    [ -d "$_d" ] || continue
    for _k in scaling_governor scaling_min_freq scaling_max_freq; do
      _v=$(read_val "$_d/$_k")
      [ -n "$_v" ] && printf 'cpu|%s|%s\n' "$_d/$_k" "$_v" >> "$_tmp"
    done
  done

  # GPU
  if [ -n "${GPU_DEVFREQ:-}" ]; then
    for _k in governor min_freq max_freq; do
      _v=$(read_val "$GPU_DEVFREQ/$_k")
      [ -n "$_v" ] && printf 'gpu|%s|%s\n' "$GPU_DEVFREQ/$_k" "$_v" >> "$_tmp"
    done
  fi
  for _f in "${GPU_BASE:-}/adrenoboost" "${GPU_BASE:-}/devfreq/adrenoboost" \
            "${GPU_BASE:-}/force_clk_on" "${GPU_BASE:-}/force_bus_on" \
            "${GPU_BASE:-}/force_rail_on" "${GPU_DEVFREQ:-}/adrenoboost"; do
    [ -n "$_f" ] && [ -e "$_f" ] || continue
    _v=$(read_val "$_f")
    [ -n "$_v" ] && printf 'gpu|%s|%s\n' "$_f" "$_v" >> "$_tmp"
  done

  # 刷新率相关的系统设置（AOSP 原生字段）
  if command -v settings >/dev/null 2>&1; then
    for _k in peak_refresh_rate min_refresh_rate; do
      _v=$(settings get system "$_k" 2>/dev/null | tr -d ' \r\n')
      [ -n "$_v" ] || _v=null
      printf 'setting|%s|%s\n' "$_k" "$_v" >> "$_tmp"
    done
  fi

  # 触控节点原值
  if [ -n "${TOUCH_NODES:-}" ]; then
    while IFS='|' read -r _path _hot _normal; do
      [ -n "$_path" ] || continue
      case "$_path" in \#*) continue ;; esac
      for _p in $_path; do
        [ -e "$_p" ] || continue
        _v=$(read_val "$_p")
        printf 'touch|%s|%s\n' "$_p" "$_v" >> "$_tmp"
      done
    done <<EOF
$TOUCH_NODES
EOF
  fi

  # 内存 vm 参数原值（restore 时还原）
  for _k in $VM_KNOBS; do
    _f="$SCHED_PROC/sys/vm/$_k"
    [ -e "$_f" ] || continue
    _v=$(read_val "$_f")
    [ -n "$_v" ] && printf 'vm|%s|%s\n' "$_f" "$_v" >> "$_tmp"
  done

  mv "$_tmp" "$BASELINE_FILE"
  log "已保存基线快照: $BASELINE_FILE"

  # 显示模式列表缓存（切模式/WebUI 直接读缓存，不再每次 dumpsys SurfaceFlinger）
  command -v refresh_display_modes_cache >/dev/null 2>&1 && refresh_display_modes_cache
  return 0
}
