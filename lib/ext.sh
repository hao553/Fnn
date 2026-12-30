#!/system/bin/sh
# Fnn 扩展框架（v2.0）
#
# 线程调度（thread）与内存优化（mem）从核心拆出为可单独安装的扩展包：
#   - 扩展安装在 /data/adb/fnn-ext/<id>/（不在 /data/adb/modules 下，模块列表只显示 Fnn 一个）
#   - 用户配置在 conf/ext/<id>/，运行状态在 state/ext/<id>/
#   - 核心每次启动/切模式/守护轮询时自动扫描并调用 ext_* 钩子，无需用户额外配置
#   - 接口规范见 docs/ext-api.md / docs/ext-api.en.md；sched ext api 可查看当前接口
#
# 扩展接口 EXT_API=1：ext.sh 需提供
#   ext_apply <mode> | ext_poll [force] | ext_status | ext_json | ext_cmd <sub...>
#   ext_restore | ext_on_app_change <event> <pkg> <mode>
# 可选：ext_interval（返回期望轮询间隔秒）、ext_detect（sched detect 附加行）

EXT_API_SUPPORTED=1
EXT_CONF_ROOT="$CONF_DIR/ext"
EXT_STATE_ROOT="$STATE_DIR/ext"
EXT_INSTALLED_FILE="$EXT_STATE_ROOT/installed"

# ---------------- 扩展包元数据解析 ----------------
ext_id_valid() {
  local _id=${1:-}
  [ -n "$_id" ] || return 1
  [ "${#_id}" -le 32 ] || return 1
  case "$_id" in
    .*|*[!a-z0-9_-]*) return 1 ;;
    *) return 0 ;;
  esac
}

# 读取 ext.conf 的键值（不执行脚本；支持引号包裹；不支持行内注释）
ext_conf_get() {
  local _f=$1 _key=$2 _line _val _cr
  _cr=$(printf '\r')
  [ -r "$_f" ] || return 0
  while IFS= read -r _line || [ -n "$_line" ]; do
    _line=${_line%"$_cr"}
    case "$_line" in
      "$_key"=*)
        _val=${_line#*=}
        _val=${_val#"${_val%%[![:space:]]*}"}
        _val=${_val%"${_val##*[![:space:]]}"}
        case "$_val" in
          \"*\") _val=${_val#\"}; _val=${_val%\"} ;;
          \'*\') _val=${_val#\'}; _val=${_val%\'} ;;
        esac
        printf '%s' "$_val"
        return 0 ;;
    esac
  done < "$_f"
  return 0
}

_ext_installed_has() {
  local _f=$EXT_INSTALLED_FILE _id=$1 _l _r
  [ -f "$_f" ] || return 1
  while IFS='|' read -r _l _r || [ -n "$_l" ]; do
    [ "$_l" = "$_id" ] && return 0
  done < "$_f"
  return 1
}

# installed 记录字段：1=id 2=version 3=api 4=kind 5=sha256 6=source 7=installed_at
ext_installed_field() {
  local _f=$EXT_INSTALLED_FILE _id=$1 _n=$2
  [ -f "$_f" ] || return 0
  awk -F'|' -v id="$_id" -v n="$_n" '$1 == id { print $n; exit }' "$_f" 2>/dev/null
}

# ---------------- 扫描已安装扩展 ----------------
# 结果写入 EXT_COUNT / EXT_IDS / EXT_<i>_{ID,NAME,KIND,API,VERSION,MIN_CORE,DESC,OK,REASON,SHA,SRC,DIR}
ext_scan() {
  EXT_COUNT=0
  EXT_IDS=""
  local _d _f _base _id _name _kind _api _ver _min _desc _ok _reason _sha _src _i
  for _d in "$SCHED_EXT_ROOT"/*; do
    [ -d "$_d" ] || continue
    [ -f "$_d/ext.conf" ] || continue
    _base=${_d##*/}
    case "$_base" in .*) continue ;; esac
    _f="$_d/ext.conf"
    _id=$(ext_conf_get "$_f" EXT_ID)
    [ -n "$_id" ] || _id="$_base"
    [ "$_id" = "$_base" ] || continue
    _name=$(ext_conf_get "$_f" EXT_NAME)
    _kind=$(ext_conf_get "$_f" EXT_KIND)
    _api=$(ext_conf_get "$_f" EXT_API)
    _ver=$(ext_conf_get "$_f" EXT_VERSION)
    _min=$(ext_conf_get "$_f" EXT_MIN_CORE)
    _desc=$(ext_conf_get "$_f" EXT_DESC)
    _ok=1; _reason=""
    if ! ext_id_valid "$_id"; then
      _ok=0; _reason="非法扩展 id"
    fi
    if [ "$_ok" = "1" ]; then
      case "$_kind" in
        thread|mem) ;;
        *) _ok=0; _reason="未知 EXT_KIND=${_kind:-空}（只支持 thread|mem）" ;;
      esac
    fi
    if [ "$_ok" = "1" ]; then
      case "$_api" in
        ''|*[!0-9]*) _ok=0; _reason="EXT_API 非法" ;;
        *)
          if [ "$_api" != "$EXT_API_SUPPORTED" ]; then
            _ok=0; _reason="接口不兼容（EXT_API=$_api，当前支持 $EXT_API_SUPPORTED）"
          fi ;;
      esac
    fi
    if [ "$_ok" = "1" ]; then
      if [ -z "$_min" ]; then
        _ok=0; _reason="缺少 EXT_MIN_CORE"
      elif ! ver_ge "$SCHED_VERSION" "$_min"; then
        _ok=0; _reason="需要核心 ≥ $_min（当前 $SCHED_VERSION）"
      fi
    fi
    if [ "$_ok" = "1" ] && [ ! -f "$_d/ext.sh" ]; then
      _ok=0; _reason="缺少 ext.sh"
    fi
    _sha=$(ext_installed_field "$_id" 5)
    _src=$(ext_installed_field "$_id" 6)
    EXT_COUNT=$((EXT_COUNT + 1)); _i=$EXT_COUNT
    EXT_IDS="${EXT_IDS}${EXT_IDS:+ }$_id"
    eval "EXT_${_i}_ID=\$_id; EXT_${_i}_NAME=\$_name; EXT_${_i}_KIND=\$_kind; EXT_${_i}_API=\$_api; EXT_${_i}_VERSION=\$_ver; EXT_${_i}_MIN_CORE=\$_min; EXT_${_i}_DESC=\$_desc; EXT_${_i}_OK=\$_ok; EXT_${_i}_REASON=\$_reason; EXT_${_i}_SHA=\$_sha; EXT_${_i}_SRC=\$_src; EXT_${_i}_DIR=\$_d"
  done
  return 0
}

