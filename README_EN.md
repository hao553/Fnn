# Fnn — User-space Performance Scheduling Module for Android

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

> 简体中文 | **English** — see also [README.md](README.md) (简体中文)

> **The module id is still `perf-sched`** (data directory `/data/adb/perf-sched`, module directory `/data/adb/modules/perf-sched`). Older `perf-sched` installs can be upgraded in place without uninstalling. `Fnn` is the official name since v1.0.

A performance scheduling module written in pure `sh` (**v2.0 core + extension architecture**). The **core** provides four modes (normal / powersave / gaming / benchmark), screen refresh rate and touch sampling rate control (each with its own switch), per-app mode management, the daemon, the built-in WebUI and an open **extension API** (`EXT_API=1`). **Thread scheduling** (cpuset groups + two-level split: little-core cluster vs shared big-core pool / key threads enter immediately / 2s observation for unknown threads / short-window spike fallback / Unity engine detection / automatic shader-compile detection window, compatible with fixed per-thread rules; experimental, off by default) and **lightweight vm memory tuning** are shipped as two separately installable extension packages: **Fnn Thread Module 1.0** (`thread`) and **Fnn Memory Optimizer 1.0** (`mem`). Extensions are **plain extension packages** (not flashed as standalone modules and never shown in the module list): add one from the Fnn WebUI **Extension modules** card by entering the full zip path and tapping **Add extension**, or install it with `sched ext install`; the core then manages it.

The core's CPU / GPU / display / touch paths are all written directly to device nodes by this module. It does not detect, delegate to, or modify external schedulers such as fas-rs / Uperf / Scene.

> **Supported hardware**: **Snapdragon 4 Gen 1 (SM4375, "4g1") is verified on real hardware**. Every Snapdragon 4-series SoC from **410 upward** is covered — numbered models **410 / 412 (MSM8916)**, **415 (MSM8929)**, **425 (MSM8917)**, **427 (MSM8920)**, **429 (SDM429)**, **430 (MSM8937)**, **435 (MSM8940)**, **439 (SDM439)**, **450 (SDM450)**, **460 (SM4250)**, **480 (SM4350)** and **480+ (SM4350-AC)**, plus Gen models **4 Gen 1 (SM4375, hardware-verified)**, **4 Gen 2 (SM4450)**, **4s Gen 2 (SM4635)**, **4 Gen 4 (SM4450-AF)** and **4 Gen 5 (SM4850)**. Every **Snapdragon 6-series** SoC is covered too (classic numbered models completed in v2.2) — Gen-branded **6 Gen 1 (SM6450)**, **6 Gen 3 (SM6475)**, **6 Gen 4 (SM6650, 1+3+4 three clusters)**, **6 Gen 5 (SM6850)**, **6s 4G Gen 1 (SM6115-AC)**, **6s 4G Gen 2 (SM6225-AF)**, **6s Gen 3 (SM6375)** and **6s Gen 4 (SM6435-AA)**; classic numbered **610 (MSM8936)**, **615 / 616 (MSM8939)**, **617 (MSM8952)**, **625 / 626 (MSM8953)**, **630 (SDM630)**, **632 (SDM632)**, **636 (SDM636)**, **650 (MSM8956)**, **652 / 653 (MSM8976)**, **660 (SDM660)**, **662 (SM6115)**, **665 (SM6125)**, **670 (SDM670)**, **675 (SM6150)**, **678 (SM6150-AC)**, **680 / 685 (SM6225-AD)**, **690 (SM6350)** and **695 (SM6375-AC)**. Everything except 4 Gen 1 is pre-adapted from public specifications and is **NOT verified on real devices** — actual behavior is unknown. Run `sched detect` first and use them at your own risk. Qualcomm never officially released a 4 Gen 3, there is no 6 Gen 2, and 6s Gen 1 / Gen 2 are 4G-only (SM6115-AC / SM6225-AF); the 2013 32-bit Snapdragon 600 is not supported. Other Snapdragon 4-series / 6-series SoCs are not adapted yet. Do not flash on unknown devices.
> Old single-cluster SoCs without a separate big cluster (410 / 412 / 425 / 427 / 429, 610, 625 / 626, etc.) automatically skip cpuset grouping and thread scheduling; legacy kgsl GPUs without devfreq automatically fall back to `min_gpuclk` / `max_gpuclk`; on 6 Gen 4 (1+3+4) both the middle and top clusters are treated as big cores (CPU scaling, cpuset and thread big-core masks all include the 3×A720 middle cluster).

The project targets **Snapdragon 4-series / 6-series (Adreno GPU + kgsl driver)**. The first adapted and hardware-verified SoC is **Snapdragon 4 Gen 1 (SM4375)**. Platform descriptions now include every Snapdragon 4-series model from 410 upward and every Snapdragon 6-series model from 610 (Gen-branded models plus the classic 610–695 line; all unverified except 4 Gen 1). Each SoC lives in its own platform file; adding a new one only requires copying a file.

> Current version **v2.2.1** (core + extension modules). The logic passes **1126 assertions** on a simulated sysfs (`tests/run-tests.sh`). The WebUI was end-to-end tested on v1.0.x; v1.1.0's update check was verified with a headless browser for all states (new release / up to date / dev version ahead / offline error / fallback source), and v1.2.0's Chinese / English bilingual UI was verified in a headless browser (Chinese, English, and non-Chinese system locales defaulting to English). v1.2.1's default-off thread switch, per-app "Threads off", v1.2.2's two-level split / observation / short-window spike / GPU 490MHz / compile window (auto shader-compile detection since v2.0), and v2.0's core/extension split, install/remove/verify, isolated invocation, degraded mode and JSON fields have static assertions and JSON parse checks; v2.2 completes the classic numbered Snapdragon 6-series platforms (610–695) with detection / alias / misdetection and topology assertions; v2.2.1 adds a Choose zip file picker in the WebUI Extension modules card (1126 simulated assertions pass; a full E2E rerun has not been done since).
>
> It has been tested on the author's real device (see below); first-time users should read the Troubleshooting section.

**Test device: Redmi Note 12 5G**

| Item | Specification |
|---|---|
| Display | 6.67" Samsung GOLED flat screen, 2400×1080, 1200nit peak, 120Hz refresh rate, 240Hz touch sampling rate |
| SoC | Qualcomm Snapdragon 4 Gen 1 (SM4375), 2×A78 @2.0GHz + 6×A55 @1.8GHz, Adreno 619 |
| Storage | 8GB LPDDR4X (SK Hynix) + 256GB UFS 2.2 (SK Hynix) |
| OS | MIUI / HyperOS (Android 13+) |

> The WebUI is designed for a 1080×2400 @ 120Hz portrait full-screen viewport (about 393×873 dp). On real devices it uses `100dvh` and safe-area insets, so it adapts to other resolutions.

## 📢 Call for Testers / Feedback Wanted

Current status:
- ✅ **SM4375 (Redmi Note 12 5G / POCO X5 5G)**: tested on real device
- 🧪 **Every Snapdragon 4-series SoC from 410 upward** (410 / 412, 415, 425, 427, 429, 430, 435, 439, 450, 460, 480, 480+, 4 Gen 2, 4s Gen 2, 4 Gen 4, 4 Gen 5) and **every Snapdragon 6-series SoC** (6 Gen 1 / 3 / 4 / 5, 6s 4G Gen 1 / 2, 6s Gen 3 / 4, plus classic numbered 610 / 615 / 616 / 617 / 625 / 626 / 630 / 632 / 636 / 650 / 652 / 653 / 660 / 662 / 665 / 670 / 675 / 678 / 680 / 685 / 690 / 695): pre-adapted from public specifications, **not yet verified on real hardware**

If you own one of these devices (or a device on the same platform), please test and send feedback. Even a simple `sched detect` output is valuable.

**Please include:**
1. Device / SoC / ROM version / kernel version
2. Active mode: normal / powersave / gaming / benchmark
3. Full output of `sched detect`
4. Last 50–80 lines of `log/sched.log`
5. Optional game FPS / power / temperature screenshots (censor private info)
6. Bug description and reproduction steps

