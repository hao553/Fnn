#!/system/bin/sh
# Fnn 测试：在临时目录里搭一棵假的 sysfs，配合 mock 命令（getprop/settings/service/dumpsys/pm）
# 直接跑真实脚本，验证三个模式、刷新率、触控、内置调度、恢复基线。
# 用法: sh tests/run-tests.sh        （普通 Linux 的 sh/dash 即可，不需要安卓设备）

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCHED="$ROOT/sched"
TMP=$(mktemp -d /tmp/perf-sched-test.XXXXXX)

PASS=0
FAIL=0

cleanup() {
  # 定时器记录的是 sleep 子进程的 pid，杀掉它，装载它的子 shell 会自行退出
  if [ -f "$TMP/home/state/bench_timer.pid" ]; then
    kill "$(cat "$TMP/home/state/bench_timer.pid" 2>/dev/null)" 2>/dev/null
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT

export SCHED_SYS_ROOT="$TMP/sys"
export SCHED_PROC_ROOT="$TMP/proc"
export SCHED_DEV_ROOT="$TMP/dev"
export SCHED_SDCARD="$TMP/sdcard"
export SCHED_MODULES_DIR="$TMP/modules"
export SCHED_HOME="$TMP/home"
export MOCK_STATE="$TMP/mock-settings"
export MOCK_LOG="$TMP/mock-calls.log"
export PATH="$TMP/bin:$PATH"
export THREAD_TEST_SAMPLE="none=0,0"   # 采样测试钩子：默认零占用、不 sleep；需要时用 THREAD_TEST_SAMPLE="tid=raw,wake" 指定

# v2.0 扩展目录：线程 / 内存为独立扩展，测试时从仓库 ext/ 复制到临时扩展目录
export SCHED_EXT_DIR="$TMP/fnn-ext"
mkdir -p "$SCHED_EXT_DIR"
cp -a "$ROOT/ext/." "$SCHED_EXT_DIR/"
# 备用线程扩展目录：分别测试固定规则模式（THREAD_MODE=rules）与纯自动（不读取规则文件）
mkdir -p "$TMP/ext-rules" "$TMP/ext-norules"
cp -a "$ROOT/ext/." "$TMP/ext-rules/"
cp -a "$ROOT/ext/." "$TMP/ext-norules/"
sed -i 's/^THREAD_MODE=.*/THREAD_MODE="rules"/' "$TMP/ext-rules/thread/profiles/gaming.conf"
sed -i 's/^THREAD_RULES_FILE=.*/THREAD_RULES_FILE="none"/' "$TMP/ext-norules/thread/profiles/gaming.conf"

# ---------------- 断言 ----------------
check_eq() { # 描述 期望 实际
  if [ "$2" = "$3" ]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL %s\n     期望: [%s]\n     实际: [%s]\n' "$1" "$2" "$3"
  fi
}

check_contains() { # 描述 期望子串 文本
  case "$3" in
    *"$2"*) PASS=$((PASS + 1)) ;;
    *)
      FAIL=$((FAIL + 1))
      printf 'FAIL %s\n     期望包含: [%s]\n     实际: [%s]\n' "$1" "$2" "$3"
      ;;
  esac
}

check_not_contains() { # 描述 不应出现的子串 文本
  case "$3" in
    *"$2"*)
      FAIL=$((FAIL + 1))
      printf 'FAIL %s\n     不应包含: [%s]\n     实际: [%s]\n' "$1" "$2" "$3"
      ;;
    *) PASS=$((PASS + 1)) ;;
  esac
}

OUT=""
run() {
  OUT=$(sh "$SCHED" "$@" 2>&1)
  LAST_RC=$?
}
run_alt() { # 备用 profile 目录 命令...
  _ap=$1; shift
  OUT=$(SCHED_EXT_DIR="$_ap" sh "$SCHED" "$@" 2>&1)
  LAST_RC=$?
}

# ---------------- 搭假 sysfs ----------------
P0="$SCHED_SYS_ROOT/devices/system/cpu/cpufreq/policy0"
P6="$SCHED_SYS_ROOT/devices/system/cpu/cpufreq/policy6"
GPU="$SCHED_SYS_ROOT/class/kgsl/kgsl-3d0"

mkdir -p "$P0/schedutil" "$P6/schedutil" "$GPU/devfreq" \
         "$SCHED_SYS_ROOT/class/touch/touch_dev" \
         "$SCHED_SYS_ROOT/devices/soc0" \
         "$SCHED_SYS_ROOT/block/zram0" \
         "$SCHED_SYS_ROOT/block/sda/device" \
         "$TMP/bin" "$TMP/dev" "$TMP/sdcard" "$TMP/modules" "$TMP/proc/sys/vm"

# cpuset（Android cgroup v1 挂载点）：2 大核(6-7) + 6 小核(0-5) 的典型分组
for _g in top-app ui foreground background system-background restricted; do
  mkdir -p "$SCHED_DEV_ROOT/cpuset/$_g"
done
printf '0-7\n' > "$SCHED_DEV_ROOT/cpuset/cpus"
printf '0-7\n' > "$SCHED_DEV_ROOT/cpuset/top-app/cpus"
printf '0-5\n' > "$SCHED_DEV_ROOT/cpuset/ui/cpus"
printf '0-5\n' > "$SCHED_DEV_ROOT/cpuset/foreground/cpus"
printf '0-3\n' > "$SCHED_DEV_ROOT/cpuset/background/cpus"
printf '0-3\n' > "$SCHED_DEV_ROOT/cpuset/system-background/cpus"
printf '0-3\n' > "$SCHED_DEV_ROOT/cpuset/restricted/cpus"

# 存储/内存颗粒厂商（真机 /sys/block/sda/device/{vendor,model}）
printf 'SKhynix\n'        > "$SCHED_SYS_ROOT/block/sda/device/vendor"
printf 'KLUDG4UHDB-B2D1\n' > "$SCHED_SYS_ROOT/block/sda/device/model"

# 小核集群：6×A55，300MHz ~ 1.8GHz
printf '0 1 2 3 4 5\n'                                    > "$P0/related_cpus"
printf '300000\n'                                         > "$P0/cpuinfo_min_freq"
printf '1800000\n'                                        > "$P0/cpuinfo_max_freq"
printf '300000 500000 700000 900000 1100000 1300000 1500000 1700000 1800000\n' > "$P0/scaling_available_frequencies"
printf 'ondemand conservative powersave interactive schedutil performance\n'    > "$P0/scaling_available_governors"
printf 'schedutil\n'                                      > "$P0/scaling_governor"
printf '300000\n'                                         > "$P0/scaling_min_freq"
printf '1800000\n'                                        > "$P0/scaling_max_freq"
printf '5000\n'                                           > "$P0/schedutil/up_rate_limit_us"
printf '10000\n'                                          > "$P0/schedutil/down_rate_limit_us"
printf '1500000\n'                                        > "$P0/schedutil/hispeed_freq"
printf '0\n'                                              > "$P0/schedutil/boost"

# 大核集群：2×A78，500MHz ~ 2.0GHz
printf '6 7\n'                                            > "$P6/related_cpus"
printf '500000\n'                                         > "$P6/cpuinfo_min_freq"
printf '2000000\n'                                        > "$P6/cpuinfo_max_freq"
printf '500000 700000 900000 1100000 1300000 1500000 1700000 1900000 2000000\n' > "$P6/scaling_available_frequencies"
printf 'ondemand conservative powersave interactive schedutil performance\n'    > "$P6/scaling_available_governors"
printf 'schedutil\n'                                      > "$P6/scaling_governor"
printf '500000\n'                                         > "$P6/scaling_min_freq"
printf '2000000\n'                                        > "$P6/scaling_max_freq"
printf '5000\n'                                           > "$P6/schedutil/up_rate_limit_us"
printf '10000\n'                                          > "$P6/schedutil/down_rate_limit_us"
printf '1500000\n'                                        > "$P6/schedutil/hispeed_freq"
printf '0\n'                                              > "$P6/schedutil/boost"

# GPU：Adreno 619，305MHz ~ 700MHz
printf '700000000 590000000 500000000 410000000 400000000 305000000\n' > "$GPU/gpu_available_frequencies"
printf '0\n'                                              > "$GPU/adrenoboost"
printf '0\n'                                              > "$GPU/force_clk_on"
printf '0\n'                                              > "$GPU/force_bus_on"
printf '0\n'                                              > "$GPU/force_rail_on"
printf '305000000 400000000 410000000 500000000 590000000 700000000\n' > "$GPU/devfreq/available_frequencies"
printf 'msm-adreno-tz simple_ondemand performance powersave\n' > "$GPU/devfreq/available_governors"
printf 'msm-adreno-tz\n'                                  > "$GPU/devfreq/governor"
printf '305000000\n'                                      > "$GPU/devfreq/min_freq"
printf '700000000\n'                                      > "$GPU/devfreq/max_freq"

# 触控
printf '0\n' > "$SCHED_SYS_ROOT/class/touch/touch_dev/game_mode"
# 设备型号
printf 'Qualcomm Technologies, Inc. SM4375\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"

# 内存：8GB（MemTotal 7.5 GiB）+ 3GB zram
cat > "$TMP/proc/meminfo" <<'EOF'
MemTotal:        7864320 kB
MemFree:         1200000 kB
MemAvailable:    3400000 kB
Buffers:          100000 kB
Cached:          2200000 kB
SwapTotal:       3145728 kB
SwapFree:        2000000 kB
EOF
printf '3221225472\n' > "$SCHED_SYS_ROOT/block/zram0/disksize"
printf 'lzo-rle [lz4] lz4hc\n' > "$SCHED_SYS_ROOT/block/zram0/comp_algorithm"

# /proc/sys/vm 系统默认值
printf '100\n'  > "$TMP/proc/sys/vm/swappiness"
printf '20\n'   > "$TMP/proc/sys/vm/dirty_ratio"
printf '10\n'   > "$TMP/proc/sys/vm/dirty_background_ratio"
printf '500\n'  > "$TMP/proc/sys/vm/dirty_writeback_centisecs"
printf '3000\n' > "$TMP/proc/sys/vm/dirty_expire_centisecs"
printf '100\n'  > "$TMP/proc/sys/vm/vfs_cache_pressure"

# /proc/stat：自动选核用总 CPU tick 基线（测试通过累加它模拟采样窗口）
printf 'cpu 100000 0 0 100000 0 0 0 0 0 0\n' > "$TMP/proc/stat"

# ---------------- mock 命令 ----------------
cat > "$TMP/bin/getprop" <<'EOF'
#!/bin/sh
case "$1" in
  ro.soc.model) echo "${MOCK_SOC_MODEL:-SM4375}" ;;
  ro.board.platform) echo "${MOCK_BOARD_PLATFORM:-testboard}" ;;
  ro.boot.ddr_manufacturer) echo "SK Hynix" ;;
  ro.product.marketname) echo "Redmi Note 12 5G" ;;
  ro.product.model) echo "22111317C" ;;
  ro.product.brand) echo "Redmi" ;;
  *) echo "" ;;
esac
EOF

cat > "$TMP/bin/settings" <<'EOF'
#!/bin/sh
mkdir -p "$MOCK_STATE"
case "$1" in
  get)    if [ -f "$MOCK_STATE/$3" ]; then cat "$MOCK_STATE/$3"; else echo "null"; fi ;;
  put)    printf '%s' "$4" > "$MOCK_STATE/$3" ;;
  delete) rm -f "$MOCK_STATE/$3" ;;
esac
EOF

cat > "$TMP/bin/service" <<'EOF'
#!/bin/sh
echo "service $*" >> "$MOCK_LOG"
EOF

cat > "$TMP/bin/dumpsys" <<'EOF'
#!/bin/sh
mkdir -p "$MOCK_STATE"
case "$1" in
  SurfaceFlinger)
    cat <<'EOD'
Display modes:
  {id=1, width=1080, height=2400, fps=60.000}
  {id=2, width=1080, height=2400, fps=90.000}
  {id=3, width=1080, height=2400, fps=120.000}
EOD
    ;;
  activity)
    _fg=$(cat "$MOCK_STATE/foreground" 2>/dev/null)
    [ -n "$_fg" ] || _fg="com.android.launcher3"
    echo "mResumedActivity: ActivityRecord{1a2b3c u0 $_fg/.MainActivity t1}"
    ;;
  window)
    _fg=$(cat "$MOCK_STATE/foreground" 2>/dev/null)
    [ -n "$_fg" ] || _fg="com.android.launcher3"
    echo "  mCurrentFocus=Window{4d5e6f u0 $_fg/$_fg.MainActivity}"
    ;;
esac
EOF

cat > "$TMP/bin/pm" <<'EOF'
#!/bin/sh
echo "pm $*" >> "$MOCK_LOG"
case "$*" in
  *"list packages -3"*)
    printf 'package:com.example.game\npackage:com.example.json\npackage:com.tencent.mm\n'
    ;;
  *)
    echo "package:com.android.settings"
    ;;
esac
EOF

cat > "$TMP/bin/app_process" <<'EOF'
#!/bin/sh
# mock app_process：模拟 com.pfs.AppLabels 通过 stdin 批量输出 "包名<TAB>应用名"
echo "app_process" >> "$MOCK_LOG"
[ "$2" = "com.pfs.AppLabels" ] || exit 1
_mock_label() {
  case "$1" in
    com.example.game) printf '%s' "示例游戏" ;;
    com.example.json) printf '%s' "JSON 工具" ;;
    com.tencent.mm)   printf '%s' "微信" ;;
    *)                printf '%s' "" ;;
  esac
}
if [ "$#" -gt 2 ]; then
  shift 2
  for _p in "$@"; do printf '%s\t%s\n' "$_p" "$(_mock_label "$_p")"; done
else
  while IFS= read -r _p; do
    [ -n "$_p" ] || continue
    printf '%s\t%s\n' "$_p" "$(_mock_label "$_p")"
  done
fi
EOF

cat > "$TMP/bin/pidof" <<'EOF'
#!/bin/sh
for _n in "$@"; do
  [ -f "$MOCK_STATE/pids_$_n" ] && cat "$MOCK_STATE/pids_$_n"
done
exit 0
EOF

cat > "$TMP/bin/taskset" <<'EOF'
#!/bin/sh
echo "taskset $*" >> "$MOCK_LOG"
[ "$1" = "-p" ] || exit 2
_mask=$2
_tid=$3
case "$_mask" in ''|*[!0-9a-fA-F]*) echo "bad mask: $_mask" >&2; exit 1 ;; esac
case "$_tid" in ''|*[!0-9]*) echo "bad tid: $_tid" >&2; exit 1 ;; esac
mkdir -p "$MOCK_STATE/affinity"
printf '%s\n' "$_mask" > "$MOCK_STATE/affinity/$_tid"
EOF

chmod +x "$TMP/bin/"*

# 模拟使命召唤手游进程及其线程（UnityMain / UnityGfxDeviceW / Worker Thread / Thread-122 / binder）
setup_game_proc() {
  mkdir -p "$TMP/proc/4242/task/4242" "$TMP/proc/4242/task/4243" \
           "$TMP/proc/4242/task/4244" "$TMP/proc/4242/task/4245" \
           "$TMP/proc/4242/task/4247"
  for _t in 4242 4243 4244 4245 4247; do
    mkdir -p "$TMP/proc/$_t"
  done
  printf 'UnityMain\n'        > "$TMP/proc/4242/task/4242/comm"
  printf 'UnityGfxDeviceW\n'  > "$TMP/proc/4242/task/4243/comm"
  printf 'Worker Thread\n'    > "$TMP/proc/4242/task/4244/comm"
  printf 'Thread-122\n'       > "$TMP/proc/4242/task/4245/comm"
  printf 'binder:4242_1\n'    > "$TMP/proc/4242/task/4247/comm"
  for _t in 4242 4243 4244 4245 4247; do
    printf '%s (thread) S 1 1 0 0 0 0 0 0 0 0 %s %s 0 0 0\n' "$_t" 0 0 > "$TMP/proc/4242/task/$_t/stat"
  done
  mkdir -p "$MOCK_STATE"
  printf '4242' > "$MOCK_STATE/pids_com.tencent.tmgp.cod"
  printf 'com.tencent.tmgp.cod' > "$MOCK_STATE/foreground"
}

teardown_game_proc() {
  rm -f "$MOCK_STATE/pids_com.tencent.tmgp.cod"
  rm -rf "$TMP/proc/4242" "$TMP/proc/4243" "$TMP/proc/4244" "$TMP/proc/4245" "$TMP/proc/4246" "$TMP/proc/4247"
  printf 'com.android.launcher3' > "$MOCK_STATE/foreground"
}

# 自动选核用的伪前台 App（com.example.game，pid 5000）
set_auto_thread() { # tid 线程名 utime stime
  mkdir -p "$TMP/proc/5000/task/$1" "$TMP/proc/$1"
  printf '%s\n' "$2" > "$TMP/proc/5000/task/$1/comm"
  printf '%s (%s) S 1 1 0 0 0 0 0 0 0 0 %s %s 0 0 0\n' "$1" "$2" "$3" "$4" > "$TMP/proc/5000/task/$1/stat"
}
mock_total() { # 写入 /proc/stat 总 tick（sum 前 8 项 = 参数）
  printf 'cpu %s 0 0 %s 0 0 0 0 0 0\n' "$1" 0 > "$TMP/proc/stat"
}
setup_auto_proc() {
  mkdir -p "$TMP/proc/5000" "$MOCK_STATE"
  rm -rf "$TMP/proc/5000" "$TMP/proc"/[0-9]*
  mkdir -p "$TMP/proc/5000"
  set_auto_thread 5000 "UnityMain" 0 0
  set_auto_thread 5001 "Worker Thread" 0 0
  set_auto_thread 5002 "RenderThread" 0 0
  set_auto_thread 5003 "Mystery" 0 0
  printf '5000' > "$MOCK_STATE/pids_com.example.game"
  printf 'com.example.game' > "$MOCK_STATE/foreground"
}
teardown_auto_proc() {
  rm -f "$MOCK_STATE/pids_com.example.game"
  rm -rf "$TMP/proc/5000" "$TMP/proc/5000" "$TMP/proc/5001" "$TMP/proc/5002" "$TMP/proc/5003" "$TMP/proc/5004"
  printf 'com.android.launcher3' > "$MOCK_STATE/foreground"
}

# ================= 用例 =================
# 测试默认打开内置线程调度（出厂默认是关；13e 单独验证默认关与开关行为）
mkdir -p "$SCHED_HOME/state/ext/thread"
printf '1' > "$SCHED_HOME/state/ext/thread/thread_engine"

# ---- 1. normal ----
run mode normal
check_eq "normal 退出码" 0 "$LAST_RC"
check_eq "normal policy0 governor" schedutil "$(cat "$P0/scaling_governor")"
check_eq "normal policy0 min(15%→700000)" 700000 "$(cat "$P0/scaling_min_freq")"
check_eq "normal policy0 max(100%→1800000)" 1800000 "$(cat "$P0/scaling_max_freq")"
check_eq "normal policy6 min(20%→900000)" 900000 "$(cat "$P6/scaling_min_freq")"
check_eq "normal policy6 max(94%→1900000)" 1900000 "$(cat "$P6/scaling_max_freq")"
check_eq "normal gpu governor" msm-adreno-tz "$(cat "$GPU/devfreq/governor")"
check_eq "normal gpu min(显式 400MHz→400000000)" 400000000 "$(cat "$GPU/devfreq/min_freq")"
check_eq "normal gpu max(显式 700MHz→700000000)" 700000000 "$(cat "$GPU/devfreq/max_freq")"
check_eq "normal 刷新率 peak=120" 120 "$(cat "$MOCK_STATE/peak_refresh_rate")"
check_eq "normal 刷新率 min=120" 120 "$(cat "$MOCK_STATE/min_refresh_rate")"
check_contains "normal SurfaceFlinger 切最高模式 id=3" "1035 i32 3" "$(tail -1 "$MOCK_LOG")"
check_eq "normal 触控默认" 0 "$(cat "$SCHED_SYS_ROOT/class/touch/touch_dev/game_mode")"
check_contains "normal 摘要含模式" "普通模式" "$OUT"
# normal 不动 vm 参数（保持系统默认）
check_eq "normal swappiness 保持默认" 100 "$(cat "$TMP/proc/sys/vm/swappiness")"
check_eq "normal dirty_ratio 保持默认" 20 "$(cat "$TMP/proc/sys/vm/dirty_ratio")"
check_contains "normal 摘要内存参数=保持默认" "内存调度: 保持系统默认" "$OUT"
# normal 不启用线程亲和性：cpuset 保持系统原值
check_eq "normal 不动 cpuset(top-app 保持 0-7)" "0-7" "$(cat "$SCHED_DEV_ROOT/cpuset/top-app/cpus")"
check_eq "normal 不改 cpuset(background 保持 0-3)" "0-3" "$(cat "$SCHED_DEV_ROOT/cpuset/background/cpus")"

# ---- 1b. GPU 频点匹配规则：down=不超过目标的最高档，up=不低于目标的最低档 ----
gpu_pick() { # 频点表 目标Hz up|down
  SCHED_HOME="$TMP/gpu-pick-home" sh -c '. "$1/lib/common.sh" 2>/dev/null; . "$1/lib/gpu.sh"; pick_gpu_mhz "$2" "$3" "$4"' _ "$ROOT" "$1" "$2" "$3"
}
_gl="305000000 400000000 410000000 500000000 590000000 700000000"
check_eq "gpu pick 650MHz→590000000(不超过)" 590000000 "$(gpu_pick "$_gl" 650000000 down)"
check_eq "gpu pick 700MHz 精确→700000000" 700000000 "$(gpu_pick "$_gl" 700000000 down)"
check_eq "gpu pick 800MHz→700000000" 700000000 "$(gpu_pick "$_gl" 800000000 down)"
check_eq "gpu pick 150MHz→最低档 305000000" 305000000 "$(gpu_pick "$_gl" 150000000 down)"
check_eq "gpu pick up 650MHz→700000000" 700000000 "$(gpu_pick "$_gl" 650000000 up)"
check_eq "gpu pick up 305MHz→305000000" 305000000 "$(gpu_pick "$_gl" 305000000 up)"

# ---- 1c. cpuset CPU 表达式解析 ----
cpuset_pick() { # 表达式
  SCHED_HOME="$TMP/cpuset-pick-home" sh -c '. "$1/lib/common.sh" 2>/dev/null; . "$1/lib/cpu.sh"; . "$1/ext/thread/lib/cpuset.sh"; cpuset_clusters; cpuset_resolve "$2"' _ "$ROOT" "$1"
}
check_eq "cpuset 解析 big→6-7" "6-7" "$(cpuset_pick big)"
check_eq "cpuset 解析 little→0-5" "0-5" "$(cpuset_pick little)"
check_eq "cpuset 解析 little:0-3→0-3" "0-3" "$(cpuset_pick little:0-3)"
check_eq "cpuset 解析 little:4-5→4-5" "4-5" "$(cpuset_pick little:4-5)"
check_eq "cpuset 解析 little:2→2" "2" "$(cpuset_pick little:2)"
check_eq "cpuset 解析 big:0→6" "6" "$(cpuset_pick big:0)"
check_eq "cpuset 解析 big,little:0-3→0-3,6-7" "0-3,6-7" "$(cpuset_pick big,little:0-3)"
check_eq "cpuset 解析 显式 0-3,6-7" "0-3,6-7" "$(cpuset_pick 0-3,6-7)"
check_eq "cpuset 解析 all→0-7" "0-7" "$(cpuset_pick all)"
check_eq "cpuset 解析 非法表达式失败" "1" "$(cpuset_pick little:9-9 >/dev/null 2>&1; echo $?)"

# ---- 3b. powersave（省电模式）----
run mode powersave
check_eq "powersave 退出码" 0 "$LAST_RC"
check_eq "powersave policy0 governor" schedutil "$(cat "$P0/scaling_governor")"
check_eq "powersave policy0 min(0%→300000)" 300000 "$(cat "$P0/scaling_min_freq")"
check_eq "powersave policy0 max(54%→1100000)" 1100000 "$(cat "$P0/scaling_max_freq")"
check_eq "powersave policy6 min(0%→500000)" 500000 "$(cat "$P6/scaling_min_freq")"
check_eq "powersave policy6 max(54%→1300000)" 1300000 "$(cat "$P6/scaling_max_freq")"
check_eq "powersave schedutil up=2000" 2000 "$(cat "$P0/schedutil/up_rate_limit_us")"
check_eq "powersave schedutil down=5000" 5000 "$(cat "$P0/schedutil/down_rate_limit_us")"
check_eq "powersave schedutil hispeed 小核(50%→1100000)" 1100000 "$(cat "$P0/schedutil/hispeed_freq")"
check_eq "powersave schedutil hispeed 大核(50%→1300000)" 1300000 "$(cat "$P6/schedutil/hispeed_freq")"
check_eq "powersave schedutil boost=0" 0 "$(cat "$P6/schedutil/boost")"
check_eq "powersave gpu min=305000000" 305000000 "$(cat "$GPU/devfreq/min_freq")"
check_eq "powersave gpu max(410MHz→410000000)" 410000000 "$(cat "$GPU/devfreq/max_freq")"
check_eq "powersave adrenoboost=0" 0 "$(cat "$GPU/adrenoboost")"
check_eq "powersave 刷新率 peak=60" 60 "$(cat "$MOCK_STATE/peak_refresh_rate")"
check_eq "powersave 刷新率 min=60" 60 "$(cat "$MOCK_STATE/min_refresh_rate")"
check_contains "powersave SurfaceFlinger 切 60Hz 模式 id=1" "1035 i32 1" "$(tail -1 "$MOCK_LOG")"
check_eq "powersave 触控默认" 0 "$(cat "$SCHED_SYS_ROOT/class/touch/touch_dev/game_mode")"
check_contains "powersave 摘要含模式" "省电模式" "$OUT"
check_eq "powersave swappiness 回到默认" 100 "$(cat "$TMP/proc/sys/vm/swappiness")"
check_eq "powersave vfs_cache_pressure 回到默认" 100 "$(cat "$TMP/proc/sys/vm/vfs_cache_pressure")"
check_eq "powersave 不启用 cpuset(top-app 仍 0-7)" "0-7" "$(cat "$SCHED_DEV_ROOT/cpuset/top-app/cpus")"
run mode normal

