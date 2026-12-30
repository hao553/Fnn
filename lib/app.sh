#!/system/bin/sh
# 应用独立模式管理
#
# 规则文件：$SCHED_HOME/conf/apps.conf，每行 "包名|模式"（normal|powersave|gaming|benchmark）
#   com.example.game|gaming
#   com.antutu.ABenchMark|benchmark
# 可选第三列 |nothread：「不接管线程」——该应用在前台时内置线程调度释放全部绑定，
# 线程交还系统默认调度（模式切换 / CPU / GPU 调频不受影响）：
#   com.tencent.KiHan|gaming|nothread
#   扫描到火影忍者手游（com.tencent.KiHan）时默认推荐 gaming|nothread。
# 所有扫描到的用户应用都会有规则：没有单独设置的一律默认 normal（不存在「不接管」状态）；
# `sched app scan` 扫描用户层应用（pm list packages -3）后自动给缺失的应用补 pkg|normal。
# 守护进程按 APP_POLL_INTERVAL（默认 4 秒）识别一次前台应用：
#   - 进入命中规则的 App → 切到规则指定的模式，并记住进入前的模式
#   - 离开该 App（前台变成未命中规则的应用，如桌面/系统界面）→ 自动切回进入前的模式
#   - 手动切模式（全局）→ 写 state/app_skip=*，暂停应用自动接管，直到在应用页
#     修改规则 / 重新开启应用独立模式开关；避免回到管理器（WebUI 宿主）或其它
#     默认普通应用时把刚选的全局模式切回 normal
#   - 跑分超时回退、离开被接管 App → 按规则恢复进入前的模式
# 开关：conf/sched.conf 的 APP_MODE_ENABLED=1（默认开），可用 `sched app on|off` 临时覆盖
# 已安装应用扫描：`sched app scan [--force]` 调 `pm list packages -3` 枚举用户层应用，
#   写 state/app_installed（每行一个包名）与 state/app_installed_ts，TTL 见 APP_SCAN_TTL（默认 300 秒）
# 应用名：扫描后调用 bin/app-labels.jar（app_process + PackageManager）批量取 label，
#   缓存到 state/app_labels（每行 包名<TAB>应用名）；取不到就回退显示包名

