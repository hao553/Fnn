#!/system/bin/sh
# Fnn 扩展入口（由核心在隔离子进程中 source 后调用；接口版本 EXT_API=1）
#
# 可用核心能力（调用前已加载）：
#   变量：PLATFORM_ID POLICY_LITTLE POLICY_BIG SCHED_HOME SCHED_ROOT STATE_DIR CONF_DIR
#         LOG_FILE SCHED_VERSION EXT_CONF_ROOT EXT_STATE_ROOT EXT_DIR
#   函数：getprop write_val read_val read_list log say err ensure_dirs
#         guard_record baseline_get detect_cpu_clusters find_gpu
# 禁止：fork 常驻进程、写 /data/adb/modules、修改其它扩展/核心状态文件。
# 用户配置：$EXT_CONF_ROOT/<id>/   运行状态：$EXT_STATE_ROOT/<id>/（启动时自行 mkdir -p）

EXT_ID=${EXT_ID:-demo}
EXT_STATE_DIR="$EXT_STATE_ROOT/${EXT_ID:-unknown}"
EXT_CONF_DIR="$EXT_CONF_ROOT/${EXT_ID:-unknown}"

ext_init_dirs() {
  mkdir -p "$EXT_STATE_DIR" "$EXT_CONF_DIR" 2>/dev/null
}

# 核心切模式（写完全部核心参数后）调用；失败只记录日志，不阻断核心
ext_apply() {
  local _mode=${1:-}
  ext_init_dirs
  log "ext($EXT_ID): apply mode=$_mode"
  return 0
}

# 守护进程轮询（默认 2 秒一轮；可用 ext_interval 请求更快间隔）
ext_poll() {
  local _force=${1:-0}
  return 0
}

# 可选：返回希望的核心轮询间隔秒数（1~5），默认 2
ext_interval() {
  printf '2'
}

# 输出若干行状态文本（追加到 sched status 摘要）
ext_status() {
  printf '扩展 %s: 已加载\n' "$EXT_ID"
  return 0
}

# 可选：sched detect 附加输出
ext_detect() {
  return 0
}

# 输出单个 JSON 对象（不含键名）；核心 sched json 可按需调用
ext_json() {
  printf '{"id":"%s","ok":true}' "$EXT_ID"
}

# 处理核心转发的子命令（如 thread / compile / mem），返回 0/1/2
ext_cmd() {
  local _sub=${1:-}
  case "$_sub" in
    status)
      printf '扩展 %s 状态: 正常\n' "$EXT_ID"
      return 0 ;;
    *)
      printf '未知子命令: %s\n' "$_sub" >&2
      return 2 ;;
  esac
}

# 恢复基线并清理本扩展状态（核心 restore / 卸载扩展前调用）
ext_restore() {
  ext_init_dirs
  rm -f "$EXT_STATE_DIR"/* 2>/dev/null
  log "ext($EXT_ID): restore"
  return 0
}

# 应用切换通知：enter / leave / nothread / target-change
ext_on_app_change() {
  local _event=${1:-} _pkg=${2:-} _mode=${3:-}
  return 0
}