# 找某类（thread|mem）第一个兼容扩展的 id
ext_find_kind() {
  local _kind=$1 _i=1 _id _k _ok
  while [ "$_i" -le "${EXT_COUNT:-0}" ]; do
    eval "_id=\$EXT_${_i}_ID; _k=\$EXT_${_i}_KIND; _ok=\$EXT_${_i}_OK"
    if [ "$_ok" = "1" ] && [ "$_k" = "$_kind" ]; then
      printf '%s' "$_id"
      return 0
    fi
    _i=$((_i + 1))
  done
  return 1
}

ext_kind_installed() {
  ext_scan >/dev/null 2>&1
  [ -n "$(ext_find_kind "$1")" ]
}

ext_kind_label() {
  case "${1:-}" in
    thread) printf '线程调度' ;;
    mem) printf '内存优化' ;;
    *) printf '%s' "${1:-?}" ;;
  esac
}

ext_module_name() {
  case "${1:-}" in
    thread) printf 'Fnn 线程模块' ;;
    mem) printf 'Fnn 内存优化模块' ;;
    *) printf 'Fnn 扩展' ;;
  esac
}

# ---------------- 在隔离子进程中调用扩展钩子 ----------------
# 每次调用重新 source 核心只读库，保证扩展可用的核心函数/变量与文档一致；
# 扩展对全局变量的修改不会污染核心进程，状态通过 state/ext/<id>/ 文件共享。
ext_call() {
  local _id=$1 _fn=$2
  shift 2
  local _d="$SCHED_EXT_ROOT/$_id"
  [ -n "$_id" ] && [ -f "$_d/ext.sh" ] || return 127
  (
    export SCHED_EXT_CURRENT_ID="$_id"
    export SCHED_EXT_CURRENT_DIR="$_d"
    export SCHED_EXT_ROOT
    export SCHED_PLATFORM_READONLY="${SCHED_PLATFORM_READONLY:-0}"
    . "$SCHED_ROOT/lib/common.sh"
    . "$SCHED_ROOT/lib/cpu.sh"
    . "$SCHED_ROOT/lib/gpu.sh"
    . "$SCHED_ROOT/lib/display.sh"
    . "$SCHED_ROOT/lib/touch.sh"
    . "$SCHED_ROOT/lib/mem.sh"
    . "$SCHED_ROOT/lib/app.sh"
    . "$SCHED_ROOT/lib/mode.sh"
    . "$SCHED_ROOT/lib/ext.sh"
    case "$_fn" in
      json|status|interval) ;;
      *)
        load_platform >/dev/null 2>&1
        detect_cpu_clusters >/dev/null 2>&1
        find_gpu >/dev/null 2>&1 ;;
    esac
    . "$_d/ext.conf" 2>/dev/null
    export EXT_ID EXT_NAME EXT_KIND EXT_API EXT_VERSION EXT_MIN_CORE EXT_DESC
    export EXT_DIR="$_d"
    . "$_d/ext.sh"
    "ext_$_fn" "$@"
  )
}

