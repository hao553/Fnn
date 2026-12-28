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

# ---------------- mock 命令 ----------------
cat > "$TMP/bin/getprop" <<'EOF'
#!/bin/sh
case "$1" in
  ro.soc.model) echo "SM4375" ;;
  ro.board.platform) echo "testboard" ;;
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
  mkdir -p "$MOCK_STATE"
  printf '4242' > "$MOCK_STATE/pids_com.tencent.tmgp.cod"
}

teardown_game_proc() {
  rm -f "$MOCK_STATE/pids_com.tencent.tmgp.cod"
  rm -rf "$TMP/proc/4242" "$TMP/proc/4243" "$TMP/proc/4244" "$TMP/proc/4245" "$TMP/proc/4246" "$TMP/proc/4247"
}

# ================= 用例 =================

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
  SCHED_HOME="$TMP/cpuset-pick-home" sh -c '. "$1/lib/common.sh" 2>/dev/null; . "$1/lib/cpu.sh"; . "$1/lib/cpuset.sh"; cpuset_clusters; cpuset_resolve "$2"' _ "$ROOT" "$1"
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
check_eq "gaming gpu min(显式 700MHz 锁定→700000000)" 700000000 "$(cat "$GPU/devfreq/min_freq")"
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
check_eq "gaming cpuset 基线已保存" "1" "$([ -s "$SCHED_HOME/state/cpuset_baseline" ] && echo 1 || echo 0)"
check_contains "gaming 摘要含线程亲和性" "线程亲和性: top-app=0-7" "$OUT"
check_contains "gaming 摘要含 foreground=0-3" "foreground=0-3" "$OUT"
check_contains "gaming 摘要含线程规则" "线程规则: 已启用（4 条规则 / 1 个应用，当前绑定 0 个线程）" "$OUT"

# ---- 2b. 线程规则：按线程名绑核（UnityMain 独占大核7、UnityGfxDeviceW 独占大核6、其余小核） ----
setup_game_proc
run mode gaming
check_eq "线程规则: 退出码" 0 "$LAST_RC"
check_eq "线程规则: UnityMain→大核7(80)" "80" "$(cat "$MOCK_STATE/affinity/4242")"
check_eq "线程规则: UnityGfxDeviceW→大核6(40)" "40" "$(cat "$MOCK_STATE/affinity/4243")"
check_eq "线程规则: Worker Thread→小核(3f)" "3f" "$(cat "$MOCK_STATE/affinity/4244")"
check_eq "线程规则: Thread-122→小核(3f)" "3f" "$(cat "$MOCK_STATE/affinity/4245")"
check_eq "线程规则: binder→全核(ff)" "ff" "$(cat "$MOCK_STATE/affinity/4247")"
check_contains "线程规则: 状态记录 UnityMain" "4242|80|UnityMain" "$(cat "$SCHED_HOME/state/thread_applied")"
check_contains "线程规则: 状态记录 UnityGfxDeviceW" "4243|40|UnityGfxDeviceW" "$(cat "$SCHED_HOME/state/thread_applied")"
check_contains "线程规则: 状态记录 Worker Thread" "4244|3f|Worker Thread" "$(cat "$SCHED_HOME/state/thread_applied")"
check_contains "线程规则: 状态记录 binder" "4247|ff|binder:4242_1" "$(cat "$SCHED_HOME/state/thread_applied")"
check_eq "线程规则: 状态文件 5 行" 5 "$(wc -l < "$SCHED_HOME/state/thread_applied" | tr -d ' ')"
check_contains "线程规则: 摘要显示已绑定 5 个" "线程规则: 已启用（4 条规则 / 1 个应用，当前绑定 5 个线程）" "$OUT"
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
check_contains "json 线程规则计数" '"rules":4,"apps":["com.tencent.tmgp.cod"],"applied":5}' "$OUT"
check_contains "json 线程规则激活时 cpuset top-app=0-7" '"cpuset":{"top-app":"0-7"' "$OUT"

# 用户覆盖：conf/threads.conf 优先，线程名支持通配符
cat > "$SCHED_HOME/conf/threads.conf" <<'EOF'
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
check_contains "线程规则覆盖: 使用 conf/threads.conf" "规则文件: $SCHED_HOME/conf/threads.conf" "$OUT"
check_contains "线程规则覆盖: 规则 2 条" "规则 (2):" "$OUT"
check_contains "线程规则覆盖: 显示通配符规则" "com.tencent.tmgp.cod{Unity*} = big (mask c0)" "$OUT"
rm -f "$SCHED_HOME/conf/threads.conf"

run mode normal
check_not_contains "离开 gaming: 摘要不再出现线程规则" "线程规则:" "$OUT"
check_eq "离开 gaming: UnityMain 恢复 ff" "ff" "$(cat "$MOCK_STATE/affinity/4242")"
check_eq "离开 gaming: UnityGfxDeviceW 恢复 ff" "ff" "$(cat "$MOCK_STATE/affinity/4243")"
check_eq "离开 gaming: Worker Thread 恢复 ff" "ff" "$(cat "$MOCK_STATE/affinity/4244")"
check_eq "离开 gaming: binder 恢复 ff" "ff" "$(cat "$MOCK_STATE/affinity/4247")"
check_eq "离开 gaming: 清理 thread_applied" 0 "$([ -f "$SCHED_HOME/state/thread_applied" ] && echo 1 || echo 0)"
check_eq "离开 gaming: 清理 thread_active" 0 "$([ -f "$SCHED_HOME/state/thread_active" ] && echo 1 || echo 0)"
teardown_game_proc