# ---- 2. gaming ----
run mode gaming
check_eq "gaming 退出码" 0 "$LAST_RC"
check_eq "gaming policy0 governor" schedutil "$(cat "$P0/scaling_governor")"
check_eq "gaming policy0 min(80%→1500000)" 1500000 "$(cat "$P0/scaling_min_freq")"
check_eq "gaming policy0 max(100%→1800000)" 1800000 "$(cat "$P0/scaling_max_freq")"
check_eq "gaming policy6 min(93%→1900000)" 1900000 "$(cat "$P6/scaling_min_freq")"
check_eq "gaming policy6 max(100%→2000000)" 2000000 "$(cat "$P6/scaling_max_freq")"
check_eq "gaming schedutil up=500" 500 "$(cat "$P0/schedutil/up_rate_limit_us")"
check_eq "gaming schedutil down=20000" 20000 "$(cat "$P0/schedutil/down_rate_limit_us")"
check_eq "gaming schedutil hispeed 小核(100%→1800000)" 1800000 "$(cat "$P0/schedutil/hispeed_freq")"
check_eq "gaming schedutil hispeed 大核(100%→2000000)" 2000000 "$(cat "$P6/schedutil/hispeed_freq")"
check_eq "gaming schedutil boost=1" 1 "$(cat "$P6/schedutil/boost")"
check_eq "gaming gpu min(显式490MHz→500000000 最近档)" 500000000 "$(cat "$GPU/devfreq/min_freq")"
check_eq "gaming gpu max=700000000" 700000000 "$(cat "$GPU/devfreq/max_freq")"
check_eq "gaming adrenoboost=2" 2 "$(cat "$GPU/adrenoboost")"
check_eq "gaming 触控游戏模式=1" 1 "$(cat "$SCHED_SYS_ROOT/class/touch/touch_dev/game_mode")"
check_contains "gaming 摘要含模式" "游戏模式" "$OUT"
# gaming 内存轻量微调
check_eq "gaming swappiness=60" 60 "$(cat "$TMP/proc/sys/vm/swappiness")"
check_eq "gaming dirty_ratio=15" 15 "$(cat "$TMP/proc/sys/vm/dirty_ratio")"
check_eq "gaming dirty_background_ratio=5" 5 "$(cat "$TMP/proc/sys/vm/dirty_background_ratio")"
check_eq "gaming dirty_writeback_centisecs=300" 300 "$(cat "$TMP/proc/sys/vm/dirty_writeback_centisecs")"
check_eq "gaming dirty_expire_centisecs=2000" 2000 "$(cat "$TMP/proc/sys/vm/dirty_expire_centisecs")"
check_eq "gaming vfs_cache_pressure=120" 120 "$(cat "$TMP/proc/sys/vm/vfs_cache_pressure")"
check_contains "gaming 摘要含内存调度" "VM_SWAPPINESS=60" "$OUT"
# 线程亲和性：大核跑前台重负载，小核 4 个跑前台、2 个跑后台
check_eq "gaming cpuset top-app=0-7（线程规则启用，放开 top-app）" "0-7" "$(cat "$SCHED_DEV_ROOT/cpuset/top-app/cpus")"
check_eq "gaming cpuset ui=0-3" "0-3" "$(cat "$SCHED_DEV_ROOT/cpuset/ui/cpus")"
check_eq "gaming cpuset foreground=0-3（4 小核）" "0-3" "$(cat "$SCHED_DEV_ROOT/cpuset/foreground/cpus")"
check_eq "gaming cpuset background=4-5（2 小核）" "4-5" "$(cat "$SCHED_DEV_ROOT/cpuset/background/cpus")"
check_eq "gaming cpuset system-background=4-5" "4-5" "$(cat "$SCHED_DEV_ROOT/cpuset/system-background/cpus")"
check_eq "gaming cpuset restricted=4-5" "4-5" "$(cat "$SCHED_DEV_ROOT/cpuset/restricted/cpus")"
check_eq "gaming cpuset 根节点不动(0-7)" "0-7" "$(cat "$SCHED_DEV_ROOT/cpuset/cpus")"
check_eq "gaming cpuset 基线已保存" "1" "$([ -s "$SCHED_HOME/state/ext/thread/cpuset_baseline" ] && echo 1 || echo 0)"
check_contains "gaming 摘要含线程亲和性" "线程亲和性: top-app=0-7" "$OUT"
check_contains "gaming 摘要含 foreground=0-3" "foreground=0-3" "$OUT"
check_contains "gaming 摘要含线程调度" "线程调度: 已启用（自动选核 / 4 条固定规则 · 前台 未识别，当前绑定 0 个线程）" "$OUT"

# ---- 2b. 线程规则：按线程名绑核（UnityMain 独占大核7、UnityGfxDeviceW 独占大核6、其余小核） ----
setup_game_proc
run mode gaming
check_eq "线程规则: 退出码" 0 "$LAST_RC"
check_eq "线程规则: UnityMain→大核7(80)" "80" "$(cat "$MOCK_STATE/affinity/4242")"
check_eq "线程规则: UnityGfxDeviceW→大核6(40)" "40" "$(cat "$MOCK_STATE/affinity/4243")"
check_eq "线程规则: Worker Thread→小核(3f)" "3f" "$(cat "$MOCK_STATE/affinity/4244")"
check_eq "线程规则: Thread-122→小核(3f)" "3f" "$(cat "$MOCK_STATE/affinity/4245")"
check_eq "线程规则: binder→全核(ff)" "ff" "$(cat "$MOCK_STATE/affinity/4247")"
check_contains "线程规则: 状态记录 UnityMain" "4242|80|UnityMain" "$(cat "$SCHED_HOME/state/ext/thread/thread_applied")"
check_contains "线程规则: 状态记录 UnityGfxDeviceW" "4243|40|UnityGfxDeviceW" "$(cat "$SCHED_HOME/state/ext/thread/thread_applied")"
check_contains "线程规则: 状态记录 Worker Thread" "4244|3f|Worker Thread" "$(cat "$SCHED_HOME/state/ext/thread/thread_applied")"
check_contains "线程规则: 状态记录 binder" "4247|ff|binder:4242_1" "$(cat "$SCHED_HOME/state/ext/thread/thread_applied")"
check_eq "线程规则: 状态文件 5 行" 5 "$(wc -l < "$SCHED_HOME/state/ext/thread/thread_applied" | tr -d ' ')"
check_contains "线程规则: 摘要显示已绑定 5 个" "线程调度: 已启用（自动选核 / 4 条固定规则 · 前台 com.tencent.tmgp.cod，当前绑定 5 个线程）" "$OUT"
run thread
check_eq "thread 命令退出码" 0 "$LAST_RC"
check_contains "thread 输出已启用" "状态: 已启用（当前模式 gaming）" "$OUT"
check_contains "thread 输出规则 4 条" "规则 (4):" "$OUT"
check_contains "thread 输出 UnityMain 规则" "com.tencent.tmgp.cod{UnityMain} = 7 (mask 80)" "$OUT"
check_contains "thread 输出 UnityGfxDeviceW 规则" "com.tencent.tmgp.cod{UnityGfxDeviceW} = 6 (mask 40)" "$OUT"
check_contains "thread 输出 binder 规则" "com.tencent.tmgp.cod{binder:*} = all (mask ff)" "$OUT"
check_contains "thread 输出默认规则" "com.tencent.tmgp.cod = little (mask 3f)" "$OUT"
check_contains "thread 输出目标进程" "目标进程: 4242" "$OUT"
check_contains "thread 输出已绑定 5 个线程" "已绑定线程 (5):" "$OUT"
check_contains "thread 输出绑定明细 UnityMain" "tid=4242  mask=80  UnityMain" "$OUT"
check_contains "thread 输出绑定明细 UnityGfxDeviceW" "tid=4243  mask=40  UnityGfxDeviceW" "$OUT"
check_contains "thread 输出绑定明细 binder" "tid=4247  mask=ff  binder:4242_1" "$OUT"
run json
check_contains "json 线程规则已启用" '"thread":{"enabled":true' "$OUT"
check_contains "json 线程规则计数" '"mode":"auto","path":"' "$OUT"
check_contains "json 线程规则计数2" '"rules":4,"apps":["com.tencent.tmgp.cod"],"applied":5,"target":"com.tencent.tmgp.cod","compile":null}' "$OUT"
check_contains "json 线程规则激活时 cpuset top-app=0-7" '"cpuset":{"top-app":"0-7"' "$OUT"

# 用户覆盖：conf/threads.conf 优先，线程名支持通配符
cat > "$SCHED_HOME/conf/ext/thread/threads.conf" <<'EOF'
com.tencent.tmgp.cod{Unity*}=big
com.tencent.tmgp.cod=little
EOF
run mode gaming
check_eq "线程规则覆盖: 退出码" 0 "$LAST_RC"
check_eq "线程规则覆盖: 通配符 UnityMain→c0" "c0" "$(cat "$MOCK_STATE/affinity/4242")"
check_eq "线程规则覆盖: 通配符 UnityGfxDeviceW→c0" "c0" "$(cat "$MOCK_STATE/affinity/4243")"
check_eq "线程规则覆盖: 其它线程→3f" "3f" "$(cat "$MOCK_STATE/affinity/4244")"
check_eq "线程规则覆盖: binder 落默认规则 3f" "3f" "$(cat "$MOCK_STATE/affinity/4247")"
run thread
check_contains "线程规则覆盖: 使用 conf/threads.conf" "规则文件: $SCHED_HOME/conf/ext/thread/threads.conf" "$OUT"
check_contains "线程规则覆盖: 规则 2 条" "规则 (2):" "$OUT"
check_contains "线程规则覆盖: 显示通配符规则" "com.tencent.tmgp.cod{Unity*} = big (mask c0)" "$OUT"
rm -f "$SCHED_HOME/conf/ext/thread/threads.conf"

run mode normal
check_not_contains "离开 gaming: 摘要不再出现线程调度" "线程调度:" "$OUT"
check_eq "离开 gaming: UnityMain 恢复 ff" "ff" "$(cat "$MOCK_STATE/affinity/4242")"
check_eq "离开 gaming: UnityGfxDeviceW 恢复 ff" "ff" "$(cat "$MOCK_STATE/affinity/4243")"
check_eq "离开 gaming: Worker Thread 恢复 ff" "ff" "$(cat "$MOCK_STATE/affinity/4244")"
check_eq "离开 gaming: binder 恢复 ff" "ff" "$(cat "$MOCK_STATE/affinity/4247")"
check_eq "离开 gaming: 清理 thread_applied" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_applied" ] && echo 1 || echo 0)"
check_eq "离开 gaming: 清理 thread_active" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_active" ] && echo 1 || echo 0)"
teardown_game_proc

# 运行时发现新线程（守护进程轮询路径见第 11 节）；这里验证无游戏进程时不报错
run mode gaming
check_eq "无游戏进程: gaming 退出码" 0 "$LAST_RC"
check_contains "无游戏进程: 摘要规则启用但绑定 0 个" "当前绑定 0 个线程" "$OUT"
run mode normal

# ---- 2c. 自动选核（v1.2.2 两级分级：小核簇 vs 共享大核池，无中核）----
tn() { THREAD_NOW=$((THREAD_NOW + ${1:-1})); export THREAD_NOW; }
run_fake() { _fs=$1; shift; OUT=$(THREAD_TEST_SAMPLE="$_fs" sh "$SCHED" "$@" 2>&1); LAST_RC=$?; }
run_alt_fake() { _ap=$1; _fs=$2; shift 2; OUT=$(THREAD_TEST_SAMPLE="$_fs" SCHED_EXT_DIR="$_ap" sh "$SCHED" "$@" 2>&1); LAST_RC=$?; }