ext_apply_all() {
  local _mode=${1:-} _i=1 _id _ok
  ext_scan
  while [ "$_i" -le "$EXT_COUNT" ]; do
    eval "_id=\$EXT_${_i}_ID; _ok=\$EXT_${_i}_OK"
    if [ "$_ok" = "1" ]; then
      ext_call "$_id" apply "$_mode" || log "WARN 扩展 $_id apply 返回非 0（模式 $_mode）"
    fi
    _i=$((_i + 1))
  done
  return 0
}

ext_poll_all() {
  local _force=${1:-0} _i=1 _id _ok
  ext_scan
  while [ "$_i" -le "$EXT_COUNT" ]; do
    eval "_id=\$EXT_${_i}_ID; _ok=\$EXT_${_i}_OK"
    if [ "$_ok" = "1" ]; then
      ext_call "$_id" poll "$_force" >/dev/null 2>&1 || log "WARN 扩展 $_id poll 失败"
    fi
    _i=$((_i + 1))
  done
  return 0
}

ext_restore_all() {
  local _i=1 _id _ok
  ext_scan
  while [ "$_i" -le "$EXT_COUNT" ]; do
    eval "_id=\$EXT_${_i}_ID; _ok=\$EXT_${_i}_OK"
    if [ "$_ok" = "1" ]; then
      ext_call "$_id" restore >/dev/null 2>&1 || log "WARN 扩展 $_id restore 失败"
    fi
    _i=$((_i + 1))
  done
  return 0
}

ext_on_app_change_all() {
  local _ev=${1:-} _pkg=${2:-} _mode=${3:-} _i=1 _id _ok
  ext_scan
  while [ "$_i" -le "$EXT_COUNT" ]; do
    eval "_id=\$EXT_${_i}_ID; _ok=\$EXT_${_i}_OK"
    if [ "$_ok" = "1" ]; then
      ext_call "$_id" on_app_change "$_ev" "$_pkg" "$_mode" >/dev/null 2>&1 || :
    fi
    _i=$((_i + 1))
  done
  return 0
}

ext_status_all() {
  local _i=1 _id _ok _o _out=""
  ext_scan
  while [ "$_i" -le "$EXT_COUNT" ]; do
    eval "_id=\$EXT_${_i}_ID; _ok=\$EXT_${_i}_OK"
    if [ "$_ok" = "1" ]; then
      _o=$(ext_call "$_id" status 2>/dev/null)
      [ -n "$_o" ] && _out="${_out}${_out:+
}$_o"
    fi
    _i=$((_i + 1))
  done
  printf '%s' "$_out"
  return 0
}

ext_detect_all() {
  local _i=1 _id _ok _o
  ext_scan
  while [ "$_i" -le "$EXT_COUNT" ]; do
    eval "_id=\$EXT_${_i}_ID; _ok=\$EXT_${_i}_OK"
    if [ "$_ok" = "1" ]; then
      _o=$(ext_call "$_id" detect 2>/dev/null)
      [ -n "$_o" ] && printf '%s\n' "$_o"
    fi
    _i=$((_i + 1))
  done
  return 0
}

# 核心守护轮询间隔：默认 2s；扩展可用可选 ext_interval 返回更短间隔（线程扩展 active 时 1s）
ext_interval_all() {
  local _i=1 _id _ok _v _min=2
  ext_scan
  while [ "$_i" -le "$EXT_COUNT" ]; do
    eval "_id=\$EXT_${_i}_ID; _ok=\$EXT_${_i}_OK"
    if [ "$_ok" = "1" ]; then
      _v=$(ext_call "$_id" interval 2>/dev/null)
      if is_uint "$_v" && [ "$_v" -ge 1 ] && [ "$_v" -lt "$_min" ]; then
        _min=$_v
      fi
    fi
    _i=$((_i + 1))
  done
  printf '%s' "$_min"
}