# 运行时发现新线程（守护进程轮询路径见第 11 节）；这里验证无游戏进程时不报错
run mode gaming
check_eq "无游戏进程: gaming 退出码" 0 "$LAST_RC"
check_contains "无游戏进程: 摘要规则启用但绑定 0 个" "当前绑定 0 个线程" "$OUT"
run mode normal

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
check_contains "restore 前存在线程绑定记录" "4242|80|UnityMain" "$(cat "$SCHED_HOME/state/thread_applied")"
run restore
check_eq "restore 恢复线程 UnityMain=ff" "ff" "$(cat "$MOCK_STATE/affinity/4242")"
check_eq "restore 恢复线程 Worker Thread=ff" "ff" "$(cat "$MOCK_STATE/affinity/4244")"
check_eq "restore 删除 thread_applied" 0 "$([ -f "$SCHED_HOME/state/thread_applied" ] && echo 1 || echo 0)"
check_eq "restore 删除 thread_active" 0 "$([ -f "$SCHED_HOME/state/thread_active" ] && echo 1 || echo 0)"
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
check_eq "restore 删除 cpuset 基线文件" 0 "$([ -f "$SCHED_HOME/state/cpuset_baseline" ] && echo 1 || echo 0)"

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
check_eq "daemon: 切 benchmark 清理线程状态" 0 "$([ -f "$SCHED_HOME/state/thread_applied" ] && echo 1 || echo 0)"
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
while [ "$(cat "$SCHED_HOME/state/app_active" 2>/dev/null)" != "com.tencent.mm" ] && [ "$_i" -lt 12 ]; do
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
while [ "$(cat "$SCHED_HOME/state/app_active" 2>/dev/null)" != "com.tencent.mm" ] && [ "$_i" -lt 12 ]; do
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
check_contains "json gaming gpu profile" '"gpu":{"governor":"msm-adreno-tz","min":700000000,"max":700000000,"adrenoboost":"2","force_on":false}' "$OUT"
check_contains "json gaming vm" '"vm":["60","15","5","300","2000","120"]' "$OUT"
check_contains "json powersave 小核 profile" '"powersave":{"label":"省电","little":{"governor":"schedutil","min":300000,"max":1100000,"up_limit":"2000","down_limit":"5000","hispeed":1100000,"boost":"0"}' "$OUT"
check_contains "json powersave 大核 profile" '"big":{"governor":"schedutil","min":500000,"max":1300000,"up_limit":"2000","down_limit":"5000","hispeed":1300000,"boost":"0"}' "$OUT"
check_contains "json powersave gpu profile" '"gpu":{"governor":"msm-adreno-tz","min":305000000,"max":410000000,"adrenoboost":"0","force_on":false}' "$OUT"
check_contains "json powersave 刷新率 60" '"refresh":"60","touch":"normal","vm":["","","","","",""],"benchmark_timeout":0,"cpuset":{"enabled":false' "$OUT"
check_contains "json gaming cpuset 配置" '"cpuset":{"enabled":true,"top_app":"big","ui":"little:0-3","foreground":"little:0-3","background":"little:4-5","system_background":"little:4-5","restricted":"little:4-5"}' "$OUT"
check_contains "json cpuset 当前值" '"cpuset":{"top-app":"0-7"' "$OUT"
check_contains "json 线程规则未启用" '"thread":{"enabled":false' "$OUT"
check_contains "json 线程规则空计数" '"rules":0,"apps":[],"applied":0}' "$OUT"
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
  _json_ok=$(printf '%s' "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["profiles"]["gaming"]["gpu"]["min"]==700000000 and d["state"]["mode_applied"]=="normal" and d["profiles"]["normal"]["little"]["max"]==1800000 and d["profiles"]["normal"]["gpu"]["max"]==700000000 and d["profiles"]["powersave"]["gpu"]["max"]==410000000 and d["profiles"]["gaming"]["cpuset"]["enabled"] is True and d["profiles"]["gaming"]["cpuset"]["top_app"]=="big" and d["profiles"]["gaming"]["cpuset"]["background"]=="little:4-5" and d["profiles"]["normal"]["cpuset"]["enabled"] is False and d["thread"]["enabled"] is False and d["thread"]["rules"]==0 and d["state"]["foreground"]=="com.android.launcher3" and "manager" not in d and len(d["installed"])==3 and d["installed_at"]>0 and d["labels"]["com.tencent.mm"]=="微信" and len(d["apps"])==3 and all(a["mode"]=="normal" for a in d["apps"]); print("ok")' 2>/dev/null)
  check_eq "json 可被标准解析器解析" ok "$_json_ok"
fi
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

echo
echo "==== 测试结果: PASS=$PASS FAIL=$FAIL ===="
[ "$FAIL" -eq 0 ]
