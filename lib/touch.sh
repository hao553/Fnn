#!/system/bin/sh
# 触控采样率 / 游戏触控开关控制
#
# 不同机型触控驱动节点差异极大，这里不猜“万能路径”，而是由平台文件（platforms/*.sh）
# 提供候选节点表 TOUCH_NODES：每行 "节点路径|激进值|默认值"
#   - 节点不存在 → 自动跳过
#   - 节点存在 → max 时写激进值，normal 时写默认值
# 用户可在 $SCHED_HOME/conf/platform.local.sh 里追加自己机型的节点

apply_touch() {
  local _want=${1:-normal} _hit _p _path _hot _defval _val
  TOUCH_APPLIED=""
  if [ "$_want" = "keep" ]; then
    TOUCH_APPLIED="保持现状"
    return 0
  fi
  if [ -z "${TOUCH_NODES:-}" ]; then
    TOUCH_APPLIED="无可用触控节点"
    log "触控: 平台未定义 TOUCH_NODES，跳过"
    return 0
  fi

  # 关闭触控调整：把所有命中节点的基线值写回去
  if [ "$_want" = "off" ]; then
    local _n=0 _base
    while IFS='|' read -r _path _hot _defval; do
      [ -n "$_path" ] || continue
      case "$_path" in \#*) continue ;; esac
      for _p in $_path; do
        [ -e "$_p" ] || continue
        _base=$(baseline_get touch "$_p")
        [ -n "$_base" ] || continue
        write_val "$_p" "$_base" >/dev/null && _n=$((_n + 1))
      done
    done <<EOF
$TOUCH_NODES
EOF
    TOUCH_APPLIED="已关闭（恢复基线，命中 $_n 个节点）"
    log "触控: $TOUCH_APPLIED"
    return 0
  fi

  _hit=$(printf '%s\n' "$TOUCH_NODES" | while IFS='|' read -r _path _hot _defval; do
    [ -n "$_path" ] || continue
    case "$_path" in \#*) continue ;; esac
    _val=$_defval
    [ "$_want" = "max" ] && _val=$_hot
    for _p in $_path; do
      if [ -e "$_p" ]; then
        write_val "$_p" "$_val" >/dev/null
        printf '%s\n' "$_p"
      fi
    done
  done)

  if [ -n "$_hit" ]; then
    TOUCH_APPLIED="$_want（命中 $(printf '%s\n' "$_hit" | wc -l | tr -d ' ') 个节点）"
  else
    TOUCH_APPLIED="$_want（未找到任何触控节点，跳过）"
  fi
  log "触控: $TOUCH_APPLIED"
  return 0
}