# 某类扩展的 JSON（未安装输出空，调用方转成 null）
ext_json_kind() {
  local _id
  _id=$(ext_find_kind "$1") || return 1
  ext_call "$_id" json
}

# 命令转发：sched thread / compile → thread 扩展；sched mem → mem 扩展
ext_dispatch_cmd() {
  local _kind=$1 _id _label
  shift
  ext_scan
  _id=$(ext_find_kind "$_kind") || {
    _label=$(ext_kind_label "$_kind")
    err "未安装${_label}扩展（$(ext_module_name "$_kind")）"
    printf '安装方法: sched ext install <Fnn-ext-%s-v1.0.0.zip>\n' "$_kind"
    printf '查看扩展状态: sched ext list（接口与开发文档: sched ext api）\n'
    return 1
  }
  ext_call "$_id" cmd "$@"
}

# 状态摘要用的一行扩展信息
ext_summary_line() {
  local _i=1 _id _ok _ver _kind _api _reason _out=""
  ext_scan
  if [ "$EXT_COUNT" = "0" ]; then
    printf '扩展: 未安装（sched ext list 查看/安装线程、内存扩展）'
    return 0
  fi
  while [ "$_i" -le "$EXT_COUNT" ]; do
    eval "_id=\$EXT_${_i}_ID; _ok=\$EXT_${_i}_OK; _ver=\$EXT_${_i}_VERSION; _kind=\$EXT_${_i}_KIND; _api=\$EXT_${_i}_API; _reason=\$EXT_${_i}_REASON"
    if [ "$_ok" = "1" ]; then
      _out="${_out}${_out:+ · }$_id v$_ver（$(ext_kind_label "$_kind")，API $_api）"
    else
      _out="${_out}${_out:+ · }$_id v$_ver（不兼容：$_reason）"
    fi
    _i=$((_i + 1))
  done
  printf '扩展: %s' "$_out"
}

# ---------------- 扩展包校验 / 安装 / 卸载 / 脚手架 ----------------
_ext_stage_cleanup() {
  [ -n "${_EPKG_TMP:-}" ] && rm -rf "$_EPKG_TMP" 2>/dev/null
  _EPKG_TMP=""
}