**Contact:**
- Preferred: GitHub Issues (<https://github.com/hao553/Fnn/issues>)
- Backup email: `861741279@qq.com`
- Subject: `[Fnn Feedback] Device - SoC - ROM`

⚠️ Do not send IMEI / SN / phone number / address / passwords or other private data.
Thanks to everyone willing to test and report.

## Roadmap (not implemented yet)

- **Next focus: screen (refresh rate + touch sampling rate)** — switching stability, whether touch sampling actually takes effect, and more device node candidates.
- A fas-rs-like load / frame-rate driven dynamic frequency scheduler (auto CPU/GPU mode) is still an idea.
- All Snapdragon 4-series models from 410 upward are covered (only 4 Gen 1 is hardware-verified). Wait for real-device feedback on the pre-adapted platforms and verify touch nodes / frequency tables with `sched detect`; GPU frequencies, cpuset cores and memory size are auto-detected where possible.

## Changelog

### v2.2.1

- **WebUI Extension modules card can pick a zip from the system file manager**: new **Choose zip file** button plus a hidden `<input type="file" accept=".zip">`; the selected file is read as base64, written in chunks to `/data/local/tmp/fnn-ext-<timestamp>.zip` (8 MB limit, `base64 -d` then size-checked against the source), installed via `sched ext install <temp file>`, and the temp files are removed afterwards. Manual path entry and `thread` / `mem` shortcuts remain as fallback. Browser previews without `window.ksu` only show a hint and write nothing.
- Version **v2.2.1 / versionCode 32**; WebUI feedback card updated to `Fnn v2.2.1`; thread / memory extensions remain 1.0.0 (unchanged); also cleaned up dead code and fixed a missing `%s` placeholder in `thread_active` writing that shifted fields / reused the format string (custom `THREAD_COMPILE_AUTO_SUSTAIN` / `COOLDOWN` now persist correctly). Regression tests expanded to **1126 assertions** (8 file-picker static assertions + 3 `thread_active` field-integrity assertions).

### v2.2.0

- **Classic numbered Snapdragon 6-series completed (610–695, all pre-filled from public specifications, NOT verified on real devices)**: 15 new platform files —
  - Single cluster (no separate big core; cpuset / thread scheduling skipped automatically): `msm8936.sh` (610, 4 cores), `msm8953.sh` (625 / 626, 8 cores);
  - 4+4 homogeneous A53 (split by frequency): `msm8939.sh` (615 / 616), `msm8952.sh` (617), `sdm630.sh` (630);
  - 4+4 big.LITTLE: `sdm632.sh` (632), `sdm636.sh` (636), `msm8976.sh` (652 / 653), `sdm660.sh` (660), `sm6125.sh` (665);
  - 2+4 / 2+6: `msm8956.sh` (650, 2+4), `sdm670.sh` (670, 2+6), `sm6150.sh` (675, 2+6), `sm6150-ac.sh` (678, 2+6), `sm6350.sh` (690, 2+6);
- **Aliases & misdetection guards**: `sm6115.sh` also matches Snapdragon 662, `sm6225.sh` matches 680 / 685, `sm6375.sh` matches 695; `sm6150-ac.sh` sorts before `sm6150.sh` and excludes the `-AC` suffix so 678 and 675 never cross-match; `msm8929.sh` no longer matches `msm8939` (that board code belongs to 615 / 616; Snapdragon 415 only matches an explicit MSM8929 / SD415);
- Version **v2.2.0 / versionCode 31**; WebUI feedback card updated to `Fnn v2.2.0`; thread / memory extensions remain 1.0.0 (unchanged); regression tests expanded to **1115 assertions** (15 classic platform detections, 4 alias detections, 678/675 and 415/615 misdetection guards, MSM8976 Pro and classic core-topology checks).

### v2.0.0

- **Core / extension split (form A: the module list only shows Fnn)**:
  - The core keeps CPU / GPU / refresh-rate / touch tuning, the four modes, per-app mode management, the daemon, WebUI, platform detection and the **extension API**; `lib/cpuset.sh`, `lib/threads.sh` and vm tuning are removed from the core;
  - Thread scheduling and memory tuning become two **plain extension packages** (not module entries): the zip root is `ext.conf` / `ext.sh` / `lib/` / `profiles/` with no `module.prop`; add one from the Fnn WebUI **Extension modules** card by entering the full zip path and tapping **Add extension** (which runs `sched ext install <zip>`), or run that command in a root terminal; the core installs into `/data/adb/fnn-ext/<id>/` (override with `SCHED_EXT_DIR`) and the module list still shows only Fnn;
  - The two extensions are fully independent: the thread package contains only thread/cpuset code and profiles, the memory package only vm profiles; user config in `conf/ext/<id>/`, runtime state in `state/ext/<id>/`, installed manifest in `state/ext/installed`;
  - Commands: `sched ext install <zip|dir>`, `sched ext remove <id>` (calls the extension's `ext_restore` first, then removes files and re-applies the current mode), `sched ext check <zip|dir>`, `sched ext list|status`, `sched ext api [--json]`, `sched ext new <id> [dir]` (third-party skeleton);
  - **Fnn Thread Module 1.0** (`dist/Fnn-ext-thread-v1.0.0.zip`): `EXT_ID=thread`, `EXT_KIND=thread`, `EXT_VERSION=1.0.0`, `EXT_API=1`, `EXT_MIN_CORE=2.0.0`; same behaviour as the v1.2.2 built-in thread policy (two-level split, immediate key threads, 2s unknown observation, 500ms spike fallback, LOW never promoted, Unity detection, per-app `nothread`, auto-detected shader-compile window (on by default, 300s, manual override), off by default). Config lives in the extension's `profiles/gaming.conf` / `profiles/threads.conf` and can be overridden in `conf/ext/thread/*.conf`; legacy `state/thread_*`, `state/cpuset_baseline` and `conf/threads.conf` are migrated on first enable;
  - **Fnn Memory Optimizer 1.0** (`dist/Fnn-ext-mem-v1.0.0.zip`): `EXT_ID=mem`, `EXT_KIND=mem`, `EXT_VERSION=1.0.0`; identical four-mode lightweight vm tuning (gaming 60/15/5/300/2000/120, benchmark 20/10/3/200/1000/150, normal/powersave restore system defaults). On first enable it migrates the `vm|path|value` rows from the legacy core baseline, otherwise snapshots `/proc/sys/vm` into `state/ext/mem/vm_baseline`;
- **Extension framework (`lib/ext.sh`, EXT_API=1)**:
  - Entry points: `ext.conf` (`EXT_ID` / `EXT_NAME` / `EXT_KIND` / `EXT_API` / `EXT_VERSION` / `EXT_MIN_CORE` / `EXT_DESC`) and `ext.sh` (required `ext_apply` / `ext_poll` / `ext_status` / `ext_json` / `ext_cmd` / `ext_restore` / `ext_on_app_change`; optional `ext_interval` / `ext_detect`);
  - **Isolated sub-shell invocation**: every hook call re-sources the read-only core libraries in a subshell; changes to globals or cwd inside an extension cannot leak into the core, and state is shared only via `state/ext/<id>/` files;
  - Version checks: `EXT_API` must be 1 and `EXT_MIN_CORE <= core version`. Without a compatible extension the core degrades gracefully: `sched json` outputs `thread` / `mem` as `null` and lists extensions with reasons in `extensions`; `sched thread` / `compile` print the install command and exit 1; `sched mem` shows only capacity / available / zram / vendor and hints at installation (exit 1);
  - **Install validation**: rejects path traversal / absolute paths / invalid ids / unknown kind / unsupported API / core too old / missing `ext.sh` / `sh -n` syntax failure / missing required functions. Upgrades back up the old extension and call its `ext_restore`, atomically replace files and roll back on failure; reinstalling the same id is an upgrade;
  - Hooks: `apply_mode` calls `ext_apply_all` after core CPU/GPU/display/touch and before finalising `guard.spec`; `write_summary` appends `ext_status_all`; `restore` calls `ext_restore_all`; `daemon.sh` runs `ext_scan` + `ext_poll_all` (forced every 15 rounds) + `ext_interval_all` for the poll interval (1–5s: 1s while thread scheduling is active, otherwise 2s); app changes emit `enter` / `leave` / `target-change` and `app nothread` emits `nothread`;
- **Compatibility & migration**: `sched version` prints `Fnn 2.0.0`; `sched json` gains top-level `"ext_api":1` and `"extensions":[...]`; `profiles.*` merges core profiles + extension `profiles/<mode>.conf` + user `conf/ext/<id>/<mode>.conf` (later overrides earlier); `switches.thread` reads `state/ext/thread/thread_engine`; the WebUI hides switches / buttons and shows install hints when an extension is missing;
- **Third-party integration**: new `docs/ext-api.md` / `docs/ext-api.en.md` API specification, `tools/build-ext.sh <id>` packaging helper and `tools/ext-template/` skeleton;
- Version **v2.0.0 / versionCode 30**; WebUI feedback card updated to `Fnn v2.0.0`; regression tests: **1072 assertions** pass (all v1.2.2 behaviour assertions now run through the extensions plus new install / upgrade / remove / verify / degraded / isolation / JSON null and extensions / legacy migration / template / static checks).

### v1.2.2

- **Thread policy switched to a "two-level split"; key threads are no longer observed for seconds and averages are no longer the gate** (foreground top-app only; fixed rules still take priority; requires the built-in thread switch, still off by default):
  - **Key threads enter the shared big-core pool immediately**: `MAIN` (`tid==pid` / `MAIN_THREAD` / `MainThread` / `UnityMain` / `GameThread`) and `RENDER` (`RenderThread` / `RHI*` / `Gfx*` / `UnityGfxDeviceW` / `GLThread` / `Vulkan*`) go straight to `c3=[6,7]` (`c0`; all non-little big cores on three-cluster SoCs) on first sight — no little-core stint, no observation audit, no pending confirmation; at most one per role;
  - **Little cores split into two groups (no middle-core tiering)**: foreground `WORK` (Worker / Pool / Job.Worker / TaskGraph / Loading / Loader / FMOD / Choreograph etc.) → little cores `[0-3]` (mask `0xf`, shown as `f`); background threads (non-top-app) and `LOW` (HeapTaskDaemon / GC Thread / AudioTrack / AGC / binder / Bugly etc.) → little cores `[4-5]` (mask `30`) as low priority; `LOW` never gets big cores even at high peaks/wakeups (no kill, no nice change); platforms with fewer than 5 little cores fall back to all little cores for the background group;
  - **Unknown threads observed for 2s (250ms sampling)**: on first sight, `UNKNOWN` (top-app, non-rule) is left to the kernel (no affinity write) during the observation window; every 250ms ticks and context switches are sampled; after 2s, peak ≥ `THREAD_OBS_PEAK_PCT` (60%) or mean ≥ `THREAD_OBS_AVG_PCT` (30%) → shared big pool, otherwise little cores `[0-3]`; short-lived threads are ignored; classified threads are not re-audited (only a comm change or tid restart/ticks wrap re-observes); results stored in `state/thread_obs`;
  - **Short-window spike fallback now 500ms peak / wakeups**: `WORK` and UNKNOWN threads classified small are sampled with `THREAD_SAMPLE_MS=500`; `peak >= THREAD_SPIKE_PCT` (60%) or wakeups `>= THREAD_SPIKE_WAKE` (20) for `THREAD_SPIKE_WINDOWS` (default 1, immediate) windows → temporary shared big core; cap `THREAD_DYN_MAX` (1; Unity-detected games get 2); cooldown `THREAD_MIGRATE_MIN` (3s, 3–5s recommended); release after `THREAD_DYN_DOWN_WINDOWS` (2) low-load windows and cooldown; the old 3-window average path is gone; UNKNOWN threads classified big are not released by spikes;
  - **Gaming GPU floor 490MHz**: `GPU_MIN_MHZ=490` (explicit value beats the 70% percentage; on SM4375 it lands on the 490MHz step, on tables without 490 the next step up is used), ceiling stays `GPU_MAX_PCT=100` (700MHz);
  - New keys: `THREAD_SAMPLE_MS`, `THREAD_OBSERVE_MS`, `THREAD_OBS_SAMPLE_MS`, `THREAD_OBS_PEAK_PCT`, `THREAD_OBS_AVG_PCT`, `THREAD_SPIKE_WAKE`; default `THREAD_SPIKE_WINDOWS` is now 1; `state/thread_obs` is cleared on leaving the app / target change / `sched restore` / thread switch off;
  - **Automatic shader-compile detection + compile window (300s default, auto detection on by default)**: the thread extension detects shader compilation and opens the compile window automatically (`src=auto`; `state/thread_compile` now has five fields `pkg|start|until|lowcnt|src`): (1) a top-app non-`LOW` thread whose name matches the compile hints (default `shader compil spirv llvm clang glsl hlsl dxc pipeline pso`, override with `THREAD_COMPILE_AUTO_HINTS`) and whose current load is ≥ `THREAD_COMPILE_AUTO_HINT_PCT` (default 25%); or (2) ≥ `THREAD_COMPILE_AUTO_BURST` (default 3) top-app `WORK` / unknown threads with load ≥ `THREAD_COMPILE_AUTO_BURST_PCT` (default 60%) for `THREAD_COMPILE_AUTO_SUSTAIN` (default 2) consecutive rounds (armed: no re-trigger while the load continues or after the window ends until one quiet round); minimum gap `THREAD_COMPILE_AUTO_COOLDOWN` (default 10s); an auto window ignores the low-load exit while a hint thread is still active; set `THREAD_COMPILE_AUTO=0` to disable detection; `sched compile on [secs]` or the WebUI button still starts it manually; `sched compile off` closes the window and suppresses auto detection for the current app until you switch away. While active (300s default, `THREAD_COMPILE_MAX_MS`): top-app non-`LOW` threads (`WORK` / unknown workers) use all cores `[0-7]`, `MAIN` / `RENDER` keep the shared big pool, `LOW` / background threads stay on little `[4-5]`, fixed `threads.conf` rules still win; it exits on sustained low load (`<THREAD_COMPILE_EXIT_CORES` default 1 core × `THREAD_COMPILE_EXIT_WINDOWS` default 5 rounds) or at the deadline, and is cleared on target change / leaving the app / thread switch off / `sched restore`; `sched json` exposes `thread.compile` as `{pkg, until, low, src}` or `null`;
  - **Platform detection cache and UI responsiveness (no policy change)**: `detect_platform` results are cached in `state/platform.cache` (`version|platform-file`), warmed by mode writes and at daemon start; `sched json` reads the cache read-only and never writes it; `sched detect` always bypasses the cache and re-detects the current hardware; platform matching now reads `PLATFORM_MATCH` with a single shell read per file (instead of 3 external processes). Simulated-env timings: `sched json` ~0.09s → ~0.02s, mode switch ~0.28s → ~0.13s;
  - **WebUI first paint no longer waits for foreground detection**: the page renders first; the `dumpsys` foreground lookup runs in the background and silently refreshes once; removed 3 dead functions from the old three-tier scheme (`thread_is_render` / `thread_list_remove` / `thread_alloc_core`);
  - **Fixed shared codename `holi` misclassifying SM4375 as SM4350**: `holi` moved from `sm4350.sh` to `sm4375.sh` (devices sharing the codename that only report `holi` land on the hardware-verified SM4375 profile; explicit `sm4350` / `snapdragon 480` / `sm4350-ac` still match the 480 / 480+ files first);
  - WebUI text, `sched` help and both READMEs updated;
- Version **v1.2.2 / versionCode 25**; WebUI feedback card reads `Fnn v1.2.2`; regression tests pass **820 assertions** (new: immediate key-thread sharing, unknown 2s observation via peak / mean / short-lived gone, no re-audit after classification, comm change and tid restart re-audit, 500ms peak / wakeup triggers and low-load release, LOW never promoted even with high spikes, 2-slot spike cap, `state/thread_obs` cleanup, explicit 490MHz GPU step, platform cache (mode write / json read-only / version invalidation / detect bypass), shared `holi` codename matching and static checks).

### v1.2.1

- **Built-in thread scheduling is now experimental and OFF by default** (`THREAD_ENGINE_ENABLED=0`):
  - The WebUI Scheduler tab gains a "Built-in thread scheduling" card with an on/off switch (bilingual, marked experimental), and the Status tab reflects it in the "Thread scheduling" / "Scheduler engine" rows; CLI: `sched thread on|off`, and `sched thread` shows `线程调度引擎: 内置（开）` / `已关闭（使用外部线程模块）`;
  - **When off (default)**: no cpuset groups are written (baseline kept / restored), no threads are bound or maintained, and switching modes does not enable it automatically; CPU / GPU / display / memory stay managed by Fnn;
  - **Turned off**: all bound threads are released to all cores (`ff`), `state/thread_sample` / `state/thread_active` / `state/thread_pending` are cleared, and the daemon skips thread scheduling on every poll. You may use the thread part of an external module (fas-rs / Uperf / Scene etc.), but **do not enable an external CPU frequency scheduler at the same time**;
  - **When on** (WebUI switch or `sched thread on`): normal behavior returns — gaming and other modes regenerate thread scheduling and cpuset groups; `sched thread apply` is rejected while off; the switch is stored in `state/thread_engine` (`sched restore` clears it), or set `THREAD_ENGINE_ENABLED=1` in `conf/sched.conf`; `sched json` exposes `switches.thread` and `thread.enabled`;
- **Generic auto-selection improvements (no per-package rules; active only while the built-in thread scheduler is on)**:
  - **Shared big-core pool**: `MAIN` (main thread / `UnityMain` / `GameThread`) and `RENDER` (`RenderThread` / `UnityGfxDeviceW` etc.) no longer pin exclusive cores 6/7; both share the big-core pool `c3=[6,7]` (`c0`; on three-cluster SoCs all non-little big cores, e.g. `4-7`), letting the kernel balance load; still at most one thread per role to prevent pollution;
  - **Short spike / burst detection**: non-rule `UNKNOWN` / `WORK` top-app threads keep the 3-window ≥35% average path and gain a spike path: `THREAD_SPIKE_WINDOWS` (default 2) consecutive 1s windows with `raw >= THREAD_SPIKE_PCT` (default 60%) promote temporarily to the shared big pool (`WORK` only via spikes); cooldown (`THREAD_MIGRATE_MIN`), low-load release, cap default 1, max 2;
  - **Unity engine detection**: when thread names contain `UnityMain` / `UnityGfxDeviceW` / `FMOD` / `Job.Worker` / `UnityChoreograph` etc. (no package-name list), the game uses the shared-pool mode and the dynamic cap is raised to 2; `sched thread` prints `引擎特征: Unity（游戏共享池 c3，动态上限 2）`;
- **Per-app "Threads off"**: `conf/apps.conf` accepts a third column `|nothread` (e.g. `com.tencent.KiHan|gaming|nothread`); the WebUI Apps tab adds a per-row "Threads: on / Threads: off" dropdown, `sched app nothread <pkg> on|off` toggles it, and `sched app list` / `sched json` show it. Naruto Mobile (`com.tencent.KiHan`) is pre-recommended as `gaming|nothread` when scanned. While that app is foreground, all built-in thread bindings are released, samples / pending cleared, and threads fall back to the system default scheduler (mode switching and CPU/GPU tuning are unaffected);
- **Gaming GPU minimum raised**: `GPU_MIN_PCT=70 / GPU_MAX_PCT=100` (590–700 MHz on SM4375; the floor is lifted to avoid 200–300 MHz bouncing, the ceiling stays 100% with no overclock; legacy kgsl and new platforms scale from their own tables; explicit `GPU_MIN_MHZ` / `GPU_MAX_MHZ` still override);
- **README advice (both languages)**: built-in threading is not adapted to every game; if anything stutters, turn it off or set that app to "Threads off" and use an external thread module; do not run an external CPU frequency scheduler at the same time;
- Version **v1.2.1 / versionCode 24**; WebUI feedback card now reads `Fnn v1.2.1`; regression tests extended to **684 assertions** (default-off switch, shared pool, spike detection, Unity detection, per-app Threads off, GPU floor and static checks).

### v1.2.0

- **Built-in WebUI is now bilingual (Simplified Chinese / English)**:
  - A language button in the header (shows "EN" in Chinese mode and "中文" in English mode) plus a "Language" card on the Status tab; switches immediately and persists to `localStorage` (`fnn_lang`);
  - First launch follows the system language: non-Chinese locales (`en-US`, `fr-FR`, …) default to English, Chinese locales default to Chinese; all static text, toasts, confirm dialogs, dynamic status rows, platform names and the "not hardware-verified" marker are translated;
  - The test & feedback card version now reads `Fnn v1.2.0`;
- **Completed Snapdragon 4-series from 410 upward (public-spec pre-fill, NOT verified on real devices)**: 12 new platform files — `msm8916.sh` (410 / 412), `msm8929.sh` (415, also matches `msm8939`), `msm8917.sh` (425), `msm8920.sh` (427), `sdm429.sh` (429), `msm8937.sh` (430), `msm8940.sh` (435), `sdm439.sh` (439), `sdm450.sh` (450), `sm4250.sh` (460, `atoll`), `sm4350.sh` (480), `sm4350-ac.sh` (480+, `SM4350-AC`, never misdetected as 480). Together with 4 Gen 1/2/4s Gen 2/4 Gen 4/4 Gen 5, every Snapdragon 4-series SoC from 410 upward is covered;
- **Completed every Gen-branded Snapdragon 6-series SoC (public-spec pre-fill, NOT verified on real devices)**: 7 new platform files — `sm6450.sh` (6 Gen 1, 4+4, Adreno 710), `sm6475.sh` (6 Gen 3, 4+4, Adreno 710), `sm6650.sh` (6 Gen 4, 1×A720@2.3 + 3×A720@2.2 + 4×A520@1.8 three clusters, Adreno 810), `sm6115.sh` (6s 4G Gen 1, 4×A73 + 4×A53, Adreno 610, same silicon as SM6115 / Snapdragon 662), `sm6225.sh` (6s 4G Gen 2, 4×A73@2.9 + 4×A53@1.9, Adreno 610, same family as SM6225), `sm6375.sh` (6s Gen 3, 2×A78 + 6×A55, Adreno 619), `sm6435.sh` (6s Gen 4, 4×A78@2.4 + 4×A55@1.8, Adreno 710). Together with the existing `sm6850.sh` (6 Gen 5), every Gen-branded 6-series model is covered (there is no 6 Gen 2; 6s Gen 1 / Gen 2 are 4G-only);
- **Multi-cluster support**: `apply_cpu_role` now treats the lowest-frequency cluster as little and applies the big-core parameters to every other cluster (including 6 Gen 4's middle 3×A720 and top 1×A720); `cpuset_clusters` merges all non-little clusters into the big-core list, so cpuset groups and thread big-core masks / main-core mapping automatically include the middle cluster;
- **Automatic fallback for older platforms**:
  - Single CPU cluster (no separate big core, e.g. 410 / 412 / 425 / 427 / 429): both `cpuset_apply` and the thread auto-mask setup detect identical little/big CPU lists, log a WARN and skip — no cpuset writes and no `thread_active`;
  - Legacy kgsl GPU without devfreq: falls back to `min_gpuclk` / `max_gpuclk` and `available_governors`, so mode switching still scales GPU frequency;
- Version **v1.2.0 / versionCode 23**; regression tests extended to **602 assertions** (13 4-series + 7 6-series platform detection / no-misdetection checks, single-cluster cpuset/thread skip, legacy kgsl frequency scaling, 6 Gen 4 three-cluster CPU / cpuset / thread mapping, WebUI bilingual static checks and v1.2.0 version assertions).

### v1.1.4

- **All official Gen-branded Snapdragon 4-series models adapted (public-spec pre-fill, NOT verified on real devices)**:
  - New `platforms/sm4450.sh`: Snapdragon 4 Gen 2 (SM4450), 2×A78 2.2GHz + 6×A55 2.0GHz, Adreno 613, FHD+ 120Hz; matches `sm4450` / `sd4gen2` / `4 gen 2` / `4gen2`;
  - New `platforms/sm4450-af.sh`: Snapdragon 4 Gen 4 (SM4450-AF), 2×A78 2.3GHz + 6×A55 2.0GHz, Adreno 613, FHD+ 120Hz; matches `sm4450-af` / `sd4gen4` / `4 gen 4` / `accelerated edition`, and is not misdetected as 4 Gen 2;
  - New `platforms/sm4635.sh`: Snapdragon 4s Gen 2 (SM4635), 2×A78 2.0GHz + 6×A55 1.8GHz, FHD+ 90Hz, codename `pitti`; matches `sm4635` / `4s gen 2` / `pitti`;
  - Together with 4 Gen 1 (SM4375, hardware-verified) and 4 Gen 5 (SM4850), this covers every official Gen-branded Snapdragon 4-series model (Qualcomm never released a 4 Gen 3);
  - New platforms are marked "unverified"; touch node candidates are pre-filled from common Qualcomm paths, frequency tables and thermal policies are unknown — run `sched detect` first;
- Version **v1.1.4 / versionCode 22**; regression tests extended to **517 assertions** (SM4450 / SM4450-AF / SM4635 / `pitti` detection and no-misdetection checks).

### v1.1.3

- **Added English documentation**: `README_EN.md` (this file), language switch links in both READMEs; the English README is also included in the module zip.
- Version bump only for docs/release bookkeeping: **v1.1.3 / versionCode 21**. No functional or behavior changes.
- Regression tests extended to **507 assertions** (English README presence, language links, email, version checks).

### v1.1.2

- **WebUI cleanup**: removed the "Built-in scheduling" note card and the "Per-app mode" shortcut card from the scheduler tab, the "This session" card from the status tab, and the footnote under the "Version update" card.
- **Feedback channel**: added a "Test & feedback" card at the bottom of the status tab; email **861741279@qq.com** is also shown in `module.prop`, installer output, `sched -h` and README.
- Version **v1.1.2 / versionCode 20** (includes v1.1.1).

### v1.1.1

- **Added Snapdragon 4 Gen 5 (SM4850) and Snapdragon 6 Gen 5 (SM6850) platform files (unverified on real devices)**:
  - `platforms/sm4850.sh`: 2×Cortex-A78 @2.4GHz + 6×Cortex-A55 @2.0GHz, Adreno 629, codename `malabar`; matches `sm4850` / `4 gen 5` / `malabar`;
  - `platforms/sm6850.sh`: 4×Cortex-A78 @2.6GHz + 4×Cortex-A55 @2.0GHz (4+4 topology), Adreno 812; matches `sm6850` / `6 gen 5`;
  - Both are **pre-filled from public specs only**. Touch node candidates were not checked per device, frequency tables and thermal policies are unknown, and real-world behavior is unverified. `PLATFORM_NAME` is marked "unverified"; `sched detect` shows it directly.
- **GPU settings switched from hardcoded MHz to percentages**: `gaming` uses `GPU_MIN_PCT=100 / GPU_MAX_PCT=100` to lock the highest available frequency (700MHz on SM4375, 840MHz on SM4850, etc.); `normal` uses 24%–100% (400–700MHz on SM4375); `powersave` uses 0%–27% (305–410MHz on SM4375). Explicit `GPU_MIN_MHZ` / `GPU_MAX_MHZ` are still available in user config.
- Platform detection also matches the `malabar` codename; module name changed from `Fnn 调度模块 (SM4375)` to `Fnn 调度模块`.

### v1.1.0

- **Gaming thread scheduling redesigned to "conservative tiering + generic role rules + dynamic fallback"** (`THREAD_MODE=auto` by default):
  - Only handles the current foreground app's **top-app** threads (per-thread cgroup check, fallback to `oom_score_adj`); background / system / restricted threads always stay on little cores;
  - Role rules based only on thread names: `MAIN` (main thread `tid==pid`, `MAIN_THREAD`, `UnityMain`, `GameThread`) → big core 7 (`80`); `RENDER` (`RenderThread`, `RHIThread`, `UnityGfxDeviceW`, `GLThread`, `Vulkan*`, `Gfx*`, `Render*`) → big core 6 (`40`); at most one thread per role; `WORK` / `LOW` / `UNKNOWN` default to little cores (mask `3f`). `LOW` only restricts to little cores; it never kills threads, changes nice values, or moves cgroups;
  - Dynamic fallback only for non-rule, `UNKNOWN`-role, top-app threads: 1s sampling, 3 consecutive high-load windows (≥25% each, mean ≥35%) to promote to the **shared big-core cluster** `c3=[6,7]` (mask `c0`, at most one thread); demote after 2 consecutive windows below 10% and at least 3s cooldown; all big-core changes need 2 consecutive confirmations; short-lived or spiky threads are not promoted;
  - Fixed rules in `threads.conf` take priority (default Call of Duty Mobile rules: `UnityMain` → core 7, `UnityGfxDeviceW` → core 6, `binder:*` → all cores, everything else → little cores).
- **WebUI update check**: the status tab queries the GitHub public Release API directly (no server required), with `raw.githubusercontent.com` and jsDelivr as fallbacks. It compares the version and opens download/release pages in the system browser.
- Review fixes: big-core order validated descending; per-round cache cleanup to avoid tid-reuse contamination; per-thread migration cooldown; independent lightweight lock and atomic state writes; compatible with old 6-field `thread_active` and 4-field `thread_sample` formats; daemon polls every 1s when thread scheduling is active (2s otherwise).
- Real-device result on SM4375 (Call of Duty Mobile, light effects): 113.7 FPS average, 85.8 5% low, 7.6% jitter, 4.18W, 58.2°C SoC average. Heavy effects: 95.9 FPS average, 69.0 5% low, 15.8% jitter, 4.33W, 58.5°C. The heavy-effects drop is an Adreno 619 GPU limit rather than a scheduling issue.

## What it does

| Capability | Description |
|---|---|
| Four modes | `normal` (balanced) / `powersave` (low clocks + 60Hz) / `gaming` (high clocks + thread affinity) / `benchmark` (auto-falls back to normal after 600s) |
| Thread affinity (thread extension) | Provided by **Fnn Thread Module 1.0**: gaming mode groups cpuset (`top-app` big cores, `ui` / `foreground` 4 little cores, `background` / `system-background` / `restricted` 2 little cores) and binds threads by name / auto-selection; other modes restore the baseline; configurable in `ext/thread/profiles/gaming.conf` or `conf/ext/thread/gaming.conf` (`CPUSET_*`) |
| CPU | Maps percentages onto the real available frequency table for governor / min / max per cluster and optional schedutil tuning; no hardcoded policy numbers or frequencies |
| GPU | kgsl / devfreq governor, min / max, adrenoboost, force_clk_on, etc. |
| Refresh rate | `max` / `auto` / numeric value (60, 90, 120, …) written via both `settings` and `SurfaceFlinger`; `sched refresh off|on` for the whole layer |
| Touch sampling rate | Writes "game mode" / "sampling rate" nodes from the platform candidate list; missing nodes are skipped; `sched touch off|on` switch |
| Memory (lightweight, memory extension) | Provided by **Fnn Memory Optimizer 1.0**: tunes only 6 `/proc/sys/vm` parameters (swappiness / dirty thresholds and writeback / vfs_cache_pressure); `normal` restores system defaults; never resizes zram, drops caches, or kills apps |
| Extensions (v2.0) | Threads / memory are plain extension packages in `/data/adb/fnn-ext/<id>/` (no module list entries): add one from the core WebUI **Extension modules** card or with `sched ext install`; the two packages contain no code from each other; `sched ext install|remove|check|list|status|api|new`; the core still works without extensions and shows add hints; third parties can write extensions against `EXT_API=1` |
| Per-app mode | Scans user-installed apps (`pm list packages -3`) and resolves app labels; every app has a mode (default `normal`, or normal / powersave / gaming / benchmark) stored in `conf/apps.conf`; entering an app switches mode, leaving restores the previous one |
| Built-in scheduling | CPU / GPU are always written directly by this module; no external manager detection, delegation, or config changes |
| Built-in WebUI | Single-page `webroot/index.html` (**Scheduler with display layer merged in** / **Apps** / **Status** / **Mine** tabs), **bilingual Simplified Chinese / English** (header button + Mine tab language card, first launch follows system language), opened directly from KernelSU / APatch module page; the Extension modules card at the bottom of the Scheduler tab adds/removes thread and memory extensions by zip path; the Mine tab has the project link (hao553 · tap to open my project), language switch, update check and testing & feedback; all actions go through `sched json` and existing CLI commands; only the "Check update" button on the Mine tab contacts GitHub (optional) |
| Restorable | Baseline snapshot taken before the first run (including original cpuset values); `sched restore` or module uninstall restores everything |

## Repository layout

```
Fnn/
├── LICENSE                # MIT license
├── README.md              # 简体中文 README
├── README_EN.md           # English README (this file)
├── .github/workflows/tests.yml  # CI: run regression tests on push / PR
├── sched                  # Main CLI entry point
├── daemon.sh              # Daemon: external mode switch / benchmark timeout / per-app auto mode / guard
├── lib/                   # common, cpu, gpu, display, touch, mem, ext, app, web, web.awk, mode
├── platforms/
│   ├── sm4375.sh          # Snapdragon 4 Gen 1 (SM4375 / shared codename holi) / Redmi Note 12 5G (verified)
│   ├── sm4250.sh          # Snapdragon 460 (SM4250 / atoll) — unverified
│   ├── sm4350.sh          # Snapdragon 480 (SM4350) — unverified
│   ├── sm4350-ac.sh       # Snapdragon 480+ (SM4350-AC) — unverified
│   ├── sm4450.sh          # Snapdragon 4 Gen 2 (SM4450) — unverified
│   ├── sm4450-af.sh       # Snapdragon 4 Gen 4 (SM4450-AF) — unverified
│   ├── sm4635.sh          # Snapdragon 4s Gen 2 (SM4635) — unverified
│   ├── sm4850.sh          # Snapdragon 4 Gen 5 (SM4850) — unverified
│   ├── sm6115.sh          # Snapdragon 6s 4G Gen 1 (SM6115-AC) — unverified
│   ├── sm6225.sh          # Snapdragon 6s 4G Gen 2 (SM6225-AF) — unverified
│   ├── sm6375.sh          # Snapdragon 6s Gen 3 (SM6375) — unverified
│   ├── sm6435.sh          # Snapdragon 6s Gen 4 (SM6435-AA) — unverified
│   ├── sm6450.sh          # Snapdragon 6 Gen 1 (SM6450) — unverified
│   ├── sm6475.sh          # Snapdragon 6 Gen 3 (SM6475) — unverified
│   ├── sm6650.sh          # Snapdragon 6 Gen 4 (SM6650, 1+3+4) — unverified
│   ├── sm6850.sh          # Snapdragon 6 Gen 5 (SM6850) — unverified
│   ├── msm8936.sh         # Snapdragon 610 (MSM8936, single cluster 4 cores) — unverified
│   ├── msm8939.sh         # Snapdragon 615 / 616 (MSM8939) — unverified
│   ├── msm8952.sh         # Snapdragon 617 (MSM8952) — unverified
│   ├── msm8953.sh         # Snapdragon 625 / 626 (MSM8953, single cluster 8 cores) — unverified
│   ├── sdm630.sh          # Snapdragon 630 (SDM630) — unverified
│   ├── sdm632.sh          # Snapdragon 632 (SDM632) — unverified
│   ├── sdm636.sh          # Snapdragon 636 (SDM636) — unverified
│   ├── msm8956.sh         # Snapdragon 650 (MSM8956, 2+4) — unverified
│   ├── msm8976.sh         # Snapdragon 652 / 653 (MSM8976) — unverified
│   ├── sdm660.sh          # Snapdragon 660 (SDM660) — unverified
│   ├── sm6125.sh          # Snapdragon 665 (SM6125) — unverified
│   ├── sdm670.sh          # Snapdragon 670 (SDM670, 2+6) — unverified
│   ├── sm6150.sh          # Snapdragon 675 (SM6150, 2+6) — unverified
│   ├── sm6150-ac.sh       # Snapdragon 678 (SM6150-AC, 2+6) — unverified
│   ├── sm6350.sh          # Snapdragon 690 (SM6350, 2+6) — unverified
│   ├── msm8916.sh         # Snapdragon 410 / 412 (MSM8916, single cluster) — unverified
│   ├── msm8929.sh         # Snapdragon 415 (MSM8929) — unverified
│   ├── msm8917.sh         # Snapdragon 425 (MSM8917, single cluster) — unverified
│   ├── msm8920.sh         # Snapdragon 427 (MSM8920, single cluster) — unverified
│   ├── sdm429.sh          # Snapdragon 429 (SDM429, single cluster) — unverified
│   ├── msm8937.sh         # Snapdragon 430 (MSM8937) — unverified
│   ├── msm8940.sh         # Snapdragon 435 (MSM8940) — unverified
│   ├── sdm439.sh          # Snapdragon 439 (SDM439) — unverified
│   ├── sdm450.sh          # Snapdragon 450 (SDM450) — unverified
│   └── generic.sh         # Generic fallback (auto splits big/little by frequency)
├── profiles/
│   ├── normal.conf        # Normal mode parameters
│   ├── powersave.conf     # Powersave mode parameters
│   ├── gaming.conf        # Gaming parameters (CPU / GPU / refresh / touch; GPU_MIN_MHZ=490)
│   └── benchmark.conf     # Benchmark mode parameters
├── ext/
│   ├── thread/            # Fnn Thread Module 1.0 (ext.conf / ext.sh / lib / profiles)
│   └── mem/               # Fnn Memory Optimizer 1.0 (ext.conf / ext.sh / profiles)
├── docs/ext-api.md        # Extension API spec (Chinese)
├── docs/ext-api.en.md     # Extension API spec (English, EXT_API=1)
├── bin/app-labels.jar     # Batch app-label reader (app_process + dex)
├── magisk/                # module.prop / customize.sh / service.sh / uninstall.sh
│   └── webroot/index.html # Built-in WebUI (single file, no external dependencies)
├── tools/                 # build-magisk.sh, build-ext.sh, ext-template/, AppLabels.java source
├── tests/run-tests.sh     # Simulated sysfs tests (1115 assertions)
├── screenshots/           # Reference WebUI screenshots (not in the zip)
└── dist/                  # Release packages
```

## Quick start

### Option A: flash via Magisk (recommended)

1. Root the phone with Magisk / KernelSU / APatch;
2. Flash `dist/Fnn-v2.2.1.zip` and reboot;
3. On boot the module initializes automatically (captures baseline), enters `normal` mode and starts the daemon;
4. **Add extensions as needed** (optional — the core works without them): `dist/Fnn-ext-thread-v1.0.0.zip` (Fnn Thread Module 1.0) and `dist/Fnn-ext-mem-v1.0.0.zip` (Fnn Memory Optimizer 1.0) are **plain extension packages**. Either method works:
   - **From the core WebUI (recommended)**: open the Fnn WebUI → **Extension modules** card at the bottom of the Perf tab → tap **Choose zip file** and pick the extension zip (e.g. `Fnn-ext-thread-v1.0.0.zip`) in the system file manager; it installs automatically. You can also enter a path (`/sdcard/Download/...`, or just `thread` / `mem`) and tap **Add**. Installed extensions appear in the card with a **Remove** button.
   - **Terminal**: `su -c 'sh /data/adb/modules/perf-sched/sched ext install /sdcard/Download/Fnn-ext-thread-v1.0.0.zip'` (same for memory), then `sched ext list`.

   > Extensions are not flashed as modules and never add entries to the module list; invalid or incompatible packages are rejected with a reason. Legacy thread/memory state is migrated automatically on first enable.
5. **Open the control panel**: in KernelSU / APatch, tap "Open" on the module page; for stock Magisk use a WebUI host such as KsuWebUI or MMRL and select this module (see "Built-in WebUI" below);
6. Or use the terminal (`su` required):

```sh
su -c 'sh /data/adb/modules/perf-sched/sched status'
su -c 'sh /data/adb/modules/perf-sched/sched mode gaming'
su -c 'sh /data/adb/modules/perf-sched/sched refresh 120'
```

### Option B: run without flashing

Copy the `Fnn/` directory to a root-accessible location (e.g. `/data/local/tmp/Fnn`), then:

```sh
su -c 'sh /data/local/tmp/Fnn/sched init'
su -c 'sh /data/local/tmp/Fnn/sched mode gaming'
```

The data directory defaults to `/data/adb/perf-sched` (override with `SCHED_HOME`).

### Common commands

```sh
sched mode [normal|powersave|gaming|benchmark] [--no-timeout]   # show / switch mode
sched refresh [on|off|max|auto|60|90|120|reset]                 # refresh rate override & switch
sched touch [on|off|max|normal|reset]                           # touch sampling override & switch
sched app [list|scan [--force]|set <pkg> <mode>|del <pkg>|clear|on|off|fg]  # per-app modes
sched mem                                                       # memory status (with mem extension: vm values; without: capacity/vendor/zram + install hint)
sched status                                                    # status summary
sched ext [list|status|install <zip|dir>|remove <id>|check <zip|dir>|api [--json]|new <id> [dir]]
                                                                # extension management: install / remove / verify / list / API / skeleton
sched thread [status|apply|on|off]                              # thread scheduling (requires thread extension)
sched compile [on [secs]|off|status]                            # compile window (auto shader-compile detection, manual override; requires thread extension)
sched json                                                      # full read-only JSON for the WebUI
sched detect                                                    # probe platform / CPU / GPU / display / touch / memory
sched restore                                                   # restore baseline (including cpuset & thread affinity)
sched init                                                      # init + capture baseline
sched daemon                                                    # run daemon in foreground (debug)
```

## Default parameters for the four modes

Percentage semantics: **0% = lowest frequency of the cluster, 100% = highest**, snapped to the nearest actual `scaling_available_frequencies` entry (min rounds up, max rounds down), so no frequency numbers need to change across devices. GPU can also use explicit MHz targets (takes priority).

| Item | normal | powersave | gaming | benchmark |
|---|---|---|---|---|
| Little governor | schedutil | schedutil | schedutil | performance |
| Little min ~ max | 15% ~ 100% (700 ~ 1800MHz on 4 Gen 1) | 0% ~ 54% (300 ~ 1100MHz) | 80% ~ 100% (1500 ~ 1800MHz) | 100% (1800MHz) |
| Big governor | schedutil | schedutil | schedutil | performance |
| Big min ~ max | 20% ~ 94% (900 ~ 1900MHz) | 0% ~ 54% (500 ~ 1300MHz) | 93% ~ 100% (1900 ~ 2000MHz) | 100% (2000MHz) |
| schedutil up/down | system default | up 2000us / down 5000us | up 500us / down 20000us | — |
| schedutil hispeed | system default | 50% | 100% | — |
| schedutil boost | system default | 0 | 1 | — |
| GPU governor | msm-adreno-tz | msm-adreno-tz | msm-adreno-tz | performance |
| GPU min ~ max | 24% ~ 100% (≈400 ~ 700MHz on 4 Gen 1) | 0% ~ 27% (≈305 ~ 410MHz) | 490 ~ 700MHz (`GPU_MIN_MHZ=490`; nearest step ≥ 490 if no exact step; ceiling still 100%) | 100% (highest) |
| adrenoboost | 0 | 0 | 2 | 3 |
| GPU force_clk_on etc. | 0 | 0 | 0 | 1 |
| Refresh rate | max | 60Hz | max | max |
| Touch sampling | normal | normal | max | max |
| VM tuning | system default | system default | swappiness 60; dirty_ratio 15 / dirty_background_ratio 5; writeback 300cs / expire 2000cs; vfs_cache_pressure 120 | swappiness 20; dirty_ratio 10 / dirty_background_ratio 3; writeback 200cs / expire 1000cs; vfs_cache_pressure 150 |
| Thread affinity | Built-in thread scheduling in gaming mode is **off by default** (experimental; enable with `sched thread on` or the WebUI switch). When on, two-level split for the foreground app's top-app threads (little-core cluster vs shared big-core `c0=[6,7]`, no middle tier): MAIN / RENDER key threads **enter the shared pool immediately** (at most one per role); foreground WORK → little `[0-3]` (`f`), background / LOW (GC/audio/AGC/binder) → little `[4-5]` (`30`) and never promoted; UNKNOWN observed for 2s (250ms sampling, peak ≥60% or mean ≥30%) then classified with no re-audit; WORK / UNKNOWN-small get temporary shared big cores on a 500ms spike (peak ≥60% or wakeups ≥20; cap 1, Unity-detected 2; 3s cooldown; release after 2 low-load windows); `threads.conf` rules still win; `top-app` opens to `0-7`; "Threads off" apps release all bindings; off / no big cluster falls back to baseline; other modes restore baseline. | | | |
| Auto fallback | — | — | — | back to normal after 600s |

**GPU explicit MHz matching**: `GPU_MIN_MHZ` picks the lowest available frequency **not below** the target (falls back to the highest); `GPU_MAX_MHZ` picks the highest available frequency **not above** the target (falls back to the lowest if the target is below all frequencies). On SM4375 the table is `305 / 400 / 410 / 500 / 590 / 700`; built-in percentage profiles map to 400–700MHz (normal), 305–410MHz (powersave) and the highest frequency (gaming).

### Thread scheduling (gaming only, experimental and off by default)

The master switch lives in `conf/sched.conf` / `state/thread_engine` (`THREAD_ENGINE_ENABLED=0` by default; enable with `sched thread on` or the WebUI switch). `lib/threads.sh` + `profiles/gaming.conf`:

```conf
# gaming.conf
# Master switch lives in conf/sched.conf / state/thread_engine (off by default; enable with sched thread on)
THREAD_ENABLED=1
THREAD_MODE="auto"          # auto = two-level split (little cluster vs shared big-core pool); rules = fixed per-name rules (v1.0.x behavior)
THREAD_RULES_FILE="threads.conf"   # fixed rule file; empty or none in auto = pure auto
THREAD_CONFIRM_ROUNDS=1     # kept for compatibility (v1.2.2 binds key threads immediately, no pending round)
THREAD_RENDER_GUARD=1       # RENDER role shares the big-core pool; 0 = off
# Short-window sampling and unknown observation (foreground top-app, non-rule)
THREAD_SAMPLE_MS=500        # short-window peak/wakeup sampling window (250~500ms)
THREAD_OBSERVE_MS=2000      # unknown-thread observation window (ms)
THREAD_OBS_SAMPLE_MS=250    # observation sub-sample interval (ms)
THREAD_OBS_PEAK_PCT=60      # observation peak threshold (%)
THREAD_OBS_AVG_PCT=30       # observation mean threshold (%)
THREAD_SPIKE_PCT=60         # short-window peak threshold (%)
THREAD_SPIKE_WAKE=20        # short-window wakeup/context-switch threshold per window
THREAD_SPIKE_WINDOWS=1      # consecutive spike windows (1 = immediate)
THREAD_DYN_DOWN_PCT=10      # low-load threshold (%)
THREAD_DYN_DOWN_WINDOWS=2   # consecutive low-load windows → release to little cores
THREAD_MIGRATE_MIN=3        # minimum seconds between changes for the same thread
THREAD_DYN_MAX=1            # temporary spike cap (1~2; Unity games get 2)
# Compile window (auto shader-compile detection on by default; sched compile on [secs] / off also works)
THREAD_COMPILE_MAX_MS=300000 # max compile-window duration (ms, 300s default)
THREAD_COMPILE_EXIT_CORES=1  # low-load exit threshold (total non-LOW cores)
THREAD_COMPILE_EXIT_WINDOWS=5 # consecutive low-load rounds (~5s) → early exit
THREAD_COMPILE_AUTO=1        # auto shader-compile detection (0 = off)
THREAD_COMPILE_AUTO_HINTS="shader compil spirv llvm clang glsl hlsl dxc pipeline pso"
THREAD_COMPILE_AUTO_HINT_PCT=25   # hint-thread trigger load (%)
THREAD_COMPILE_AUTO_BURST=3       # parallel high-load burst thread count (0 disables)
THREAD_COMPILE_AUTO_BURST_PCT=60  # per-thread burst load (%)
THREAD_COMPILE_AUTO_SUSTAIN=2     # consecutive burst rounds
THREAD_COMPILE_AUTO_COOLDOWN=10   # minimum seconds between windows
```


- **Auto mode (`THREAD_MODE=auto`, two-level split since v1.2.2; requires the master switch on)**:
  - Only the **current foreground app** is targeted (launcher, SystemUI and Settings excluded); with no target all bindings are released and samples / observations cleared. If the app is set to **Threads off**, all bindings are released without writing affinity;
  - **cgroup gate**: reads `/proc/<pid>/task/<tid>/cgroup` (fallback `/proc/<pid>/cgroup`) and matches `:/top-app` or `:/top-app/...` exactly per line (`/top-app2` does not count). Only top-app threads can use big cores or join observation / spike logic; when unreadable, `oom_score_adj <= 0` is used as fallback; non-top-app threads always go to background little cores `[4-5]` (`30`);
  - **Key threads share big cores immediately**: `MAIN` (`tid==pid` / `MAIN_THREAD` / `MainThread` / `UnityMain` / `GameThread`) and `RENDER` (`RenderThread` / `RHI*` / `*RHIThread*` / `Gfx*` / `*GfxDevice*` / `UnityGfxDeviceW` / `GLThread*` / `Vulkan*`) share `c3` (`c0=[6,7]` on SM4375; all non-little big cores on three-cluster SoCs, e.g. `f0=[4-7]`) instead of pinning exclusive cores 6/7; first sight is bound immediately, not observed, no pending confirmation; at most one per role (prefers an already-big thread, otherwise the highest smoothed load);
  - **Little-core groups**: foreground `WORK` (Worker / Pool / Job.Worker / TaskGraph / Loading / Loader / Async / Download / IO / FMOD / Choreograph) → little cores `[0-3]` (mask `f`); non-top-app and `LOW` (HeapTaskDaemon / GC Thread / Jit / Finalizer / ReferenceQueue / AudioTrack / FastMixer / AudioOut / AAudio / AGC / binder / Bugly) → background little cores `[4-5]` (mask `30`) low priority and never promoted to big cores (no kill, no nice change, no cgroup migration); platforms with fewer than 5 little cores fall back to all little cores for the background group;
  - **Unknown observation**: non-rule top-app `UNKNOWN` threads are left to the kernel during observation (no affinity write); for `THREAD_OBSERVE_MS` (2000ms default) ticks and context switches from `/proc/<pid>/task/<tid>/status` are sampled every `THREAD_OBS_SAMPLE_MS` (250ms); peak ≥ `THREAD_OBS_PEAK_PCT` (60%) or mean ≥ `THREAD_OBS_AVG_PCT` (30%) → shared big pool, otherwise foreground little cores `[0-3]`; short-lived threads are ignored; results are stored in `state/thread_obs` (`tid|comm|big/small`). Classified threads are not re-audited (even if the mean rises later); only a comm change or tid restart (ticks wrap) triggers a new observation;
  - **Short-window spike fallback**: `WORK` and UNKNOWN threads classified small are sampled each round with a `THREAD_SAMPLE_MS` (500ms) window (ticks + context switches). Peak ≥ `THREAD_SPIKE_PCT` (60%) or wakeups ≥ `THREAD_SPIKE_WAKE` (20) for `THREAD_SPIKE_WINDOWS` (default 1, immediate) windows makes the thread a candidate; candidates are ranked by score (peak×100 + wakeups, lower tid on ties) and up to `THREAD_DYN_MAX` (default 1; **Unity-detected** games automatically get 2) go to the shared big pool temporarily. Cooldown `THREAD_MIGRATE_MIN` (default 3s, 3–5s recommended); temporary threads are released after `THREAD_DYN_DOWN_WINDOWS` (default 2) low-load windows (peak < `THREAD_DYN_DOWN_PCT` and wakeups below the threshold) once the cooldown has passed. The temporary state is tracked by the `up` field in `thread_sample` (1 = temporary); UNKNOWN threads classified big are unaffected by it;
  - **Unity engine detection**: thread names containing `UnityMain` / `UnityGfxDeviceW` / `FMOD` / `Job.Worker` / `Choreograph` etc. mark the game as Unity (never by package name); Unity games get a 2-slot spike cap; `sched thread` prints `引擎特征: Unity（游戏共享池 c3，动态上限 2）`;
  - **Compile window (auto shader-compile detection on by default + manual)**: see the "New and changed" rule above; start/stop manually with `sched compile on [secs]` (300s default) / `off` / `status` or the WebUI thread-card buttons "开启编译窗口" / "结束窗口". While valid for the current target: top-app non-`LOW` threads (`WORK` / unknown) → all cores `ff` (`[0-7]`), `MAIN` / `RENDER` keep the shared big pool `c0`, `LOW` / background threads stay on `[4-5]` (`30`), and rule-file matches still win; observation (2s) and short-window sampling are skipped, and new unknown threads also use all cores directly. The first 5s after opening is a grace period; afterwards 5 consecutive rounds with total non-LOW load `<1 core` (except auto windows while a hint thread is active) or reaching the deadline ends the window and restores the two-level split. State lives in `state/thread_compile` (`pkg|start|until|lowcnt|src`), auto burst state in `thread_compile_auto` (`pkg|streak|armed`), last end time in `thread_compile_end`, per-app suppression in `thread_compile_suppress`, cleared on target change / leaving the app / `nothread` / thread switch off / `sched restore`; requires `THREAD_MODE=auto` and the built-in thread scheduler on;
  - **Rule priority**: threads matched by `threads.conf` are always bound by rules (rules using the shared big cluster reserve the whole cluster) and never rewritten by observation or spikes;
  - Foreground recognition in the daemon is cached for 4s (`state/thread_fg`); leaving to launcher / target switch / thread exit restores all cores and clears samples / observations / pending / applied records. Observation and short-window sampling run inside the daemon poll (the first round with new unknown threads takes ~2s longer; other rounds ~0.5s longer);
  - `sched thread` shows the two-level parameters, `大核共享池: CPU 7 6 (mask c0)`, `小核分组: 前台工作 CPU 0 1 2 3 (mask f) · 后台/低优 CPU 4 5 (mask 30)`, engine marker, foreground, target process, bound threads and top 5 smoothed loads;
- **Fixed rules (`THREAD_MODE=rules`, v1.0.x compatible)**: `pkg{thread}=expr` is a thread-level rule, `pkg=expr` is the default for other threads of that package; `*` and `?` wildcards are supported in thread names (e.g. `Unity*`, `binder:*`); thread-level rules win. Targets are the packages listed in the rules (not necessarily foreground). Core expressions: `big` / `little` / `little:0-3` / `big:0` / `all` / `0-3,6-7` / comma combinations, converted to `taskset` hex masks (`3f` little, `c0` big, `40` core 6, `80` core 7, `ff` all cores);
- **Rule file lookup**: `$SCHED_HOME/conf/threads.conf` first, then the bundled `profiles/threads.conf`; module updates never overwrite your custom rules. `THREAD_RULES_FILE` accepts a path or filename; `none` / empty in auto mode means pure auto selection;
- **Process/thread lookup**: `pidof` first, then `/proc/*/cmdline`; thread names from `/proc/<pid>/task/*/comm`; binding via `taskset -p <mask> <tid>`; applied bindings are stored in `state/thread_applied` (`tid|mask|comm` per line);
- **Daemon maintenance**: polls every 1s while thread scheduling is enabled (2s otherwise; force-rewrites every 15 rounds); binds new threads and restores exited threads; leaving gaming / disabling / `sched restore` restores all cores and clears `thread_active`, `thread_applied`, `thread_sample`, `thread_pending`, `thread_fg`. A separate lightweight lock (`.lock-thread`) avoids concurrent writes between daemon and CLI;
- **Inspection**: `sched thread` shows mode, auto parameters, big-core mapping, foreground app, rules, target process, bound threads and top 5 smoothed loads; `sched thread apply` runs one manual cycle; `sched status` shows `Thread scheduling: ...`; `sched json` exposes a `thread` object (`enabled / mode / path / rules / apps / applied / target / compile`), where `compile` is `null` or `{pkg, until, low, src}`.

## Refresh rate & touch sampling rate

### Refresh rate (`sched refresh`)

Two write paths, whichever works:

1. **Settings**: `settings put system peak_refresh_rate <fps>` / `min_refresh_rate <fps>` (AOSP fields; effective on Pixel/AOSP-like ROMs, some vendor ROMs ignore them);
2. **SurfaceFlinger backdoor**: parse display modes with `dumpsys SurfaceFlinger`, then `service call SurfaceFlinger 1035 i32 <configId>` to force that mode (root required; `-1` clears the override).

- `max`: highest-fps mode found; `60` / `90` / `120`: nearest mode (prefers not above the target on ties); `auto`: restore baseline settings and clear the SF override; `off`: disable the whole refresh layer (restore system default) and remember it; `on`: re-enable and follow the current mode's `REFRESH`; `reset`: drop the override and follow the profile default.
- The override is stored in `state/refresh_override` and survives mode switches. Per-mode defaults live in `profiles/*.conf` (`REFRESH=`). Display modes are cached in `state/display_modes` after the first `dumpsys` parse.

### Touch sampling rate (`sched touch`)

Touch driver nodes vary widely between devices, so Fnn never guesses paths: each platform file provides a `TOUCH_NODES` candidate list (`path|aggressive value|default value`), and missing nodes are skipped. `sched detect` reports which candidates exist; `json` exposes hit counts.

- `sched touch off` disables the layer and writes baseline values back; `sched touch on` re-enables; `conf/sched.conf` can set `TOUCH_ENABLED=0` to disable permanently.

SM4375 candidates (`platforms/sm4375.sh`):

```
/sys/class/touch/touch_dev/game_mode|1|0
/sys/class/touch/touch_dev/touch_game_mode|1|0
/sys/class/touch/touch_dev/game_switch|1|0
/sys/class/touchscreen/*/game_mode|1|0
/sys/module/touchpanel/parameters/game_mode|1|0
/sys/devices/virtual/touch/touch_dev/game_mode|1|0
```

For another device, append your node in `/data/adb/perf-sched/conf/platform.local.sh`:

```sh
TOUCH_NODES="
$TOUCH_NODES
/sys/devices/platform/soc/xxxx.i2c/i2c-4/4-0038/game_mode|1|0
"
```

## Extensions (v2.0: Fnn Thread Module 1.0 / Fnn Memory Optimizer 1.0)

Since v2.0, thread scheduling and memory tuning are no longer built into the core; they are two **separately installable** extension packages:

| Extension | Zip (`dist/`) | id / kind | Version | What it does |
|---|---|---|---|---|
| Fnn Thread Module | `Fnn-ext-thread-v1.0.0.zip` | `thread` / `thread` | 1.0.0 | Two-level thread scheduling + cpuset groups + auto-detected shader-compile window + per-app `nothread` (same behaviour as v1.2.2 built-in, off by default) |
| Fnn Memory Optimizer | `Fnn-ext-mem-v1.0.0.zip` | `mem` / `mem` | 1.0.0 | Four-mode lightweight vm tuning (gaming / benchmark adjusted; normal / powersave restore defaults) |

- **Plain package + in-core adding**: the extension zip root is `ext.conf` / `ext.sh` / `lib/` / `profiles/` with no `module.prop`; it is not flashed as a module and adds no module-list entry. Add it from the core WebUI **Extension modules** card (enter the zip path and tap **Add**; `thread`/`mem` map to the default download filenames), or run `sched ext install <zip|dir>`; the core copies only the extension body into `/data/adb/fnn-ext/<id>/` (legacy `payload/` layouts are also accepted, payload only);
- **Mutually independent**: the thread package contains only thread/cpuset code and profiles (`profiles/gaming.conf`, `profiles/threads.conf`); the memory package contains only vm profiles (`profiles/*.conf`); neither contains logic from the other;
- **Auto-loaded**: the core scans the extension directory on every mode switch, daemon poll and WebUI read and invokes extension hooks with no extra configuration; removing an extension makes the core fall back to degraded mode automatically;
- **Data layout**: user config in `conf/ext/<id>/` (overrides the extension's `profiles/<mode>.conf` and survives extension upgrades); runtime state in `state/ext/<id>/` (thread: `thread_active` / `thread_applied` / `thread_obs` / `thread_compile` / `thread_engine` / `cpuset_baseline` etc.; memory: `vm_baseline` / `applied`); installed manifest in `state/ext/installed`;
- **Upgrade migration**: the thread module moves legacy `state/thread_*`, `state/cpuset_baseline` and `conf/threads.conf` into the extension directories on first enable; the memory module migrates `vm|path|value` rows from the legacy core baseline, otherwise snapshots `/proc/sys/vm`;
- **Without extensions**: the core still tunes CPU / GPU / refresh rate / touch; `sched json` reports `thread` / `mem` as `null`; `sched thread` / `compile` print the install command and exit 1; `sched mem` shows capacity / available / zram / vendor plus an install hint; the WebUI hides the relevant switches and shows the install command in the card;
- **Commands**:

```sh
sched ext list                                   # installed extensions (id / kind / version / API / status)
sched ext install <zip|dir>                      # install or upgrade (checks zip path safety, ext.conf, EXT_API, EXT_MIN_CORE, ext.sh syntax and required functions)
sched ext check <zip|dir>                        # verify only
sched ext remove <id>                            # uninstall (calls the extension's restore first, deletes files, re-applies the current mode)
sched ext status                                 # extension summary (same as the extension lines in sched status)
sched ext api [--json]                           # describe the supported API and function contracts
sched ext new myext ./myext                      # generate a third-party extension skeleton (ext.conf + ext.sh)
```

- **Third-party development**: see [`docs/ext-api.md`](docs/ext-api.md) / [`docs/ext-api.en.md`](docs/ext-api.en.md). `EXT_API=1` requires `ext_apply` / `ext_poll` / `ext_status` / `ext_json` / `ext_cmd` / `ext_restore` / `ext_on_app_change` in `ext.sh`, with optional `ext_interval` / `ext_detect`; `sched ext check` validates statically and `tools/build-ext.sh <id>` builds a plain extension zip (root `ext.conf` / `ext.sh` / `lib` / `profiles`); a directory can also be installed with `sched ext install <dir>`. The core invokes extensions in an isolated subshell; extensions cannot mutate core globals and share state only through `state/ext/<id>/` files;
- **API versioning**: an extension with a mismatched `EXT_API` or `EXT_MIN_CORE` above the core version is marked incompatible and skipped (`sched ext list` and `extensions[].reason` in `sched json` explain why) while the core keeps running; any future breaking core change will be documented here.

## Memory optimizer extension (Fnn Memory Optimizer 1.0)

> Since v2.0 this is provided by **Fnn Memory Optimizer 1.0** (`mem` extension, `ext/mem/`) and requires `sched ext install`. Defaults live in the extension's `ext/mem/profiles/*.conf` and can be overridden in `conf/ext/mem/*.conf`; without the extension `sched mem` only shows basic memory info.

Conservative tuning for 8GB phones (test device uses SK Hynix); only 6 `/proc/sys/vm` parameters:

| Parameter | Effect | powersave | gaming | benchmark |
|---|---|---|---|---|
| `VM_SWAPPINESS` | zram swap tendency (default 100); lower = fewer swaps | default | 60 | 20 |
| `VM_DIRTY_RATIO` | dirty page limit (% of RAM, default 20) | default | 15 | 10 |
| `VM_DIRTY_BACKGROUND_RATIO` | background writeback threshold (default 10) | default | 5 | 3 |
| `VM_DIRTY_WRITEBACK_CENTISECS` | writeback interval, 1/100s (default 500) | default | 300 | 200 |
| `VM_DIRTY_EXPIRE_CENTISECS` | dirty page expiry, 1/100s (default 3000) | default | 2000 | 1000 |
| `VM_VFS_CACHE_PRESSURE` | dentry/inode cache reclaim tendency (default 100) | default | 120 | 150 |

- **normal / powersave leave everything empty, which restores the pre-first-run system values.** Switching from gaming / benchmark back to normal / powersave writes the original vm values back. Only explicitly configured profile parameters enter the guard spec.
- Deliberately not done: no zram resize, no swap reset, no `drop_caches`, no app killing — these either drop caches or cause jank and are a net negative on an 8GB device.
- **Memory vendor does not affect parameters** (SK Hynix / Samsung / Micron are display-only). Detection reads `/sys/block/sda/device/vendor` and `model`, then boot properties (`ro.boot.ddr_manufacturer`), then shows "not detected"; override with `MEM_VENDOR` in `platform.local.sh`.
- Check current state with `sched mem`. To be even more conservative, remove or empty the `VM_*` lines in the extension's `ext/mem/profiles/gaming.conf` (or write empty values in `conf/ext/mem/gaming.conf`); to customize, edit values within the valid ranges (swappiness 0–200, ratios 0–100, centisecs 0–60000, cache_pressure 0–1000; out-of-range values are skipped and logged).

## Per-app mode management

Bind a package to a mode; entering it switches automatically and leaving restores the previous mode. Rules live in `$SCHED_HOME/conf/apps.conf` (`pkg|mode`), with an optional third column `|nothread` ("Threads off"):

```
com.example.game|gaming
com.antutu.ABenchMark|benchmark
# per-app Threads off: release built-in thread bindings while this app is foreground (mode / CPU / GPU tuning still applies)
com.tencent.KiHan|gaming|nothread
```

- `sched app scan` (or the WebUI Apps tab) runs `pm list packages -3`, caches the list in `state/app_installed` for `APP_SCAN_TTL` (300s), and resolves app labels in batch via `bin/app-labels.jar` (`app_process` + `PackageManager.getApplicationLabel`) into `state/app_labels`;
- **Every app has a mode** (default normal); scanned apps without a rule get an automatic `pkg|normal` rule;
- **Per-app "Threads off"** (independent of mode): while that app is foreground, all built-in thread bindings are released, samples / pending cleared, and no affinity is written; its mode and CPU / GPU tuning are unchanged. Naruto Mobile (`com.tencent.KiHan`) is pre-recommended as `gaming|nothread` when scanned; other stuttering Unity games can be set to "Threads off" too;
- The WebUI shows app name + package, a search box matching either, two per-row dropdowns (mode: Normal / Powersave / Gaming / Benchmark; thread policy: Threads on / Threads off), manual package entry, and "Reset all to normal" with double confirmation. App icons are letter tiles only — no resource access, no network;
- CLI:

```sh
sched app scan [--force]
sched app set com.example.game gaming
sched app nothread com.example.game on   # release built-in thread bindings while in foreground (on|off, mode unchanged)
sched app del com.example.game
sched app clear
sched app on / off
sched app list
sched app fg
```

- The daemon checks the foreground package every `APP_POLL_INTERVAL` (default 4s) via `dumpsys activity activities` (fallback `dumpsys window`) and applies the full mode pipeline. Leaving to an app without a rule restores the previous mode; switching between two ruled apps keeps the original return mode;
- **Manual global mode switch** (`sched mode ...` or the WebUI mode buttons) locks the global mode and pauses automatic per-app takeover (`state/app_skip=*`) so returning to a default-normal app (e.g. the WebUI host) does not flip the mode back. Changing any app rule or turning the per-app switch (`sched app set/del/clear/on`) releases the lock;
- `sched app off` restores the pre-takeover mode before disabling; `conf/sched.conf` supports `APP_MODE_ENABLED=0`; foreground detection depends on `dumpsys` output format.

## Built-in WebUI

The control panel is bundled in `magisk/webroot/index.html` (single file, zero external dependencies, no CDN, no network requests except the optional update check), installed to `/data/adb/modules/perf-sched/webroot/`. **No separate app is needed.**

Screenshots: `screenshots/webui-{perf,display,apps,status}.png` (old four-tab reference only, not in the module zip). Since v2.0 the Display cards are merged into the Scheduler tab, and the bottom tabs are **Scheduler / Apps / Status / Mine**:

| Scheduler | Display |
|---|---|
| ![Scheduler](screenshots/webui-perf.png) | ![Display](screenshots/webui-display.png) |

| Apps | Status |
|---|---|
| ![Apps](screenshots/webui-apps.png) | ![Status](screenshots/webui-status.png) |

### How to open

| Environment | How |
|---|---|
| KernelSU / APatch (and derivatives) | Module list → `Fnn` (module id `perf-sched`) → "Open" (the manager injects `window.ksu`) |
| Stock Magisk | Use a WebUI host such as **KsuWebUI** or **MMRL** and select this module; they inject the same `ksu` object |
| Plain browser | Shows "Root WebUI interface not detected" instead of crashing |

### What the pages do

- **Scheduler** (display layer merged in): four-mode segmented switch (with benchmark countdown), **"Built-in thread scheduling" card with an on/off switch** (experimental, off by default; when off: no cpuset writes, no thread binding — compatible with external fas-rs / Uperf / Scene thread modules, do not run an external CPU frequency scheduler at the same time), live CPU little/big and GPU range bars, mode description including thread affinity / thread scheduling summary (notes when built-in thread scheduling is off), six memory vm values; **Extension modules** card (lists installed thread/memory extensions with a Remove button; enter an extension zip path and tap Add to install — entering `thread` / `mem` maps to the default download filenames); **display layer** — refresh rate switch + mode chips (`max` / `auto` / detected fps values), touch sampling switch + `max` / `normal`;
- **Apps**: per-app mode switch, foreground app and takeover state, user app list with two per-row dropdowns (mode and Threads on / Threads off), manual package entry, reset all;
- **Status**: device/mode/daemon summary (scheduler engine, cpuset, thread scheduling status — shows "Off (external thread module)" when the built-in thread scheduling is off), log tail, restore baseline (double confirmation);
- **Mine**: project card at the top (`hao553` · tap to open my project `https://github.com/hao553/Fnn`; the whole card is tappable), **language switch (简体中文 / English)**, **version update check**, **testing & feedback** (email `861741279@qq.com`, version `Fnn v2.2.1`).

### Implementation & safety

- Talks to the device only through the KernelSU WebUI API: `window.ksu.exec(command, '{}', cb)` → `window[cb](errno, stdout, stderr)`; locates `sched` at startup and refreshes foreground info via `sched app fg`;
- **Read-only** `sched json` (`lib/web.sh` + `lib/web.awk`) aggregates all state; it never writes sysfs, state files, or logs;
- All buttons just call existing CLI subcommands; arguments are single-quote escaped and package names validated on both JS and shell sides; destructive actions require a second tap;
- Polls every 10s in background without blocking interactions, refreshes on foreground, only re-renders the active tab;
- The update check queries `https://api.github.com/repos/hao553/Fnn/releases/latest` directly (fallbacks: `raw.githubusercontent.com` and `cdn.jsdelivr.net`), compares version segments, and opens only whitelisted `https://github.com/hao553/Fnn/...` links in the system browser;
- **Bilingual UI**: the header language button and the Mine tab "Language" card both switch instantly; static labels use `data-en` attributes, dynamic strings use `L(zh, en)`, and the choice is stored in `localStorage` (`fnn_lang`). First launch reads `navigator.language`: non-Chinese locales default to English (including the "未真机验证" marker in platform names, shown as "not hardware-verified"); switching re-renders the active tab and update card immediately.

## Custom configuration

- `$SCHED_HOME/conf/sched.conf`: `GUARD_ENABLED=1`, `GUARD_LOCK_FREQ=0`, `BENCHMARK_TIMEOUT=600`, `REFRESH_ENABLED=1`, `TOUCH_ENABLED=1`, `APP_MODE_ENABLED=1`, `THREAD_ENGINE_ENABLED=0`, `APP_POLL_INTERVAL=4`, `APP_SCAN_TTL=300` (the four `*_ENABLED` flags are layer switches for refresh / touch / per-app modes / built-in thread scheduling, 0 = off; **built-in thread scheduling defaults to 0 = off, experimental**; it can also be toggled anytime with `sched thread on|off` or the WebUI Scheduler tab switch, stored in `state/thread_engine`).
- `$SCHED_HOME/conf/platform.local.sh`: loaded after the platform file; can override `TOUCH_NODES`, `MEM_VENDOR`, etc.
- `$SCHED_HOME/conf/apps.conf`: per-app rules, `pkg|mode` with optional third column `|nothread` (Threads off); Naruto Mobile (`com.tencent.KiHan`) is pre-recommended as `gaming|nothread` when scanned.
- `$SCHED_HOME/conf/threads.conf`: overrides bundled thread rules.
- `profiles/*.conf` fields:

| Field | Meaning |
|---|---|
| `LITTLE_GOVERNOR` / `BIG_GOVERNOR` | target governor (degrades to the first available if missing) |
| `LITTLE_MIN_PCT` / `_MAX_PCT`, `BIG_MIN_PCT` / `_MAX_PCT` | frequency percentages |
| `SCHEDUTIL_UP_LIMIT_US` / `DOWN_LIMIT_US` / `HISPEED_PCT` / `BOOST` | empty = leave unchanged |
| `GPU_GOVERNOR` / `GPU_MIN_PCT` / `GPU_MAX_PCT` | GPU governor and percentage range |
| `GPU_MIN_MHZ` / `GPU_MAX_MHZ` | explicit MHz targets (higher priority than percentages) |
| `ADRENOBOOST` (0–3) | Qualcomm GPU boost level |
| `GPU_FORCE_ON` (0/1) | 1 = force_clk_on / force_bus_on / force_rail_on = 1 |
| `REFRESH` | `max` / `auto` / number |
| `TOUCH` | `normal` / `max` / `keep` |
| `VM_SWAPPINESS`, `VM_DIRTY_*`, `VM_VFS_CACHE_PRESSURE` | empty = restore baseline; values within ranges listed above |
| `BENCHMARK_TIMEOUT` | seconds; benchmark only; 0 = no auto fallback |
| `THREAD_ENABLED` (0/1) | gaming only; 1 enables thread scheduling and opens `top-app` cpuset to `all` |
| `THREAD_MODE` | `auto` (default) / `rules` (v1.0.x behavior) |
| `THREAD_RULES_FILE` | fixed rule file (`conf/threads.conf` → `profiles/threads.conf`, or absolute path); `none`/empty in auto = pure auto |
| `THREAD_CONFIRM_ROUNDS` | big-core ownership confirmation rounds, default 2 |
| `THREAD_RENDER_GUARD` | keep big core for RENDER role, default 1 |
| `THREAD_DYN_WINDOWS` / `THREAD_DYN_WIN_PCT` / `THREAD_DYN_AVG_PCT` | dynamic promotion thresholds: default 3 / 25 / 35 |
| `THREAD_DYN_DOWN_PCT` / `THREAD_DYN_DOWN_WINDOWS` | dynamic demotion: default 10 / 2 |
| `THREAD_MIGRATE_MIN` | per-thread migration cooldown, default 3s |
| `THREAD_DYN_MAX` | max dynamically promoted threads, default 1 |
| `THREAD_COMPILE_MAX_MS` | max compile-window duration (ms, auto or manual), default 300000 (300s) |
| `THREAD_COMPILE_EXIT_CORES` | compile-window low-load exit threshold (total non-LOW cores), default 1 |
| `THREAD_COMPILE_EXIT_WINDOWS` | consecutive low-load rounds (≈1s each) to end the compile window, default 5 |
| `THREAD_COMPILE_AUTO` | auto shader-compile detection (0/1), default 1 |
| `THREAD_COMPILE_AUTO_HINTS` | compile thread-name hints (lowercase substrings, space-separated), default `shader compil spirv llvm clang glsl hlsl dxc pipeline pso` |
| `THREAD_COMPILE_AUTO_HINT_PCT` | hint-thread trigger load (%), default 25 |
| `THREAD_COMPILE_AUTO_BURST` | burst thread count threshold, default 3 (0 disables) |
| `THREAD_COMPILE_AUTO_BURST_PCT` | per-thread burst load (%), default 60 |
| `THREAD_COMPILE_AUTO_SUSTAIN` | consecutive burst rounds, default 2 |
| `THREAD_COMPILE_AUTO_COOLDOWN` | minimum seconds between compile windows, default 10 |

### Adding a new platform

1. Copy `platforms/generic.sh` to `platforms/<id>.sh`;
2. Fill `PLATFORM_ID`, `PLATFORM_NAME`, `PLATFORM_MATCH` (regex against `ro.soc.model`, `ro.board.platform`, etc.) and `TOUCH_NODES`; mark "unverified" in `PLATFORM_NAME` and comments like `sm4850.sh` / `sm6850.sh` / `sm4450.sh` / `sm4350.sh` if not tested on hardware; single-cluster legacy platforms (no separate big core) just set `CPU_BIG_CORES=0` as in `msm8917.sh` — cpuset and thread scheduling are skipped automatically; three-cluster SoCs (like the 6 Gen 4 1+3+4 layout) need no extra configuration — document the clusters in the file like `sm6650.sh`, the middle cluster is merged into the big-core set automatically;
3. Nothing else is needed: little/big cores are detected from `cpuinfo_max_freq` (any two-cluster topology), CPU/GPU frequencies use percentages, profiles are platform-independent;
4. Do not claim "supported" before real-device verification.

## Daemon

`daemon.sh` loops every 2s (1s while thread scheduling is active) and does five jobs:

1. **External mode switch**: applies when `state/mode_target` differs from `state/mode_applied` (`echo gaming > /data/adb/perf-sched/state/mode_target` works without calling `sched`);
2. **Benchmark timeout**: returns to normal when `state/benchmark_deadline` expires;
3. **Per-app modes**: foreground check every `APP_POLL_INTERVAL` seconds;
4. **Guard**: every 3s re-checks governor / schedutil / GPU / vm / cpuset values from `state/guard.spec` and rewrites them if changed;
5. **Thread scheduling**: maintains `auto` sampling / role tiering / dynamic fallback / confirmation, or fixed rules; force-rewrites every 15 rounds; cleans up when `thread_active` is gone but `thread_applied` remains.

State files live in `$SCHED_HOME/state/`: `mode_target`, `mode_applied`, `refresh_override`, `touch_override`, `guard.spec`, `benchmark_deadline`, `summary.txt`, `daemon.pid`, `baseline.txt`, `cpuset_baseline`, `display_modes`, `platform.cache` (platform detection cache: `version|platform-file`, bypassed by `sched detect`, read-only for `sched json`), `thread_active`, `thread_obs`, `thread_compile`, `thread_compile_auto`, `thread_compile_end`, `thread_compile_suppress`, `thread_applied`, `thread_sample`, `thread_pending`, `thread_fg`, `app_auto`, `app_active`, `app_return_mode`, `app_fg`, `app_skip`, `app_installed`, `app_installed_ts`, `app_labels`. Logs: `$SCHED_HOME/log/sched.log`.

## Troubleshooting

- Run `sched detect` first: check platform (`sm4375`, or `msm8916` / `msm8929` / `msm8917` / `msm8920` / `sdm429` / `msm8937` / `msm8940` / `sdm439` / `sdm450` / `sm4250` / `sm4350` / `sm4350-ac` / `sm4450` / `sm4450-af` / `sm4635` / `sm4850` / `sm6115` / `sm6225` / `sm6375` / `sm6435` / `sm6450` / `sm6475` / `sm6650` / `sm6850` / `msm8936` / `msm8939` / `msm8952` / `msm8953` / `sdm630` / `sdm632` / `sdm636` / `msm8956` / `msm8976` / `sdm660` / `sm6125` / `sdm670` / `sm6150` / `sm6150-ac` / `sm6350` marked unverified), display modes, touch node hits, GPU frequency table and memory info;
- **Refresh rate not taking effect**: check whether `detect` lists display modes (some ROMs crop or change `dumpsys SurfaceFlinger` output) and whether the vendor ignores `settings`; try `sched refresh 60`; remove `state/display_modes` and rerun `sched detect` if the cache is stale;
- **CPU/GPU unchanged after switching modes**: check node existence/writability in `sched detect` and `SKIP/WARN` lines in `log/sched.log`;
- **Touch nodes not hit**: `sched detect` marks `[none]`; add your device node in `platform.local.sh` as shown above;
- **Memory values**: inspect with `sched mem`; reading `MemTotal` failing only affects display, not writes;
- **Restore everything**: `sched restore`; disable layers with `sched refresh off` / `sched touch off` or `REFRESH_ENABLED=0` / `TOUCH_ENABLED=0`;
- **Per-app auto mode not working**: check `sched app list` (foreground package recognition, rule format, switch state); if it says automatic takeover is paused due to a manual global mode, change any rule or run `sched app on`;
- **Thread scheduling**: built-in thread scheduling is off by default (`THREAD_ENGINE_ENABLED=0`); enable with `sched thread on` or the WebUI switch first. Check `sched thread` (mode, auto parameters, big-core mapping, foreground, target, bound threads, top 5 loads, Unity marker). In auto mode new threads start on little cores, big-core changes need 2 confirmations; UNKNOWN threads need 3 high-load windows (or 2 consecutive ≥60% spike windows), WORK threads need 2 spike windows; use `sched thread apply` for a manual cycle. Common causes: missing `/system/bin/taskset`, unreadable `/proc`, foreground is launcher/SystemUI, the app is set to "Threads off", or thread cgroup not in `top-app`; on single-cluster little-core SoCs (410 / 425 / 429, etc.) the log records "单一 CPU 集群（无独立大核），线程调度不启用" — this fallback is expected;
- **Slow in-game "compiling shaders" / slow first launch after a big update**: with built-in thread scheduling on in gaming mode the compile window opens automatically (active compile-hint threads or a multi-worker high-load burst); if your game is not detected, run `sched compile on` (300s default) or tap "Start compile window" in the WebUI thread card. Workers / unknown threads temporarily use all cores `[0-7]` (key threads keep sharing big cores, LOW stays on little cores); it ends automatically after ~5s of low load or at the deadline. Use `sched compile status` to check the remaining time and `sched compile off` to stop early and suppress auto detection for the current app; tune `THREAD_COMPILE_AUTO*` in `conf/ext/thread/gaming.conf` (or set `THREAD_COMPILE_AUTO=0` to disable auto detection);
- **Low / unstable game FPS (CPU already at max frequency, temperature normal)**: built-in thread scheduling is already off by default; if you enabled it manually, turn it off with `sched thread off` (or the WebUI switch), and/or set that single game to "Threads off" (`sched app nothread <pkg> on` or the second dropdown in the Apps tab). Then no cpuset groups are written and no threads are bound; CPU / GPU / display / memory stay managed by Fnn and you can use an external thread module (fas-rs / Uperf / Scene thread part), but do not enable an external CPU frequency scheduler at the same time. The first line of `sched thread` shows "内置（开）" or "已关闭（使用外部线程模块）";
- **WebUI sluggish**: confirm the version is current (`v2.2.1`); a single `sched json` is about 0.02s in the simulated environment. If it is slow, check whether `state/platform.cache` is missing (the first detection scans platform files; daemon start or any `sched mode ...` writes it back) or `state/display_modes` is missing (triggering `dumpsys`; run `sched detect` once to generate the display-mode cache).

## Tests

```sh
sh tests/run-tests.sh
```

The test suite builds a fake sysfs tree (two CPU clusters, kgsl GPU, touch nodes, 8GB meminfo / 3GB zram / six vm nodes) and mocks `getprop` / `settings` / `service` / `dumpsys` / `pm` / `pidof` / `taskset`, then runs the real scripts. Since v2.0 the test setup copies `ext/thread` and `ext/mem` into a temporary extension directory exported via `SCHED_EXT_DIR`, so thread / memory cases run through the extensions and read/write state under `state/ext/<id>/`. It covers the core and extension layers — degraded mode without extensions (`thread` / `mem` are `null`), install / remove / verify / version rejection / path traversal / missing functions / template install / legacy state migration / isolated invocation / JSON `extensions` — plus mode parameters, GPU matching, refresh/touch layers, memory vm, restore, built-in scheduling, cpuset groups, fixed and automatic thread scheduling (shared big-core pool, role tiering, top-app cgroup gate, spike detection, Unity engine detection, promotion/demotion, cooldown, confirmation, tid reuse, legacy state formats), daemon behavior, per-app modes and per-app "Threads off" (releases all bindings, clears sample/pending, no affinity writes on repeat polls, restores on off, Naruto recommendation), `sched json` and read-only behavior, platform detection for all Snapdragon 4-series from 410 upward, every Gen-branded 6-series model and the classic numbered 6-series (610–695, including aliases and misdetection guards), 6 Gen 4 three-cluster CPU / cpuset / thread mapping, single-cluster and legacy-kgsl fallbacks, WebUI bilingual / version static checks, and the built-in thread scheduling switch (**default off**; default gaming creates no `thread_active`, keeps cpuset baseline, still scales CPU/GPU; summary / status / JSON / detect report off; `sched thread on` restores; `sched thread off` restores cpuset baseline, releases bindings and clears sample/applied; `thread apply` rejected while off; works with no active mode; gaming GPU explicit floor 490MHz → nearest step). v1.2.2 adds two-level split / immediate key threads / foreground WORK little mask f / LOW background mask 30 never promoted / unknown 2s observation (peak, mean, short-lived gone) / no re-audit / comm and tid restart re-audit / 500ms spike peak and wakeup paths / low-load release / 2-slot spike cap / classified-big persistence / legacy format defaults / manual compile window (on/off/status, WORK & unknown to ff, key threads c0, LOW 30, new unknown not observed, high load resets low counter, 5-round low-load exit, timeout exit, target-change cleanup, JSON compile field, invalid argument and thread-off rejection) / automatic shader-compile detection (hint-name threshold trigger and low-load no-trigger, WORK/unknown to all cores with key-thread protection, active hint keeps the auto window open, cooldown and reopen, `compile off` suppression and restore after switching apps, parallel high-load burst after 2 rounds, armed anti-retrigger, `THREAD_COMPILE_AUTO=0` disable, JSON `src` and status "auto" label). Current result: **1115 assertions pass** (Linux `dash`).

The WebUI previously had an end-to-end Playwright run against a local `http.server` injecting a mock `window.ksu`; that harness is not part of the repository. The v1.1.0 update check was verified in a headless browser with route mocking across all five states, and v1.2.0's bilingual UI was verified in Playwright for Chinese / English / system-locale defaults with no console errors. v1.2.1's default-off switch, per-app "Threads off" and shared-pool changes are covered by static assertions and JSON parse checks; v1.2.2's two-level split / observation / short-window spike / GPU 490MHz changes get the same static and JSON checks (Playwright E2E has not been rerun).

## Known limitations

- Real-device behavior depends on kernel nodes and vendor ROMs; start with `normal` → `detect` → observe, then try powersave / gaming / benchmark; built-in thread scheduling is off by default. If you only want an external module's thread-binding features, keep it off (Fnn still scales CPU / GPU / display / memory), but **do not enable an external CPU frequency scheduler at the same time** (fas-rs / Uperf / Scene tuning parts) — they will overwrite each other;
- Refresh rate and touch sampling may be overridden by system services or use different nodes on some devices; Fnn writes whatever it can;
- Memory tuning only touches six `/proc/sys/vm` parameters; vendor detection is display-only and failing detection affects nothing;
- **Built-in thread scheduling is experimental and off by default**; when enabled it only applies in gaming mode and is not adapted to every game (some Unity games may stutter — set them to "Threads off" or run `sched thread off`). Thread scheduling uses `/system/bin/taskset -p` and polls via the daemon (1s when enabled), so it is not a kernel-level real-time hook. Role detection is name-based (main thread also by `tid==pid`); key threads share big cores immediately; unknown threads are observed for 2s (peak ≥60% or mean ≥30%) and classified, WORK / UNKNOWN-small threads may temporarily enter the shared pool on a 500ms spike (peak ≥60% or ≥20 wakeups), short-lived threads are ignored; non-top-app threads never use big cores; thread names longer than 15 characters are truncated by Android; cpuset groups can be rewritten by vendor perf services and are re-applied by the guard;
- Per-app mode relies on `dumpsys` parsing and applies within the 4s poll interval; only user-installed third-party apps are auto-scanned (`pm list packages -3`); system apps need manual package entry; app labels fall back to package names if `app_process` is restricted;
- The WebUI requires a host that injects the KernelSU `ksu` object (KernelSU / APatch natively; stock Magisk needs KsuWebUI / MMRL); interface text supports Simplified Chinese and English;
- Old single-cluster platforms (410 / 412 / 425 / 427 / 429) have no separate big-core cluster, so cpuset grouping and thread scheduling are skipped automatically; legacy kgsl GPUs without devfreq are tuned via `min_gpuclk` / `max_gpuclk`;
- Modifying scheduling/frequencies increases power draw and heat; benchmark mode has a timeout. Do not enable fas-rs / Uperf / Scene CPU frequency scheduling at the same time;
- Root is required. Flash at your own risk.

## License & statements

- **License**: MIT, see [LICENSE](LICENSE), Copyright (c) 2026 hao553.
- **Support scope**: **Qualcomm Snapdragon 4 Gen 1 (SM4375 / 4g1)** is verified on real hardware. All Snapdragon 4-series models from 410 upward are pre-adapted from public specifications — 410 / 412 (MSM8916), 415 (MSM8929), 425 (MSM8917), 427 (MSM8920), 429 (SDM429), 430 (MSM8937), 435 (MSM8940), 439 (SDM439), 450 (SDM450), 460 (SM4250), 480 (SM4350), 480+ (SM4350-AC), 4 Gen 2 (SM4450), 4s Gen 2 (SM4635), 4 Gen 4 (SM4450-AF), 4 Gen 5 (SM4850) — along with every Snapdragon 6-series model: Gen-branded 6 Gen 1 (SM6450), 6 Gen 3 (SM6475), 6 Gen 4 (SM6650), 6 Gen 5 (SM6850), 6s 4G Gen 1 (SM6115-AC), 6s 4G Gen 2 (SM6225-AF), 6s Gen 3 (SM6375), 6s Gen 4 (SM6435-AA); classic numbered 610 (MSM8936), 615 / 616 (MSM8939), 617 (MSM8952), 625 / 626 (MSM8953), 630 (SDM630), 632 (SDM632), 636 (SDM636), 650 (MSM8956), 652 / 653 (MSM8976), 660 (SDM660), 662 (SM6115), 665 (SM6125), 670 (SDM670), 675 (SM6150), 678 (SM6150-AC), 680 / 685 (SM6225-AD), 690 (SM6350), 695 (SM6375-AC) (all **NOT verified on real devices** except 4 Gen 1; behavior unknown). Qualcomm never released a 4 Gen 3, and there is no 6 Gen 2; the 2013 32-bit Snapdragon 600 is not supported. Other Snapdragon 4/6-series devices are not adapted; MediaTek, Mali, Kirin and other platforms are unsupported. Do not flash on unlisted devices.
- **Feedback**: for testing, new-device adaptation, or bug reports, contact **861741279@qq.com**.
- **AI assistance statement**: part of the code and documentation was generated with AI tools; requirements, parameters, tests and real-device verification were completed and reviewed by the author.
- **Disclaimer**: this module modifies CPU/GPU frequencies, refresh rate, touch sampling, memory vm parameters and thread affinity, and requires root. You assume all risks of flashing and use; back up first and make sure you know how to run `sched restore` or uninstall the module. Do not enable it together with other performance schedulers (fas-rs / Uperf / Scene CPU scheduling, etc.).