setup_auto_proc
mock_total 200000
export THREAD_NOW=1700000000
run_fake "5003=0,0" mode gaming
check_eq "auto: 退出码" 0 "$LAST_RC"
check_contains "auto: 摘要自动选核" "线程调度: 已启用（自动选核 / 4 条固定规则 · 前台 com.example.game，当前绑定 4 个线程）" "$OUT"
# 关键线程即时共享大核池 c0（不审核、不等确认）
check_eq "auto 关键: UnityMain(MAIN) 即时共享大核 c0" "c0" "$(cat "$MOCK_STATE/affinity/5000")"
check_eq "auto 关键: RenderThread(RENDER) 即时共享大核 c0" "c0" "$(cat "$MOCK_STATE/affinity/5002")"
# 小核分两组：前台 WORK → 小核前 4 核 [0-3]=0f；未知观察 low → 也落前台小核 [0-3]
check_eq "auto 小核: Worker(WORK) 前台小核[0-3](f)" "f" "$(cat "$MOCK_STATE/affinity/5001")"
check_eq "auto 未知: Mystery 观察 small → 前台小核[0-3](f)" "f" "$(cat "$MOCK_STATE/affinity/5003")"
check_eq "auto 观察记录: 5003 small" "5003|Mystery|small" "$(grep '^5003|' "$SCHED_HOME/state/ext/thread/thread_obs" 2>/dev/null)"
run thread
check_eq "auto thread 退出码" 0 "$LAST_RC"
check_contains "auto thread 模式行" "模式: 自动选核" "$OUT"
check_contains "auto thread 两级分级说明" "两级分级（小核簇 vs 共享大核池，无中核）" "$OUT"
check_contains "auto thread 短窗参数" "短窗 500ms" "$OUT"
check_contains "auto thread 观察参数" "未知观察 2000ms/250ms（峰值≥60%/均值≥30%）" "$OUT"
check_contains "auto thread 尖峰参数" "尖峰≥60% 或唤醒≥20/窗×1 → 临时共享大核" "$OUT"
check_contains "auto thread 数值行" "大核共享池: CPU 7 6 (mask c0)" "$OUT"
check_contains "auto thread 小核分组行" "小核分组: 前台工作 CPU 0 1 2 3 (mask f) · 后台/低优 CPU 4 5 (mask 30)" "$OUT"
check_contains "auto thread 引擎特征" "引擎特征: Unity（游戏共享池 c3，动态上限 2）" "$OUT"
check_contains "auto thread 前台" "前台: com.example.game" "$OUT"
check_contains "auto thread 目标进程" "目标进程: 5000" "$OUT"
check_contains "auto thread 状态记录" "tid=5000  mask=c0  UnityMain" "$OUT"
check_contains "auto thread 状态记录2" "tid=5002  mask=c0  RenderThread" "$OUT"
check_not_contains "auto thread 采样展示不串字段" "UnityMain|" "$OUT"
run json
check_contains "auto json mode/target" '"mode":"auto"' "$OUT"
check_contains "auto json target" '"target":"com.example.game"' "$OUT"
if command -v python3 >/dev/null 2>&1; then
  _auto_json_ok=$(printf '%s' "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); t=d["thread"]; assert t["enabled"] is True and t["mode"]=="auto" and t["target"]=="com.example.game" and t["applied"]==4 and t["rules"]==4; print("ok")' 2>/dev/null)
  check_eq "auto json 可被标准解析器解析" ok "$_auto_json_ok"
fi

# 新线程：首次出现即完成观察并绑定（不钉小核等确认；观察期不写 affinity 由后续样本落定）
mock_total 201600
set_auto_thread 5004 "LateThread" 0 0
run_fake "5004=0,0" thread apply
check_eq "auto 新线程: 观察 low → 立即落前台小核(f)" "f" "$(cat "$MOCK_STATE/affinity/5004" 2>/dev/null)"
check_eq "auto 新线程: UnityMain 不变(c0)" "c0" "$(cat "$MOCK_STATE/affinity/5000")"
check_eq "auto 新线程: 观察记录 5004 small" "5004|LateThread|small" "$(grep '^5004|' "$SCHED_HOME/state/ext/thread/thread_obs" 2>/dev/null)"

# 未知线程观察：峰值≥60% → 共享大核（不再依赖均值 35% 门槛）
mock_total 203200
set_auto_thread 5005 "Heavy" 0 0
run_fake "5005=80,3" thread apply
check_eq "观察: 峰值≥60% → 共享大核 c0" "c0" "$(cat "$MOCK_STATE/affinity/5005")"
check_eq "观察记录: 5005 big" "5005|Heavy|big" "$(grep '^5005|' "$SCHED_HOME/state/ext/thread/thread_obs" 2>/dev/null)"
mock_total 204800
set_auto_thread 5006 "MidThread" 0 0
run_fake "5006=35,2" thread apply
check_eq "观察: 均值≥30% → 共享大核 c0" "c0" "$(cat "$MOCK_STATE/affinity/5006")"
check_eq "观察记录: 5006 big" "5006|MidThread|big" "$(grep '^5006|' "$SCHED_HOME/state/ext/thread/thread_obs" 2>/dev/null)"
# 已分类线程不重审：之后低载也保持观察分类结果
mock_total 206400; run_fake "5005=0,0;5006=0,0" thread apply
check_eq "已分类 big 不重审: 5005 仍 c0" "c0" "$(cat "$MOCK_STATE/affinity/5005")"
check_eq "已分类 big 不重审: 5006 仍 c0" "c0" "$(cat "$MOCK_STATE/affinity/5006")"

# 已分类 small 不重审：连续均值 50%（旧逻辑会升）但峰值未达尖峰门槛 → 保持小核
mock_total 208000; run_fake "5003=50,5" thread apply
mock_total 209600; run_fake "5003=50,5" thread apply
mock_total 211200; run_fake "5003=50,5" thread apply
check_eq "已分类 small 不重审: 均值50%仍前台小核(f)" "f" "$(cat "$MOCK_STATE/affinity/5003")"
check_eq "已分类 small 记录保持" "5003|Mystery|small" "$(grep '^5003|' "$SCHED_HOME/state/ext/thread/thread_obs" 2>/dev/null)"

# 短时尖峰补漏：UNKNOWN-small 单窗峰值≥60% → 临时共享大核 c0（单窗即生效）
mock_total 212800; run_fake "5003=70,2" thread apply
check_eq "尖峰: UNKNOWN-small 单窗峰值70% → 临时 c0" "c0" "$(cat "$MOCK_STATE/affinity/5003")"
# WORK 走唤醒次数路径：峰值仅 15% 但唤醒 30/窗 ≥ 20 → 临时共享大核
mock_total 214400; run_fake "5001=15,30" thread apply
check_eq "尖峰: WORK 唤醒≥20/窗 → 临时 c0" "c0" "$(cat "$MOCK_STATE/affinity/5001")"
# 低载回落：连续 2 窗低载且冷却 3s 到期才收回；冷却期内保持
mock_total 216000; run_fake "5003=2,0" thread apply
check_eq "回落1窗: 5003 仍 c0" "c0" "$(cat "$MOCK_STATE/affinity/5003")"
tn 3
mock_total 217600; run_fake "5003=2,0" thread apply
check_eq "回落2窗+冷却到期: 5003 收回前台小核(f)" "f" "$(cat "$MOCK_STATE/affinity/5003")"

# LOW（AudioTrack/AGC/GC/binder 等）：即使峰值高、唤醒高也不升大核，固定后台小核 [4-5]=30
mock_total 219200
set_auto_thread 5011 "AudioTrack" 0 0
run_fake "5011=95,100" thread apply
mock_total 220800; run_fake "5011=95,100" thread apply
check_eq "LOW: AudioTrack 高尖峰也不升大核(30)" "30" "$(cat "$MOCK_STATE/affinity/5011")"
check_eq "LOW: 不生成观察记录" 0 "$(grep -c '^5011|' "$SCHED_HOME/state/ext/thread/thread_obs" 2>/dev/null || true)"

# 尖峰名额上限：Unity 游戏放宽到 2 个；3 个 WORK 同时尖峰只升分数最高的 2 个
setup_auto_proc
mock_total 230000
export THREAD_NOW=1700001000
run_fake "none=0,0" mode gaming
set_auto_thread 5007 "WorkerAlpha" 0 0
set_auto_thread 5008 "WorkerBeta" 0 0
mock_total 231600; run_fake "5001=80,2;5007=70,2;5008=90,2" thread apply
_mk_big=0
for _t in 5001 5007 5008; do [ "$(cat "$MOCK_STATE/affinity/$_t" 2>/dev/null)" = "c0" ] && _mk_big=$((_mk_big + 1)); done
check_eq "尖峰名额: 3 个 WORK 尖峰只升 2 个（Unity 上限 2）" 2 "$_mk_big"
check_eq "尖峰名额: 分数最高 WorkerBeta(90%) 入选 c0" "c0" "$(cat "$MOCK_STATE/affinity/5008")"
check_eq "尖峰名额: WorkerAlpha(70%) 落选保持 f" "f" "$(cat "$MOCK_STATE/affinity/5007")"
check_eq "尖峰名额: Worker(80%) 入选 c0" "c0" "$(cat "$MOCK_STATE/affinity/5001")"

# 短命未分类线程：stat 不存在 → gone，不写分类
_short_out=$(SCHED_ROOT="$ROOT" sh -c '. "$SCHED_ROOT/lib/common.sh" 2>/dev/null; . "$SCHED_ROOT/lib/cpu.sh"; . "$SCHED_ROOT/ext/thread/lib/cpuset.sh"; . "$SCHED_ROOT/ext/thread/lib/threads.sh"; thread_auto_prepare_masks; TH_CUR_PID_5999=5000; TH_ACTIVE_OBS_MS=2000; TH_ACTIVE_OBS_SAMPLE_MS=250; thread_observe_unknown 5999; printf "%s" "$TH_OBS_RESULT_5999"' 2>/dev/null)
check_eq "短命线程观察: stat 不存在 → gone 不分类" "gone" "$_short_out"

# 切到桌面：全部恢复全核并清理采样/绑定/待确认/观察记录
printf 'com.android.launcher3' > "$MOCK_STATE/foreground"
tn
run_fake "none=0,0" thread apply
check_eq "auto 离桌: UnityMain 恢复全核(ff)" "ff" "$(cat "$MOCK_STATE/affinity/5000")"
check_eq "auto 离桌: RenderThread 恢复全核(ff)" "ff" "$(cat "$MOCK_STATE/affinity/5002")"
check_eq "auto 离桌: Worker 恢复全核(ff)" "ff" "$(cat "$MOCK_STATE/affinity/5001")"
check_eq "auto 离桌: Mystery 恢复全核(ff)" "ff" "$(cat "$MOCK_STATE/affinity/5003")"
check_eq "auto 离桌: 清理 applied" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_applied" ] && echo 1 || echo 0)"
check_eq "auto 离桌: 清理 sample" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_sample" ] && echo 1 || echo 0)"
check_eq "auto 离桌: 清理 pending" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_pending" ] && echo 1 || echo 0)"
check_eq "auto 离桌: 清理 thread_obs" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_obs" ] && echo 1 || echo 0)"
run thread
check_contains "auto 离桌: thread 目标未检测到" "目标进程: 未检测到" "$OUT"
run json
check_contains "auto 离桌: json 已绑定 0" '"applied":0,"target":""' "$OUT"
run mode normal
teardown_auto_proc
check_eq "auto 离桌: normal 后无残留线程状态" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_applied" ] && echo 1 || echo 0)"

# ---- 2c-9. 手动编译窗口（默认关；sched compile on [秒] / off / status）----
setup_auto_proc
set_auto_thread 5011 "AudioTrack" 0 0
mock_total 600000
export THREAD_NOW=1700005000
run_fake "none=0,0" mode gaming
check_eq "compile: 初始无状态文件" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "compile: 默认 WORK 前台小核 f" "f" "$(cat "$MOCK_STATE/affinity/5001")"
check_eq "compile: 默认 LOW 后台小核 30" "30" "$(cat "$MOCK_STATE/affinity/5011")"
run compile status
check_eq "compile status 退出码" 0 "$LAST_RC"
check_contains "compile status 默认关" "编译窗口: 关（手动 sched compile on [秒]" "$OUT"
check_contains "compile status 默认参数" "最长 300s · 连续低载 <1 核 × 5 轮（约 5s）提前退出" "$OUT"
check_contains "compile status 窗口策略" "WORK/未知 → 全核 [0-7]（ff）" "$OUT"
run compile on 3
check_eq "compile on 3s 拒绝" 2 "$LAST_RC"
run compile on abc
check_eq "compile on 非数字拒绝" 2 "$LAST_RC"
printf '0' > "$SCHED_HOME/state/ext/thread/thread_engine"
run compile on
check_eq "compile on 未开线程调度拒绝" 1 "$LAST_RC"
check_contains "compile on 未开线程调度提示" "线程调度扩展已关闭" "$OUT"
printf '1' > "$SCHED_HOME/state/ext/thread/thread_engine"

# 开启窗口：WORK/未知 → 全核 ff，关键 MAIN/RENDER 仍共享大核 c0，LOW 仍 30
mock_total 601600
run_fake "none=0,0" compile on 120
check_eq "compile on 退出码" 0 "$LAST_RC"
check_contains "compile on 输出" "编译窗口: 已开启（目标 com.example.game，120s 后到期" "$OUT"
check_eq "compile on 状态文件" "com.example.game|1700005000|1700005120|0|manual" "$(cat "$SCHED_HOME/state/ext/thread/thread_compile" 2>/dev/null)"
check_eq "compile 窗口内 WORK → 全核 ff" "ff" "$(cat "$MOCK_STATE/affinity/5001")"
check_eq "compile 窗口内 UNKNOWN → 全核 ff" "ff" "$(cat "$MOCK_STATE/affinity/5003")"
check_eq "compile 窗口内 MAIN 仍共享大核 c0" "c0" "$(cat "$MOCK_STATE/affinity/5000")"
check_eq "compile 窗口内 RENDER 仍共享大核 c0" "c0" "$(cat "$MOCK_STATE/affinity/5002")"
check_eq "compile 窗口内 LOW 仍小核 30" "30" "$(cat "$MOCK_STATE/affinity/5011")"
# 窗口内新未知线程：不观察、直接全核
set_auto_thread 5012 "NewMystery" 0 0
mock_total 603200
run_fake "none=0,0" thread apply
check_eq "compile 窗口内新未知线程直接全核 ff" "ff" "$(cat "$MOCK_STATE/affinity/5012")"
check_eq "compile 窗口内新未知线程不写观察记录" 0 "$(grep -c '^5012|' "$SCHED_HOME/state/ext/thread/thread_obs" 2>/dev/null || true)"
check_eq "compile 高载前状态文件仍在" 1 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
run compile status
check_contains "compile status 开启中" "编译窗口: 开（目标 com.example.game，剩余 120s，低载 0/5）" "$OUT"
run json
check_contains "compile json 字段" '"compile":{"pkg":"com.example.game","until":1700005120,"low":0,"src":"manual"}' "$OUT"
if command -v python3 >/dev/null 2>&1; then
  _cp_json_ok=$(printf '%s' "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); c=d["thread"]["compile"]; assert c["pkg"]=="com.example.game" and c["until"]==1700005120 and c["low"]==0 and c["src"]=="manual"; print("ok")' 2>/dev/null)
  check_eq "compile json 可解析" ok "$_cp_json_ok"
fi

# 宽限 5s 后：高载（合计 1 核）重置低载计数
tn 5
mock_total 604800
set_auto_thread 5001 "Worker Thread" 0 200
run_fake "none=0,0" thread apply
check_eq "compile 高载保持窗口" 1 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "compile 高载重置低载计数" "com.example.game|1700005000|1700005120|0|manual" "$(cat "$SCHED_HOME/state/ext/thread/thread_compile" 2>/dev/null)"

# 连续低载 5 轮自动退出，恢复两级分级
_mt=604800; _li=0
while [ "$_li" -lt 4 ]; do
  _li=$((_li + 1)); _mt=$((_mt + 1600)); mock_total "$_mt"; tn 1
  run_fake "none=0,0" thread apply
done
check_eq "compile 低载 4 轮仍开" 1 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "compile 低载计数=4" "com.example.game|1700005000|1700005120|4|manual" "$(cat "$SCHED_HOME/state/ext/thread/thread_compile" 2>/dev/null)"
_mt=$((_mt + 1600)); mock_total "$_mt"; tn 1
run_fake "none=0,0" thread apply
check_eq "compile 连续低载 5 轮自动退出" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "compile 低载退出后 WORK 恢复 f" "f" "$(cat "$MOCK_STATE/affinity/5001")"
check_eq "compile 低载退出后 UNKNOWN 恢复 f" "f" "$(cat "$MOCK_STATE/affinity/5003")"
check_eq "compile 低载退出后 MAIN 仍 c0" "c0" "$(cat "$MOCK_STATE/affinity/5000")"
check_eq "compile 低载退出后 LOW 仍 30" "30" "$(cat "$MOCK_STATE/affinity/5011")"
check_contains "compile 低载退出日志" "编译窗口结束：连续 5 轮低载" "$(cat "$SCHED_HOME/log/sched.log" 2>/dev/null)"

# 到点自动退出
run_fake "none=0,0" compile on 30
check_eq "compile 再开 30s 退出码" 0 "$LAST_RC"
check_eq "compile 再开 WORK ff" "ff" "$(cat "$MOCK_STATE/affinity/5001")"
tn 31
run_fake "none=0,0" thread apply
check_eq "compile 到点自动退出" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "compile 到点后 WORK 恢复 f" "f" "$(cat "$MOCK_STATE/affinity/5001")"
run compile status
check_contains "compile 超时后 status 关" "编译窗口: 关" "$OUT"
run json
check_contains "compile 关闭后 json 为 null" '"compile":null' "$OUT"

# 手动 off 提前结束
run_fake "none=0,0" compile on 60
check_eq "compile 手动 off 前 WORK ff" "ff" "$(cat "$MOCK_STATE/affinity/5001")"
run_fake "none=0,0" compile off
check_eq "compile off 退出码" 0 "$LAST_RC"
check_contains "compile off 输出" "编译窗口: 已关闭" "$OUT"
check_eq "compile off 清理状态文件" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "compile off 后 WORK 恢复 f" "f" "$(cat "$MOCK_STATE/affinity/5001")"

# 目标切换/离开游戏：清理编译窗口
run_fake "none=0,0" compile on 60
printf 'com.android.launcher3' > "$MOCK_STATE/foreground"
run_fake "none=0,0" thread apply
check_eq "compile 离桌清理状态文件" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "compile 离桌恢复全核" "ff" "$(cat "$MOCK_STATE/affinity/5001")"
printf 'com.example.game' > "$MOCK_STATE/foreground"
run_fake "none=0,0" thread apply
run mode normal
teardown_auto_proc
check_eq "compile: normal 后无残留编译窗口" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"

# ---- 2c-10. 自动识别着色器编译（自动开启编译窗口）----
# 主采样 raw 由 ticks 驱动：mock_total 每轮 +1600，线程 ticks 增量 60 → raw 30%，140 → raw 70%
setup_auto_proc
set_auto_thread 5011 "AudioTrack" 0 0
set_auto_thread 5020 "ShaderCompiler" 0 0
mock_total 650000
export THREAD_NOW=1700006000
run_fake "none=0,0" mode gaming
check_eq "auto-compile: 初始无窗口" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "auto-compile: 初始 WORK f" "f" "$(cat "$MOCK_STATE/affinity/5001")"

# 特征线程名：低载不触发；达到阈值（25%）触发（src=auto）
tn 1; mock_total 651600
set_auto_thread 5020 "ShaderCompiler" 20 0
run_fake "none=0,0" thread apply
check_eq "auto-compile: 特征线程低载(10%)不触发" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
tn 1; mock_total 653200
set_auto_thread 5020 "ShaderCompiler" 80 0
run_fake "none=0,0" thread apply
check_eq "auto-compile: 特征线程≥25% 自动开启" 1 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "auto-compile: 状态文件目标+src=auto" "com.example.game|auto" "$(awk -F'|' 'NF==5{print $1"|"$5}' "$SCHED_HOME/state/ext/thread/thread_compile" 2>/dev/null)"
check_eq "auto-compile: 窗口内 WORK 全核 ff" "ff" "$(cat "$MOCK_STATE/affinity/5001")"
check_eq "auto-compile: 窗口内 UNKNOWN 全核 ff" "ff" "$(cat "$MOCK_STATE/affinity/5003")"
check_eq "auto-compile: MAIN 仍共享大核 c0" "c0" "$(cat "$MOCK_STATE/affinity/5000")"
check_eq "auto-compile: LOW 仍小核 30" "30" "$(cat "$MOCK_STATE/affinity/5011")"
check_eq "auto-compile: armed=0 防重复" "com.example.game|0|0" "$(cat "$SCHED_HOME/state/ext/thread/thread_compile_auto" 2>/dev/null)"
run compile status
check_contains "auto-compile: status 标自动识别" "编译窗口: 开（自动识别，目标 com.example.game，剩余 300s，低载 0/5）" "$OUT"
check_contains "auto-compile: status 自动识别开" "自动识别: 开" "$OUT"
run json
check_contains "auto-compile: json src=auto" '"src":"auto"' "$OUT"
if command -v python3 >/dev/null 2>&1; then
  _ac_json_ok=$(printf '%s' "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); c=d["thread"]["compile"]; assert c["src"]=="auto" and c["pkg"]=="com.example.game" and c["until"]-1700006002==300; print("ok")' 2>/dev/null)
  check_eq "auto-compile: json 可解析且 src=auto" ok "$_ac_json_ok"
fi

# 特征线程仍活跃时不算低载：过了 5s 宽限也不退出
tn 6; mock_total 654800
set_auto_thread 5020 "ShaderCompiler" 140 0
run_fake "none=0,0" thread apply
check_eq "auto-compile: 特征线程活跃不计低载仍开" 1 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "auto-compile: 低载计数保持 0" "0" "$(awk -F'|' '{print $4}' "$SCHED_HOME/state/ext/thread/thread_compile" 2>/dev/null)"

# 特征线程空闲后连续 5 轮低载退出
_mt=656400; _li=0
while [ "$_li" -lt 5 ]; do
  _li=$((_li + 1)); tn 1; _mt=$((_mt + 1600)); mock_total "$_mt"
  run_fake "none=0,0" thread apply
done
check_eq "auto-compile: 5 轮低载自动退出" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "auto-compile: 退出后 WORK 恢复 f" "f" "$(cat "$MOCK_STATE/affinity/5001")"
check_eq "auto-compile: 退出后 UNKNOWN 恢复 f" "f" "$(cat "$MOCK_STATE/affinity/5003")"
check_contains "auto-compile: 低载退出日志" "编译窗口结束：连续 5 轮低载" "$(cat "$SCHED_HOME/log/sched.log" 2>/dev/null)"

# 冷却：刚结束 10s 内特征线程再活跃也不立即重开
tn 1; mock_total 666000
set_auto_thread 5020 "ShaderCompiler" 200 0
run_fake "none=0,0" thread apply
check_eq "auto-compile: 冷却期内不重开" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
tn 10; mock_total 667600
set_auto_thread 5020 "ShaderCompiler" 260 0
run_fake "none=0,0" thread apply
check_eq "auto-compile: 冷却到期后重开" 1 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"

# compile off：关闭窗口并停用当前应用的自动识别
run_fake "none=0,0" compile off
check_eq "auto-compile: compile off 关闭窗口" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "auto-compile: 写入当前应用停用标记" "com.example.game" "$(cat "$SCHED_HOME/state/ext/thread/thread_compile_suppress" 2>/dev/null)"
check_eq "auto-compile: off 后 WORK 恢复 f" "f" "$(cat "$MOCK_STATE/affinity/5001")"
tn 12; mock_total 669200
set_auto_thread 5020 "ShaderCompiler" 380 0
run_fake "none=0,0" thread apply
check_eq "auto-compile: 停用后同应用不再自动开启" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"

# 切走再回来 → 停用标记失效，可再次自动开启（切目标首轮只建立基线，下一轮判定）
printf 'com.android.launcher3' > "$MOCK_STATE/foreground"
tn 1; mock_total 670800; run_fake "none=0,0" thread apply
check_eq "auto-compile: 切走后清理停用标记" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile_suppress" ] && echo 1 || echo 0)"
printf 'com.example.game' > "$MOCK_STATE/foreground"
tn 1; mock_total 672400; run_fake "none=0,0" thread apply
tn 1; mock_total 674000; set_auto_thread 5020 "ShaderCompiler" 440 0
run_fake "none=0,0" thread apply
check_eq "auto-compile: 切回后重新自动开启" 1 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
run mode normal
teardown_auto_proc

# 并行高载突发：≥3 个 WORK/未知线程 ≥60% 连续 2 轮；armed 防止结束后立刻重触发
setup_auto_proc
set_auto_thread 5011 "AudioTrack" 0 0
set_auto_thread 5030 "GameWorkerA" 0 0
set_auto_thread 5031 "GameWorkerB" 0 0
set_auto_thread 5032 "GameWorkerC" 0 0
mock_total 700000
export THREAD_NOW=1700007000
run_fake "none=0,0" mode gaming
check_eq "auto-compile burst: 初始无窗口" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
tn 1; mock_total 701600
set_auto_thread 5030 "GameWorkerA" 140 0
set_auto_thread 5031 "GameWorkerB" 140 0
set_auto_thread 5032 "GameWorkerC" 140 0
run_fake "none=0,0" thread apply
check_eq "auto-compile burst: 第 1 轮未开" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "auto-compile burst: 记录连续 1 轮" "com.example.game|1|1" "$(cat "$SCHED_HOME/state/ext/thread/thread_compile_auto" 2>/dev/null)"
tn 1; mock_total 703200
set_auto_thread 5030 "GameWorkerA" 280 0
set_auto_thread 5031 "GameWorkerB" 280 0
set_auto_thread 5032 "GameWorkerC" 280 0
run_fake "none=0,0" thread apply
check_eq "auto-compile burst: 连续 2 轮自动开启" 1 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "auto-compile burst: 来源 auto" "auto" "$(awk -F'|' 'NF==5{print $5}' "$SCHED_HOME/state/ext/thread/thread_compile" 2>/dev/null)"
check_eq "auto-compile burst: WORK 线程全核 ff" "ff" "$(cat "$MOCK_STATE/affinity/5030")"
check_eq "auto-compile burst: WORK 线程2全核 ff" "ff" "$(cat "$MOCK_STATE/affinity/5031")"
check_eq "auto-compile burst: LOW 仍小核 30" "30" "$(cat "$MOCK_STATE/affinity/5011")"
check_contains "auto-compile burst: 开启日志" "自动编译窗口开启" "$(cat "$SCHED_HOME/log/sched.log" 2>/dev/null)"

# 并行高载回落：5 轮低载退出
tn 5
_mt=704800; _li=0
while [ "$_li" -lt 5 ]; do
  _li=$((_li + 1)); tn 1; _mt=$((_mt + 1600)); mock_total "$_mt"
  run_fake "none=0,0" thread apply
done
check_eq "auto-compile burst: 5 轮低载退出" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"

# 高载持续期间（armed=0）不重开，即使冷却已过、连续 3 轮高载也不开
tn 11
_li=0
while [ "$_li" -lt 3 ]; do
  _li=$((_li + 1)); tn 1; _mt=$((_mt + 1600)); mock_total "$_mt"
  _tk=$((280 + _li * 140))
  set_auto_thread 5030 "GameWorkerA" "$_tk" 0
  set_auto_thread 5031 "GameWorkerB" "$_tk" 0
  set_auto_thread 5032 "GameWorkerC" "$_tk" 0
  run_fake "none=0,0" thread apply
done
check_eq "auto-compile burst: 高载持续不重复开启" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "auto-compile burst: armed 仍为 0" "com.example.game|0|0" "$(cat "$SCHED_HOME/state/ext/thread/thread_compile_auto" 2>/dev/null)"

# 高载回落一轮重新武装，再来连续 2 轮高载才再次开启
tn 1; _mt=$((_mt + 1600)); mock_total "$_mt"
run_fake "none=0,0" thread apply
check_eq "auto-compile burst: 低载一轮重新武装" "com.example.game|0|1" "$(cat "$SCHED_HOME/state/ext/thread/thread_compile_auto" 2>/dev/null)"
_mt=$((_mt + 1600)); tn 1; mock_total "$_mt"
_tk=$((280 + 4 * 140))
set_auto_thread 5030 "GameWorkerA" "$_tk" 0
set_auto_thread 5031 "GameWorkerB" "$_tk" 0
set_auto_thread 5032 "GameWorkerC" "$_tk" 0
run_fake "none=0,0" thread apply
check_eq "auto-compile burst: 重新武装后第 1 轮未开" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
_mt=$((_mt + 1600)); tn 1; mock_total "$_mt"
_tk=$((280 + 5 * 140))
set_auto_thread 5030 "GameWorkerA" "$_tk" 0
set_auto_thread 5031 "GameWorkerB" "$_tk" 0
set_auto_thread 5032 "GameWorkerC" "$_tk" 0
run_fake "none=0,0" thread apply
check_eq "auto-compile burst: 重新武装后连续 2 轮再次开启" 1 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
run mode normal
teardown_auto_proc

# THREAD_COMPILE_AUTO=0 可关闭自动识别（手动仍可用）
mkdir -p "$TMP/ext-noauto"
cp -a "$ROOT/ext/." "$TMP/ext-noauto/"
sed -i 's/^THREAD_COMPILE_AUTO=.*/THREAD_COMPILE_AUTO=0/' "$TMP/ext-noauto/thread/profiles/gaming.conf"
setup_auto_proc
set_auto_thread 5011 "AudioTrack" 0 0
set_auto_thread 5020 "ShaderCompiler" 0 0
mock_total 750000
export THREAD_NOW=1700008000
run_alt_fake "$TMP/ext-noauto" "none=0,0" mode gaming
tn 1; mock_total 751600
set_auto_thread 5020 "ShaderCompiler" 160 0
run_alt_fake "$TMP/ext-noauto" "none=0,0" thread apply
check_eq "auto-compile: 配置关闭时不自动开启" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_compile" ] && echo 1 || echo 0)"
check_eq "auto-compile: 配置关闭时 WORK 保持 f" "f" "$(cat "$MOCK_STATE/affinity/5001")"
run_alt "$TMP/ext-noauto" compile status
check_contains "auto-compile: status 显示自动识别关" "自动识别: 关" "$OUT"
run mode normal
teardown_auto_proc

# 桌面/系统界面不作为自动目标：即使 COD 进程在跑也不绑（固定规则模式才会全局绑定规则包）
setup_game_proc
printf 'com.android.launcher3' > "$MOCK_STATE/foreground"
run mode gaming
check_eq "auto 桌面排除: 不绑定规则包 COD" 0 "$([ -s "$SCHED_HOME/state/ext/thread/thread_applied" ] && echo 1 || echo 0)"
check_contains "auto 桌面排除: 摘要前台未识别" "线程调度: 已启用（自动选核 / 4 条固定规则 · 前台 未识别，当前绑定 0 个线程）" "$OUT"
run mode normal
teardown_game_proc

# ---- 2d. 回退兼容：THREAD_MODE=rules 固定规则模式（v1.0.x 行为） ----
setup_game_proc
run_alt "$TMP/ext-rules" mode gaming
check_eq "rules 模式: 退出码" 0 "$LAST_RC"
check_eq "rules 模式: UnityMain 大核7(80)" "80" "$(cat "$MOCK_STATE/affinity/4242")"
check_eq "rules 模式: UnityGfxDeviceW 大核6(40)" "40" "$(cat "$MOCK_STATE/affinity/4243")"
check_eq "rules 模式: Worker Thread 小核(3f)" "3f" "$(cat "$MOCK_STATE/affinity/4244")"
check_eq "rules 模式: binder 全核(ff)" "ff" "$(cat "$MOCK_STATE/affinity/4247")"
check_contains "rules 模式: 摘要旧格式" "线程调度: 已启用（4 条规则 / 1 个应用，当前绑定 5 个线程）" "$OUT"
run_alt "$TMP/ext-rules" thread
check_contains "rules 模式: thread 显示固定规则" "模式: 固定规则（按线程名）" "$OUT"
check_eq "rules 模式: 无采样文件" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_sample" ] && echo 1 || echo 0)"
run mode normal
check_eq "rules 模式: 离开恢复 UnityMain=ff" "ff" "$(cat "$MOCK_STATE/affinity/4242")"
teardown_game_proc

# ---- 2e. 纯自动选核：THREAD_RULES_FILE=none（不加载固定规则） ----
setup_auto_proc
mock_total 300000
run_alt "$TMP/ext-norules" mode gaming
check_eq "纯自动: 退出码" 0 "$LAST_RC"
check_contains "纯自动: 摘要不含固定规则" "线程调度: 已启用（自动选核 · 前台 com.example.game，当前绑定 4 个线程）" "$OUT"
run thread
check_contains "纯自动: 规则文件未使用" "规则文件: 未使用（纯自动选核）" "$OUT"
check_contains "纯自动: 规则无" "规则: 无（纯自动选核）" "$OUT"
run json
check_contains "纯自动: json rules=0" '"rules":0,"apps":[],"applied":4,"target":"com.example.game"' "$OUT"
run mode normal
teardown_auto_proc

# ---- 2f. 审查补丁回归：门控 / 短命 / comm 重置 / tid 复用 / 规则优先 / 兼容 ----
set_task_cg() { # tid cgroup内容（\n 可多行）
  mkdir -p "$TMP/proc/5000/task/$1"
  printf '%b\n' "$2" > "$TMP/proc/5000/task/$1/cgroup"
}

# 2f-1 门控：进程级 background → MAIN/RENDER 不上大核（后台小核 30）；线程级多行 top-app 优先
setup_auto_proc; mock_total 410000
printf '4:cpuset:/background\n' > "$TMP/proc/5000/cgroup"
run_alt_fake "$TMP/ext-norules" "none=0,0" mode gaming
check_eq "门控: background 的 MAIN 落后台小核(30)" "30" "$(cat "$MOCK_STATE/affinity/5000")"
check_eq "门控: background 的 RENDER 落后台小核(30)" "30" "$(cat "$MOCK_STATE/affinity/5002")"
set_task_cg 5003 '0::/background\n4:cpuset:/top-app'
mock_total 411600; run_alt_fake "$TMP/ext-norules" "5003=70,0" thread apply
check_eq "门控: 多行 cgroup(cpuset 第二行) 仍识别 top-app 并观察升 c0" "c0" "$(cat "$MOCK_STATE/affinity/5003")"
run_alt "$TMP/ext-norules" mode normal

# 2f-2 门控：/top-app2 不算 top-app → 后台小核 30
setup_auto_proc; mock_total 420000
printf '4:cpuset:/top-app\n' > "$TMP/proc/5000/cgroup"
set_task_cg 5003 '4:cpuset:/top-app2'
run_alt_fake "$TMP/ext-norules" "none=0,0" mode gaming
mock_total 421600; run_alt_fake "$TMP/ext-norules" "5003=70,0" thread apply
check_eq "门控: /top-app2 不算 top-app(30)" "30" "$(cat "$MOCK_STATE/affinity/5003")"
run_alt "$TMP/ext-norules" mode normal

# 2f-3 门控降级：cgroup 不可读 → oom_score_adj 复核
setup_auto_proc; mock_total 430000
rm -rf "$TMP/proc/5000/task"/*/cgroup; rm -f "$TMP/proc/5000/cgroup"
printf '200' > "$TMP/proc/5000/oom_score_adj"
run_alt_fake "$TMP/ext-norules" "none=0,0" mode gaming
check_eq "门控: 不可读 + oom_score_adj=200 不上大核(30)" "30" "$(cat "$MOCK_STATE/affinity/5000")"
run_alt "$TMP/ext-norules" mode normal
printf '0' > "$TMP/proc/5000/oom_score_adj"
run_alt_fake "$TMP/ext-norules" "none=0,0" mode gaming
check_eq "门控: 不可读 + oom_score_adj=0 允许上大核" "c0" "$(cat "$MOCK_STATE/affinity/5000")"
run_alt "$TMP/ext-norules" mode normal
teardown_auto_proc

# 2f-4 已分类 small 不会被均值重审；WORK 平均 50% 但未达尖峰也不升；达到尖峰即升
setup_auto_proc; mock_total 440000
export THREAD_NOW=1700001000
run_alt_fake "$TMP/ext-norules" "none=0,0" mode gaming
set_auto_thread 5006 "WorkerBurst" 0 0
run_alt_fake "$TMP/ext-norules" "5006=50,5" thread apply
check_eq "WORK 均值50%未达尖峰: 保持前台小核(f)" "f" "$(cat "$MOCK_STATE/affinity/5006")"
mock_total 441600; run_alt_fake "$TMP/ext-norules" "5006=50,5" thread apply
check_eq "WORK 均值50%(2轮)未达尖峰: 仍 f" "f" "$(cat "$MOCK_STATE/affinity/5006")"
mock_total 443200; run_alt_fake "$TMP/ext-norules" "5006=65,5" thread apply
check_eq "WORK 峰值65%: 临时升共享大核 c0" "c0" "$(cat "$MOCK_STATE/affinity/5006")"
# 短命线程退出后清理：sample/applied/obs 无残留
mkdir -p "$TMP/proc/5000/task/5012"
printf 'Ghost\n' > "$TMP/proc/5000/task/5012/comm"
printf '5012 (Ghost) S 1 1 0 0 0 0 0 0 0 0 10 0 0 0 0\n' > "$TMP/proc/5000/task/5012/stat"
mock_total 444800; run_alt_fake "$TMP/ext-norules" "5012=0,0" thread apply
rm -rf "$TMP/proc/5000/task/5012"
mock_total 446400; run_alt_fake "$TMP/ext-norules" "none=0,0" thread apply
check_eq "短命退出: sample 无 5012" 0 "$(grep -c '^5012|' "$SCHED_HOME/state/ext/thread/thread_sample" 2>/dev/null || true)"
check_eq "短命退出: applied 无 5012" 0 "$(grep -c '^5012|' "$SCHED_HOME/state/ext/thread/thread_applied" 2>/dev/null || true)"
check_eq "短命退出: obs 无 5012" 0 "$(grep -c '^5012|' "$SCHED_HOME/state/ext/thread/thread_obs" 2>/dev/null || true)"
run_alt "$TMP/ext-norules" mode normal

# 2f-5 线程名变化（comm 变化）与 tid 复用/重启 → 重新观察（不沿用旧分类）
setup_auto_proc; mock_total 460000
export THREAD_NOW=1700002000
run_alt_fake "$TMP/ext-norules" "5003=0,0" mode gaming
check_eq "comm 变化前: 5003 small f" "f" "$(cat "$MOCK_STATE/affinity/5003")"
set_auto_thread 5003 "Mystery2" 300 0
mock_total 461600; run_alt_fake "$TMP/ext-norules" "5003=75,0" thread apply
check_eq "comm 变化: 重新观察峰值75% → 共享大核 c0" "c0" "$(cat "$MOCK_STATE/affinity/5003")"
check_eq "comm 变化: 观察记录更新 big" "5003|Mystery2|big" "$(grep '^5003|' "$SCHED_HOME/state/ext/thread/thread_obs" 2>/dev/null)"
# tid 复用/重启（同 comm、ticks 回绕）→ 旧分类失效重新观察
mock_total 463200; run_alt_fake "$TMP/ext-norules" "5003=0,0" thread apply
set_auto_thread 5003 "Mystery2" 0 0
mock_total 464800; run_alt_fake "$TMP/ext-norules" "5003=20,1" thread apply
check_eq "tid 重启: 重新观察 low → 小核 f" "f" "$(cat "$MOCK_STATE/affinity/5003")"
check_eq "tid 重启: 观察记录更新 small" "5003|Mystery2|small" "$(grep '^5003|' "$SCHED_HOME/state/ext/thread/thread_obs" 2>/dev/null)"
run_alt "$TMP/ext-norules" mode normal
teardown_auto_proc

# 2f-6 规则优先：规则 80 的 UNKNOWN 线程不被角色/观察/尖峰改写
setup_auto_proc; mock_total 470000
mkdir -p "$SCHED_HOME/conf/ext/thread"
printf 'com.example.game{Mystery}=7\ncom.example.game=little\n' > "$SCHED_HOME/conf/ext/thread/threads.conf"
export THREAD_NOW=1700002500
run_fake "none=0,0" mode gaming
check_eq "规则优先: Mystery=规则80" "80" "$(cat "$MOCK_STATE/affinity/5003")"
mock_total 471600; run_fake "5003=95,100" thread apply
check_eq "规则优先: 高尖峰后仍 80" "80" "$(cat "$MOCK_STATE/affinity/5003")"
check_eq "规则优先: 不产生观察记录" 0 "$(cat "$SCHED_HOME/state/ext/thread/thread_obs" 2>/dev/null | grep -c '^5003|')"
check_eq "规则优先: 不产生 pending" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_pending" ] && echo 1 || echo 0)"
rm -f "$SCHED_HOME/conf/ext/thread/threads.conf"
run mode normal
teardown_auto_proc

# 2f-7 兼容：旧 6 字段 thread_active + 旧 4 字段 thread_sample
setup_auto_proc; mock_total 490000
export THREAD_NOW=1700003000
printf 'auto|-|2|5|2|1' > "$SCHED_HOME/state/ext/thread/thread_active"
printf '490000|com.example.game|1\n5000|0|0|UnityMain\n5002|0|0|RenderThread\n5003|0|0|Mystery\n' > "$SCHED_HOME/state/ext/thread/thread_sample"
run_fake "none=0,0" thread apply
check_eq "旧格式兼容: 首轮退出码" 0 "$LAST_RC"
run_fake "none=0,0" thread apply
check_eq "旧格式兼容: 次轮退出码" 0 "$LAST_RC"
check_eq "旧格式兼容: MAIN 即时 c0" "c0" "$(cat "$MOCK_STATE/affinity/5000")"
check_eq "旧格式兼容: RENDER 即时 c0" "c0" "$(cat "$MOCK_STATE/affinity/5002")"
check_eq "旧格式兼容: 未知观察 low → f" "f" "$(cat "$MOCK_STATE/affinity/5003")"
run thread
check_contains "旧 active 缺字段走默认" "短窗 500ms" "$OUT"
check_contains "旧 active 缺字段默认观察期" "未知观察 2000ms/250ms" "$OUT"
run mode normal
teardown_auto_proc
unset THREAD_NOW

# 2f-7b thread_active 字段完整性：自定义 sustain / cooldown 必须落盘（防 printf 少占位符导致格式复用）
_ta_out=$(SCHED_EXT_DIR="$SCHED_EXT_DIR" SCHED_HOME="$SCHED_HOME" SCHED_ROOT="$ROOT" sh -c '
  . "$SCHED_ROOT/lib/common.sh"; . "$SCHED_ROOT/lib/cpu.sh"; . "$SCHED_ROOT/lib/app.sh"; . "$SCHED_ROOT/lib/ext.sh"
  EXT_ID=thread; EXT_DIR="$SCHED_ROOT/ext/thread"; . "$SCHED_ROOT/ext/thread/ext.sh"
  ensure_dirs; thread_ext_dirs
  THREAD_ACTIVE_MODE=auto; THREAD_ACTIVE_RULES="-"
  THREAD_ACTIVE_COMPILE_SUSTAIN=4; THREAD_ACTIVE_COMPILE_COOLDOWN=23
  STATE_THREAD_ACTIVE="$SCHED_HOME/.ta_unit"
  thread_active_write
  cat "$STATE_THREAD_ACTIVE"
' 2>/dev/null)
check_eq "thread_active: 字段数完整(31)" 31 "$(printf '%s' "$_ta_out" | awk -F'|' '{print NF}')"
check_eq "thread_active: 自定义 sustain 落盘" 4 "$(printf '%s' "$_ta_out" | awk -F'|' '{print $30}')"
check_eq "thread_active: 自定义 cooldown 落盘" 23 "$(printf '%s' "$_ta_out" | awk -F'|' '{print $31}')"
rm -f "$SCHED_HOME/.ta_unit" "$SCHED_HOME/.ta_unit.tmp"

# 2f-8 tid 复用不继承旧观察（同 shell 进程内连续多轮，模拟 daemon 常驻；直接调用线程函数）
setup_auto_proc; mock_total 500000
export THREAD_NOW=1700004000
run_alt_fake "$TMP/ext-norules" "5003=0,0" mode gaming
check_eq "tid 复用旧值: 首轮 small f" "f" "$(cat "$MOCK_STATE/affinity/5003")"
# 模拟 daemon 同一进程内：缓存被清理后新出现同名线程，脏缓存不应左右新轮
_inproc_out=$(SCHED_ROOT="$ROOT" sh -c '
  . "$SCHED_ROOT/lib/common.sh"; . "$SCHED_ROOT/lib/cpu.sh"; . "$SCHED_ROOT/lib/app.sh"; . "$SCHED_ROOT/lib/ext.sh"; EXT_ID=thread; EXT_DIR="$SCHED_ROOT/ext/thread"; . "$SCHED_ROOT/ext/thread/ext.sh"
  THREAD_TEST_SAMPLE="5003=5,1"; export THREAD_TEST_SAMPLE
  thread_active_parse || exit 1
  P="$SCHED_PROC"
  printf "cpu 501600 0 0 0 0 0 0 0 0 0\n" > "$P/stat"
  printf "5003 (Mystery) S 1 1 0 0 0 0 0 0 0 0 100 0 0 0 0\n" > "$P/5000/task/5003/stat"
  thread_auto_cycle 0
  printf "5003|"
  grep "^5003|" "$STATE_THREAD_OBS"
' 2>&1)
check_contains "tid 复用: 新进程内观察记录 small(不新增 pending)" "5003|5003|Mystery|small" "$_inproc_out"
check_eq "tid 复用: 观察 small 仍 f" "f" "$(cat "$MOCK_STATE/affinity/5003")"
run_alt "$TMP/ext-norules" mode normal
teardown_auto_proc
unset THREAD_NOW

check_contains "daemon 扩展轮询 ext_poll_all" 'ext_poll_all "$_ext_force"' "$(cat "$ROOT/daemon.sh")"
check_contains "daemon 扩展间隔 ext_interval_all" 'ext_interval_all' "$(cat "$ROOT/daemon.sh")"

# ---- 3. benchmark ----
run mode benchmark
check_eq "benchmark 退出码" 0 "$LAST_RC"
check_eq "benchmark policy0 governor=performance" performance "$(cat "$P0/scaling_governor")"
check_eq "benchmark policy0 min=1800000" 1800000 "$(cat "$P0/scaling_min_freq")"
check_eq "benchmark policy0 max=1800000" 1800000 "$(cat "$P0/scaling_max_freq")"
check_eq "benchmark policy6 governor=performance" performance "$(cat "$P6/scaling_governor")"
check_eq "benchmark policy6 min=2000000" 2000000 "$(cat "$P6/scaling_min_freq")"
check_eq "benchmark policy6 max=2000000" 2000000 "$(cat "$P6/scaling_max_freq")"
check_eq "benchmark gpu governor=performance" performance "$(cat "$GPU/devfreq/governor")"
check_eq "benchmark gpu min=700000000" 700000000 "$(cat "$GPU/devfreq/min_freq")"
check_eq "benchmark gpu max=700000000" 700000000 "$(cat "$GPU/devfreq/max_freq")"
check_eq "benchmark adrenoboost=3" 3 "$(cat "$GPU/adrenoboost")"
check_eq "benchmark force_clk_on=1" 1 "$(cat "$GPU/force_clk_on")"
check_eq "benchmark force_bus_on=1" 1 "$(cat "$GPU/force_bus_on")"
check_eq "benchmark 触控游戏模式=1" 1 "$(cat "$SCHED_SYS_ROOT/class/touch/touch_dev/game_mode")"
check_eq "benchmark 写入了超时时间" 1 "$([ -s "$SCHED_HOME/state/benchmark_deadline" ] && echo 1 || echo 0)"
check_contains "benchmark 摘要含模式" "跑分模式" "$OUT"
# benchmark 内存微调
check_eq "benchmark swappiness=20" 20 "$(cat "$TMP/proc/sys/vm/swappiness")"
check_eq "benchmark dirty_ratio=10" 10 "$(cat "$TMP/proc/sys/vm/dirty_ratio")"
check_eq "benchmark dirty_background_ratio=3" 3 "$(cat "$TMP/proc/sys/vm/dirty_background_ratio")"
check_eq "benchmark dirty_writeback_centisecs=200" 200 "$(cat "$TMP/proc/sys/vm/dirty_writeback_centisecs")"
check_eq "benchmark dirty_expire_centisecs=1000" 1000 "$(cat "$TMP/proc/sys/vm/dirty_expire_centisecs")"
check_eq "benchmark vfs_cache_pressure=150" 150 "$(cat "$TMP/proc/sys/vm/vfs_cache_pressure")"
# 离开 gaming：cpuset 恢复到基线
check_eq "benchmark cpuset 恢复 top-app=0-7" "0-7" "$(cat "$SCHED_DEV_ROOT/cpuset/top-app/cpus")"
check_eq "benchmark cpuset 恢复 ui=0-5" "0-5" "$(cat "$SCHED_DEV_ROOT/cpuset/ui/cpus")"
check_eq "benchmark cpuset 恢复 foreground=0-5" "0-5" "$(cat "$SCHED_DEV_ROOT/cpuset/foreground/cpus")"
check_eq "benchmark cpuset 恢复 background=0-3" "0-3" "$(cat "$SCHED_DEV_ROOT/cpuset/background/cpus")"
check_eq "benchmark cpuset 恢复 restricted=0-3" "0-3" "$(cat "$SCHED_DEV_ROOT/cpuset/restricted/cpus")"

# ---- 4. 刷新率覆盖：60 / auto / reset ----
run refresh 60
check_eq "refresh 60 退出码" 0 "$LAST_RC"
check_eq "refresh 60 peak=60" 60 "$(cat "$MOCK_STATE/peak_refresh_rate")"
check_eq "refresh 60 min=60" 60 "$(cat "$MOCK_STATE/min_refresh_rate")"
check_contains "refresh 60 选 id=1" "1035 i32 1" "$(tail -1 "$MOCK_LOG")"

run refresh auto
check_eq "refresh auto 解除 SF 强制(-1)" "service call SurfaceFlinger 1035 i32 -1" "$(tail -1 "$MOCK_LOG")"
check_eq "refresh auto 恢复基线(删除 peak)" 0 "$([ -f "$MOCK_STATE/peak_refresh_rate" ] && echo 1 || echo 0)"
check_eq "refresh auto 恢复基线(删除 min)" 0 "$([ -f "$MOCK_STATE/min_refresh_rate" ] && echo 1 || echo 0)"

run refresh reset
check_eq "refresh reset 后回到模式配置(max→120)" 120 "$(cat "$MOCK_STATE/peak_refresh_rate")"
check_eq "refresh reset 删除覆盖文件" 0 "$([ -f "$SCHED_HOME/state/refresh_override" ] && echo 1 || echo 0)"

# refresh 开关：off 恢复系统默认，on 重新按模式写入
run refresh off
check_eq "refresh off 退出码" 0 "$LAST_RC"
check_eq "refresh off 恢复基线(删除 peak)" 0 "$([ -f "$MOCK_STATE/peak_refresh_rate" ] && echo 1 || echo 0)"
check_eq "refresh off 恢复基线(删除 min)" 0 "$([ -f "$MOCK_STATE/min_refresh_rate" ] && echo 1 || echo 0)"
check_eq "refresh off 解除 SF 强制" "service call SurfaceFlinger 1035 i32 -1" "$(tail -1 "$MOCK_LOG")"
check_contains "refresh off 摘要=已关闭" "刷新率: 已关闭" "$OUT"
run refresh on
check_eq "refresh on 退出码" 0 "$LAST_RC"
check_eq "refresh on 恢复模式配置(120)" 120 "$(cat "$MOCK_STATE/peak_refresh_rate")"
check_eq "refresh on 清除覆盖文件" 0 "$([ -f "$SCHED_HOME/state/refresh_override" ] && echo 1 || echo 0)"

run refresh 999
check_eq "refresh 非法值退出码=2" 2 "$LAST_RC"

# ---- 5. 触控覆盖 ----
run mode normal    # 从 benchmark 切回 normal：vm 参数应还原为系统默认
check_eq "normal(切回) swappiness 回默认 100" 100 "$(cat "$TMP/proc/sys/vm/swappiness")"
check_eq "normal(切回) dirty_ratio 回默认 20" 20 "$(cat "$TMP/proc/sys/vm/dirty_ratio")"
check_contains "normal(切回) 摘要写已恢复默认" "内存调度: 已恢复系统默认" "$OUT"
run touch max
check_eq "touch max 生效" 1 "$(cat "$SCHED_SYS_ROOT/class/touch/touch_dev/game_mode")"
run touch normal
check_eq "touch normal 生效" 0 "$(cat "$SCHED_SYS_ROOT/class/touch/touch_dev/game_mode")"
run touch reset
check_eq "touch reset 删除覆盖文件" 0 "$([ -f "$SCHED_HOME/state/touch_override" ] && echo 1 || echo 0)"

# touch 开关：off 恢复基线，on 重新按模式写入
run touch max
check_eq "touch(开关前) max 生效" 1 "$(cat "$SCHED_SYS_ROOT/class/touch/touch_dev/game_mode")"
run touch off
check_eq "touch off 退出码" 0 "$LAST_RC"
check_eq "touch off 恢复基线=0" 0 "$(cat "$SCHED_SYS_ROOT/class/touch/touch_dev/game_mode")"
check_contains "touch off 摘要=已关闭" "触控采样率: 已关闭" "$OUT"
run touch on
check_eq "touch on 退出码" 0 "$LAST_RC"
check_eq "touch on 跟随模式(normal→0)" 0 "$(cat "$SCHED_SYS_ROOT/class/touch/touch_dev/game_mode")"
check_eq "touch on 清除覆盖文件" 0 "$([ -f "$SCHED_HOME/state/touch_override" ] && echo 1 || echo 0)"

# 配置层开关：REFRESH_ENABLED=0 / TOUCH_ENABLED=0
printf 'REFRESH_ENABLED=0\nTOUCH_ENABLED=0\n' > "$SCHED_HOME/conf/sched.conf"
run mode normal
check_eq "配置关刷新率: 不写 settings" 0 "$([ -f "$MOCK_STATE/peak_refresh_rate" ] && echo 1 || echo 0)"
check_contains "配置关刷新率: 摘要已关闭" "刷新率: 已关闭" "$OUT"
run mode gaming
check_eq "配置关触控: gaming 也不写触控(0)" 0 "$(cat "$SCHED_SYS_ROOT/class/touch/touch_dev/game_mode")"
check_contains "配置关触控: 摘要已关闭" "触控采样率: 已关闭" "$OUT"
rm -f "$SCHED_HOME/conf/sched.conf"
run mode normal

# ---- 6. 非法模式 ----
run mode turbo
check_eq "非法模式退出码=2" 2 "$LAST_RC"

# ---- 7. detect ----
run detect
check_contains "detect 识别平台 sm4375" "sm4375" "$OUT"
check_contains "detect 列出显示模式 id=3" "id=3" "$OUT"
check_contains "detect 命中触控节点" "[命中]" "$OUT"
check_contains "detect 识别海力士内存" "SK Hynix（海力士）" "$OUT"
check_contains "detect 识别 8GB 档" "8GB 档" "$OUT"
check_contains "detect 列出 zram" "zram0:3072MB" "$OUT"

# ---- 7b. 内存状态 ----
run mem
check_eq "mem 退出码" 0 "$LAST_RC"
check_contains "mem 总容量 7.5 GiB" "7.5 GiB（8GB 档）" "$OUT"
check_contains "mem 可用 3.2 GiB" "可用   : 3.2 GiB" "$OUT"
check_contains "mem 颗粒海力士" "SK Hynix（海力士）" "$OUT"
check_contains "mem zram 3072MB" "zram0:3072MB" "$OUT"
check_contains "mem 当前 swappiness=100" "swappiness=100" "$OUT"

# ---- 7c. 颗粒识别：/sys/block/sda/device/{vendor,model} 优先，boot 属性回退 ----
printf 'Samsung\n' > "$SCHED_SYS_ROOT/block/sda/device/vendor"
run mem
check_contains "mem 颗粒读 sda vendor/model" "颗粒   : Samsung（三星）" "$OUT"
printf '   \n' > "$SCHED_SYS_ROOT/block/sda/device/vendor"
printf 'Micron MT53E1G32D2\n' > "$SCHED_SYS_ROOT/block/sda/device/model"
run mem
check_contains "mem 颗粒 vendor 为空时读 model" "颗粒   : Micron（美光）" "$OUT"
rm -f "$SCHED_SYS_ROOT/block/sda/device/vendor" "$SCHED_SYS_ROOT/block/sda/device/model"
run mem
check_contains "mem 颗粒无 sda 节点回退 boot 属性" "颗粒   : SK Hynix（海力士）" "$OUT"
printf 'SKhynix\n'         > "$SCHED_SYS_ROOT/block/sda/device/vendor"
printf 'KLUDG4UHDB-B2D1\n' > "$SCHED_SYS_ROOT/block/sda/device/model"

# ---- 8. restore 基线 ----
run mode benchmark
setup_game_proc
run mode gaming
check_eq "restore 前 cpuset top-app=gaming 值" "0-7" "$(cat "$SCHED_DEV_ROOT/cpuset/top-app/cpus")"
check_eq "restore 前线程已绑定(UnityMain=80)" "80" "$(cat "$MOCK_STATE/affinity/4242")"
check_contains "restore 前存在线程绑定记录" "4242|80|UnityMain" "$(cat "$SCHED_HOME/state/ext/thread/thread_applied")"
run restore
check_eq "restore 恢复线程 UnityMain=ff" "ff" "$(cat "$MOCK_STATE/affinity/4242")"
check_eq "restore 恢复线程 Worker Thread=ff" "ff" "$(cat "$MOCK_STATE/affinity/4244")"
check_eq "restore 删除 thread_applied" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_applied" ] && echo 1 || echo 0)"
check_eq "restore 删除 thread_active" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_active" ] && echo 1 || echo 0)"
teardown_game_proc
check_eq "restore 退出码" 0 "$LAST_RC"
check_eq "restore policy0 governor" schedutil "$(cat "$P0/scaling_governor")"
check_eq "restore policy0 min" 300000 "$(cat "$P0/scaling_min_freq")"
check_eq "restore policy0 max" 1800000 "$(cat "$P0/scaling_max_freq")"
check_eq "restore policy6 min" 500000 "$(cat "$P6/scaling_min_freq")"
check_eq "restore policy6 max" 2000000 "$(cat "$P6/scaling_max_freq")"
check_eq "restore gpu governor" msm-adreno-tz "$(cat "$GPU/devfreq/governor")"
check_eq "restore gpu min" 305000000 "$(cat "$GPU/devfreq/min_freq")"
check_eq "restore gpu max" 700000000 "$(cat "$GPU/devfreq/max_freq")"
check_eq "restore adrenoboost" 0 "$(cat "$GPU/adrenoboost")"
check_eq "restore force_clk_on" 0 "$(cat "$GPU/force_clk_on")"
check_eq "restore 触控" 0 "$(cat "$SCHED_SYS_ROOT/class/touch/touch_dev/game_mode")"
check_eq "restore vm swappiness" 100 "$(cat "$TMP/proc/sys/vm/swappiness")"
check_eq "restore vm dirty_ratio" 20 "$(cat "$TMP/proc/sys/vm/dirty_ratio")"
check_eq "restore vm dirty_background_ratio" 10 "$(cat "$TMP/proc/sys/vm/dirty_background_ratio")"
check_eq "restore vm dirty_writeback_centisecs" 500 "$(cat "$TMP/proc/sys/vm/dirty_writeback_centisecs")"
check_eq "restore vm dirty_expire_centisecs" 3000 "$(cat "$TMP/proc/sys/vm/dirty_expire_centisecs")"
check_eq "restore vm vfs_cache_pressure" 100 "$(cat "$TMP/proc/sys/vm/vfs_cache_pressure")"
check_eq "restore 解除 SF 强制" "service call SurfaceFlinger 1035 i32 -1" "$(tail -1 "$MOCK_LOG")"
check_eq "restore 清理状态文件" 0 "$([ -f "$SCHED_HOME/state/summary.txt" ] && echo 1 || echo 0)"
check_eq "restore cpuset top-app=0-7" "0-7" "$(cat "$SCHED_DEV_ROOT/cpuset/top-app/cpus")"
check_eq "restore cpuset foreground=0-5" "0-5" "$(cat "$SCHED_DEV_ROOT/cpuset/foreground/cpus")"
check_eq "restore cpuset background=0-3" "0-3" "$(cat "$SCHED_DEV_ROOT/cpuset/background/cpus")"
check_eq "restore 删除 cpuset 基线文件" 0 "$([ -f "$SCHED_HOME/state/ext/thread/cpuset_baseline" ] && echo 1 || echo 0)"
# restore 会删除 state/thread_engine；后续用例继续验证内置线程调度
mkdir -p "$SCHED_HOME/state/ext/thread"
printf '1' > "$SCHED_HOME/state/ext/thread/thread_engine"

# ---- 9. 内置调度：始终自己写 CPU/GPU，也不改外部管理器文件 ----
mkdir -p "$SCHED_DEV_ROOT/fas_rs" "$SCHED_SDCARD/Android/yc/uperf"
printf 'balance' > "$SCHED_DEV_ROOT/fas_rs/mode"
printf 'balance' > "$SCHED_SDCARD/Android/yc/uperf/cur_powermode"

run mode gaming
check_eq "内置: policy0 governor 已写" schedutil "$(cat "$P0/scaling_governor")"
check_eq "内置: policy0 min=gaming 配置" 1500000 "$(cat "$P0/scaling_min_freq")"
check_eq "内置: policy0 max=gaming 配置" 1800000 "$(cat "$P0/scaling_max_freq")"
check_eq "内置: policy6 min=gaming 配置" 1900000 "$(cat "$P6/scaling_min_freq")"
check_eq "内置: policy6 max=gaming 配置" 2000000 "$(cat "$P6/scaling_max_freq")"
check_eq "内置: gpu max=gaming 配置" 700000000 "$(cat "$GPU/devfreq/max_freq")"
check_eq "内置: 刷新率仍然生效(120)" 120 "$(cat "$MOCK_STATE/peak_refresh_rate")"
check_eq "内置: 触控仍然生效(1)" 1 "$(cat "$SCHED_SYS_ROOT/class/touch/touch_dev/game_mode")"
check_eq "内置: 内存调度仍然生效(swappiness=60)" 60 "$(cat "$TMP/proc/sys/vm/swappiness")"
check_eq "内置: 不修改 fas-rs/mode" balance "$(cat "$SCHED_DEV_ROOT/fas_rs/mode")"
check_eq "内置: 不修改 uperf/cur_powermode" balance "$(cat "$SCHED_SDCARD/Android/yc/uperf/cur_powermode")"
check_not_contains "内置: 摘要不含 delegate" "delegate" "$OUT"
check_contains "内置: guard 仍守护 vm" "vm/swappiness|60" "$(cat "$SCHED_HOME/state/guard.spec")"
check_contains "内置: guard 守护 cpuset top-app" "cpuset/top-app/cpus|0-7" "$(cat "$SCHED_HOME/state/guard.spec")"
check_contains "内置: guard 守护 cpuset background" "cpuset/background/cpus|4-5" "$(cat "$SCHED_HOME/state/guard.spec")"

run detect
check_contains "detect: 调度引擎为内置" "调度引擎: 内置" "$OUT"

# ---- 10. 跑分模式 --no-timeout 与内置调度 ----
run mode benchmark --no-timeout
check_eq "benchmark --no-timeout 不写 deadline" 0 "$([ -s "$SCHED_HOME/state/benchmark_deadline" ] && echo 1 || echo 0)"
check_eq "内置: benchmark 不修改 fas-rs/mode" balance "$(cat "$SCHED_DEV_ROOT/fas_rs/mode")"
check_eq "内置: benchmark 不修改 uperf/cur_powermode" balance "$(cat "$SCHED_SDCARD/Android/yc/uperf/cur_powermode")"

# ---- 10b. 应用独立模式：规则管理与校验 ----
printf 'com.android.launcher3' > "$MOCK_STATE/foreground"
run app set com.example.game gaming
check_eq "app set 退出码" 0 "$LAST_RC"
check_contains "app set 输出规则" "com.example.game → gaming" "$OUT"
run app set com.example.bench benchmark
check_eq "app set 第二条退出码" 0 "$LAST_RC"
run app set bad/pkg gaming
check_eq "app set 非法包名退出码=2" 2 "$LAST_RC"
run app set com.example.game turbo
check_eq "app set 非法模式退出码=2" 2 "$LAST_RC"
run app list
check_contains "app list 列出 game 规则" "com.example.game → gaming" "$OUT"
check_contains "app list 列出 bench 规则" "com.example.bench → benchmark" "$OUT"

# ---- 11. 守护进程：写 mode_target 即切模式 + 超时回退 ----
rm -rf "$SCHED_DEV_ROOT/fas_rs" "$SCHED_SDCARD/Android"
printf 'GUARD_ENABLED=0\n' > "$SCHED_HOME/conf/sched.conf"
run mode normal --no-lock
setup_game_proc
sh "$ROOT/daemon.sh" >/dev/null 2>&1 &
DAEMON_PID=$!
sleep 1
printf 'gaming' > "$SCHED_HOME/state/mode_target"
sleep 3
check_eq "daemon: 外部写 mode_target=gaming 生效" gaming "$(cat "$SCHED_HOME/state/mode_applied")"
check_eq "daemon: CPU 跟着变(gaming policy0 max)" 1800000 "$(cat "$P0/scaling_max_freq")"
# 守护进程路径同样要应用 cpuset（回归：daemon 曾经没加载 cpuset.sh）
check_eq "daemon: cpuset foreground=0-3" "0-3" "$(cat "$SCHED_DEV_ROOT/cpuset/foreground/cpus")"
check_eq "daemon: cpuset background=4-5" "4-5" "$(cat "$SCHED_DEV_ROOT/cpuset/background/cpus")"
check_eq "daemon: cpuset top-app 0-7(线程规则放开)" "0-7" "$(cat "$SCHED_DEV_ROOT/cpuset/top-app/cpus")"
check_eq "daemon: 线程规则绑定 UnityMain=80" "80" "$(cat "$MOCK_STATE/affinity/4242" 2>/dev/null)"
check_eq "daemon: 线程规则绑定 UnityGfxDeviceW=40" "40" "$(cat "$MOCK_STATE/affinity/4243" 2>/dev/null)"
check_eq "daemon: 线程规则绑定 Worker Thread=3f" "3f" "$(cat "$MOCK_STATE/affinity/4244" 2>/dev/null)"
check_eq "daemon: 线程规则 binder=ff" "ff" "$(cat "$MOCK_STATE/affinity/4247" 2>/dev/null)"
# 运行中新建的线程，由守护进程下一轮轮询补绑
mkdir -p "$TMP/proc/4246" "$TMP/proc/4242/task/4246"
printf 'LateThread\n' > "$TMP/proc/4242/task/4246/comm"
_i=0
while [ "$(cat "$MOCK_STATE/affinity/4246" 2>/dev/null)" != "3f" ] && [ "$_i" -lt 8 ]; do
  sleep 1; _i=$((_i + 1))
done
check_eq "daemon: 运行中新建线程自动补绑(3f)" "3f" "$(cat "$MOCK_STATE/affinity/4246" 2>/dev/null)"
# 超时回退：等 benchmark 应用后再把 deadline 改成过去时间
printf 'benchmark' > "$SCHED_HOME/state/mode_target"
_i=0
while [ "$(cat "$SCHED_HOME/state/mode_applied" 2>/dev/null)" != "benchmark" ] && [ "$_i" -lt 10 ]; do
  sleep 1; _i=$((_i + 1))
done
check_eq "daemon: benchmark 已应用" benchmark "$(cat "$SCHED_HOME/state/mode_applied")"
check_eq "daemon: 切 benchmark 恢复线程 UnityMain=ff" "ff" "$(cat "$MOCK_STATE/affinity/4242" 2>/dev/null)"
check_eq "daemon: 切 benchmark 清理线程状态" 0 "$([ -f "$SCHED_HOME/state/ext/thread/thread_applied" ] && echo 1 || echo 0)"
teardown_game_proc
printf '%s' "$(( $(date +%s) - 1 ))" > "$SCHED_HOME/state/benchmark_deadline"
_i=0
while [ "$(cat "$SCHED_HOME/state/mode_applied" 2>/dev/null)" != "normal" ] && [ "$_i" -lt 10 ]; do
  sleep 1; _i=$((_i + 1))
done
check_eq "daemon: 超时自动回退 normal" normal "$(cat "$SCHED_HOME/state/mode_applied")"
check_eq "daemon: 回退后 CPU governor 回 schedutil" schedutil "$(cat "$P0/scaling_governor")"
check_eq "daemon: 回退后 swappiness 回默认 100" 100 "$(cat "$TMP/proc/sys/vm/swappiness")"

# ---- 11b. 守护进程：应用独立模式 ----
printf 'com.example.game' > "$MOCK_STATE/foreground"
_i=0
while [ "$(cat "$SCHED_HOME/state/mode_applied" 2>/dev/null)" != "gaming" ] && [ "$_i" -lt 12 ]; do
  sleep 1; _i=$((_i + 1))
done
check_eq "app: 进入游戏应用自动切 gaming" gaming "$(cat "$SCHED_HOME/state/mode_applied")"
check_eq "app: CPU 跟着切(gaming 大核 max)" 2000000 "$(cat "$P6/scaling_max_freq")"
check_eq "app: 记录 active" com.example.game "$(cat "$SCHED_HOME/state/app_active" 2>/dev/null)"
check_eq "app: 记录 return=normal" normal "$(cat "$SCHED_HOME/state/app_return_mode" 2>/dev/null)"

printf 'com.android.launcher3' > "$MOCK_STATE/foreground"
_i=0
while [ "$(cat "$SCHED_HOME/state/mode_applied" 2>/dev/null)" != "normal" ] && [ "$_i" -lt 12 ]; do
  sleep 1; _i=$((_i + 1))
done
check_eq "app: 离开应用恢复 normal" normal "$(cat "$SCHED_HOME/state/mode_applied")"
check_eq "app: 离开后清理 active" 0 "$([ -f "$SCHED_HOME/state/app_active" ] && echo 1 || echo 0)"
check_eq "app: 离开后清理 return" 0 "$([ -f "$SCHED_HOME/state/app_return_mode" ] && echo 1 || echo 0)"

# 再进游戏 → 自动接管 gaming → app off 恢复进入前模式
printf 'com.example.game' > "$MOCK_STATE/foreground"
_i=0
while [ "$(cat "$SCHED_HOME/state/mode_applied" 2>/dev/null)" != "gaming" ] && [ "$_i" -lt 12 ]; do
  sleep 1; _i=$((_i + 1))
done
check_eq "app: 再次进入游戏接管 gaming" gaming "$(cat "$SCHED_HOME/state/mode_applied")"

run app off
check_eq "app off 退出码" 0 "$LAST_RC"
check_eq "app off 恢复进入前模式" normal "$(cat "$SCHED_HOME/state/mode_applied")"
check_contains "app off 输出说明" "恢复到进入应用前的模式: normal" "$OUT"
check_eq "app off 写入开关=0" 0 "$(cat "$SCHED_HOME/state/app_auto")"

run app on
_i=0
while [ "$(cat "$SCHED_HOME/state/mode_applied" 2>/dev/null)" != "gaming" ] && [ "$_i" -lt 12 ]; do
  sleep 1; _i=$((_i + 1))
done
check_eq "app on 重新接管 gaming" gaming "$(cat "$SCHED_HOME/state/mode_applied")"

printf 'com.android.launcher3' > "$MOCK_STATE/foreground"
_i=0
while [ "$(cat "$SCHED_HOME/state/mode_applied" 2>/dev/null)" != "normal" ] && [ "$_i" -lt 12 ]; do
  sleep 1; _i=$((_i + 1))
done
check_eq "app: 关闭重开后再离开仍恢复 normal" normal "$(cat "$SCHED_HOME/state/mode_applied")"

# 手动选择全局模式 → 暂停应用自动接管（回归：回到管理器 / 默认 normal 应用不再被切回普通）
run app set com.tencent.mm normal
printf 'com.tencent.mm' > "$MOCK_STATE/foreground"
_i=0
while [ "$(cat "$SCHED_HOME/state/app_active" 2>/dev/null)" != "com.tencent.mm" ] && [ "$_i" -lt 12 ]; do
  sleep 1; _i=$((_i + 1))
done
check_eq "lock: 默认 normal 应用被接管" com.tencent.mm "$(cat "$SCHED_HOME/state/app_active" 2>/dev/null)"
run mode gaming
check_eq "lock: 手动全局 gaming 生效" gaming "$(cat "$SCHED_HOME/state/mode_applied")"
check_eq "lock: skip=*" '*' "$(cat "$SCHED_HOME/state/app_skip" 2>/dev/null)"
check_eq "lock: 清理 active" 0 "$([ -f "$SCHED_HOME/state/app_active" ] && echo 1 || echo 0)"
sleep 6
check_eq "lock: 管理器前台保持 gaming" gaming "$(cat "$SCHED_HOME/state/mode_applied")"
printf 'com.android.launcher3' > "$MOCK_STATE/foreground"
sleep 5
printf 'com.tencent.mm' > "$MOCK_STATE/foreground"
sleep 6
check_eq "lock: 回到普通应用仍保持 gaming" gaming "$(cat "$SCHED_HOME/state/mode_applied")"
check_eq "lock: 锁定后无 active" 0 "$([ -f "$SCHED_HOME/state/app_active" ] && echo 1 || echo 0)"
run app list
check_contains "lock: app list 提示全局模式暂停" "手动选择了全局模式" "$OUT"

# 修改任意应用规则 → 解除锁定并恢复自动接管
run app set com.tencent.mm normal
check_eq "lock: app set 清除 skip" 0 "$([ -f "$SCHED_HOME/state/app_skip" ] && echo 1 || echo 0)"
_i=0
while { [ "$(cat "$SCHED_HOME/state/app_active" 2>/dev/null)" != "com.tencent.mm" ] || [ "$(cat "$SCHED_HOME/state/mode_applied" 2>/dev/null)" != "normal" ]; } && [ "$_i" -lt 15 ]; do
  sleep 1; _i=$((_i + 1))
done
check_eq "lock: 改规则后恢复接管 normal" normal "$(cat "$SCHED_HOME/state/mode_applied")"
check_eq "lock: 改规则后 active 重建" com.tencent.mm "$(cat "$SCHED_HOME/state/app_active" 2>/dev/null)"

# 再手动切全局模式（锁定）→ app on 可恢复接管
run mode gaming
check_eq "lock2: 手动全局 gaming" gaming "$(cat "$SCHED_HOME/state/mode_applied")"
run app on
check_eq "lock2: app on 清除 skip" 0 "$([ -f "$SCHED_HOME/state/app_skip" ] && echo 1 || echo 0)"
_i=0
while { [ "$(cat "$SCHED_HOME/state/app_active" 2>/dev/null)" != "com.tencent.mm" ] || [ "$(cat "$SCHED_HOME/state/mode_applied" 2>/dev/null)" != "normal" ]; } && [ "$_i" -lt 15 ]; do
  sleep 1; _i=$((_i + 1))
done
check_eq "lock2: app on 后恢复接管 normal" normal "$(cat "$SCHED_HOME/state/mode_applied")"

# --no-lock（开机初始化 / 跑分超时内部调用）不写全局锁定
run mode normal --no-lock
check_eq "lock: --no-lock 不写 skip" 0 "$([ -f "$SCHED_HOME/state/app_skip" ] && echo 1 || echo 0)"

kill "$DAEMON_PID" 2>/dev/null
wait "$DAEMON_PID" 2>/dev/null   # 等守护退出，避免残留进程干扰下一轮
rm -f "$SCHED_HOME/conf/sched.conf"

# ---- 12. 应用规则删除 ----
run app del com.example.game
check_eq "app del 退出码" 0 "$LAST_RC"
check_eq "app del 后规则被移除" 0 "$(grep -c '^com\.example\.game|' "$SCHED_HOME/conf/apps.conf" 2>/dev/null || true)"
run app clear
check_eq "app clear 删除规则文件" 0 "$([ -f "$SCHED_HOME/conf/apps.conf" ] && echo 1 || echo 0)"

# ---- 12b. app fg 立即识别一次前台并更新 state/app_fg ----
printf 'com.example.fg' > "$MOCK_STATE/foreground"
run app fg
check_eq "app fg 退出码" 0 "$LAST_RC"
check_eq "app fg 写入 state/app_fg" com.example.fg "$(cat "$SCHED_HOME/state/app_fg")"
check_contains "app fg 输出当前前台" "当前前台: com.example.fg" "$OUT"

# ---- 12c. 用户层应用扫描（app scan）----
run app scan --force
check_eq "app scan 退出码" 0 "$LAST_RC"
check_contains "app scan 输出数量" "已扫描用户层应用: 3 个" "$OUT"
check_contains "app scan 提示应用名已缓存" "应用名已缓存" "$OUT"
check_eq "app scan 写入 state/app_installed" "com.example.game
com.example.json
com.tencent.mm" "$(cat "$SCHED_HOME/state/app_installed")"
check_eq "app scan 写入时间戳" 1 "$([ -s "$SCHED_HOME/state/app_installed_ts" ] && echo 1 || echo 0)"
_pm_calls=$(grep -c '^pm list packages -3' "$MOCK_LOG" 2>/dev/null || true)
run app scan
check_eq "app scan 缓存有效时不重复扫描" "$_pm_calls" "$(grep -c '^pm list packages -3' "$MOCK_LOG" 2>/dev/null || true)"
check_contains "app scan 命中缓存提示" "缓存有效" "$OUT"
run app scan --force
check_eq "app scan --force 重新调用 pm" "$((_pm_calls + 1))" "$(grep -c '^pm list packages -3' "$MOCK_LOG" 2>/dev/null || true)"
run app list
check_contains "app list 显示已扫描用户应用" "已扫描用户应用: 3 个" "$OUT"

# 扫描后每个用户应用都有默认普通规则（没有「不接管」）
check_contains "app scan 默认补普通规则 game" "com.example.game|normal" "$(cat "$SCHED_HOME/conf/apps.conf")"
check_contains "app scan 默认补普通规则 json" "com.example.json|normal" "$(cat "$SCHED_HOME/conf/apps.conf")"
check_contains "app scan 默认补普通规则 mm" "com.tencent.mm|normal" "$(cat "$SCHED_HOME/conf/apps.conf")"
check_eq "app scan 默认补 3 条规则" 3 "$(grep -c '|normal$' "$SCHED_HOME/conf/apps.conf")"
check_eq "app scan 缓存应用名-微信" "微信" "$(awk -F'\t' '$1=="com.tencent.mm"{print $2}' "$SCHED_HOME/state/app_labels")"
check_eq "app scan 缓存应用名-游戏" "示例游戏" "$(awk -F'\t' '$1=="com.example.game"{print $2}' "$SCHED_HOME/state/app_labels")"
check_eq "app scan 缓存 3 个应用名" 3 "$(wc -l < "$SCHED_HOME/state/app_labels" | tr -d ' ')"
_ap_calls=$(grep -c '^app_process' "$MOCK_LOG" 2>/dev/null || true)
run app scan
check_eq "app scan 缓存命中不重复取应用名" "$_ap_calls" "$(grep -c '^app_process' "$MOCK_LOG" 2>/dev/null || true)"

# 用户应用删除规则 = 重置普通（不会回到无规则/不接管）
run app set com.example.json gaming
run app del com.example.json
check_contains "app del 用户应用提示重置普通" "已重置为普通模式: com.example.json" "$OUT"
check_contains "app del 后规则保留为 normal" "com.example.json|normal" "$(cat "$SCHED_HOME/conf/apps.conf")"
check_contains "app del 后仍为 3 条规则" "com.tencent.mm|normal" "$(cat "$SCHED_HOME/conf/apps.conf")"

# ---- 13. sched json（WebUI 数据接口）----
printf 'com.android.launcher3' > "$MOCK_STATE/foreground"
run app fg
run mode normal
_json_log_before=$(wc -c < "$SCHED_HOME/log/sched.log" 2>/dev/null | tr -d ' ')
run json
check_eq "json 退出码" 0 "$LAST_RC"
check_contains "json 顶层 ok" '"ok":true' "$OUT"
check_contains "json 版本" "\"version\":\"$(sh "$SCHED" version | awk '{print $2}')\"" "$OUT"
check_contains "json 平台 sm4375" '"id":"sm4375"' "$OUT"
check_contains "json 机型市场名" '"device":{"model":"Redmi Note 12 5G","brand":"Redmi"}' "$OUT"
check_contains "json 已应用模式 normal" '"mode_applied":"normal"' "$OUT"
check_contains "json 前台包名" '"foreground":"com.android.launcher3"' "$OUT"
check_contains "json 守护状态" '"daemon_running":false' "$OUT"
check_contains "json 小核实测" '"governor":"schedutil","min":700000,"max":1800000,"range":[300000,1800000]' "$OUT"
check_contains "json 大核实测" '"governor":"schedutil","min":900000,"max":1900000,"range":[500000,2000000]' "$OUT"
check_contains "json GPU 实测" '"governor":"msm-adreno-tz","min":400000000,"max":700000000' "$OUT"
check_contains "json GPU 范围" '"range":[305000000,700000000]' "$OUT"
check_contains "json GPU 频点含 400" '"available":[305000000,400000000,410000000,500000000,590000000,700000000]' "$OUT"
check_not_contains "json 无外部管理器字段" '"manager"' "$OUT"
check_not_contains "json 无 peak_setting 字段" '"peak_setting"' "$OUT"
check_contains "json 刷新率已应用 120Hz" '"applied":"120Hz（config id=3）"' "$OUT"
check_contains "json 显示模式列表" '"modes":[[1,60.000],[2,90.000],[3,120.000]]' "$OUT"
check_contains "json 触控命中 1/6" '"hits":1,"candidates":6' "$OUT"
check_contains "json 内存 7.5GiB" '"total_gib":"7.5"' "$OUT"
check_contains "json 内存颗粒" '"vendor":"SK Hynix（海力士）"' "$OUT"
check_contains "json zram" '"zram":"zram0:3072MB"' "$OUT"
check_contains "json normal 小核 profile" '"normal":{"label":"普通","little":{"governor":"schedutil","min":700000,"max":1800000' "$OUT"
check_contains "json normal 大核 profile" '"big":{"governor":"schedutil","min":900000,"max":1900000' "$OUT"
check_contains "json normal gpu profile" '"gpu":{"governor":"msm-adreno-tz","min":400000000,"max":700000000,"adrenoboost":"0","force_on":false}' "$OUT"
check_contains "json normal vm 全默认" '"vm":["","","","","",""]' "$OUT"
check_contains "json gaming 小核 profile" '"gaming":{"label":"游戏","little":{"governor":"schedutil","min":1500000,"max":1800000,"up_limit":"500","down_limit":"20000","hispeed":1800000,"boost":"1"}' "$OUT"
check_contains "json gaming gpu profile" '"gpu":{"governor":"msm-adreno-tz","min":500000000,"max":700000000,"adrenoboost":"2","force_on":false}' "$OUT"
check_contains "json gaming vm" '"vm":["60","15","5","300","2000","120"]' "$OUT"
check_contains "json powersave 小核 profile" '"powersave":{"label":"省电","little":{"governor":"schedutil","min":300000,"max":1100000,"up_limit":"2000","down_limit":"5000","hispeed":1100000,"boost":"0"}' "$OUT"
check_contains "json powersave 大核 profile" '"big":{"governor":"schedutil","min":500000,"max":1300000,"up_limit":"2000","down_limit":"5000","hispeed":1300000,"boost":"0"}' "$OUT"
check_contains "json powersave gpu profile" '"gpu":{"governor":"msm-adreno-tz","min":305000000,"max":410000000,"adrenoboost":"0","force_on":false}' "$OUT"
check_contains "json powersave 刷新率 60" '"refresh":"60","touch":"normal","vm":["","","","","",""],"benchmark_timeout":0,"cpuset":{"enabled":false' "$OUT"
check_contains "json gaming cpuset 配置" '"cpuset":{"enabled":true,"top_app":"big","ui":"little:0-3","foreground":"little:0-3","background":"little:4-5","system_background":"little:4-5","restricted":"little:4-5"}' "$OUT"
check_contains "json cpuset 当前值" '"cpuset":{"top-app":"0-7"' "$OUT"
check_contains "json 线程规则未启用" '"thread":{"enabled":false' "$OUT"
check_contains "json 线程规则空计数" '"rules":0,"apps":[],"applied":0,"target":"","compile":null}' "$OUT"
check_contains "json benchmark 小核锁定" '"little":{"governor":"performance","min":1800000,"max":1800000,"up_limit":"","down_limit":"","hispeed":0,"boost":""}' "$OUT"
check_contains "json benchmark gpu force" '"gpu":{"governor":"performance","min":700000000,"max":700000000,"adrenoboost":"3","force_on":true}' "$OUT"
check_contains "json benchmark 超时" '"benchmark_timeout":600' "$OUT"
check_contains "json 默认规则-全普通" '"apps":[{"pkg":"com.example.game","mode":"normal"},{"pkg":"com.example.json","mode":"normal"},{"pkg":"com.tencent.mm","mode":"normal"}]' "$OUT"
check_contains "json 已扫描用户应用列表" '"installed":["com.example.game","com.example.json","com.tencent.mm"]' "$OUT"
check_contains "json 应用名映射" '"labels":{"com.example.game":"示例游戏","com.example.json":"JSON 工具","com.tencent.mm":"微信"}' "$OUT"
check_eq "json installed_at 非 0" 1 "$(printf '%s' "$OUT" | grep -c '"installed_at":[1-9][0-9]*' || true)"
check_contains "json 日志尾部数组" '"log_tail":[' "$OUT"
check_eq "json 只读：不改 mode_applied" normal "$(cat "$SCHED_HOME/state/mode_applied")"
_json_log_after=$(wc -c < "$SCHED_HOME/log/sched.log" 2>/dev/null | tr -d ' ')
check_eq "json 只读：不写日志" "$_json_log_before" "$_json_log_after"
if command -v python3 >/dev/null 2>&1; then
  _json_ok=$(printf '%s' "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["profiles"]["gaming"]["gpu"]["min"]==500000000 and d["state"]["mode_applied"]=="normal" and d["profiles"]["normal"]["little"]["max"]==1800000 and d["profiles"]["normal"]["gpu"]["max"]==700000000 and d["profiles"]["powersave"]["gpu"]["max"]==410000000 and d["profiles"]["gaming"]["cpuset"]["enabled"] is True and d["profiles"]["gaming"]["cpuset"]["top_app"]=="big" and d["profiles"]["gaming"]["cpuset"]["background"]=="little:4-5" and d["profiles"]["normal"]["cpuset"]["enabled"] is False and d["thread"]["enabled"] is False and d["thread"]["rules"]==0 and d["state"]["foreground"]=="com.android.launcher3" and "manager" not in d and len(d["installed"])==3 and d["installed_at"]>0 and d["labels"]["com.tencent.mm"]=="微信" and len(d["apps"])==3 and all(a["mode"]=="normal" for a in d["apps"]); print("ok")' 2>/dev/null)
  check_eq "json 可被标准解析器解析" ok "$_json_ok"
fi
# 平台探测缓存（v1.2.2 性能优化）：mode 等写操作写缓存，json 只读不写，detect 绕过缓存
_pc="$SCHED_HOME/state/platform.cache"
check_eq "平台缓存: mode 后生成" "2.2.1|sm4375" "$(cat "$_pc" 2>/dev/null)"
rm -f "$_pc"
run json
check_eq "平台缓存: json 只读不创建缓存" 0 "$([ -f "$_pc" ] && echo 1 || echo 0)"
check_contains "平台缓存: 无缓存 json 仍识别 sm4375" '"id":"sm4375"' "$OUT"
run mode normal
check_eq "平台缓存: mode 写回缓存" "2.2.1|sm4375" "$(cat "$_pc" 2>/dev/null)"
printf '0.0.0|sm4375\n' > "$_pc"
run json
check_contains "平台缓存: 旧版本缓存失效重探测" '"id":"sm4375"' "$OUT"
check_eq "平台缓存: json 不覆盖旧缓存" "0.0.0|sm4375" "$(cat "$_pc" 2>/dev/null)"
run mode normal
check_eq "平台缓存: mode 刷新失效缓存" "2.2.1|sm4375" "$(cat "$_pc" 2>/dev/null)"
# 带应用规则时 json 同步反映
run app set com.example.json gaming
run json
check_contains "json 反映应用规则" '"apps":[{"pkg":"com.example.game","mode":"normal"},{"pkg":"com.example.json","mode":"gaming"},{"pkg":"com.tencent.mm","mode":"normal"}]' "$OUT"
run app set com.example.game powersave
check_eq "app set powersave 退出码" 0 "$LAST_RC"
check_contains "app set powersave 写入规则" "com.example.game|powersave" "$(cat "$SCHED_HOME/conf/apps.conf")"
run json
check_contains "json 反映 powersave 应用规则" '{"pkg":"com.example.game","mode":"powersave"}' "$OUT"
run app clear
check_contains "app clear 重置提示" "已重置全部用户应用为普通模式" "$OUT"
check_eq "app clear 后 3 个应用仍为默认普通" 3 "$(grep -c '|normal$' "$SCHED_HOME/conf/apps.conf")"

# json 读取应用接管状态（app_active / app_return_mode）
printf 'com.example.game' > "$SCHED_HOME/state/app_active"
printf 'normal' > "$SCHED_HOME/state/app_return_mode"
run json
check_contains "json 读取应用接管状态" '"app_active":"com.example.game","app_return":"normal"' "$OUT"
rm -f "$SCHED_HOME/state/app_active" "$SCHED_HOME/state/app_return_mode"

# json 跑分剩余秒数取自 benchmark_deadline（不是 -1）
run mode benchmark
run json
_brem=$(printf '%s' "$OUT" | sed -n 's/.*"bench_remaining":\([-0-9]*\).*/\1/p')
if [ -n "$_brem" ] && [ "$_brem" -ge 590 ] && [ "$_brem" -le 600 ]; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1))
  printf 'FAIL json bench_remaining 正数且约 600\n     期望: [590..600]\n     实际: [%s]\n' "$_brem"
fi
run mode normal

# ---- 13. 无 cpuset 目录时降级：gaming 照常应用 ----
mv "$SCHED_DEV_ROOT/cpuset" "$SCHED_DEV_ROOT/cpuset.bak"
run mode gaming
check_eq "无 cpuset: gaming 退出码" 0 "$LAST_RC"
check_eq "无 cpuset: 调频照常(1500000)" 1500000 "$(cat "$P0/scaling_min_freq")"
check_eq "无 cpuset: GPU 照常(700000000)" 700000000 "$(cat "$GPU/devfreq/max_freq")"
check_not_contains "无 cpuset: 摘要不出现线程亲和性行" "线程亲和性:" "$OUT"
run mode normal
mv "$SCHED_DEV_ROOT/cpuset.bak" "$SCHED_DEV_ROOT/cpuset"

# ---- 13b. 新平台识别（骁龙 4 系 4 Gen 2 / 4s Gen 2 / 4 Gen 4 / 4 Gen 5 与 6 Gen 5，未真机验证）----
cp "$SCHED_SYS_ROOT/devices/soc0/machine" "$TMP/machine.bak"
printf 'Qualcomm Technologies, Inc. SM4450\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
check_contains "detect 识别平台 sm4450" "平台: sm4450 - " "$OUT"
check_contains "sm4450 对应骁龙 4 Gen 2" "Snapdragon 4 Gen 2" "$OUT"
check_contains "sm4450 标注未真机验证" "未真机验证" "$OUT"
printf 'Qualcomm Technologies, Inc. SM4450-AF\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
check_contains "detect 识别平台 sm4450-af" "平台: sm4450-af - " "$OUT"
check_contains "sm4450-af 对应骁龙 4 Gen 4" "Snapdragon 4 Gen 4" "$OUT"
check_not_contains "sm4450-af 不误判为 sm4450" "平台: sm4450 - " "$OUT"
printf 'Qualcomm Technologies, Inc. Snapdragon 4s Gen 2\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
check_contains "detect 识别骁龙 4s Gen 2" "平台: sm4635 - " "$OUT"
check_contains "sm4635 对应骁龙 4s Gen 2" "Snapdragon 4s Gen 2" "$OUT"
printf 'Qualcomm Technologies, Inc. Unknown\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN MOCK_BOARD_PLATFORM=pitti sh "$SCHED" detect 2>&1)
check_contains "detect 按代号 pitti 识别 sm4635" "平台: sm4635 - " "$OUT"
check_contains "骁龙 4s Gen 2 标注未真机验证" "未真机验证" "$OUT"
printf 'Qualcomm Technologies, Inc. SM4850\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=SM4850 sh "$SCHED" detect 2>&1)
check_contains "detect 识别平台 sm4850" "sm4850" "$OUT"
printf 'Qualcomm Technologies, Inc. SM6850\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=SM6850 sh "$SCHED" detect 2>&1)
check_contains "detect 识别平台 sm6850" "sm6850" "$OUT"
printf 'Qualcomm Technologies, Inc. Malabar\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN MOCK_BOARD_PLATFORM=malabar sh "$SCHED" detect 2>&1)
check_contains "detect 按代号 malabar 识别 sm4850" "sm4850" "$OUT"
check_contains "新平台标注未真机验证" "未真机验证" "$OUT"
cp "$TMP/machine.bak" "$SCHED_SYS_ROOT/devices/soc0/machine"

# ---- 13b-2. 骁龙 4 系 410 及以上老平台识别（均按公开规格预填，未真机验证）----
cp "$SCHED_SYS_ROOT/devices/soc0/machine" "$TMP/machine.bak"
_plat_check() { # 描述 machine 期望id [board_platform]
  printf '%s\n' "$2" > "$SCHED_SYS_ROOT/devices/soc0/machine"
  if [ -n "$4" ]; then
    OUT=$(MOCK_SOC_MODEL=UNKNOWN MOCK_BOARD_PLATFORM="$4" sh "$SCHED" detect 2>&1)
  else
    OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
  fi
  check_contains "detect 识别 $1" "平台: $3 - " "$OUT"
  check_contains "$1 标注未真机验证" "未真机验证" "$OUT"
}
_plat_check "骁龙 410/412 (MSM8916)" "Qualcomm Technologies, Inc. MSM8916" "msm8916"
_plat_check "骁龙 415 (MSM8929)" "Qualcomm Technologies, Inc. MSM8929" "msm8929"
_plat_check "骁龙 615/616 按代号 msm8939" "Qualcomm Technologies, Inc. Unknown" "msm8939" "msm8939"
_plat_check "骁龙 425 (MSM8917)" "Qualcomm Technologies, Inc. MSM8917" "msm8917"
_plat_check "骁龙 427 (MSM8920)" "Qualcomm Technologies, Inc. MSM8920" "msm8920"
_plat_check "骁龙 429 (SDM429)" "Qualcomm Technologies, Inc. SDM429" "sdm429"
_plat_check "骁龙 430 (MSM8937)" "Qualcomm Technologies, Inc. MSM8937" "msm8937"
_plat_check "骁龙 435 (MSM8940)" "Qualcomm Technologies, Inc. MSM8940" "msm8940"
_plat_check "骁龙 439 (SDM439)" "Qualcomm Technologies, Inc. SDM439" "sdm439"
_plat_check "骁龙 450 (SDM450)" "Qualcomm Technologies, Inc. SDM450" "sdm450"
_plat_check "骁龙 460 (SM4250)" "Qualcomm Technologies, Inc. SM4250" "sm4250"
_plat_check "骁龙 460 按代号 atoll" "Qualcomm Technologies, Inc. Unknown" "sm4250" "atoll"
_plat_check "骁龙 480 (SM4350)" "Qualcomm Technologies, Inc. SM4350" "sm4350"
_plat_check "骁龙 480+ (SM4350-AC)" "Qualcomm Technologies, Inc. SM4350-AC" "sm4350-ac"
printf 'Qualcomm Technologies, Inc. Snapdragon 480+\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
check_contains "Snapdragon 480+ 识别为 sm4350-ac" "平台: sm4350-ac - " "$OUT"
check_not_contains "Snapdragon 480+ 不误判为 sm4350" "平台: sm4350 - " "$OUT"
printf 'Qualcomm Technologies, Inc. SM4350\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
check_not_contains "SM4350 不误判为 sm4350-ac" "平台: sm4350-ac - " "$OUT"
# 共用代号 holi：明确型号优先于代号（SM4375 不再被 holi 误判为 SM4350）
printf 'Qualcomm Technologies, Inc. SM4375\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=SM4375 MOCK_BOARD_PLATFORM=holi sh "$SCHED" detect 2>&1)
check_contains "SM4375 + holi 识别为 sm4375" "平台: sm4375 - " "$OUT"
check_not_contains "SM4375 + holi 不误判为 sm4350" "平台: sm4350 - " "$OUT"
OUT=$(MOCK_SOC_MODEL=UNKNOWN MOCK_BOARD_PLATFORM=holi sh "$SCHED" detect 2>&1)
check_contains "仅 holi 落到已验证的 sm4375" "平台: sm4375 - " "$OUT"
printf 'Qualcomm Technologies, Inc. SM4350\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=SM4350 MOCK_BOARD_PLATFORM=holi sh "$SCHED" detect 2>&1)
check_contains "SM4350 + holi 仍识别为 sm4350" "平台: sm4350 - " "$OUT"
cp "$TMP/machine.bak" "$SCHED_SYS_ROOT/devices/soc0/machine"

# ---- 13b-3. 骁龙 6 系全部带 Gen 型号识别（均按公开规格预填，未真机验证）----
cp "$SCHED_SYS_ROOT/devices/soc0/machine" "$TMP/machine.bak"
_plat_check "骁龙 6 Gen 1 (SM6450)" "Qualcomm Technologies, Inc. SM6450" "sm6450"
_plat_check "骁龙 6 Gen 3 (SM6475)" "Qualcomm Technologies, Inc. SM6475" "sm6475"
_plat_check "骁龙 6 Gen 4 (SM6650)" "Qualcomm Technologies, Inc. SM6650" "sm6650"
_plat_check "骁龙 6 Gen 5 (SM6850)" "Qualcomm Technologies, Inc. SM6850" "sm6850"
_plat_check "骁龙 6s 4G Gen 1 (SM6115)" "Qualcomm Technologies, Inc. SM6115" "sm6115"
_plat_check "骁龙 6s 4G Gen 2 (SM6225)" "Qualcomm Technologies, Inc. SM6225" "sm6225"
_plat_check "骁龙 6s Gen 3 (SM6375)" "Qualcomm Technologies, Inc. SM6375" "sm6375"
_plat_check "骁龙 6s Gen 4 (SM6435)" "Qualcomm Technologies, Inc. SM6435" "sm6435"
printf 'Qualcomm Technologies, Inc. Snapdragon 6 Gen 4\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
check_contains "Snapdragon 6 Gen 4 识别为 sm6650" "平台: sm6650 - " "$OUT"
check_contains "sm6650 对应骁龙 6 Gen 4" "Snapdragon 6 Gen 4" "$OUT"
check_contains "sm6650 标注未真机验证" "未真机验证" "$OUT"
printf 'Qualcomm Technologies, Inc. Snapdragon 6s Gen 3\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
check_contains "Snapdragon 6s Gen 3 识别为 sm6375" "平台: sm6375 - " "$OUT"
printf 'Qualcomm Technologies, Inc. Snapdragon 6s 4G Gen 1\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
check_contains "Snapdragon 6s 4G Gen 1 识别为 sm6115" "平台: sm6115 - " "$OUT"
check_not_contains "Snapdragon 6s 4G Gen 1 不误判为 6s Gen 4" "平台: sm6435 - " "$OUT"
printf 'Qualcomm Technologies, Inc. Snapdragon 6s Gen 2\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
check_contains "Snapdragon 6s Gen 2 识别为 sm6225" "平台: sm6225 - " "$OUT"
printf 'Qualcomm Technologies, Inc. Snapdragon 6 Gen 1\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
check_contains "Snapdragon 6 Gen 1 识别为 sm6450" "平台: sm6450 - " "$OUT"
printf 'Qualcomm Technologies, Inc. Unknown\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN MOCK_BOARD_PLATFORM=parrot sh "$SCHED" detect 2>&1)
check_not_contains "板级代号 parrot 不误判为 sm6450" "平台: sm6450 - " "$OUT"

# ---- 13b-4. 骁龙 6 系经典数字型号识别（610–695，均按公开规格预填，未真机验证）----
_plat_check "骁龙 610 (MSM8936)" "Qualcomm Technologies, Inc. MSM8936" "msm8936"
_plat_check "骁龙 615/616 (MSM8939)" "Qualcomm Technologies, Inc. MSM8939" "msm8939"
_plat_check "骁龙 617 (MSM8952)" "Qualcomm Technologies, Inc. MSM8952" "msm8952"
_plat_check "骁龙 625/626 (MSM8953)" "Qualcomm Technologies, Inc. MSM8953" "msm8953"
_plat_check "骁龙 630 (SDM630)" "Qualcomm Technologies, Inc. SDM630" "sdm630"
_plat_check "骁龙 632 (SDM632)" "Qualcomm Technologies, Inc. SDM632" "sdm632"
_plat_check "骁龙 636 (SDM636)" "Qualcomm Technologies, Inc. SDM636" "sdm636"
_plat_check "骁龙 650 (MSM8956)" "Qualcomm Technologies, Inc. MSM8956" "msm8956"
_plat_check "骁龙 652/653 (MSM8976)" "Qualcomm Technologies, Inc. MSM8976" "msm8976"
_plat_check "骁龙 660 (SDM660)" "Qualcomm Technologies, Inc. SDM660" "sdm660"
_plat_check "骁龙 665 (SM6125)" "Qualcomm Technologies, Inc. SM6125" "sm6125"
_plat_check "骁龙 670 (SDM670)" "Qualcomm Technologies, Inc. SDM670" "sdm670"
_plat_check "骁龙 675 (SM6150)" "Qualcomm Technologies, Inc. SM6150" "sm6150"
_plat_check "骁龙 678 (SM6150-AC)" "Qualcomm Technologies, Inc. SM6150-AC" "sm6150-ac"
_plat_check "骁龙 690 (SM6350)" "Qualcomm Technologies, Inc. SM6350" "sm6350"
# 经典型号别名：662 / 680 / 685 / 695 与现有 6s 4G Gen 1 / 6s 4G Gen 2 / 6s Gen 3 同源
for _pair in "Snapdragon 662|sm6115" "Snapdragon 680|sm6225" "Snapdragon 685|sm6225" "Snapdragon 695|sm6375"; do
  _name=${_pair%%|*}; _exp=${_pair##*|}
  printf 'Qualcomm Technologies, Inc. %s\n' "$_name" > "$SCHED_SYS_ROOT/devices/soc0/machine"
  OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
  check_contains "$_name 识别为 $_exp" "平台: $_exp - " "$OUT"
done
# 防误判：678 不落到 675，675 不落到 678；msm8939 不落到 415
printf 'Qualcomm Technologies, Inc. SM6150-AC\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
check_contains "骁龙 678 识别为 sm6150-ac" "平台: sm6150-ac - " "$OUT"
check_not_contains "骁龙 678 不误判为 sm6150" "平台: sm6150 - " "$OUT"
printf 'Qualcomm Technologies, Inc. SM6150\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
check_not_contains "骁龙 675 不误判为 sm6150-ac" "平台: sm6150-ac - " "$OUT"
printf 'Qualcomm Technologies, Inc. MSM8939\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
check_not_contains "MSM8939 不误判为 msm8929" "平台: msm8929 - " "$OUT"
printf 'Qualcomm Technologies, Inc. MSM8976 Pro\n' > "$SCHED_SYS_ROOT/devices/soc0/machine"
OUT=$(MOCK_SOC_MODEL=UNKNOWN sh "$SCHED" detect 2>&1)
check_contains "骁龙 653 (MSM8976 Pro) 识别为 msm8976" "平台: msm8976 - " "$OUT"
# 单集群 / 2+6 经典平台核心拓扑
check_eq "msm8936 单集群 4 核" "4/0" "$(sh -c '. "$1/platforms/msm8936.sh"; echo "${CPU_LITTLE_CORES}/${CPU_BIG_CORES}"' _ "$ROOT")"
check_eq "msm8953 单集群 8 核" "8/0" "$(sh -c '. "$1/platforms/msm8953.sh"; echo "${CPU_LITTLE_CORES}/${CPU_BIG_CORES}"' _ "$ROOT")"
check_eq "msm8956 2+4 拓扑" "4/2" "$(sh -c '. "$1/platforms/msm8956.sh"; echo "${CPU_LITTLE_CORES}/${CPU_BIG_CORES}"' _ "$ROOT")"
check_eq "sdm670 2+6 拓扑" "6/2" "$(sh -c '. "$1/platforms/sdm670.sh"; echo "${CPU_LITTLE_CORES}/${CPU_BIG_CORES}"' _ "$ROOT")"
cp "$TMP/machine.bak" "$SCHED_SYS_ROOT/devices/soc0/machine"

# ---- 13c. 单集群（无独立大核）与老 kgsl（无 devfreq）自动降级 ----
mv "$P6" "$TMP/policy6.bak"
cp "$SCHED_DEV_ROOT/cpuset/top-app/cpus" "$TMP/cpuset_top.bak"
cp "$SCHED_DEV_ROOT/cpuset/background/cpus" "$TMP/cpuset_bg.bak"
run mode gaming
check_eq "单集群: gaming 退出码" 0 "$LAST_RC"
check_eq "单集群: 不生成 thread_active" "no" "$([ -f "$SCHED_HOME/state/ext/thread/thread_active" ] && echo yes || echo no)"
check_eq "单集群: cpuset top-app 保持原值" "$(cat "$TMP/cpuset_top.bak")" "$(cat "$SCHED_DEV_ROOT/cpuset/top-app/cpus")"
check_eq "单集群: cpuset background 保持原值" "$(cat "$TMP/cpuset_bg.bak")" "$(cat "$SCHED_DEV_ROOT/cpuset/background/cpus")"
check_contains "单集群: 日志记录跳过" "单一 CPU 集群" "$(cat "$SCHED_HOME/log/sched.log" 2>/dev/null)"
run mode normal

mv "$GPU/devfreq" "$TMP/gpu_devfreq.bak"
printf '305000000\n' > "$GPU/min_gpuclk"
printf '700000000\n' > "$GPU/max_gpuclk"
printf 'msm-adreno-tz\n' > "$GPU/governor"
run mode gaming
check_eq "老 kgsl: gaming max_gpuclk 锁最高" 700000000 "$(cat "$GPU/max_gpuclk")"
check_eq "老 kgsl: gaming min_gpuclk 显式490→500MHz" 500000000 "$(cat "$GPU/min_gpuclk")"
run mode powersave
check_eq "老 kgsl: powersave max_gpuclk 27%→410MHz" 410000000 "$(cat "$GPU/max_gpuclk")"
run mode normal
check_eq "老 kgsl: normal max_gpuclk 100%→700MHz" 700000000 "$(cat "$GPU/max_gpuclk")"
rm -f "$GPU/min_gpuclk" "$GPU/max_gpuclk" "$GPU/governor"
mv "$TMP/gpu_devfreq.bak" "$GPU/devfreq"
mv "$TMP/policy6.bak" "$P6"
run mode gaming
check_eq "恢复双集群: thread_active 重新生成" "yes" "$([ -f "$SCHED_HOME/state/ext/thread/thread_active" ] && echo yes || echo no)"
run mode normal

# GPU 改为百分比后，新平台按自己的频点表锁最高档（模拟 SM4850：最高 840MHz）
cp "$GPU/gpu_available_frequencies" "$TMP/gpu_avail.bak"
cp "$GPU/devfreq/available_frequencies" "$TMP/gpu_devfreq_avail.bak"
printf '840000000 700000000 600000000 500000000 400000000 305000000\n' > "$GPU/gpu_available_frequencies"
printf '305000000 400000000 500000000 600000000 700000000 840000000\n' > "$GPU/devfreq/available_frequencies"
run mode gaming
check_eq "新平台 gaming GPU 锁最高档 840MHz" 840000000 "$(cat "$GPU/devfreq/max_freq")"
check_eq "新平台 gaming GPU 下限 显式490→500MHz" 500000000 "$(cat "$GPU/devfreq/min_freq")"
run mode normal
check_eq "新平台 normal GPU 上限 100%→840MHz" 840000000 "$(cat "$GPU/devfreq/max_freq")"
run mode powersave
check_eq "新平台 powersave GPU 上限 27%≈400MHz" 400000000 "$(cat "$GPU/devfreq/max_freq")"
run mode normal
cp "$TMP/gpu_avail.bak" "$GPU/gpu_available_frequencies"
cp "$TMP/gpu_devfreq_avail.bak" "$GPU/devfreq/available_frequencies"
run mode gaming
check_eq "恢复 SM4375 频点表后 gaming GPU=700MHz" 700000000 "$(cat "$GPU/devfreq/max_freq")"
run mode normal

# ---- 13d. 三集群（模拟 6 Gen 4：4×A520 0-3 + 3×A720 4-6 + 1×A720 7）----
P4="$SCHED_SYS_ROOT/devices/system/cpu/cpufreq/policy4"
cp -a "$P6" "$P4"
mkdir -p "$TMP/sm6650_p6"
for _f in related_cpus cpuinfo_min_freq cpuinfo_max_freq scaling_available_frequencies scaling_min_freq scaling_max_freq; do
  cp "$P6/$_f" "$TMP/sm6650_p6/$_f"
done
cp "$P0/related_cpus" "$TMP/sm6650_p0_rel.bak"
printf '0 1 2 3\n' > "$P0/related_cpus"
printf '4 5 6\n' > "$P4/related_cpus"
printf '7\n' > "$P6/related_cpus"
printf '1500000\n' > "$P4/cpuinfo_min_freq"
printf '2200000\n' > "$P4/cpuinfo_max_freq"
printf '1500000 1800000 2000000 2200000\n' > "$P4/scaling_available_frequencies"
printf '1500000\n' > "$P4/scaling_min_freq"
printf '2200000\n' > "$P4/scaling_max_freq"
printf '1600000\n' > "$P6/cpuinfo_min_freq"
printf '2300000\n' > "$P6/cpuinfo_max_freq"
printf '1600000 1800000 1900000 2000000 2100000 2300000\n' > "$P6/scaling_available_frequencies"
run mode gaming
check_eq "三集群: gaming 退出码" 0 "$LAST_RC"
check_eq "三集群: 中间集群 governor=schedutil" schedutil "$(cat "$P4/scaling_governor")"
check_eq "三集群: 中间集群 max 100%→2.2GHz" 2200000 "$(cat "$P4/scaling_max_freq")"
check_eq "三集群: 中间集群 min 100%→2.2GHz" 2200000 "$(cat "$P4/scaling_min_freq")"
check_eq "三集群: 最高集群 max 100%→2.3GHz" 2300000 "$(cat "$P6/scaling_max_freq")"
check_eq "三集群: 小核 max 100%→1.8GHz" 1800000 "$(cat "$P0/scaling_max_freq")"
check_eq "三集群: thread_active 已生成" "yes" "$([ -f "$SCHED_HOME/state/ext/thread/thread_active" ] && echo yes || echo no)"
OUT=$(sh "$SCHED" thread 2>&1)
check_contains "三集群: 大核共享池含中间集群" "大核共享池: CPU 7 6 5 4 (mask f0)" "$OUT"
run mode normal
check_eq "三集群: normal 中间集群 governor=schedutil" schedutil "$(cat "$P4/scaling_governor")"
rm -rf "$P4"
cp "$TMP/sm6650_p0_rel.bak" "$P0/related_cpus"
for _f in related_cpus cpuinfo_min_freq cpuinfo_max_freq scaling_available_frequencies scaling_min_freq scaling_max_freq; do
  cp "$TMP/sm6650_p6/$_f" "$P6/$_f"
done
run mode normal

# ---- 13e. 内置线程调度总开关（默认关，实验性；sched thread on|off）----
run mode normal
rm -f "$SCHED_HOME/state/ext/thread/thread_engine"
run thread status
check_contains "线程开关: 默认显示已关闭" "线程调度引擎: 已关闭" "$OUT"
run mode gaming
check_eq "线程开关: 默认 gaming 退出码" 0 "$LAST_RC"
check_eq "线程开关: 默认 gaming 不生成 thread_active" "no" "$([ -f "$SCHED_HOME/state/ext/thread/thread_active" ] && echo yes || echo no)"
check_eq "线程开关: 默认 gaming cpuset top-app 保持原值" "$(cat "$TMP/cpuset_top.bak")" "$(cat "$SCHED_DEV_ROOT/cpuset/top-app/cpus")"
check_eq "线程开关: 默认 gaming cpuset background 保持原值" "$(cat "$TMP/cpuset_bg.bak")" "$(cat "$SCHED_DEV_ROOT/cpuset/background/cpus")"
check_contains "线程开关: 默认 gaming 摘要标记线程调度已关闭" "线程调度: 已关闭" "$(cat "$SCHED_HOME/state/summary.txt")"
check_contains "线程开关: 默认 detect 显示外部线程模块" "外部线程模块" "$(sh "$SCHED" detect 2>&1)"
check_eq "线程开关: 默认不影响 gaming 大核上限" 2000000 "$(cat "$P6/scaling_max_freq")"
check_eq "线程开关: 默认不影响 gaming 小核上限" 1800000 "$(cat "$P0/scaling_max_freq")"
check_eq "线程开关: 默认不影响 gaming GPU 下限" 500000000 "$(cat "$GPU/devfreq/min_freq")"
check_eq "线程开关: 默认不影响 gaming GPU 上限" 700000000 "$(cat "$GPU/devfreq/max_freq")"
OUT=$(sh "$SCHED" json 2>&1)
_json_ok=$(printf '%s' "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["switches"]["thread"] is False and d["thread"]["enabled"] is False; print("ok")' 2>/dev/null)
check_eq "线程开关: 默认 json switches.thread=false" "ok" "$_json_ok"
run thread apply
check_eq "线程开关: 关闭时 thread apply 拒绝" 1 "$LAST_RC"
check_contains "线程开关: apply 提示已关闭" "线程调度扩展已关闭" "$OUT"
run thread on
check_eq "线程开关: on 退出码" 0 "$LAST_RC"
check_eq "线程开关: on 后 thread_engine=1" "1" "$(cat "$SCHED_HOME/state/ext/thread/thread_engine")"
check_eq "线程开关: on 后 gaming 生成 thread_active" "yes" "$([ -f "$SCHED_HOME/state/ext/thread/thread_active" ] && echo yes || echo no)"
check_eq "线程开关: on 后 cpuset top-app=all(0-7)" "0-7" "$(cat "$SCHED_DEV_ROOT/cpuset/top-app/cpus")"
OUT=$(sh "$SCHED" json 2>&1)
_json_ok=$(printf '%s' "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["switches"]["thread"] is True and d["thread"]["enabled"] is True; print("ok")' 2>/dev/null)
check_eq "线程开关: on 后 json switches.thread=true" "ok" "$_json_ok"
run thread off
check_eq "线程开关: off 退出码" 0 "$LAST_RC"
check_eq "线程开关: 写入 state/thread_engine=0" "0" "$(cat "$SCHED_HOME/state/ext/thread/thread_engine")"
check_eq "线程开关: off 后不生成 thread_active" "no" "$([ -f "$SCHED_HOME/state/ext/thread/thread_active" ] && echo yes || echo no)"
check_eq "线程开关: off 后清理 thread_sample" "no" "$([ -f "$SCHED_HOME/state/ext/thread/thread_sample" ] && echo yes || echo no)"
check_eq "线程开关: off 后清理 thread_applied" "no" "$([ -f "$SCHED_HOME/state/ext/thread/thread_applied" ] && echo yes || echo no)"
check_eq "线程开关: off 后 cpuset top-app 恢复原值" "$(cat "$TMP/cpuset_top.bak")" "$(cat "$SCHED_DEV_ROOT/cpuset/top-app/cpus")"
check_eq "线程开关: off 后 cpuset background 恢复原值" "$(cat "$TMP/cpuset_bg.bak")" "$(cat "$SCHED_DEV_ROOT/cpuset/background/cpus")"
check_contains "线程开关: off 输出提示" "线程调度扩展: 已关闭" "$OUT"
run mode gaming
check_eq "线程开关: off 下切 gaming 仍不生成 thread_active" "no" "$([ -f "$SCHED_HOME/state/ext/thread/thread_active" ] && echo yes || echo no)"
run mode normal
check_eq "线程开关: 回到 normal 后清理 thread_active" "no" "$([ -f "$SCHED_HOME/state/ext/thread/thread_active" ] && echo yes || echo no)"
run thread on
check_eq "线程开关: 无激活模式时也能打开" "1" "$(cat "$SCHED_HOME/state/ext/thread/thread_engine")"
run thread off
check_eq "线程开关: 无激活模式时也能关闭" "0" "$(cat "$SCHED_HOME/state/ext/thread/thread_engine")"
rm -f "$SCHED_HOME/state/ext/thread/thread_engine"

# ---- 13f. 按应用「不接管线程」/ 火影推荐 / Unity 引擎特征 ----
setup_auto_proc
mock_total 300000
export THREAD_NOW=1700005000
printf '1' > "$SCHED_HOME/state/ext/thread/thread_engine"
run mode gaming
check_eq "不接管线程: 初始 UnityMain 绑定共享大核 c0" "c0" "$(cat "$MOCK_STATE/affinity/5000")"
run app set com.example.game gaming
run app nothread com.example.game on
check_eq "不接管线程: 退出码" 0 "$LAST_RC"
check_contains "不接管线程: 规则保留模式并加第三列" "com.example.game|gaming|nothread" "$(cat "$SCHED_HOME/conf/apps.conf")"
run app list
check_contains "不接管线程: app list 标记" "com.example.game → gaming（不接管线程）" "$OUT"
OUT=$(sh "$SCHED" json 2>&1)
check_contains "不接管线程: json 带 nothread 标记" '"pkg":"com.example.game","mode":"gaming","nothread":true' "$OUT"
run thread apply
check_eq "不接管线程: 释放 UnityMain→ff" "ff" "$(cat "$MOCK_STATE/affinity/5000")"
check_eq "不接管线程: 释放 RenderThread→ff" "ff" "$(cat "$MOCK_STATE/affinity/5002")"
check_eq "不接管线程: 释放 Worker→ff" "ff" "$(cat "$MOCK_STATE/affinity/5001")"
check_eq "不接管线程: 释放 Loader→ff" "ff" "$(cat "$MOCK_STATE/affinity/5003")"
check_eq "不接管线程: 清理 thread_applied" "no" "$([ -f "$SCHED_HOME/state/ext/thread/thread_applied" ] && echo yes || echo no)"
check_eq "不接管线程: 清理 thread_sample" "no" "$([ -f "$SCHED_HOME/state/ext/thread/thread_sample" ] && echo yes || echo no)"
check_eq "不接管线程: 清理 thread_pending" "no" "$([ -f "$SCHED_HOME/state/ext/thread/thread_pending" ] && echo yes || echo no)"
mock_total 301600; run thread apply
check_eq "不接管线程: 重复轮询不写 affinity(保持 ff)" "ff" "$(cat "$MOCK_STATE/affinity/5000")"
run app nothread com.example.game off
check_eq "恢复接管线程: 退出码" 0 "$LAST_RC"
check_contains "恢复接管线程: 规则回到两列" "com.example.game|gaming" "$(cat "$SCHED_HOME/conf/apps.conf")"
check_not_contains "恢复接管线程: 移除 nothread 列" "com.example.game|gaming|nothread" "$(cat "$SCHED_HOME/conf/apps.conf")"
run thread apply
check_eq "恢复接管线程: UnityMain 重新绑定 c0" "c0" "$(cat "$MOCK_STATE/affinity/5000")"
run app del com.example.game
run mode normal
rm -f "$SCHED_HOME/conf/apps.conf"
teardown_auto_proc

# 火影忍者手游扫描默认推荐：gaming|nothread
mkdir -p "$SCHED_HOME/conf"
printf 'com.tencent.KiHan\n' > "$SCHED_HOME/state/app_installed"
_ki_out=$(SCHED_ROOT="$ROOT" sh -c '. "$SCHED_ROOT/lib/common.sh" 2>/dev/null; . "$SCHED_ROOT/lib/app.sh"; app_fill_defaults; cat "$APP_RULES_FILE"' 2>/dev/null)
check_contains "火影推荐: 扫描默认 gaming|nothread" "com.tencent.KiHan|gaming|nothread" "$_ki_out"
rm -f "$SCHED_HOME/conf/apps.conf"
printf 'com.example.game\ncom.example.json\ncom.tencent.mm\n' > "$SCHED_HOME/state/app_installed"

# FMOD 特征同样识别为 Unity 游戏（不依赖 UnityMain 线程名）
setup_auto_proc
printf 'FMOD Audio\n' > "$TMP/proc/5000/task/5000/comm"
mock_total 310000
export THREAD_NOW=1700006000
run mode gaming
OUT=$(sh "$SCHED" thread 2>&1)
check_contains "引擎特征: FMOD 识别为 Unity" "引擎特征: Unity" "$OUT"
run mode normal
teardown_auto_proc
unset THREAD_NOW
rm -f "$SCHED_HOME/state/ext/thread/thread_engine"

# ---- 14. WebUI 更新检查静态检查（无服务器，直连 GitHub 公开接口）----
_web=$(cat "$ROOT/magisk/webroot/index.html")
check_contains "WebUI 含检查更新按钮" 'id="upd-check"' "$_web"
check_contains "WebUI 直连 GitHub Release 接口" 'api.github.com/repos/' "$_web"
check_contains "WebUI 备用源 jsDelivr module.prop" 'cdn.jsdelivr.net/gh/' "$_web"
check_contains "WebUI 外部链接仅允许本仓库" 'github\.com\/hao553\/Fnn' "$_web"

# ---- 15. v1.1.2 精简与反馈信息静态检查 ----
check_not_contains "WebUI 已移除本次操作卡片" 'id="ops"' "$_web"
check_not_contains "WebUI 已移除内置调度说明卡片" "内置调度" "$_web"
check_contains "WebUI 含反馈邮箱" '861741279@qq.com' "$_web"
_prop=$(cat "$ROOT/magisk/module.prop")

# ---- 16. v1.1.3 英文文档与版本静态检查 ----
_en="$ROOT/README_EN.md"
[ -f "$_en" ] || { echo "FAIL README_EN.md 存在"; FAIL=$((FAIL+1)); }
check_contains "README_EN 含项目名" 'Fnn' "$(cat "$_en" 2>/dev/null)"
check_contains "README_EN 含中文 README 链接" '[README.md](README.md)' "$(cat "$_en" 2>/dev/null)"
check_contains "README 含英文版链接" '[English](README_EN.md)' "$(cat "$ROOT/README.md")"
check_contains "README_EN 含反馈邮箱" '861741279@qq.com' "$(cat "$_en" 2>/dev/null)"

# ---- 17. v1.2.0 WebUI 中英文双语与全系 4 系适配静态检查 ----
check_contains "WebUI 含头部语言切换按钮" 'id="lang-btn"' "$_web"
check_contains "WebUI 含语言选项卡片" 'id="lang-chips"' "$_web"
check_contains "WebUI 含 English 选项" 'data-lang="en"' "$_web"
check_contains "WebUI 含英文模式标签" 'data-en="Performance mode"' "$_web"
check_contains "WebUI 含英文状态摘要" 'data-en="Status summary"' "$_web"
check_contains "WebUI 含语言切换逻辑" 'function applyLang' "$_web"
check_contains "WebUI 语言设置持久化" "fnn_lang" "$_web"
check_contains "WebUI 反馈卡片版本已更新" 'Fnn v2.2.1' "$_web"
check_not_contains "WebUI 无旧版本号 v1.1.2" 'Fnn v1.1.2' "$_web"
check_not_contains "WebUI 无旧版本号 v1.2.0" 'Fnn v1.2.0' "$_web"
check_not_contains "WebUI 无旧版本号 v1.2.1" 'Fnn v1.2.1' "$_web"
check_contains "README 标注 v2.2.1" 'v2.2.1' "$(cat "$ROOT/README.md")"
check_contains "README_EN 标注 v2.2.1" 'v2.2.1' "$(cat "$ROOT/README_EN.md")"
check_contains "module.prop 版本 v2.2.1" 'version=v2.2.1' "$_prop"
check_contains "module.prop versionCode 32" 'versionCode=32' "$_prop"

# ---- 17b. v1.2.1 内置线程调度开关静态检查 ----
check_contains "WebUI 含内置线程调度开关" 'id="thread-switch"' "$_web"
check_contains "WebUI 含英文线程调度标题" 'data-en="Thread scheduling extension"' "$_web"
check_contains "WebUI 线程开关调用 thread on/off" "'thread on' : 'thread off'" "$_web"
check_contains "WebUI 状态页读取 switches.thread" 'sw.thread === false' "$_web"
check_contains "WebUI 有线程开关事件绑定" "\$('thread-switch').addEventListener" "$_web"
check_contains "web.awk 输出 switches.thread" 'thread_val' "$(cat "$ROOT/lib/web.awk")"
check_contains "脚本含 thread_engine_enabled" 'thread_engine_enabled()' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "脚本支持 THREAD_ENGINE_ENABLED 配置" 'THREAD_ENGINE_ENABLED' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "sched 帮助含 thread on|off" 'thread [status|apply|on|off]' "$(cat "$ROOT/sched")"
check_contains "README 说明关闭内置线程调度" 'sched thread off' "$(cat "$ROOT/README.md")"
check_contains "README_EN 说明关闭内置线程调度" 'sched thread off' "$(cat "$ROOT/README_EN.md")"

# ---- 17c. v1.2.1 通用优化与按应用不接管线程静态检查 ----
check_contains "WebUI 含按应用不接管线程选项" '不接管线程' "$_web"
check_contains "WebUI 含线程策略下拉" 'select.rule-thread' "$_web"
check_contains "WebUI 调用 app nothread" 'app nothread' "$_web"
check_contains "WebUI 线程说明标记实验性" '实验性' "$_web"
check_contains "WebUI 提示不要同开外部CPU调频" '外部 CPU 频率调度' "$_web"
check_contains "threads.sh 共享大核池输出" '大核共享池' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "threads.sh 尖峰参数" 'TH_ACTIVE_SPIKE_PCT' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "threads.sh Unity 引擎特征" 'thread_comm_is_unity' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "app.sh 不接管线程查询" 'app_thread_is_nothread' "$(cat "$ROOT/lib/app.sh")"
check_contains "gaming.conf 尖峰参数" 'THREAD_SPIKE_PCT=60' "$(cat "$ROOT/ext/thread/profiles/gaming.conf")"
check_contains "gaming.conf GPU 最低 70%" 'GPU_MIN_PCT=70' "$(cat "$ROOT/profiles/gaming.conf")"
check_contains "ext.sh 内置线程默认关" 'THREAD_ENGINE_ENABLED:=0' "$(cat "$ROOT/ext/thread/ext.sh")"
check_contains "README 说明不接管线程" '不接管线程' "$(cat "$ROOT/README.md")"
check_contains "README 说明不要同开外部CPU调频" '外部 CPU 频率调度' "$(cat "$ROOT/README.md")"
check_contains "README_EN 说明 Threads off" 'Threads off' "$(cat "$ROOT/README_EN.md")"
check_contains "README_EN 说明外部CPU调频提示" 'do not enable an external CPU frequency scheduler' "$(cat "$ROOT/README_EN.md")"
check_contains "sched 帮助含 app nothread" 'nothread <包名> on|off' "$(cat "$ROOT/sched")"

# ---- 17d. v1.2.2 两级分级 / 未知观察 / 短窗尖峰 / GPU 490MHz 静态检查 ----
check_contains "v1.2.2 WebUI 两级分级说明" '两级分级' "$_web"
check_contains "v1.2.2 WebUI 500ms 短窗尖峰说明" '500ms 短窗尖峰' "$_web"
check_contains "v1.2.2 WebUI 反馈版本" 'Fnn v2.2.1' "$_web"
check_contains "v1.2.2 threads.sh 短窗采样函数" 'thread_sample_window()' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "v1.2.2 threads.sh 未知观察函数" 'thread_observe_unknown()' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "v1.2.2 threads.sh 小核前台掩码" 'THREAD_MASK_LITTLE_FG=' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "v1.2.2 threads.sh 小核后台掩码" 'THREAD_MASK_LITTLE_BG=' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "v1.2.2 threads.sh 唤醒门槛" 'TH_ACTIVE_SPIKE_WAKE' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "v1.2.2 threads.sh 观察状态" 'STATE_THREAD_OBS' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "v1.2.2 threads.sh 小核分组输出" '小核分组: 前台工作 CPU' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "v1.2.2 threads.sh Low 含 GC Thread" 'GC Thread' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "v1.2.2 threads.sh MainThread 关键角色" 'MainThread' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "v1.2.2 threads.sh FMOD/Choreograph 归 WORK" '*FMOD*' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "v1.2.2 threads.sh 临时尖峰标记" 'TH_TEMP_' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "v1.2.2 threads.sh 状态文件注释" '|up(临时尖峰标记)' "$(cat "$ROOT/README.md")"
check_contains "v1.2.2 gaming.conf GPU 显式 490MHz" 'GPU_MIN_MHZ=490' "$(cat "$ROOT/profiles/gaming.conf")"
check_contains "v1.2.2 gaming.conf 短窗 500ms" 'THREAD_SAMPLE_MS=500' "$(cat "$ROOT/ext/thread/profiles/gaming.conf")"
check_contains "v1.2.2 gaming.conf 观察期 2000ms" 'THREAD_OBSERVE_MS=2000' "$(cat "$ROOT/ext/thread/profiles/gaming.conf")"
check_contains "v1.2.2 gaming.conf 观察采样 250ms" 'THREAD_OBS_SAMPLE_MS=250' "$(cat "$ROOT/ext/thread/profiles/gaming.conf")"
check_contains "v1.2.2 gaming.conf 观察峰值 60" 'THREAD_OBS_PEAK_PCT=60' "$(cat "$ROOT/ext/thread/profiles/gaming.conf")"
check_contains "v1.2.2 gaming.conf 观察均值 30" 'THREAD_OBS_AVG_PCT=30' "$(cat "$ROOT/ext/thread/profiles/gaming.conf")"
check_contains "v1.2.2 gaming.conf 尖峰唤醒 20" 'THREAD_SPIKE_WAKE=20' "$(cat "$ROOT/ext/thread/profiles/gaming.conf")"
check_contains "v1.2.2 gaming.conf 单窗尖峰" 'THREAD_SPIKE_WINDOWS=1' "$(cat "$ROOT/ext/thread/profiles/gaming.conf")"
check_contains "v1.2.2 README 两级分级" '两级分级' "$(cat "$ROOT/README.md")"
check_contains "v1.2.2 README 490MHz" '490MHz' "$(cat "$ROOT/README.md")"
check_contains "v1.2.2 README 观察2s" '观察 2s' "$(cat "$ROOT/README.md")"
check_contains "v1.2.2 README_EN two-level split" 'two-level split' "$(cat "$ROOT/README_EN.md")"
check_contains "v1.2.2 README_EN 490MHz" '490MHz' "$(cat "$ROOT/README_EN.md")"
check_contains "v1.2.2 sched 帮助两级分级" '两级分级' "$(cat "$ROOT/sched")"
check_contains "v1.2.2 ext.sh 观察状态文件" 'STATE_THREAD_OBS=' "$(cat "$ROOT/ext/thread/ext.sh")"
check_contains "v1.2.2 ext.sh restore 清理观察状态" 'STATE_THREAD_OBS' "$(cat "$ROOT/ext/thread/ext.sh")"
check_contains "v1.2.2 customize 描述" '两级分级' "$(cat "$ROOT/magisk/customize.sh")"
check_contains "v1.2.2 module.prop 描述" '两级分级' "$_prop"

# ---- 17e. v1.2.2 手动编译窗口静态检查 ----
check_contains "compile WebUI 开启按钮" 'id="compile-on"' "$_web"
check_contains "compile WebUI 结束按钮" 'id="compile-off"' "$_web"
check_contains "compile WebUI 状态行" 'id="compile-state"' "$_web"
check_contains "compile WebUI 调用 compile on" "runAction('compile on'" "$_web"
check_contains "compile WebUI 调用 compile off" "runAction('compile off'" "$_web"
check_contains "compile 中文 WebUI 说明" '编译窗口' "$_web"
check_contains "compile 英文 WebUI 说明" 'Compile window' "$_web"
check_contains "compile threads.sh cmd_compile" 'cmd_compile()' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "compile threads.sh 状态解析" 'thread_compile_parse()' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "compile threads.sh 低载日志" '编译窗口结束：连续' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "compile threads.sh 状态文件" 'STATE_THREAD_COMPILE' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "compile ext.sh 状态变量" 'STATE_THREAD_COMPILE=' "$(cat "$ROOT/ext/thread/ext.sh")"
check_contains "compile ext.sh 默认值" 'THREAD_COMPILE_MAX_MS=300000' "$(cat "$ROOT/ext/thread/ext.sh")"
check_contains "compile ext.sh restore 清理" 'STATE_THREAD_COMPILE' "$(cat "$ROOT/ext/thread/ext.sh")"
check_contains "compile gaming.conf 300s" 'THREAD_COMPILE_MAX_MS=300000' "$(cat "$ROOT/ext/thread/profiles/gaming.conf")"
check_contains "compile sched 用法" 'compile [on [秒]|off|status]' "$(cat "$ROOT/sched")"
check_contains "compile sched 路由" 'compile) ext_dispatch_cmd thread compile' "$(cat "$ROOT/sched")"
check_contains "compile web.awk 字段" 'PS_THREAD_COMPILE' "$(cat "$ROOT/lib/web.awk")"
check_contains "compile web.sh 环境" 'PS_THREAD_COMPILE=' "$(cat "$ROOT/lib/web.sh")"
check_contains "compile README 说明" 'sched compile on' "$(cat "$ROOT/README.md")"
check_contains "compile README_EN 说明" 'sched compile on' "$(cat "$ROOT/README_EN.md")"
check_contains "compile customize 说明" 'sched compile on' "$(cat "$ROOT/magisk/customize.sh")"
check_contains "compile module.prop 描述" '编译窗口' "$_prop"
check_contains "auto-compile threads.sh 自动识别函数" 'thread_compile_auto_try()' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "auto-compile threads.sh 特征词参数" 'THREAD_COMPILE_AUTO_HINTS' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "auto-compile threads.sh 冷却函数" 'thread_compile_cooldown_ok()' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "auto-compile threads.sh 停用标记" 'STATE_THREAD_COMPILE_SUPPRESS' "$(cat "$ROOT/ext/thread/lib/threads.sh")"
check_contains "auto-compile ext.sh 状态变量" 'STATE_THREAD_COMPILE_AUTO=' "$(cat "$ROOT/ext/thread/ext.sh")"
check_contains "auto-compile ext.sh 默认开" 'THREAD_COMPILE_AUTO=1' "$(cat "$ROOT/ext/thread/ext.sh")"
check_contains "auto-compile gaming.conf 默认开" 'THREAD_COMPILE_AUTO=1' "$(cat "$ROOT/ext/thread/profiles/gaming.conf")"
check_contains "auto-compile gaming.conf 突发表" 'THREAD_COMPILE_AUTO_BURST=3' "$(cat "$ROOT/ext/thread/profiles/gaming.conf")"
check_contains "auto-compile WebUI 来源判断" "cp.src === 'auto'" "$_web"
check_contains "auto-compile WebUI 自动提示" '自动识别到着色器编译' "$_web"
check_contains "auto-compile web.awk 来源字段" 'cparts[5] == "auto"' "$(cat "$ROOT/lib/web.awk")"
check_contains "auto-compile thread_json 来源字段" 'cparts[5] == "auto"' "$(cat "$ROOT/ext/thread/lib/thread_json.awk")"
check_contains "auto-compile sched 用法" '自动命中' "$(cat "$ROOT/sched")"
check_contains "auto-compile customize 说明" '自动识别着色器编译' "$(cat "$ROOT/magisk/customize.sh")"

# ---- 18. v2.0 扩展框架（核心 / 扩展分离、安装卸载、降级、迁移、模板） ----
# 18a 无扩展降级（隔离 SCHED_HOME / SCHED_EXT_DIR，不影响主测试环境）
_noext_home="$TMP/noext-home"; _noext_ext="$TMP/noext-ext"
mkdir -p "$_noext_home" "$_noext_ext"
run_noext() { OUT=$(SCHED_HOME="$_noext_home" SCHED_EXT_DIR="$_noext_ext" sh "$SCHED" "$@" 2>&1); LAST_RC=$?; }
run_noext mode normal
check_eq "无扩展: mode normal 退出码" 0 "$LAST_RC"
run_noext json
check_contains "无扩展: json ext_api=1" '"ext_api":1' "$OUT"
check_contains "无扩展: json thread=null" '"thread":null' "$OUT"
check_contains "无扩展: json mem=null" '"mem":null' "$OUT"
check_contains "无扩展: json extensions 空" '"extensions":[]' "$OUT"
if command -v python3 >/dev/null 2>&1; then
  _ne_ok=$(printf '%s' "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["ext_api"]==1 and d["thread"] is None and d["mem"] is None and d["extensions"]==[] and d["version"]=="2.2.1"; print("ok")' 2>/dev/null)
  check_eq "无扩展: json 可解析且字段正确" ok "$_ne_ok"
fi
run_noext thread
check_eq "无扩展: thread 退出码 1" 1 "$LAST_RC"
check_contains "无扩展: thread 提示安装模块" "未安装线程调度扩展（Fnn 线程模块）" "$OUT"
check_contains "无扩展: thread 提示安装命令" "sched ext install <Fnn-ext-thread-v1.0.0.zip>" "$OUT"
run_noext compile status
check_eq "无扩展: compile 退出码 1" 1 "$LAST_RC"
run_noext mem
check_eq "无扩展: mem 退出码 1" 1 "$LAST_RC"
check_contains "无扩展: mem 提示安装内存模块" "未安装（vm 参数微调由 Fnn 内存优化模块提供）" "$OUT"
check_contains "无扩展: mem 仍显示总容量" "总容量 : " "$OUT"
check_contains "无扩展: mem 仍显示颗粒" "颗粒   : " "$OUT"
run_noext status
check_eq "无扩展: status 正常" 0 "$LAST_RC"
check_contains "无扩展: status 显示扩展未安装" "扩展: 未安装" "$OUT"
run_noext detect
check_contains "无扩展: detect 线程扩展未安装" "线程扩展: 未安装" "$OUT"
run version
check_contains "核心版本 2.2.1" "Fnn 2.2.1" "$OUT"

# 18b 扩展自描述 / 列表 / 校验
run ext api --json
check_eq "ext api --json 退出码" 0 "$LAST_RC"
if command -v python3 >/dev/null 2>&1; then
  _api_ok=$(printf '%s' "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["api"]==1 and d["core"]=="2.2.1" and "ext_apply" in d["required_functions"] and "ext_restore" in d["required_functions"] and "ext_interval" in d["optional_functions"]; print("ok")' 2>/dev/null)
  check_eq "ext api --json 字段正确" ok "$_api_ok"
fi
check_contains "ext api --json 列出 kind thread" '"kinds":["thread","mem"]' "$OUT"
run ext list
check_eq "ext list 退出码" 0 "$LAST_RC"
check_contains "ext list 显示 core 2.2.1 / EXT_API=1" "核心 2.2.1 · 接口 EXT_API=1" "$OUT"
check_contains "ext list 列出 thread" "thread  " "$OUT"
check_contains "ext list 列出 mem" "mem  " "$OUT"
check_contains "ext list 标记兼容" "[兼容]" "$OUT"
run ext check "$ROOT/ext/thread"
check_eq "ext check thread 目录通过" 0 "$LAST_RC"
run ext check "$ROOT/ext/mem"
check_eq "ext check mem 目录通过" 0 "$LAST_RC"

# 18c 校验拒绝：缺文件 / 缺函数 / 接口不兼容 / 核心版本不足 / kind / id / 语法 / 路径穿越打包
_bp="$TMP/badpkg"
_reset_bp() { rm -rf "$_bp"; cp -a "$ROOT/ext/thread" "$_bp"; }
_reset_bp; rm -f "$_bp/ext.sh"
run ext check "$_bp"
check_eq "ext check 缺 ext.sh 拒绝" 1 "$LAST_RC"
check_contains "ext check 缺 ext.sh 提示" "缺少 ext.sh" "$OUT"
_reset_bp; sed -i 's/^ext_restore()/ext_restore_x()/' "$_bp/ext.sh"
run ext check "$_bp"
check_eq "ext check 缺必需函数拒绝" 1 "$LAST_RC"
check_contains "ext check 缺必需函数提示" "缺少必需函数 ext_restore()" "$OUT"
_reset_bp; sed -i 's/^EXT_API=.*/EXT_API=2/' "$_bp/ext.conf"
run ext check "$_bp"
check_eq "ext check EXT_API=2 拒绝" 1 "$LAST_RC"
check_contains "ext check EXT_API 不兼容提示" "接口版本不兼容" "$OUT"
_reset_bp; sed -i 's/^EXT_MIN_CORE=.*/EXT_MIN_CORE=9.0.0/' "$_bp/ext.conf"
run ext check "$_bp"
check_eq "ext check 核心版本不足拒绝" 1 "$LAST_RC"
check_contains "ext check 核心版本不足提示" "需要核心版本 ≥ 9.0.0" "$OUT"
_reset_bp; sed -i 's/^EXT_KIND=.*/EXT_KIND=foo/' "$_bp/ext.conf"
run ext check "$_bp"
check_eq "ext check 未知 kind 拒绝" 1 "$LAST_RC"
check_contains "ext check 未知 kind 提示" "EXT_KIND 必须是 thread 或 mem" "$OUT"
_reset_bp; sed -i 's/^EXT_ID=.*/EXT_ID=..\/evil/' "$_bp/ext.conf"
run ext check "$_bp"
check_eq "ext check 非法 id 拒绝" 1 "$LAST_RC"
check_contains "ext check 非法 id 提示" "EXT_ID 非法" "$OUT"
_reset_bp; printf '\nif then\n' >> "$_bp/ext.sh"
run ext check "$_bp"
check_eq "ext check 语法错误拒绝" 1 "$LAST_RC"
check_contains "ext check 语法错误提示" "ext.sh 语法错误" "$OUT"
if command -v python3 >/dev/null 2>&1 && command -v unzip >/dev/null 2>&1; then
  _bz="$TMP/bad-ext.zip"
  python3 - "$_bz" <<'PYZ'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1], "w")
z.writestr("../evil.txt", "x")
z.writestr("ext.conf", "EXT_ID=bad\nEXT_NAME=bad\nEXT_KIND=mem\nEXT_API=1\nEXT_VERSION=1.0.0\nEXT_MIN_CORE=2.0.0\n")
z.close()
PYZ
  run ext check "$_bz"
  check_eq "ext check 路径穿越 zip 拒绝" 1 "$LAST_RC"
  check_contains "ext check 路径穿越提示" "扩展包包含非法路径" "$OUT"
  # 合法 zip（由仓库 ext/thread 现场打包）可通过校验
  _gz="$TMP/good-ext.zip"
  python3 - "$ROOT/ext/thread" "$_gz" <<'PYZ'
import os, sys, zipfile
src, dst = sys.argv[1], sys.argv[2]
z = zipfile.ZipFile(dst, "w")
for root, dirs, files in os.walk(src):
    for f in files:
        full = os.path.join(root, f)
        z.write(full, os.path.relpath(full, src))
z.close()
PYZ
  run ext check "$_gz"
  check_eq "ext check 合法 zip 通过" 0 "$LAST_RC"
fi

# 18d 安装 / 升级 / 卸载 / 内存扩展应用（隔离 home 与扩展根目录）
_up_home="$TMP/ext-up-home"; _up_root="$TMP/ext-up-root"
mkdir -p "$_up_home" "$_up_root"
run_up() { OUT=$(SCHED_HOME="$_up_home" SCHED_EXT_DIR="$_up_root" sh "$SCHED" "$@" 2>&1); LAST_RC=$?; }
run_up mode normal
check_eq "ext 生命周期: 初始 mode 成功" 0 "$LAST_RC"
run_up ext install "$ROOT/ext/thread"
check_eq "ext install thread 退出码" 0 "$LAST_RC"
check_eq "ext install 后代码目录存在" 1 "$([ -f "$_up_root/thread/ext.sh" ] && echo 1 || echo 0)"
check_contains "ext install 写入 installed 清单" "thread|1.0.0|1|thread|" "$(cat "$_up_home/state/ext/installed" 2>/dev/null)"
run_up json
check_contains "ext install 后 json thread 非空" '"thread":{' "$OUT"
check_contains "ext install 后 json mem 仍 null" '"mem":null' "$OUT"
check_contains "ext install 后 json extensions 含 thread" '"id":"thread"' "$OUT"
if command -v python3 >/dev/null 2>&1; then
  _ei_ok=$(printf '%s' "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); e=d["extensions"]; assert len(e)==1 and e[0]["id"]=="thread" and e[0]["kind"]=="thread" and e[0]["version"]=="1.0.0" and e[0]["compatible"] is True and e[0]["installed"] is True and d["thread"] is not None, e; print("ok")' 2>/dev/null)
  check_eq "ext install 后 json extensions 字段正确" ok "$_ei_ok"
fi
# 升级：同 id 新版本替换并更新清单
_upkg="$TMP/ext-thread-101"
rm -rf "$_upkg"; cp -a "$ROOT/ext/thread" "$_upkg"
sed -i 's/^EXT_VERSION=.*/EXT_VERSION=1.0.1/' "$_upkg/ext.conf"
run_up ext install "$_upkg"
check_eq "ext 升级 1.0.1 退出码" 0 "$LAST_RC"
check_contains "ext 升级后 installed 记录 1.0.1" "thread|1.0.1|1|thread|" "$(cat "$_up_home/state/ext/installed" 2>/dev/null)"
run_up ext list
check_contains "ext list 显示升级后的 v1.0.1" "v1.0.1" "$OUT"
# 卸载：先 restore，再删文件、清清单，JSON 回到 null
run_up ext remove thread
check_eq "ext remove thread 退出码" 0 "$LAST_RC"
check_eq "ext remove 删除代码目录" 0 "$([ -d "$_up_root/thread" ] && echo 1 || echo 0)"
check_eq "ext remove 清理 installed" 0 "$(grep -c '^thread|' "$_up_home/state/ext/installed" 2>/dev/null || true)"
run_up json
check_contains "ext remove 后 json thread 回 null" '"thread":null' "$OUT"
check_contains "ext remove 后 json extensions 空" '"extensions":[]' "$OUT"
# 安装内存扩展后切模式应用 vm 参数；normal 恢复默认
run_up ext install "$ROOT/ext/mem"
check_eq "ext install mem 退出码" 0 "$LAST_RC"
run_up mode gaming
check_eq "ext mem 安装后 gaming swappiness=60" 60 "$(cat "$TMP/proc/sys/vm/swappiness")"
run_up mode normal
check_eq "ext mem 安装后 normal swappiness 回默认 100" 100 "$(cat "$TMP/proc/sys/vm/swappiness")"
run_up restore
check_eq "ext restore 在隔离 home 中退出码" 0 "$LAST_RC"

# 18e 旧版状态迁移（v1.2.2 → v2.0：state/thread_*、state/cpuset_baseline、conf/threads.conf、基线 vm 行）
_mh="$TMP/mig-home"; _mx="$TMP/mig-ext"
mkdir -p "$_mh/state" "$_mh/conf" "$_mx"
cp -a "$ROOT/ext/." "$_mx/"
printf '1' > "$_mh/state/thread_engine"
printf 'com.mig{Mystery}=7\ncom.mig=little\n' > "$_mh/conf/threads.conf"
printf 'vm|%s|100\n' "$TMP/proc/sys/vm/swappiness" > "$_mh/state/baseline.txt"
run_mig() { OUT=$(SCHED_HOME="$_mh" SCHED_EXT_DIR="$_mx" sh "$SCHED" "$@" 2>&1); LAST_RC=$?; }
run_mig mode gaming
check_eq "迁移: gaming 退出码" 0 "$LAST_RC"
check_eq "迁移: 旧 thread_engine 移入扩展目录" "1" "$(cat "$_mh/state/ext/thread/thread_engine" 2>/dev/null)"
check_eq "迁移: 旧 state/thread_engine 删除" 0 "$([ -f "$_mh/state/thread_engine" ] && echo 1 || echo 0)"
check_eq "迁移: threads.conf 复制到 conf/ext/thread" 1 "$(grep -c '^com.mig=' "$_mh/conf/ext/thread/threads.conf" 2>/dev/null || true)"
check_eq "迁移: 内存基线从旧 baseline.txt 的 vm 行迁移" "100" "$(grep swappiness "$_mh/state/ext/mem/vm_baseline" 2>/dev/null | sed 's/.*|//')"
run_mig mode normal

# 18f 第三方扩展模板：ext new → check → install → 自动并入 JSON
_demo="$TMP/demoext"
run ext new demoext "$_demo"
check_eq "ext new 退出码" 0 "$LAST_RC"
check_eq "ext new 生成 ext.conf" 1 "$([ -f "$_demo/ext.conf" ] && echo 1 || echo 0)"
check_eq "ext new 生成 ext.sh" 1 "$([ -f "$_demo/ext.sh" ] && echo 1 || echo 0)"
check_contains "ext new 写入指定 id" "EXT_ID=demoext" "$(cat "$_demo/ext.conf" 2>/dev/null)"
run ext check "$_demo"
check_eq "ext new 模板 check 通过" 0 "$LAST_RC"
_dh="$TMP/demo-home"; _dx="$TMP/demo-root"
mkdir -p "$_dh" "$_dx"
OUT=$(SCHED_HOME="$_dh" SCHED_EXT_DIR="$_dx" sh "$SCHED" ext install "$_demo" 2>&1); LAST_RC=$?
check_eq "ext 模板安装退出码" 0 "$LAST_RC"
OUT=$(SCHED_HOME="$_dh" SCHED_EXT_DIR="$_dx" sh "$SCHED" json 2>&1)
check_contains "ext 模板安装后 json extensions 含 demoext" '"id":"demoext"' "$OUT"
check_eq "ext 模板目录无 module.prop" 0 "$([ -f "$_dx/demoext/module.prop" ] && echo 1 || echo 0)"

# 18g v2.0 核心/扩展分离静态检查
check_eq "核心已移除 lib/threads.sh" 0 "$([ -f "$ROOT/lib/threads.sh" ] && echo 1 || echo 0)"
check_eq "核心已移除 lib/cpuset.sh" 0 "$([ -f "$ROOT/lib/cpuset.sh" ] && echo 1 || echo 0)"
check_eq "核心已移除 profiles/threads.conf" 0 "$([ -f "$ROOT/profiles/threads.conf" ] && echo 1 || echo 0)"
check_eq "核心 lib/ext.sh 存在" 1 "$([ -f "$ROOT/lib/ext.sh" ] && echo 1 || echo 0)"
check_eq "线程扩展 ext.sh 存在" 1 "$([ -f "$ROOT/ext/thread/ext.sh" ] && echo 1 || echo 0)"
check_eq "内存扩展 ext.sh 存在" 1 "$([ -f "$ROOT/ext/mem/ext.sh" ] && echo 1 || echo 0)"
check_eq "线程扩展目录不含 module.prop" 0 "$([ -f "$ROOT/ext/thread/module.prop" ] && echo 1 || echo 0)"
check_eq "内存扩展目录不含 module.prop" 0 "$([ -f "$ROOT/ext/mem/module.prop" ] && echo 1 || echo 0)"
check_contains "build-ext 打包剔除 module.prop" "module.prop" "$(cat "$ROOT/tools/build-ext.sh")"
check_contains "sched 路由 ext 子命令" 'ext)     cmd_ext' "$(cat "$ROOT/sched")"
check_contains "sched thread 走扩展转发" 'thread)  ext_dispatch_cmd thread thread' "$(cat "$ROOT/sched")"
check_contains "sched compile 走扩展转发" 'compile) ext_dispatch_cmd thread compile' "$(cat "$ROOT/sched")"
check_contains "web.awk 输出 ext_api/extensions" '\"ext_api\":' "$(cat "$ROOT/lib/web.awk")"
check_contains "web.awk 无扩展输出 thread:null" '\"thread\":null' "$(cat "$ROOT/lib/web.awk")"
check_contains "web.awk 无扩展输出 mem:null" '\"mem\":null' "$(cat "$ROOT/lib/web.awk")"
check_contains "web.sh 导出扩展元数据" 'PS_EXT_META' "$(cat "$ROOT/lib/web.sh")"
check_contains "ext/thread 线程迁移函数" 'thread_migrate_legacy()' "$(cat "$ROOT/ext/thread/ext.sh")"
check_contains "ext/mem 基线迁移函数" 'mem_baseline_init()' "$(cat "$ROOT/ext/mem/ext.sh")"
check_contains "文档 docs/ext-api.md 存在" "EXT_API" "$(cat "$ROOT/docs/ext-api.md" 2>/dev/null)"
check_contains "文档 docs/ext-api.en.md 存在" "EXT_API" "$(cat "$ROOT/docs/ext-api.en.md" 2>/dev/null)"
check_contains "README 链接扩展接口文档" "docs/ext-api.md" "$(cat "$ROOT/README.md")"
check_contains "README_EN 链接扩展接口文档" "docs/ext-api.en.md" "$(cat "$ROOT/README_EN.md")"
check_contains "README v2.0 说明扩展安装" "sched ext install" "$(cat "$ROOT/README.md")"
check_contains "README_EN v2.0 说明扩展安装" "sched ext install" "$(cat "$ROOT/README_EN.md")"
check_contains "WebUI 线程缺失提示" 'id="thread-missing"' "$_web"
check_contains "WebUI 内存缺失提示" 'id="mem-missing"' "$_web"
check_contains "WebUI 处理 thread 为 null" '!DATA.thread' "$_web"
check_contains "module.prop 描述含扩展接口" 'EXT_API=1' "$_prop"
check_contains "module.prop 描述含线程模块 1.0" 'Fnn 线程模块 1.0' "$_prop"
check_contains "module.prop 描述含内存优化模块 1.0" 'Fnn 内存优化模块 1.0' "$_prop"
check_contains "customize 安装提示线程模块" 'sched ext install' "$(cat "$ROOT/magisk/customize.sh")"

# ---- 19. v2.0 纯扩展包（build-ext 产物 / 核心内添加 / WebUI 扩展模块卡片） ----
if command -v zip >/dev/null 2>&1 && command -v unzip >/dev/null 2>&1; then
  _zbuild_ok=0
  sh "$ROOT/tools/build-ext.sh" thread >"$TMP/build-ext.log" 2>&1 || { _zbuild_ok=1; cat "$TMP/build-ext.log"; }
  check_eq "build-ext thread 成功" 0 "$_zbuild_ok"
  sh "$ROOT/tools/build-ext.sh" mem >"$TMP/build-ext.log" 2>&1 || { _zbuild_ok=1; cat "$TMP/build-ext.log"; }
  check_eq "build-ext mem 成功" 0 "$_zbuild_ok"
  _zt="$ROOT/dist/Fnn-ext-thread-v1.0.0.zip"
  _zm="$ROOT/dist/Fnn-ext-mem-v1.0.0.zip"
  _ztl=$(unzip -Z1 "$_zt" 2>/dev/null)
  _zml=$(unzip -Z1 "$_zm" 2>/dev/null)

  # 19a 线程包：只有线程本体，无模块外壳/无内存逻辑
  check_contains "线程扩展 zip 根含 ext.conf" "ext.conf" "$_ztl"
  check_contains "线程扩展 zip 根含 ext.sh" "ext.sh" "$_ztl"
  check_contains "线程扩展 zip 含线程配置" "profiles/gaming.conf" "$_ztl"
  check_contains "线程扩展 zip 含线程规则" "profiles/threads.conf" "$_ztl"
  check_contains "线程扩展 zip 含 threads.sh" "lib/threads.sh" "$_ztl"
  check_contains "线程扩展 zip 含 cpuset.sh" "lib/cpuset.sh" "$_ztl"
  check_eq "线程扩展 zip 不含 module.prop" 0 "$(printf '%s\n' "$_ztl" | grep -c '^module\.prop$' || true)"
  check_eq "线程扩展 zip 不含 standalone.sh" 0 "$(printf '%s\n' "$_ztl" | grep -c 'standalone\.sh$' || true)"
  check_eq "线程扩展 zip 不含 webroot" 0 "$(printf '%s\n' "$_ztl" | grep -c '^webroot/' || true)"
  check_eq "线程扩展 zip 不含 payload 目录" 0 "$(printf '%s\n' "$_ztl" | grep -c '^payload/' || true)"
  check_contains "线程 ext.conf 的 kind" "EXT_KIND=thread" "$(unzip -p "$_zt" ext.conf 2>/dev/null)"
  _zth=$(unzip -p "$_zt" profiles/gaming.conf 2>/dev/null)
  check_not_contains "线程包 gaming 配置不含 vm 调优" "VM_SWAPPINESS" "$_zth"
  check_not_contains "线程包 gaming 配置不含 swappiness" "swappiness" "$_zth"

  # 19b 内存包：只有内存本体，无线程逻辑/无模块外壳
  check_contains "内存扩展 zip 根含 ext.conf" "ext.conf" "$_zml"
  check_contains "内存扩展 zip 根含 ext.sh" "ext.sh" "$_zml"
  check_contains "内存扩展 zip 含 gaming profile" "profiles/gaming.conf" "$_zml"
  check_contains "内存扩展 zip 含 benchmark profile" "profiles/benchmark.conf" "$_zml"
  check_eq "内存扩展 zip 不含 module.prop" 0 "$(printf '%s\n' "$_zml" | grep -c '^module\.prop$' || true)"
  check_eq "内存扩展 zip 不含 standalone.sh" 0 "$(printf '%s\n' "$_zml" | grep -c 'standalone\.sh$' || true)"
  check_eq "内存扩展 zip 不含 webroot" 0 "$(printf '%s\n' "$_zml" | grep -c '^webroot/' || true)"
  check_eq "内存扩展 zip 不含 payload 目录" 0 "$(printf '%s\n' "$_zml" | grep -c '^payload/' || true)"
  check_eq "内存扩展 zip 不含 lib/threads.sh" 0 "$(printf '%s\n' "$_zml" | grep -c 'threads\.sh$' || true)"
  check_contains "内存 ext.conf 的 kind" "EXT_KIND=mem" "$(unzip -p "$_zm" ext.conf 2>/dev/null)"
  _zmg=$(unzip -p "$_zm" profiles/gaming.conf 2>/dev/null)
  check_not_contains "内存包 gaming 配置不含线程参数" "THREAD_ENABLED" "$_zmg"
  check_contains "内存包 gaming 配置含 swappiness" "VM_SWAPPINESS=60" "$_zmg"

  # 19c 纯扩展包可直接被 sched ext check/install 使用
  run ext check "$_zt"
  check_eq "ext check 线程扩展 zip 通过" 0 "$LAST_RC"
  run ext check "$_zm"
  check_eq "ext check 内存扩展 zip 通过" 0 "$LAST_RC"
  _zh="$TMP/zipinst-home"; _zx="$TMP/zipinst-ext"
  mkdir -p "$_zh" "$_zx"
  OUT=$(SCHED_HOME="$_zh" SCHED_EXT_DIR="$_zx" sh "$SCHED" ext install "$_zt" 2>&1); LAST_RC=$?
  check_eq "ext install 线程扩展 zip 退出码" 0 "$LAST_RC"
  check_eq "线程扩展安装到 ext/thread" 1 "$([ -f "$_zx/thread/ext.sh" ] && echo 1 || echo 0)"
  OUT=$(SCHED_HOME="$_zh" SCHED_EXT_DIR="$_zx" sh "$SCHED" ext install "$_zm" 2>&1); LAST_RC=$?
  check_eq "ext install 内存扩展 zip 退出码" 0 "$LAST_RC"
  check_eq "内存扩展安装到 ext/mem" 1 "$([ -f "$_zx/mem/ext.sh" ] && echo 1 || echo 0)"
  check_eq "扩展安装后不出现独立模块文件" 0 "$([ -f "$_zx/mem/module.prop" ] && echo 1 || echo 0)"
  check_contains "installed 清单含线程" "thread|1.0.0|1|thread|" "$(cat "$_zh/state/ext/installed" 2>/dev/null)"
  check_contains "installed 清单含内存" "mem|1.0.0|1|mem|" "$(cat "$_zh/state/ext/installed" 2>/dev/null)"
  OUT=$(SCHED_HOME="$_zh" SCHED_EXT_DIR="$_zx" SCHED_SYS_ROOT="$TMP/sys" SCHED_PROC_ROOT="$TMP/proc" THREAD_TEST_SAMPLE="none=0,0" sh "$SCHED" json 2>&1)
  check_contains "安装后 json extensions 含 thread" '"id":"thread"' "$OUT"
  check_contains "安装后 json extensions 含 mem" '"id":"mem"' "$OUT"
  check_contains "安装后 json thread 非 null" '"thread":{' "$OUT"
  check_contains "安装后 json mem 非 null" '"mem":{' "$OUT"

  # 19d 核心 WebUI：扩展模块卡片（填入 zip 路径添加 / 列表 / 移除）
  _web=$(cat "$ROOT/magisk/webroot/index.html")
  check_contains "WebUI 扩展模块卡片" 'id="ext-card"' "$_web"
  check_contains "WebUI 扩展路径输入框" 'id="ext-path"' "$_web"
  check_contains "WebUI 添加扩展按钮" 'id="ext-install"' "$_web"
  check_contains "WebUI 已装扩展列表容器" 'id="ext-list"' "$_web"
  check_contains "WebUI 调用 ext install" "ext install ' + shq(path)" "$_web"
  check_contains "WebUI 调用 ext remove" "ext remove ' + shq(id)" "$_web"
  check_contains "WebUI 渲染已装扩展" "function renderExts()" "$_web"
  check_contains "WebUI 支持输入 thread 映射默认路径" "Fnn-ext-thread-v1.0.0.zip" "$_web"
  check_contains "WebUI 支持输入 mem 映射默认路径" "Fnn-ext-mem-v1.0.0.zip" "$_web"
  check_contains "WebUI 线程缺失提示指向扩展模块卡片" "扩展模块" "$_web"
  check_contains "WebUI 内存缺失提示指向扩展模块卡片" "扩展模块" "$_web"
  check_contains "WebUI 卡片标题扩展模块" 'data-en="Extension modules"' "$_web"
  check_contains "WebUI 文件选择按钮" 'id="ext-pick"' "$_web"
  check_contains "WebUI 隐藏文件输入框" 'type="file" id="ext-file"' "$_web"
  check_contains "WebUI 文件选择处理" "function pickExtFile()" "$_web"
  check_contains "WebUI 读取文件转 base64" "function bufferToBase64" "$_web"
  check_contains "WebUI 暂存并安装扩展" "async function installExtFile" "$_web"
  check_contains "WebUI 临时 zip 路径" "/data/local/tmp/fnn-ext-" "$_web"
  check_contains "WebUI base64 解码" "base64 -d" "$_web"
  check_contains "WebUI 选择 zip 英文文案" 'data-en="Choose zip file"' "$_web"

  # 19d2 UI 调整：显示并入调度，新增第 4 个「我的」页签
  check_not_contains "WebUI 显示页已并入调度" 'id="page-display"' "$_web"
  check_not_contains "WebUI 底部无显示页签" 'data-tab="display"' "$_web"
  check_eq "WebUI 底部为四个页签" 4 "$(grep -c 'class="tab[ "]' "$ROOT/magisk/webroot/index.html")"
  check_contains "WebUI 我的页签" 'data-tab="mine"' "$_web"
  check_contains "WebUI 我的页容器" 'id="page-mine"' "$_web"
  check_contains "WebUI 调度页渲染显示层" 'renderPerf(); renderDisplay(); renderExts();' "$_web"
  check_contains "WebUI 调度页含刷新率卡片" 'id="ref-chips"' "$_web"
  check_contains "WebUI 调度页含触控卡片" 'id="touch-chips"' "$_web"
  check_contains "WebUI 我的页项目卡片" 'id="mine-project"' "$_web"
  check_contains "WebUI 我的页写作者名" 'hao553 ·' "$_web"
  check_contains "WebUI 我的页点击进入项目文案" '点击即进入我的项目' "$_web"
  check_contains "WebUI 我的页项目链接" 'https://github.com/hao553/Fnn' "$_web"
  check_contains "WebUI 我的页项目卡可点" "mineCard.addEventListener('click'" "$_web"
  check_contains "WebUI 我的页渲染" 'function renderMine()' "$_web"
  check_contains "WebUI 我的页含语言选项" 'id="lang-chips"' "$_web"
  check_contains "WebUI 我的页含检查更新" 'id="upd-check"' "$_web"
  check_contains "WebUI 我的页含测试与反馈" 'Testing &amp; feedback' "$_web"
  check_contains "WebUI 我的页顺序：项目在语言前" 'mine-project' "$_web"

  # 19e 静态检查：提示文案与文档同步为纯扩展包
  check_contains "核心 customize 提示 WebUI 扩展模块卡片" "扩展模块" "$(cat "$ROOT/magisk/customize.sh")"
  check_contains "核心 customize 提示终端安装" "sched ext install" "$(cat "$ROOT/magisk/customize.sh")"
  check_not_contains "核心 customize 不再提独立模块" "独立模块" "$(cat "$ROOT/magisk/customize.sh")"
  check_contains "sched usage 提示 WebUI 扩展模块卡片" "扩展模块" "$(cat "$ROOT/sched")"
  check_not_contains "module.prop 不再提独立模块" "独立模块" "$(cat "$ROOT/magisk/module.prop")"
  check_not_contains "module.prop 不再提自动并入" "自动并入" "$(cat "$ROOT/magisk/module.prop")"
  check_contains "build-ext 生成纯扩展包" "纯扩展" "$(cat "$ROOT/tools/build-ext.sh")"
  check_not_contains "build-ext 不再生成 module.prop 外壳" "author=hao553" "$(cat "$ROOT/tools/build-ext.sh")"
  check_contains "docs 描述核心 WebUI 添加扩展" "扩展模块" "$(cat "$ROOT/docs/ext-api.md")"
  check_contains "README 说明 WebUI 内添加扩展" "扩展模块" "$(cat "$ROOT/README.md")"
  check_contains "README_EN 说明 WebUI 内添加扩展" "Extension modules" "$(cat "$ROOT/README_EN.md")"
  check_eq "独立模块模板目录已删除" 0 "$([ -d "$ROOT/tools/ext-module" ] && echo 1 || echo 0)"
fi

echo
echo "==== 测试结果: PASS=$PASS FAIL=$FAIL ===="
[ "$FAIL" -eq 0 ]