_ext_stage_pkg() {
  local _path=${1:-} _tmp="" _entries="" _entry _bad=0 _base _dir="" _f _id _kind _api _min _ver _name _fn
  _EPKG_ERR=""; _EPKG_TMP=""; _EPKG_DIR=""; _EPKG_ZIP=0; _EPKG_SHA=""; _EPKG_SOURCE="$_path"
  _EPKG_ID=""; _EPKG_KIND=""; _EPKG_API=""; _EPKG_VERSION=""; _EPKG_MIN_CORE=""; _EPKG_NAME=""; _EPKG_DESC=""

  if [ -d "$_path" ]; then
    if [ -f "$_path/ext.conf" ]; then
      _dir=$_path
    elif [ -f "$_path/payload/ext.conf" ]; then
      # 可刷独立模块包（module.prop + customize.sh + payload/）：只取扩展负载
      _dir="$_path/payload"
    else
      _EPKG_ERR="目录缺少 ext.conf"
      return 1
    fi
  elif [ -f "$_path" ]; then
    command -v unzip >/dev/null 2>&1 || { _EPKG_ERR="未找到 unzip，无法解压扩展包"; return 1; }
    _tmp=$(mktemp -d 2>/dev/null)
    [ -n "$_tmp" ] || { _EPKG_ERR="无法创建临时目录"; return 1; }
    _EPKG_TMP="$_tmp"
    _entries=$(unzip -Z1 "$_path" 2>/dev/null)
    if [ -z "$_entries" ]; then
      _entries=$(unzip -l "$_path" 2>/dev/null | awk 'NR > 3 { print $4 }')
    fi
    [ -n "$_entries" ] || { _EPKG_ERR="无法读取扩展包内容（不是有效 zip 或损坏）"; return 1; }
    for _entry in $_entries; do
      case "$_entry" in
        /*|../*|*/..|*/../*|..|*\\*) _bad=1; break ;;
      esac
    done
    [ "$_bad" = "0" ] || { _EPKG_ERR="扩展包包含非法路径（绝对路径或 ..）"; return 1; }
    if ! unzip -oq "$_path" -d "$_tmp" 2>/dev/null; then
      _EPKG_ERR="解压失败（扩展包损坏或格式不支持）"
      return 1
    fi
    if [ -f "$_tmp/ext.conf" ]; then
      _dir=$_tmp
    elif [ -f "$_tmp/payload/ext.conf" ]; then
      # 可刷独立模块 zip：扩展负载在 payload/ 子目录
      _dir="$_tmp/payload"
    else
      for _base in "$_tmp"/*; do
        [ -d "$_base" ] && [ -f "$_base/ext.conf" ] && { _dir=$_base; break; }
      done
      if [ -z "$_dir" ] && [ -d "$_tmp/payload" ] && [ -f "$_tmp/payload/ext.conf" ]; then
        _dir="$_tmp/payload"
      fi
    fi
    [ -n "$_dir" ] || { _EPKG_ERR="扩展包内未找到 ext.conf"; return 1; }
    _EPKG_ZIP=1
    _EPKG_SHA=$(sha256sum "$_path" 2>/dev/null | awk '{ print $1 }')
  else
    _EPKG_ERR="找不到扩展包: $_path"
    return 1
  fi

  _f="$_dir/ext.conf"
  _id=$(ext_conf_get "$_f" EXT_ID)
  _name=$(ext_conf_get "$_f" EXT_NAME)
  _kind=$(ext_conf_get "$_f" EXT_KIND)
  _api=$(ext_conf_get "$_f" EXT_API)
  _ver=$(ext_conf_get "$_f" EXT_VERSION)
  _min=$(ext_conf_get "$_f" EXT_MIN_CORE)
  _desc=$(ext_conf_get "$_f" EXT_DESC)

  ext_id_valid "$_id" || { _EPKG_ERR="EXT_ID 非法（只允许小写字母/数字/_/-，不以 . 开头，≤32 字符）: ${_id:-空}"; return 1; }
  [ -n "$_name" ] || { _EPKG_ERR="缺少 EXT_NAME"; return 1; }
  case "$_kind" in
    thread|mem) ;;
    *) _EPKG_ERR="EXT_KIND 必须是 thread 或 mem（当前: ${_kind:-空}）"; return 1 ;;
  esac
  case "$_api" in
    ''|*[!0-9]*) _EPKG_ERR="EXT_API 非法: ${_api:-空}"; return 1 ;;
  esac
  [ "$_api" = "$EXT_API_SUPPORTED" ] || {
    _EPKG_ERR="接口版本不兼容：扩展 EXT_API=$_api，当前核心支持 $EXT_API_SUPPORTED（请升级核心或换用匹配的扩展）"
    return 1
  }
  [ -n "$_ver" ] || { _EPKG_ERR="缺少 EXT_VERSION"; return 1; }
  [ -n "$_min" ] || { _EPKG_ERR="缺少 EXT_MIN_CORE"; return 1; }
  ver_ge "$SCHED_VERSION" "$_min" || {
    _EPKG_ERR="需要核心版本 ≥ $_min（当前核心 $SCHED_VERSION）"
    return 1
  }
  [ -f "$_dir/ext.sh" ] || { _EPKG_ERR="缺少 ext.sh"; return 1; }
  sh -n "$_dir/ext.sh" 2>/dev/null || { _EPKG_ERR="ext.sh 语法错误"; return 1; }
  for _fn in ext_apply ext_poll ext_status ext_json ext_cmd ext_restore ext_on_app_change; do
    if ! grep -Eq "(^|[[:space:]])${_fn}[[:space:]]*\\(\\)" "$_dir/ext.sh" 2>/dev/null; then
      _EPKG_ERR="ext.sh 缺少必需函数 ${_fn}()"
      return 1
    fi
  done

  _EPKG_DIR="$_dir"
  _EPKG_ID="$_id"
  _EPKG_NAME="$_name"
  _EPKG_KIND="$_kind"
  _EPKG_API="$_api"
  _EPKG_VERSION="$_ver"
  _EPKG_MIN_CORE="$_min"
  _EPKG_DESC="$_desc"
  return 0
}

_ext_installed_write() {
  local _id=$1 _ver=$2 _api=$3 _kind=$4 _sha=$5 _src=$6 _ts=$7 _tmp="$EXT_INSTALLED_FILE.tmp"
  mkdir -p "$EXT_STATE_ROOT" 2>/dev/null
  if [ -f "$EXT_INSTALLED_FILE" ]; then
    awk -F'|' -v id="$_id" '$1 != id' "$EXT_INSTALLED_FILE" > "$_tmp" 2>/dev/null || : > "$_tmp"
  else
    : > "$_tmp"
  fi
  printf '%s|%s|%s|%s|%s|%s|%s\n' "$_id" "$_ver" "$_api" "$_kind" "$_sha" "$_src" "$_ts" >> "$_tmp"
  mv -f "$_tmp" "$EXT_INSTALLED_FILE" 2>/dev/null
}

_ext_installed_remove() {
  local _id=$1 _tmp="$EXT_INSTALLED_FILE.tmp"
  [ -f "$EXT_INSTALLED_FILE" ] || return 0
  awk -F'|' -v id="$_id" '$1 != id' "$EXT_INSTALLED_FILE" > "$_tmp" 2>/dev/null && mv -f "$_tmp" "$EXT_INSTALLED_FILE" 2>/dev/null
}

ext_check_pkg() {
  local _path=${1:-} _rc=0
  [ -n "$_path" ] || { err "用法: sched ext check <zip|目录>"; return 2; }
  ensure_dirs || return 1
  if _ext_stage_pkg "$_path"; then
    say "校验通过: id=$_EPKG_ID name=$_EPKG_NAME kind=$_EPKG_KIND version=$_EPKG_VERSION api=$_EPKG_API min_core=$_EPKG_MIN_CORE"
    say "  必需函数: ext_apply / ext_poll / ext_status / ext_json / ext_cmd / ext_restore / ext_on_app_change 均存在"
    [ -n "$_EPKG_SHA" ] && say "  sha256: $_EPKG_SHA"
  else
    err "校验失败: $_EPKG_ERR"
    _rc=1
  fi
  _ext_stage_cleanup
  return $_rc
}

ext_install_pkg() {
  local _path=${1:-} _id _dest _backup="" _tmpd _ts
  [ -n "$_path" ] || { err "用法: sched ext install <zip|目录>"; return 2; }
  ensure_dirs || return 1
  if ! _ext_stage_pkg "$_path"; then
    err "安装失败: $_EPKG_ERR"
    _ext_stage_cleanup
    return 1
  fi
  _id=$_EPKG_ID
  _dest="$SCHED_EXT_ROOT/$_id"
  mkdir -p "$SCHED_EXT_ROOT" 2>/dev/null || { err "无法创建扩展目录: $SCHED_EXT_ROOT"; _ext_stage_cleanup; return 1; }

  # 旧版本先恢复基线，避免升级后残留旧绑定
  if [ -d "$_dest" ] && [ -f "$_dest/ext.sh" ]; then
    ext_call "$_id" restore >/dev/null 2>&1 || :
  fi
  if [ -d "$_dest" ]; then
    _backup="$EXT_STATE_ROOT/.backup-$_id"
    rm -rf "$_backup"
    if ! mv "$_dest" "$_backup"; then
      err "备份旧版本失败，已取消安装"
      _ext_stage_cleanup
      return 1
    fi
  fi

  _tmpd="$SCHED_EXT_ROOT/.tmp-$_id-$$"
  rm -rf "$_tmpd"
  if ! mkdir -p "$_tmpd" || ! cp -R "$_EPKG_DIR"/. "$_tmpd"/; then
    rm -rf "$_tmpd"
    [ -n "$_backup" ] && mv "$_backup" "$_dest" 2>/dev/null
    err "复制扩展文件失败，已回滚"
    _ext_stage_cleanup
    return 1
  fi
  if ! mv "$_tmpd" "$_dest"; then
    rm -rf "$_tmpd"
    [ -n "$_backup" ] && mv "$_backup" "$_dest" 2>/dev/null
    err "安装扩展目录失败，已回滚"
    _ext_stage_cleanup
    return 1
  fi
  rm -rf "$_backup"

  _ts=$(date +%s)
  _ext_installed_write "$_id" "$_EPKG_VERSION" "$_EPKG_API" "$_EPKG_KIND" "$_EPKG_SHA" "$_EPKG_SOURCE" "$_ts"
  log "扩展安装: id=$_id version=$_EPKG_VERSION api=$_EPKG_API kind=$_EPKG_KIND source=$_EPKG_SOURCE sha256=$_EPKG_SHA"
  say "已安装扩展: $_id（$_EPKG_NAME）v$_EPKG_VERSION · kind=$_EPKG_KIND · api=$_EPKG_API"
  [ -n "$_EPKG_SHA" ] && say "sha256: $_EPKG_SHA"
  [ -z "$_EPKG_SHA" ] && say "来源: 本地目录 $_EPKG_SOURCE（未记录 sha256）"
  _ext_stage_cleanup
  if reapply_current; then
    say "已重新应用当前模式，扩展立即生效"
  else
    say "提示：切一次模式或重启后生效（sched mode <模式>）"
  fi
  return 0
}

ext_remove_id() {
  local _id=${1:-} _dest
  [ -n "$_id" ] || { err "用法: sched ext remove <id>"; return 2; }
  ext_id_valid "$_id" || { err "非法扩展 id: $_id"; return 2; }
  ensure_dirs || return 1
  _dest="$SCHED_EXT_ROOT/$_id"
  if [ ! -d "$_dest" ] && ! _ext_installed_has "$_id"; then
    err "扩展未安装: $_id"
    return 1
  fi
  if [ -f "$_dest/ext.sh" ]; then
    ext_call "$_id" restore >/dev/null 2>&1 || :
  fi
  rm -rf "$_dest" "$EXT_CONF_ROOT/$_id" "$EXT_STATE_ROOT/$_id" "$EXT_STATE_ROOT/.backup-$_id"
  _ext_installed_remove "$_id"
  log "扩展卸载: id=$_id"
  say "已卸载扩展: $_id（已恢复该扩展基线并清理配置/状态）"
  if reapply_current; then
    say "已按当前模式重新应用（相关功能随扩展移除）"
  fi
  return 0
}

ext_new_skel() {
  local _id=${1:-} _dir=${2:-}
  [ -n "$_id" ] || { err "用法: sched ext new <id> [目录]"; return 2; }
  ext_id_valid "$_id" || { err "非法扩展 id（只允许小写字母/数字/_/-，不以 . 开头，≤32 字符）: $_id"; return 2; }
  [ -n "$_dir" ] || _dir="./fnn-ext-$_id"
  if [ -e "$_dir" ]; then
    err "目标已存在: $_dir"
    return 1
  fi
  mkdir -p "$_dir" || return 1
  cat > "$_dir/ext.conf" <<EOF
# Fnn 扩展声明（字段说明见 docs/ext-api.md）
EXT_ID=$_id
EXT_NAME=$_id
EXT_KIND=thread
EXT_API=1
EXT_VERSION=1.0.0
EXT_MIN_CORE=2.0.0
EXT_DESC=自定义扩展（替换为你的说明）
EOF
  cat > "$_dir/ext.sh" <<'EOF'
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

EXT_ID=${EXT_ID:-myext}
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
EOF
  chmod 755 "$_dir" "$_dir/ext.sh" 2>/dev/null
  say "已生成扩展骨架: $_dir/ext.conf + $_dir/ext.sh"
  say "下一步: 按需修改 EXT_NAME / EXT_KIND / EXT_DESC 与 ext.sh；执行 sched ext check $_dir 校验"
  say "打包（不含 module.prop）: cd $_dir && zip -r ../Fnn-ext-<id>-v<版本>.zip ."
  return 0
}

# ---------------- sched ext 子命令 ----------------
_ext_api_text() {
  cat <<EOF
Fnn 扩展接口（当前核心 $SCHED_VERSION，支持 EXT_API=$EXT_API_SUPPORTED）
扩展目录: $SCHED_EXT_ROOT
用户配置: $EXT_CONF_ROOT/<id>/    运行状态: $EXT_STATE_ROOT/<id>/
扩展类型: thread（线程调度） | mem（内存优化）
ext.conf 字段: EXT_ID EXT_NAME EXT_KIND EXT_API EXT_VERSION EXT_MIN_CORE EXT_DESC
必需函数: ext_apply <mode>
          ext_poll [force]
          ext_status
          ext_json
          ext_cmd <sub...>
          ext_restore
          ext_on_app_change <event> <pkg> <mode>
可选函数: ext_interval（返回轮询间隔秒 1~5）
          ext_detect（sched detect 附加输出）
核心提供: 变量 PLATFORM_ID POLICY_LITTLE POLICY_BIG SCHED_HOME SCHED_ROOT STATE_DIR CONF_DIR
          LOG_FILE SCHED_VERSION EXT_CONF_ROOT EXT_STATE_ROOT EXT_DIR
          函数 getprop write_val read_val read_list log say err ensure_dirs
          guard_record baseline_get detect_cpu_clusters find_gpu
扩展包: zip，自包含、不含 module.prop，命名 Fnn-ext-<id>-v<ver>.zip
安装: sched ext install <zip|目录>    卸载: sched ext remove <id>
校验: sched ext check <zip|目录>     模板: sched ext new <id> [目录]
文档: docs/ext-api.md（中文） / docs/ext-api.en.md（English）
仓库: https://github.com/hao553/Fnn
安全提示: 扩展以 root 运行；只安装可信来源的扩展包；安装时记录 zip 的 sha256 供核对。
EOF
}

_ext_api_json() {
  printf '{"api":%s,"core":"%s","min_core":"%s","kinds":["thread","mem"],"conf_fields":["EXT_ID","EXT_NAME","EXT_KIND","EXT_API","EXT_VERSION","EXT_MIN_CORE","EXT_DESC"],"required_functions":["ext_apply","ext_poll","ext_status","ext_json","ext_cmd","ext_restore","ext_on_app_change"],"optional_functions":["ext_interval","ext_detect"],"ext_root":"%s","conf_root":"%s","state_root":"%s","package_format":"zip (no module.prop)","docs":["docs/ext-api.md","docs/ext-api.en.md"],"repo":"https://github.com/hao553/Fnn"}\n' \
    "$EXT_API_SUPPORTED" "$SCHED_VERSION" "$SCHED_VERSION" \
    "$(json_escape "$SCHED_EXT_ROOT")" "$(json_escape "$EXT_CONF_ROOT")" "$(json_escape "$EXT_STATE_ROOT")"
}

_ext_list() {
  local _i=1 _id _name _kind _ver _api _ok _reason _sha _src _n=0
  ensure_dirs || return 1
  ext_scan
  say "== Fnn 扩展（核心 $SCHED_VERSION · 接口 EXT_API=$EXT_API_SUPPORTED）=="
  say "扩展目录: $SCHED_EXT_ROOT"
  if [ "$EXT_COUNT" = "0" ]; then
    say "已安装扩展: 无"
    say "安装线程调度: sched ext install <Fnn-ext-thread-v1.0.0.zip>"
    say "安装内存优化: sched ext install <Fnn-ext-mem-v1.0.0.zip>"
    say "接口与开发文档: sched ext api（docs/ext-api.md / docs/ext-api.en.md）"
    return 0
  fi
  while [ "$_i" -le "$EXT_COUNT" ]; do
    eval "_id=\$EXT_${_i}_ID; _name=\$EXT_${_i}_NAME; _kind=\$EXT_${_i}_KIND; _ver=\$EXT_${_i}_VERSION; _api=\$EXT_${_i}_API; _ok=\$EXT_${_i}_OK; _reason=\$EXT_${_i}_REASON; _sha=\$EXT_${_i}_SHA; _src=\$EXT_${_i}_SRC"
    _n=$((_n + 1))
    if [ "$_ok" = "1" ]; then
      say "    $_id  $_name  v$_ver  kind=$_kind  api=$_api  [兼容]"
    else
      say "    $_id  $_name  v$_ver  kind=$_kind  api=$_api  [不兼容: $_reason]"
    fi
    [ -n "$_src" ] && say "        来源: $_src"
    [ -n "$_sha" ] && say "        sha256: $_sha"
    _i=$((_i + 1))
  done
  say "已安装扩展: $_n 个"
  say "接口与开发文档: sched ext api（docs/ext-api.md / docs/ext-api.en.md）"
  return 0
}

cmd_ext() {
  local _sub=${1:-list} _arg=${2:-}
  [ $# -gt 0 ] && shift
  ensure_dirs || return 1
  case "$_sub" in
    ''|list|status) _ext_list ;;
    api)
      if [ "${1:-}" = "--json" ]; then _ext_api_json; else _ext_api_text; fi
      return 0 ;;
    check) ext_check_pkg "${1:-}" ;;
    install) ext_install_pkg "${1:-}" ;;
    remove|uninstall) ext_remove_id "${1:-}" ;;
    new) ext_new_skel "${1:-}" "${2:-}" ;;
    help|-h|--help)
      cat <<'EOF'
用法: sched ext <子命令> [参数]
  list | status            列出已安装扩展、版本、接口兼容状态与来源
  install <zip|目录>       安装/升级扩展（解压到 /data/adb/fnn-ext/<id>，不写入模块列表）
  remove <id>              卸载扩展并恢复其基线
  check <zip|目录>         只校验不安装（结构、字段、必需函数、路径安全、版本兼容）
  api [--json]             查看当前核心支持的扩展接口与公开文档信息
  new <id> [目录]          生成最小可运行扩展骨架（ext.conf + ext.sh）
EOF
      return 0 ;;
    *)
      err "未知 ext 子命令: $_sub（可用: list | status | install | remove | check | api | new）"
      return 2 ;;
  esac
}