# 当前前台应用的包名（解析 dumpsys activity / window），读不到输出空
foreground_pkg() {
  local _p=""
  _p=$(dumpsys activity activities 2>/dev/null | awk '
    /(mResumedActivity|topResumedActivity|mFocusedActivity|ResumedActivity)/ {
      for (i = 1; i <= NF; i++) {
        if (match($i, /^[A-Za-z0-9_][A-Za-z0-9_.]*\/[A-Za-z0-9_.$]+/)) {
          split($i, a, "/"); print a[1]; exit
        }
      }
    }')
  if [ -z "$_p" ]; then
    _p=$(dumpsys window windows 2>/dev/null | awk '
      /mCurrentFocus/ {
        for (i = 1; i <= NF; i++) {
          if (match($i, /^[A-Za-z0-9_][A-Za-z0-9_.]*\/[A-Za-z0-9_.$]+/)) {
            split($i, a, "/"); print a[1]; exit
          }
        }
      }')
  fi
  printf '%s' "$_p"
}

# 查包名对应的模式；没有规则输出空
app_lookup() {
  local _pkg=$1 _p _m _rest
  [ -f "$APP_RULES_FILE" ] || return 0
  while IFS='|' read -r _p _m _rest || [ -n "$_p" ]; do
    _p=${_p#"${_p%%[![:space:]]*}"}; _p=${_p%"${_p##*[![:space:]]}"}
    _m=${_m#"${_m%%[![:space:]]*}"}; _m=${_m%"${_m##*[![:space:]]}"}
    case "$_p" in ''|\#*) continue ;; esac
    if [ "$_p" = "$_pkg" ] && mode_is_valid "$_m"; then
      printf '%s' "$_m"
      return 0
    fi
  done < "$APP_RULES_FILE"
  return 0
}

# 查包名是否设为「不接管线程」（规则第三列 nothread）
app_thread_is_nothread() {
  local _pkg=$1 _p _m _nt _rest
  [ -n "$_pkg" ] || return 1
  [ -f "$APP_RULES_FILE" ] || return 1
  while IFS='|' read -r _p _m _nt _rest || [ -n "$_p" ]; do
    _p=${_p#"${_p%%[![:space:]]*}"}; _p=${_p%"${_p##*[![:space:]]}"}
    _nt=${_nt#"${_nt%%[![:space:]]*}"}; _nt=${_nt%"${_nt##*[![:space:]]}"}
    case "$_p" in ''|\#*) continue ;; esac
    if [ "$_p" = "$_pkg" ]; then
      [ "$_nt" = "nothread" ] && return 0
      return 1
    fi
  done < "$APP_RULES_FILE"
  return 1
}

app_has_rules() {
  local _p _m _rest
  [ -f "$APP_RULES_FILE" ] || return 1
  while IFS='|' read -r _p _m _rest || [ -n "$_p" ]; do
    _p=${_p#"${_p%%[![:space:]]*}"}; _p=${_p%"${_p##*[![:space:]]}"}
    _m=${_m#"${_m%%[![:space:]]*}"}; _m=${_m%"${_m##*[![:space:]]}"}
    case "$_p" in ''|\#*) continue ;; esac
    [ -n "$_m" ] && return 0
  done < "$APP_RULES_FILE"
  return 1
}

# 是否开启应用独立模式：state/app_auto 优先，其次 conf 的 APP_MODE_ENABLED
app_auto_effective() {
  local _v=${APP_MODE_ENABLED:-1}
  [ -f "$STATE_APP_AUTO" ] && _v=$(read_val "$STATE_APP_AUTO")
  case "$_v" in
    1|on|true|yes) return 0 ;;
    *) return 1 ;;
  esac
}

# 规则变更瞬间打时间戳：守护进程与前台命令并发轮询时，避免把「刚改规则、模式尚未切完」
# 的中间状态误判为手动锁定（写 app_skip 后一直不接管）。
app_rules_touch() {
  printf '%s' "$(date +%s)" > "$STATE_APP_RULES_TOUCH" 2>/dev/null
}

app_rules_recent() {
  local _ts _now
  [ -f "$STATE_APP_RULES_TOUCH" ] || return 1
  _ts=$(read_val "$STATE_APP_RULES_TOUCH")
  is_uint "$_ts" || return 1
  _now=$(date +%s)
  [ "$_now" -ge "$_ts" ] && [ $((_now - _ts)) -le 6 ]
}

# 扫描用户层（三方）已安装应用，写 state/app_installed（每行一个包名，去重排序）
# 输出扫描到的数量；只列第三方（pm list packages -3），不列系统预装应用。
app_scan() {
  local _raw="" _line="" _tmp="$STATE_APP_INSTALLED.tmp" _n=0

  _raw=$(pm list packages -3 2>/dev/null)
  case "$_raw" in
    package:*) : ;;
    *) _raw=$(cmd package list packages -3 2>/dev/null) ;;
  esac

  : > "$_tmp" 2>/dev/null || return 1
  if [ -n "$_raw" ]; then
    printf '%s\n' "$_raw" | sed 's/^[[:space:]]*package://; s/\r$//' | while IFS= read -r _line; do
      case "$_line" in
        ''|*[!A-Za-z0-9_.]*) continue ;;
      esac
      printf '%s\n' "$_line"
    done | sort -u > "$_tmp"
  fi

  mv -f "$_tmp" "$STATE_APP_INSTALLED" 2>/dev/null || return 1
  while IFS= read -r _line || [ -n "$_line" ]; do _n=$((_n + 1)); done < "$STATE_APP_INSTALLED"
  printf '%s' "$(date +%s)" > "$STATE_APP_INSTALLED_TS" 2>/dev/null
  printf '%s' "$_n"
}

# 已安装应用列表条数
app_installed_count() {
  local _line="" _n=0
  [ -r "$STATE_APP_INSTALLED" ] || { printf '0'; return 0; }
  while IFS= read -r _line || [ -n "$_line" ]; do _n=$((_n + 1)); done < "$STATE_APP_INSTALLED"
  printf '%s' "$_n"
}

# 给已扫描到但还没有规则的用户应用补默认规则 pkg|normal（保留已有规则与注释行）
# 规则文件不存在时会创建；没有扫描结果时不做任何事
app_fill_defaults() {
  local _tmp="$APP_RULES_FILE.tmp"
  [ -s "$STATE_APP_INSTALLED" ] || return 0
  ensure_dirs || return 1
  [ -f "$APP_RULES_FILE" ] || : > "$APP_RULES_FILE"
  awk -F'|' '
    FILENAME == ARGV[1] {
      if ($0 == "") next
      n++
      order[n] = $0
      next
    }
    /^[ \t]*#/ || NF < 2 { print; next }
    {
      p = $1; gsub(/[ \t\r]/, "", p)
      m = $2; gsub(/[ \t\r]/, "", m)
      nt = $3; gsub(/[ \t\r]/, "", nt)
      if (p == "" || (p in done)) next
      if (m != "normal" && m != "gaming" && m != "benchmark" && m != "powersave") m = "normal"
      done[p] = 1
      print p "|" m (nt == "nothread" ? "|nothread" : "")
    }
    END {
      for (i = 1; i <= n; i++) {
        p = order[i]
        if (!(p in done) && p ~ /^[A-Za-z0-9_.]+$/) {
          if (p == "com.tencent.KiHan") print p "|gaming|nothread"
          else print p "|normal"
        }
      }
    }
  ' "$STATE_APP_INSTALLED" "$APP_RULES_FILE" > "$_tmp" && mv -f "$_tmp" "$APP_RULES_FILE"
}

# 还没有应用名缓存的已扫描包名（每行一个）
app_labels_missing() {
  [ -s "$STATE_APP_INSTALLED" ] || return 0
  [ -f "$STATE_APP_LABELS" ] || : > "$STATE_APP_LABELS"
  awk -F'\t' '
    FILENAME == ARGV[1] { if (NF >= 2 && $1 != "" && $2 != "") have[$1] = 1; next }
    $0 != "" && !($0 in have) { print $0 }
  ' "$STATE_APP_LABELS" "$STATE_APP_INSTALLED"
}

# 批量取应用名并合并进 state/app_labels：
#   CLASSPATH=bin/app-labels.jar app_process /system/bin com.pfs.AppLabels
# 一次 app_process 进程处理全部缺失包；app_process 不可用/执行失败时静默跳过，页面回退显示包名
app_labels_update() {
  local _missing _out _ap="" _jar="$SCHED_ROOT/bin/app-labels.jar" _c
  [ -s "$STATE_APP_INSTALLED" ] || return 0
  ensure_dirs || return 1
  [ -f "$STATE_APP_LABELS" ] || : > "$STATE_APP_LABELS"
  _missing=$(app_labels_missing)
  [ -n "$_missing" ] || return 0
  [ -r "$_jar" ] || return 0
  for _c in app_process app_process64 app_process32 /system/bin/app_process; do
    case "$_c" in /*) [ -x "$_c" ] && { _ap="$_c"; break; } ;; esac
    _ap=$(command -v "$_c" 2>/dev/null) && [ -n "$_ap" ] && break
    _ap=""
  done
  [ -n "$_ap" ] || return 0
  _out=$(printf '%s\n' "$_missing" | CLASSPATH="$_jar" "$_ap" /system/bin com.pfs.AppLabels 2>/dev/null)
  [ -n "$_out" ] || return 0
  {
    cat "$STATE_APP_LABELS" 2>/dev/null
    printf '%s\n' "$_out"
  } | awk -F'\t' '
    NF >= 2 {
      p = $1; gsub(/[ \r]/, "", p)
      l = $2; sub(/\r$/, "", l)
      if (p !~ /^[A-Za-z0-9_.]+$/ || l == "") next
      if (!(p in seen)) { order[++n] = p; seen[p] = 1 }
      val[p] = l
    }
    END { for (i = 1; i <= n; i++) print order[i] "\t" val[order[i]] }
  ' > "$STATE_APP_LABELS.tmp" && mv -f "$STATE_APP_LABELS.tmp" "$STATE_APP_LABELS"
  return 0
}

# 扫描后收尾：补齐默认普通规则 + 抓取应用名
app_post_scan() {
  app_fill_defaults
  app_labels_update
}

# 守护进程每轮调用：根据前台应用切换 / 还原模式
app_poll() {
  local _fg _mapped _applied _active _ret _skip _prev

  app_auto_effective || return 0
  # 手动选择的全局模式优先：暂停接管，直到用户改应用规则或重开应用独立模式开关
  _skip=$(read_val "$STATE_APP_SKIP")
  [ "$_skip" = "*" ] && return 0
  if ! app_has_rules && [ ! -f "$STATE_APP_ACTIVE" ] && [ ! -f "$STATE_APP_RETURN" ]; then
    return 0
  fi

  _fg=$(foreground_pkg)
  [ -n "$_fg" ] || return 0

  _applied=$(read_val "$STATE_MODE_APPLIED")
  _active=$(read_val "$STATE_APP_ACTIVE")
  _ret=$(read_val "$STATE_APP_RETURN")
  _skip=$(read_val "$STATE_APP_SKIP")
  _prev=$(read_val "$STATE_APP_FG")
  _mapped=$(app_lookup "$_fg")

  # 前台发生变化
  if [ "$_fg" != "$_prev" ]; then
    printf '%s' "$_fg" > "$STATE_APP_FG"
    rm -f "$STATE_APP_SKIP"
    _skip=""
    type ext_on_app_change_all >/dev/null 2>&1 && ext_on_app_change_all target-change "$_fg" "${_mapped:-}"

    # 离开之前被规则接管的 App
    if [ -n "$_active" ] && [ "$_active" != "$_fg" ]; then
      if [ -n "$_mapped" ]; then
        # 两个都命中规则的应用之间直接切换，保留最初的返回模式
        printf '%s' "$_fg" > "$STATE_APP_ACTIVE"
        type ext_on_app_change_all >/dev/null 2>&1 && ext_on_app_change_all leave "$_active" "$_mapped"
        if [ "$_applied" != "$_mapped" ]; then
          [ -n "$_ret" ] || printf '%s' "$_applied" > "$STATE_APP_RETURN"
          log "app: 前台 $_fg 命中规则 → 切到 $_mapped（来自 $_active）"
          apply_mode "$_mapped" "app:$_fg" >/dev/null 2>&1
        else
          type ext_on_app_change_all >/dev/null 2>&1 && ext_on_app_change_all enter "$_fg" "$_mapped"
        fi
        return 0
      fi

      rm -f "$STATE_APP_ACTIVE" "$STATE_APP_RETURN"
      type ext_on_app_change_all >/dev/null 2>&1 && ext_on_app_change_all leave "$_active" ""
      _active=""
      if mode_is_valid "$_ret" && [ -n "$_applied" ] && [ "$_applied" != "$_ret" ]; then
        log "app: 离开应用，恢复进入前的模式 $_ret"
        apply_mode "$_ret" app-exit >/dev/null 2>&1
      fi
      return 0
    fi

    # 新前台命中规则
    if [ -n "$_mapped" ]; then
      type ext_on_app_change_all >/dev/null 2>&1 && ext_on_app_change_all enter "$_fg" "$_mapped"
      if [ "$_applied" != "$_mapped" ]; then
        [ -n "$_ret" ] || printf '%s' "$_applied" > "$STATE_APP_RETURN"
        printf '%s' "$_fg" > "$STATE_APP_ACTIVE"
        log "app: 前台 $_fg 命中规则 → 切到 $_mapped"
        apply_mode "$_mapped" "app:$_fg" >/dev/null 2>&1
      else
        printf '%s' "$_fg" > "$STATE_APP_ACTIVE"
        [ -n "$_ret" ] || printf '%s' "$_applied" > "$STATE_APP_RETURN"
      fi
    fi
    return 0
  fi

  # 前台没变：手动切过模式导致的跳过
  if [ -n "$_skip" ] && [ "$_skip" = "$_fg" ]; then
    return 0
  fi

  # 仍是规则接管的 App，但模式被手动 / 超时改了 → 暂停接管直到离开
  if [ -n "$_active" ] && [ "$_active" = "$_fg" ]; then
    if [ -z "$_mapped" ] || [ "$_applied" != "$_mapped" ]; then
      # 规则刚刚改过：这多半是并发轮询读到的中间态，交给下一轮重新判断，不写锁定
      if app_rules_recent; then return 0; fi
      log "app: 前台 $_fg 的目标=${_mapped:-无} 已应用=$_applied，暂停自动接管直到离开"
      rm -f "$STATE_APP_ACTIVE" "$STATE_APP_RETURN"
      printf '%s' "$_fg" > "$STATE_APP_SKIP"
    fi
    return 0
  fi

  # 未处于接管状态（刚打开开关 / 之前被跳过 / 新加规则）但前台命中规则
  if [ -n "$_mapped" ]; then
    if [ "$_applied" != "$_mapped" ]; then
      printf '%s' "$_applied" > "$STATE_APP_RETURN"
      printf '%s' "$_fg" > "$STATE_APP_ACTIVE"
      log "app: 接管前台 $_fg → 切到 $_mapped"
      apply_mode "$_mapped" "app:$_fg" >/dev/null 2>&1
    else
      printf '%s' "$_fg" > "$STATE_APP_ACTIVE"
      printf '%s' "$_applied" > "$STATE_APP_RETURN"
    fi
  fi
  return 0
}

# 规则文件写入辅助：设置一条规则（已有则替换）
app_rule_set() {
  local _pfx=$1 _mode=$2 _tmp="$APP_RULES_FILE.tmp"
  [ -f "$APP_RULES_FILE" ] || : > "$APP_RULES_FILE"
  awk -F'|' -v p="$_pfx" -v m="$_mode" '
    /^[[:space:]]*#/ || NF < 2 { print; next }
    {
      k = $1; gsub(/[ \t\r]/, "", k)
      nt = $3; gsub(/[ \t\r]/, "", nt)
      if (k == p) { print p "|" m (nt == "nothread" ? "|nothread" : ""); seen = 1; next }
      print
    }
    END { if (!seen) print p "|" m }
  ' "$APP_RULES_FILE" > "$_tmp" && mv -f "$_tmp" "$APP_RULES_FILE"
}

# 设置 / 取消某应用的「不接管线程」（保留原模式，只改第三列）
app_rule_thread_set() {
  local _pkg=$1 _on=$2 _tmp="$APP_RULES_FILE.tmp"
  [ -f "$APP_RULES_FILE" ] || : > "$APP_RULES_FILE"
  awk -F'|' -v p="$_pkg" -v on="$_on" '
    /^[[:space:]]*#/ || NF < 2 { print; next }
    {
      k = $1; gsub(/[ \t\r]/, "", k)
      m = $2; gsub(/[ \t\r]/, "", m)
      if (m != "normal" && m != "gaming" && m != "benchmark" && m != "powersave") m = "normal"
      if (k == p) { print p "|" m (on == "1" ? "|nothread" : ""); seen = 1; next }
      print
    }
    END { if (!seen) print p "|normal" (on == "1" ? "|nothread" : "") }
  ' "$APP_RULES_FILE" > "$_tmp" && mv -f "$_tmp" "$APP_RULES_FILE"
}

# 规则文件写入辅助：删除一条规则
app_rule_del() {
  local _pkg=$1 _tmp="$APP_RULES_FILE.tmp"
  [ -f "$APP_RULES_FILE" ] || return 0
  awk -F'|' -v p="$_pkg" '
    /^[[:space:]]*#/ || NF < 2 { print; next }
    {
      k = $1; gsub(/[ \t\r]/, "", k)
      if (k == p) next
      print
    }
  ' "$APP_RULES_FILE" > "$_tmp" && mv "$_tmp" "$APP_RULES_FILE"
}

# 若当前正在被规则接管，释放并回到返回模式（关闭开关 / 删除规则时用）
app_release_active() {
  local _active _ret
  _active=$(read_val "$STATE_APP_ACTIVE")
  _ret=$(read_val "$STATE_APP_RETURN")
  rm -f "$STATE_APP_ACTIVE" "$STATE_APP_RETURN" "$STATE_APP_SKIP"
  [ -n "$_active" ] || return 0
  if mode_is_valid "$_ret" && [ "$(read_val "$STATE_MODE_APPLIED")" != "$_ret" ]; then
    apply_mode "$_ret" app-release >/dev/null 2>&1 && printf '%s' "$_ret"
  fi
  return 0
}

cmd_app() {
  local _sub=${1:-} _pkg=${2:-} _mode=${3:-} _fg _active _ret _released _p _m _nt _rest
  local _now _ts _age _n _l _ic

  case "$_sub" in
    ''|list|status)
      ensure_dirs || return 1
      if app_auto_effective; then
        say "应用独立模式管理: 开启"
      else
        say "应用独立模式管理: 关闭"
      fi
      if [ -f "$STATE_APP_AUTO" ]; then
        say "开关来源: state/app_auto=$(read_val "$STATE_APP_AUTO")（sched app on|off）"
      else
        say "开关来源: conf/sched.conf APP_MODE_ENABLED=${APP_MODE_ENABLED:-1}"
      fi
      say "规则文件: $APP_RULES_FILE"
      _n=$(app_installed_count)
      if [ "$_n" -gt 0 ]; then
        _ic=$(read_val "$STATE_APP_INSTALLED_TS")
        say "已扫描用户应用: $_n 个（扫描于 $(printf '%s' "${_ic:-?}")，sched app scan 更新）"
      else
        say "已扫描用户应用: 暂无（sched app scan 扫描用户层应用）"
      fi
      if app_has_rules; then
        say "规则:"
        while IFS='|' read -r _p _m _nt _rest || [ -n "$_p" ]; do
          _p=${_p#"${_p%%[![:space:]]*}"}; _p=${_p%"${_p##*[![:space:]]}"}
          _m=${_m#"${_m%%[![:space:]]*}"}; _m=${_m%"${_m##*[![:space:]]}"}
          _nt=${_nt#"${_nt%%[![:space:]]*}"}; _nt=${_nt%"${_nt##*[![:space:]]}"}
          case "$_p" in ''|\#*) continue ;; esac
          if [ "$_nt" = "nothread" ]; then
            say "    $_p → ${_m:-?}（不接管线程）"
          else
            say "    $_p → ${_m:-?}"
          fi
        done < "$APP_RULES_FILE"
      else
        say "规则: 暂无（sched app scan 会自动给用户应用补普通模式，也可用 sched app set <包名> <模式>）"
      fi
      _fg=$(foreground_pkg)
      say "当前前台: ${_fg:-未检测到}"
      _active=$(read_val "$STATE_APP_ACTIVE")
      _ret=$(read_val "$STATE_APP_RETURN")
      if [ -n "$_active" ]; then
        say "规则接管中: $_active → $(read_val "$STATE_MODE_APPLIED")（离开后恢复 ${_ret:-?}）"
      else
        say "规则接管中: 无"
      fi
      if [ -f "$STATE_APP_SKIP" ]; then
        if [ "$(read_val "$STATE_APP_SKIP")" = "*" ]; then
          say "已暂停自动接管（手动选择了全局模式；在应用页改规则或重开应用独立模式开关后恢复）"
        else
          say "已暂停自动接管（手动改过模式或跑分超时）: $(read_val "$STATE_APP_SKIP")"
        fi
      fi
      return 0 ;;
    on|off)
      ensure_dirs || return 1
      if [ "$_sub" = "on" ]; then
        printf '%s' 1 > "$STATE_APP_AUTO"
        rm -f "$STATE_APP_SKIP"
        app_rules_touch
        say "应用独立模式管理: 已开启（守护进程 4 秒内评估当前前台应用）"
      else
        printf '%s' 0 > "$STATE_APP_AUTO"
        _released=$(app_release_active)
        say "应用独立模式管理: 已关闭"
        [ -n "$_released" ] && say "已恢复到进入应用前的模式: $_released"
      fi
      return 0 ;;
    fg)
      ensure_dirs || return 1
      _fg=$(foreground_pkg)
      if [ -n "$_fg" ]; then printf '%s' "$_fg" > "$STATE_APP_FG"; fi
      say "当前前台: ${_fg:-未检测到}"
      return 0 ;;
    scan)
      ensure_dirs || return 1
      _now=$(date +%s)
      _ts=$(read_val "$STATE_APP_INSTALLED_TS")
      if [ "$_pkg" != "--force" ] && [ -s "$STATE_APP_INSTALLED" ] && is_uint "$_ts"; then
        _age=$((_now - _ts))
        if [ "$_age" -ge 0 ] && [ "$_age" -lt "${APP_SCAN_TTL:-300}" ]; then
          app_post_scan
          say "已安装应用列表: $(app_installed_count) 个（${_age} 秒前扫描，缓存有效）"
          return 0
        fi
      fi
      _n=$(app_scan) || { err "扫描已安装应用失败"; return 1; }
      app_post_scan
      if [ "$_n" -gt 0 ]; then
        _l=$(app_labels_missing)
        if [ -n "$_l" ]; then
          say "已扫描用户层应用: $_n 个（已分配默认普通模式；应用名未取到，页面显示包名）"
        else
          say "已扫描用户层应用: $_n 个（已分配默认普通模式，应用名已缓存）"
        fi
      else
        say "未扫描到用户层应用（pm list packages -3 为空）"
      fi
      return 0 ;;
    nothread)
      ensure_dirs || return 1
      [ -n "$_pkg" ] || { err "用法: sched app nothread <包名> on|off"; return 2; }
      case "$_pkg" in *[!A-Za-z0-9_.]*|.*) err "可疑包名: $_pkg"; return 2 ;; esac
      case "$_mode" in on|1) _mode=1 ;; off|0) _mode=0 ;; *) err "用法: sched app nothread <包名> on|off"; return 2 ;; esac
      app_rule_thread_set "$_pkg" "$_mode" || { err "写入规则失败: $APP_RULES_FILE"; return 1; }
      if [ "$_mode" = "1" ]; then
        say "已设为不接管线程: $_pkg（前台时释放内置线程绑定，交还系统默认调度）"
      else
        say "已恢复接管线程: $_pkg"
      fi
      rm -f "$STATE_APP_SKIP"
      app_rules_touch
      type ext_on_app_change_all >/dev/null 2>&1 && ext_on_app_change_all nothread "$_pkg" "$(app_lookup "$_pkg")"
      if app_auto_effective && [ "$(foreground_pkg)" = "$_pkg" ]; then
        app_poll
        say "当前前台正是该应用，已立即评估应用模式"
      fi
      return 0 ;;
    set|add)
      ensure_dirs || return 1
      [ -n "$_pkg" ] && [ -n "$_mode" ] || { err "用法: sched app set <包名> <normal|gaming|benchmark|powersave>"; return 2; }
      mode_is_valid "$_mode" || { err "未知模式: $_mode（可用: normal | gaming | benchmark | powersave）"; return 2; }
      case "$_pkg" in
        *[!A-Za-z0-9_.]*|.*) err "可疑包名: $_pkg"; return 2 ;;
      esac
      app_rule_set "$_pkg" "$_mode" || { err "写入规则失败: $APP_RULES_FILE"; return 1; }
      say "已保存规则: $_pkg → $_mode"
      if app_auto_effective; then
        rm -f "$STATE_APP_SKIP"
        app_rules_touch
        if [ "$(foreground_pkg)" = "$_pkg" ]; then
          app_poll
          say "当前前台正是该应用，已立即评估应用模式"
        fi
      fi
      return 0 ;;
    del|remove|rm)
      ensure_dirs || return 1
      [ -n "$_pkg" ] || { err "用法: sched app del <包名>"; return 2; }
      if [ -s "$STATE_APP_INSTALLED" ] && grep -qxF "$_pkg" "$STATE_APP_INSTALLED" 2>/dev/null; then
        # 用户应用没有「不接管」：删除规则等同恢复默认普通模式（同时恢复接管线程）
        app_rule_thread_set "$_pkg" 0
        app_rule_set "$_pkg" normal || { err "更新规则失败: $APP_RULES_FILE"; return 1; }
        say "已重置为普通模式: $_pkg"
      else
        app_rule_del "$_pkg" || { err "更新规则失败: $APP_RULES_FILE"; return 1; }
        say "已删除规则: $_pkg"
      fi
      rm -f "$STATE_APP_SKIP"
      app_rules_touch
      if [ "$(read_val "$STATE_APP_ACTIVE")" = "$_pkg" ]; then
        _released=$(app_release_active)
        [ -n "$_released" ] && say "已恢复到进入应用前的模式: $_released"
      fi
      return 0 ;;
    clear)
      ensure_dirs || return 1
      rm -f "$APP_RULES_FILE"
      app_rules_touch
      _released=$(app_release_active)
      app_fill_defaults
      if [ -s "$STATE_APP_INSTALLED" ]; then
        say "已重置全部用户应用为普通模式"
      else
        say "已清空应用模式规则"
      fi
      [ -n "$_released" ] && say "已恢复到进入应用前的模式: $_released"
      return 0 ;;
    *)
      err "未知 app 子命令: $_sub（可用: list | scan [--force] | set <包名> <模式> | nothread <包名> on|off | del <包名> | clear | on | off | fg）"
      return 2 ;;
  esac
}
