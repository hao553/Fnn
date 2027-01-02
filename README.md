# Fnn —— 安卓用户态性能调度模块

> 简体中文 | [English](README_EN.md)

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

> **模块 id 仍为 `perf-sched`**（数据目录 `/data/adb/perf-sched`、模块目录 `/data/adb/modules/perf-sched`），旧版 `perf-sched` 可直接覆盖升级，无需卸载；`Fnn` 是 1.0 起的正式名称。

一个用纯 `sh` 写的调度模块（**v2.0 核心 + 扩展架构**）：**核心**提供四个模式（普通 / 省电 / 游戏 / 跑分）+ 屏幕刷新率与触控采样率调整（各带独立开关）+ 应用独立模式管理 + 守护进程 + 内置 WebUI + 开放扩展接口（`EXT_API=1`）；**线程调度**（cpuset 分组 + 两级分级：小核簇 vs 共享大核池 / 关键线程即时共享 / 未知 2s 观察 / 短窗尖峰补漏 / Unity 引擎特征 / 自动识别着色器编译窗口，兼容按线程名固定规则；实验性，默认关闭）与**轻量内存 vm 优化**拆为两个可单独安装的扩展包：**Fnn 线程模块 1.0**（`thread`）与 **Fnn 内存优化模块 1.0**（`mem`）。扩展为**纯扩展包**（不作为独立模块刷入、不占模块列表）：在 Fnn WebUI 的「扩展模块」卡片点「选择 zip 文件」从系统文件管理器选中 zip 即可安装（也可手动填路径），或用 `sched ext install` 安装到核心内，随后由核心统一管理。
核心的 CPU / GPU / 显示 / 触控全部由**内置调度**直接写入设备节点，不检测、不委托、也不修改 fas-rs / Uperf / Scene 等外部管理器。
> **适配范围**：已真机验证 **骁龙 4 Gen 1（SM4375，俗称 4g1）**。骁龙 4 系 **410 及以上**已全部覆盖——数字型号 **410 / 412（MSM8916）**、**415（MSM8929）**、**425（MSM8917）**、**427（MSM8920）**、**429（SDM429）**、**430（MSM8937）**、**435（MSM8940）**、**439（SDM439）**、**450（SDM450）**、**460（SM4250）**、**480（SM4350）**、**480+（SM4350-AC）**，Gen 型号 **4 Gen 1（SM4375，已真机验证）**、**4 Gen 2（SM4450）**、**4s Gen 2（SM4635）**、**4 Gen 4（SM4450-AF）**、**4 Gen 5（SM4850）**。骁龙 **6 系**也已覆盖（v2.2 起补全经典数字型号）——带 Gen 型号 **6 Gen 1（SM6450）**、**6 Gen 3（SM6475）**、**6 Gen 4（SM6650，1+3+4 三集群）**、**6 Gen 5（SM6850）**、**6s 4G Gen 1（SM6115-AC）**、**6s 4G Gen 2（SM6225-AF）**、**6s Gen 3（SM6375）**、**6s Gen 4（SM6435-AA）**；经典数字型号 **610（MSM8936）**、**615 / 616（MSM8939）**、**617（MSM8952）**、**625 / 626（MSM8953）**、**630（SDM630）**、**632（SDM632）**、**636（SDM636）**、**650（MSM8956）**、**652 / 653（MSM8976）**、**660（SDM660）**、**662（SM6115）**、**665（SM6125）**、**670（SDM670）**、**675（SM6150）**、**678（SM6150-AC）**、**680 / 685（SM6225-AD）**、**690（SM6350）**、**695（SM6375-AC）**。除 4 Gen 1 外均为按公开规格预填（**尚未真机验证**，具体表现未知，属于先行适配，首次使用请先跑 `sched detect` 并自行评估风险）；高通未正式发布过 4 Gen 3，6 系也没有 6 Gen 2，6s Gen 1 / Gen 2 仅有 4G 版本（SM6115-AC / SM6225-AF）；骁龙 600（2013 年 32 位平台）不在支持范围。其他骁龙 4 系 / 6 系机型尚未适配，刷入前请先确认自己的 SoC，不要直接用于不认识的机型。
> 老平台（410 / 412 / 425 / 427 / 429、610、625 / 626 等单集群无独立大核的 SoC）会自动跳过 cpuset 分组与线程调度；没有 devfreq 的老 kgsl GPU 会自动改用 `min_gpuclk` / `max_gpuclk` 兜底；6 Gen 4（1+3+4）的中间集群与最高集群都按大核处理（CPU 调频、cpuset 与线程大核列表均包含中间 3×A720）。

项目长期面向**骁龙 4 系 / 6 系（Adreno GPU + kgsl 驱动）**，首个适配并真机验证的是**骁龙 4 Gen 1（SM4375）**，现已预置骁龙 4 系 410 及以上全部型号、骁龙 6 系带 Gen 型号与 610 起经典数字型号的平台描述（除 4 Gen 1 外未真机验证）；平台描述独立成文件，后续加新 SoC 只需要复制一个文件。

> 当前版本 **v2.2.1**（核心 + 扩展模块）。逻辑已在模拟 sysfs 上跑通 **1126 项断言**（`tests/run-tests.sh`）；页面在 v1.0.x 做过端到端交互验证，v1.1.0 的版本更新检查与 v1.2.0 的管理器内中英双语（含中文 / 英文 / 跟随系统非中文语言默认英文）已用无头浏览器验证；v1.2.1 的线程调度开关（默认关）、按应用「不接管线程」、v1.2.2 的两级分级 / 观察 / 短窗尖峰 / GPU 490MHz / 编译窗口（v2.0 起自动识别着色器编译）与 v2.0 的核心/扩展架构、扩展安装卸载校验 / 隔离调用 / 降级 / JSON 字段做了静态断言与 JSON 解析检查；v2.2 补全骁龙 6 系经典数字平台（610–695）并加入识别 / 别名 / 防误判与拓扑断言；v2.2.1 的 WebUI 扩展模块卡片新增「选择 zip 文件」从系统文件管理器选包直接安装（模拟测试 1126 项通过，尚未重新跑完整 E2E），
> 还没有在真机上验证过——第一次上真机请先看「排障」一节。

**适配 / 测试机型：红米 Note 12 5G（Redmi Note 12 5G）**

| 项目 | 参数 |
|---|---|
| 屏幕 | 6.67 英寸三星 GOLED 直屏（中置挖孔），2400×1080，峰值 1200nit，120Hz 刷新率，全局 240Hz 触控采样率 |
| SoC | 高通 骁龙 4 Gen 1（SM4375），2×A78 @2.0GHz + 6×A55 @1.8GHz，Adreno 619 |
| 存储 | 8GB LPDDR4X（海力士）+ 256GB UFS 2.2（海力士） |
| 系统 | MIUI / HyperOS（Android 13 起） |

> WebUI 控制面板按 1080×2400 @ 120Hz 竖屏全屏设计（约 393×873 dp），真机全屏时隐藏演示用假状态栏、底栏预留手势安全区；页面本身用 `100dvh` + 安全区自适应，换别的机型也不会错位。

## 📢 真机测试征集 / Call for Testers

当前状态：
- ✅ **SM4375（Redmi Note 12 5G / POCO X5 5G）**：已真机验证
- 🧪 **骁龙 4 系 410 及以上全部型号**（410 / 412、415、425、427、429、430、435、439、450、460、480、480+、4 Gen 2、4s Gen 2、4 Gen 4、4 Gen 5）与**骁龙 6 系全部型号**（6 Gen 1 / 3 / 4 / 5、6s 4G Gen 1 / 2、6s Gen 3 / 4，以及经典数字 610 / 615 / 616 / 617 / 625 / 626 / 630 / 632 / 636 / 650 / 652 / 653 / 660 / 662 / 665 / 670 / 675 / 678 / 680 / 685 / 690 / 695）：已按公开规格预适配，**尚未真机验证**

如果你手里有上述未验证机型，或者同平台手机，欢迎实测后把数据发给我，帮助 Fnn 继续完善适配。即使只是简单跑一次 `sched detect` 也很有价值。

**建议反馈内容：**
1. 机型 / SoC / ROM 版本 / 内核版本
2. 当前使用模式：普通 / 省电 / 游戏 / 跑分
3. `sched detect` 完整输出
4. `log/sched.log` 尾部 50~80 行
5. 游戏帧率 / 功耗 / 温度截图（可选，记得打码隐私）
6. 遇到的问题及复现步骤

**反馈方式：**
- 优先：GitHub Issues（<https://github.com/hao553/Fnn/issues>）
- 备用邮箱：`861741279@qq.com`
- 邮件主题建议：`[Fnn Feedback] 机型 - SoC - ROM`

⚠️ 请勿发送 IMEI / SN / 手机号 / 住址 / 账号密码等个人敏感信息。
感谢每一位愿意测试和反馈的兄弟，你的数据会让这个项目更稳。

## 后续计划（未实施）

- **线程自动选核已落地（v1.1.0）**；**下一阶段重点是屏幕专项：刷新率与触控采样率**（切换稳定性、实际生效率、更多机型节点适配）；类 fas-rs 的按负载 / 帧率动态调频仍在构思，未动工。
- 骁龙 4 系 410 及以上已全部覆盖（目前仅 4 Gen 1 真机验证）；等待新增平台的真机反馈，并通过 `sched detect` 核对触控节点与频点表；GPU 频点、cpuset 核数与内存容量会先做自适应，减少逐机型写死。

## v2.2.1 更新摘要

- **WebUI 扩展模块卡片支持从文件管理器选 zip**：新增「选择 zip 文件」按钮与隐藏 `<input type="file" accept=".zip">`，点击后调起系统文件选择器；选中后在页面内读取为 base64 分块写入 `/data/local/tmp/fnn-ext-<时间戳>.zip`（上限 8 MB，`base64 -d` 后校验字节数与源文件一致），再执行 `sched ext install <临时文件>`，完成后自动删除临时文件；手动路径输入框与 `thread` / `mem` 快捷映射保留作备用。没有 `window.ksu` 的浏览器预览环境只提示，不写任何文件。
- **版本号 v2.2.1 / versionCode 32**；WebUI 反馈卡片更新为 `Fnn v2.2.1`；线程 / 内存扩展仍为 1.0.0（无改动）；此外清理了一批死代码并修复 `thread_active` 写入缺少一个 `%s` 占位符导致字段错位 / 格式串复用的问题（自定义 `THREAD_COMPILE_AUTO_SUSTAIN` / `COOLDOWN` 现在能正确落盘）。回归测试扩到 **1126 项断言**（8 项文件选择器静态断言 + 3 项 `thread_active` 字段完整性断言）。

## v2.2.0 更新摘要

- **补全骁龙 6 系经典数字型号（610–695，全部按公开规格预填、未真机验证）**：新增 15 个平台文件——
  - 单集群（无独立大核，cpuset / 线程自动跳过）：`msm8936.sh`（610，4 核）、`msm8953.sh`（625 / 626，8 核）；
  - 4+4 同构 A53（按频率分大小核）：`msm8939.sh`（615 / 616）、`msm8952.sh`（617）、`sdm630.sh`（630）；
  - 4+4 大小核：`sdm632.sh`（632）、`sdm636.sh`（636）、`msm8976.sh`（652 / 653）、`sdm660.sh`（660）、`sm6125.sh`（665）；
  - 2+6 / 2+4：`msm8956.sh`（650，2+4）、`sdm670.sh`（670，2+6）、`sm6150.sh`（675，2+6）、`sm6150-ac.sh`（678，2+6）、`sm6350.sh`（690，2+6）；
- **别名与防误判**：`sm6115.sh` 增加骁龙 662、`sm6225.sh` 增加骁龙 680 / 685、`sm6375.sh` 增加骁龙 695 的匹配；`sm6150-ac.sh` 排在 `sm6150.sh` 之前且排除后缀，678 与 675 互不误判；`msm8929.sh` 不再匹配 `msm8939`（该代号归还 615 / 616，骁龙 415 仅在明确上报 MSM8929 / SD415 时命中）；
- **版本号 v2.2.0 / versionCode 31**；WebUI 反馈卡片更新为 `Fnn v2.2.0`；线程 / 内存扩展仍为 1.0.0（无改动）；回归测试扩到 **1115 项断言**（新增 15 个经典平台识别、4 个别名识别、678/675 与 415/615 防误判、MSM8976 Pro 与经典平台核心拓扑断言）。

## v2.0.0 更新摘要

- **核心 / 扩展拆分（形态 A：模块列表只显示 Fnn 一个）**：
  - 核心只保留 CPU / GPU / 刷新率 / 触控调频、四个模式、应用独立模式、守护进程、WebUI、平台探测与**扩展接口**；`lib/cpuset.sh`、`lib/threads.sh` 与内存 vm 调参从核心移除；
  - 线程调度与内存优化改为两个**纯扩展包**（不占模块列表）：zip 顶层直接是 `ext.conf` / `ext.sh` / `lib/` / `profiles/`，不含 `module.prop`；在 Fnn WebUI 的「扩展模块」卡片点「选择 zip 文件」从系统文件管理器选中扩展包即可安装（也可填路径后点「添加扩展」，底层调用 `sched ext install <zip>`），也可直接在 root 终端执行该命令；核心把扩展装进 `/data/adb/fnn-ext/<id>/`（可用 `SCHED_EXT_DIR` 重定向），模块列表始终只显示 Fnn 一个；
  - 两个扩展彼此完全独立：线程包只含线程/cpuset 与线程配置，内存包只含 vm 配置，互不包含对方逻辑；用户配置在 `conf/ext/<id>/`、运行状态在 `state/ext/<id>/`，已装清单在 `state/ext/installed`；卸载 `sched ext remove <id>`（先调用扩展 `ext_restore` 恢复基线再删文件并重新应用当前模式）；校验 `sched ext check <zip|目录>`；查看 `sched ext list|status`；`sched ext api [--json]` 自描述接口；`sched ext new <id> [目录]` 生成第三方扩展骨架；安装/切换模式/守护轮询时核心自动扫描扩展目录并调用扩展钩子；
  - **Fnn 线程模块 1.0**（`dist/Fnn-ext-thread-v1.0.0.zip`）：`EXT_ID=thread`、`EXT_KIND=thread`、`EXT_VERSION=1.0.0`、`EXT_API=1`、`EXT_MIN_CORE=2.0.0`；行为与 v1.2.2 内置线程策略一致（两级分级、关键线程即时共享大核、未知 2s 观察、500ms 短窗尖峰、LOW 永不升大核、Unity 特征、按应用 nothread、编译窗口（自动识别着色器编译默认开，300s；也可手动）、默认关闭），配置在扩展内 `profiles/gaming.conf` / `profiles/threads.conf`，可用 `conf/ext/thread/*.conf` 覆盖；首次启用自动迁移旧 `state/thread_*`、`state/cpuset_baseline`、`conf/threads.conf`；
  - **Fnn 内存优化模块 1.0**（`dist/Fnn-ext-mem-v1.0.0.zip`）：`EXT_ID=mem`、`EXT_KIND=mem`、`EXT_VERSION=1.0.0`；四模式轻量 vm 参数与 v1.2.2 一致（gaming 60/15/5/300/2000/120、benchmark 20/10/3/200/1000/150、normal/powersave 恢复系统默认）；首次启用从旧核心基线 `baseline.txt` 的 `vm|路径|值` 行迁移，否则现场抓取 `/proc/sys/vm` 存 `state/ext/mem/vm_baseline`；
- **扩展框架（`lib/ext.sh`，EXT_API=1）**：
  - 扩展入口 `ext.conf`（`EXT_ID` / `EXT_NAME` / `EXT_KIND` / `EXT_API` / `EXT_VERSION` / `EXT_MIN_CORE` / `EXT_DESC`）+ `ext.sh`（必需 `ext_apply` / `ext_poll` / `ext_status` / `ext_json` / `ext_cmd` / `ext_restore` / `ext_on_app_change`，可选 `ext_interval` / `ext_detect`）；
  - **隔离子 shell 调用**：每次钩子调用重新 source 核心只读库并加载扩展，扩展对全局变量 / 工作目录的改动不影响核心，状态只通过 `state/ext/<id>/` 文件共享；
  - 接口版本与核心版本校验：`EXT_API` 必须为 1、`EXT_MIN_CORE <= 当前核心版本`；不兼容或无扩展时**降级运行**：`sched json` 的 `thread` / `mem` 输出 `null`，`extensions` 列出扩展及原因；`sched thread` / `compile` 报错并给出安装命令；`sched mem` 仅显示容量 / 可用 / zram / 颗粒并提示安装（返回 1）；
  - **安装校验**：拒绝路径穿越 / 绝对路径 / 非法 id / 未知 kind / 不支持的 API / 核心版本不足 / 缺 `ext.sh` 或 `sh -n` 语法失败 / 缺少必需函数；升级先备份旧扩展并调用旧版 `ext_restore`，新扩展原子替换，失败回滚；重复安装同 id 视为升级；
  - 钩子接入：`apply_mode` 在核心调频 / 显示 / 触控之后、固化 `guard.spec` 之前调用 `ext_apply_all`；`write_summary` 追加 `ext_status_all`；`restore` 调用 `ext_restore_all`；`daemon.sh` 每轮 `ext_scan` + `ext_poll_all`（每 15 轮强制重写）+ `ext_interval_all` 决定轮询间隔（1~5s，线程启用时 1s，否则 2s）；应用切换发 `enter` / `leave` / `target-change`，`app nothread` 发 `nothread`；
- **兼容与迁移**：`sched version` 输出 `Fnn 2.0.0`；`sched json` 新增顶层 `"ext_api":1` 与 `"extensions":[...]`，`profiles.*` 合并核心 profile + 扩展 `profiles/<mode>.conf` + 用户 `conf/ext/<id>/<mode>.conf`（后写覆盖前写）；`switches.thread` 读 `state/ext/thread/thread_engine`；核心会自动识别 `SCHED_EXT_DIR` 下已装扩展；WebUI 适配扩展未安装状态（隐藏开关 / 按钮、显示安装提示）；
- **第三方接入**：新增 `docs/ext-api.md` / `docs/ext-api.en.md` 完整接口规范、`tools/build-ext.sh <id>` 扩展打包脚本与 `tools/ext-template/` 模板；
- 版本号 **v2.0.0 / versionCode 30**；WebUI 反馈卡片更新为 `Fnn v2.0.0`；回归测试 **1072 项断言**全部通过（含 v1.2.2 全部行为断言迁到扩展目录执行，并新增扩展安装 / 升级 / 卸载 / 校验 / 降级 / 隔离 / JSON null 与 extensions / 迁移旧状态 / 模板与静态检查）。

## v1.2.2 更新摘要

- **线程策略改为“两级分级”，关键线程不再先审几秒、也不靠均值审核**（仅当前台 top-app；固定规则仍最优先；需内置线程开关开启，默认仍关）：
  - **关键线程即时共享大核池**：`MAIN`（`tid==pid` / `MAIN_THREAD` / `MainThread` / `UnityMain` / `GameThread`）与 `RENDER`（`RenderThread` / `RHI*` / `Gfx*` / `UnityGfxDeviceW` / `GLThread` / `Vulkan*`）首次出现即进共享大核 `c3=[6,7]`（`c0`；三集群平台为全部非小核大核），不再先落小核、不参与观察审核、不等 pending 确认；每角色仍最多 1 个；
  - **小核簇分两组（无中核，不再硬分三级）**：前台 `WORK`（Worker / Pool / Job.Worker / TaskGraph / Loading / Loader / FMOD / Choreograph 等）→ 小核前 4 核 `[0-3]`（mask `0xf`，`sched thread` 显示 `f`）；后台线程（非 top-app）与 `LOW`（HeapTaskDaemon / GC Thread / AudioTrack / AGC / binder / Bugly 等）→ 小核后 2 核 `[4-5]`（mask `30`）低优；`LOW` 即使峰值/唤醒再高也不升大核（不 kill、不改 nice）；小核不足 5 个的平台后台组退回全部小核；
  - **未知线程观察期 2s（每 250ms 采样）**：`UNKNOWN`（top-app、未命中规则）首次出现先在观察期不写 affinity（放任内核调度），每 250ms 读一次 ticks 与上下文切换次数；2s 后峰值 ≥ `THREAD_OBS_PEAK_PCT`（默认 60%）或均值 ≥ `THREAD_OBS_AVG_PCT`（默认 30%）→ 共享大核池；否则前台小核 `[0-3]`；短命线程观察期内退出不处理；已分类线程不重审，只有 comm 变化或 tid 重启（ticks 回绕）才重新观察；分类结果存 `state/thread_obs`；
  - **短时尖峰补漏改为 500ms 短窗峰值 / 唤醒**：`WORK` 与已分类 small 的 `UNKNOWN` 每轮做一次短窗采样（`THREAD_SAMPLE_MS=500`），`peak >= THREAD_SPIKE_PCT`（默认 60%）或窗口唤醒次数 `>= THREAD_SPIKE_WAKE`（默认 20）→ 连续 `THREAD_SPIKE_WINDOWS`（默认 1，单窗即生效）后临时进共享大核；名额 `THREAD_DYN_MAX`（默认 1，Unity 特征游戏自动 2）；冷却 `THREAD_MIGRATE_MIN`（默认 3s，建议 3~5s）；连续 `THREAD_DYN_DOWN_WINDOWS`（默认 2）窗低载且冷却到期才回落；不再使用旧的 3 窗均值路径；已分类 big 的 UNKNOWN 不受回落影响；
  - **游戏模式 GPU 下限 490MHz**：`GPU_MIN_MHZ=490`（显式优先于 70% 百分比；SM4375 落到 490MHz 档，没有精确档的机型自动取不低于 490 的最近档），上限仍 `GPU_MAX_PCT=100`（700MHz，保守不超频）；
  - 新增配置：`THREAD_SAMPLE_MS`、`THREAD_OBSERVE_MS`、`THREAD_OBS_SAMPLE_MS`、`THREAD_OBS_PEAK_PCT`、`THREAD_OBS_AVG_PCT`、`THREAD_SPIKE_WAKE`；`THREAD_SPIKE_WINDOWS` 默认改为 1；`state/thread_obs` 在离桌 / 切目标 / `sched restore` / 线程关闭时清理；
  - **自动识别着色器编译 + 编译窗口（默认 300s，自动识别默认开）**：线程扩展自动检测着色器编译，命中即自动开启编译窗口（来源 `src=auto`，状态 `state/thread_compile` 五字段 `目标包|开始|截止|低载计数|来源`）：① top-app 非 `LOW` 线程名含特征词（默认 `shader compil spirv llvm clang glsl hlsl dxc pipeline pso`，可用 `THREAD_COMPILE_AUTO_HINTS` 覆盖）且本轮占用 ≥ `THREAD_COMPILE_AUTO_HINT_PCT`（默认 25%）；② 或 top-app 中 `WORK` / 未知线程本轮占用 ≥ `THREAD_COMPILE_AUTO_BURST_PCT`（默认 60%）的数量 ≥ `THREAD_COMPILE_AUTO_BURST`（默认 3）且连续 `THREAD_COMPILE_AUTO_SUSTAIN`（默认 2）轮（带 armed：窗口结束或高载持续时不重复触发，须先回落一轮再重新计数）；两次窗口间隔 `THREAD_COMPILE_AUTO_COOLDOWN`（默认 10s）；自动窗口在特征线程仍活跃时不计低载；`THREAD_COMPILE_AUTO=0` 可关闭自动识别；也可 `sched compile on [秒]` 或 WebUI 按钮手动开启；`sched compile off` 关闭窗口并停用当前应用自动识别（切到其他应用后恢复）。窗口内（默认 300s，`THREAD_COMPILE_MAX_MS`）：top-app 非 `LOW` 线程（`WORK` / 未知 worker）放开全核 `[0-7]`，`MAIN` / `RENDER` 共享大核池，`LOW` / 后台小核 `[4-5]`，`threads.conf` 规则最优先；连续低载（`<THREAD_COMPILE_EXIT_CORES` 默认 1 核 × `THREAD_COMPILE_EXIT_WINDOWS` 默认 5 轮）或到点退出，离目标 / 切目标 / 关闭线程 / `sched restore` 清理；`sched json` 的 `thread.compile` 为 `{pkg, until, low, src}` 或 `null`；
  - **平台探测缓存与交互提速（不改策略）**：`detect_platform` 结果缓存到 `state/platform.cache`（`版本|平台文件名`），`mode` 等写操作与守护进程启动时预热；`sched json` 只读读取缓存、不写；`sched detect` 始终绕过缓存按当前硬件重新探测；逐文件匹配改为单次 shell 读取 `PLATFORM_MATCH`（去掉每文件 3 个外部进程）。模拟环境实测 `sched json` 从 ~0.09s 降到 ~0.02s、模式切换从 ~0.28s 降到 ~0.13s；
  - **WebUI 首屏不再等前台识别**：打开页面先显示状态，`dumpsys` 前台识别改为后台执行后再静默刷新一次；清理 3 个旧三级分级时代的死函数（`thread_is_render` / `thread_list_remove` / `thread_alloc_core`）；
  - **修复共用代号 `holi` 导致 SM4375 被误判为 SM4350**：`holi` 从 `sm4350.sh` 的匹配串移到 `sm4375.sh`（与 SM4375 共用该代号的机型在只上报 `holi` 时落到已验证的 SM4375 配置；明确上报 `sm4350` / `snapdragon 480` / `sm4350-ac` 的仍优先命中 480 / 480+ 文件）；
  - 同步更新 WebUI 文案、`sched` 帮助、README / README_EN；
- 版本号 **v1.2.2 / versionCode 25**；WebUI 反馈卡片更新为 `Fnn v1.2.2`；回归测试 **820 项断言**全部通过（新增：关键线程即时共享、未知 2s 观察（峰值 / 均值 / 短命 gone）、已分类不重审、comm 变化与 tid 重启重审、500ms 短窗峰值 / 唤醒触发与低载回落、LOW 高尖峰不升大核、尖峰 2 名额上限、`state/thread_obs` 清理、GPU 显式 490MHz 档位、平台缓存（mode 写 / json 只读 / 旧版本失效 / detect 绕过）、holi 共用代号匹配与静态检查）。

## v1.2.1 更新摘要

- **内置线程调度改为实验性功能，出厂默认关闭**（`THREAD_ENGINE_ENABLED=0`）：
  - WebUI 调度页新增「内置线程调度」卡片与开关（中英双语，标注实验性），状态页「线程调度」「调度引擎」行同步显示开启 / 关闭状态；命令行 `sched thread on|off`，`sched thread` 状态显示 `线程调度引擎: 内置（开）` / `已关闭（使用外部线程模块）`；
  - **默认关闭时**：不写 cpuset 分组（保持/恢复系统基线）、不绑定 / 不维护线程；切模式后也不会自动启用；CPU / GPU / 显示 / 内存仍由 Fnn 正常调节；
  - **关闭后**：释放全部已绑线程到全核（`ff`）、清理 `state/thread_sample` / `state/thread_active` / `state/thread_pending`，守护进程每轮兜底检查并跳过线程调度；可接入外部线程模块（fas-rs / Uperf / Scene 等的线程部分），但**不要同时启用外部 CPU 频率调度**；
  - **开启后**（WebUI 开关或 `sched thread on`）：恢复正常行为，gaming 等模式重新生成线程调度与 cpuset 分组；关闭状态下 `sched thread apply` 会提示并拒绝；开关保存在 `state/thread_engine`（`sched restore` 一并清除），也可在 `conf/sched.conf` 写 `THREAD_ENGINE_ENABLED=1` 固定开启；`sched json` 含 `switches.thread` 与 `thread.enabled` 字段；
- **线程自动选核通用优化（不按包名写规则，开启内置线程后生效）**：
  - **共享大核池**：`MAIN`（主线程 / `UnityMain` / `GameThread`）与 `RENDER`（`RenderThread` / `UnityGfxDeviceW` 等）不再各自独占单核 6/7，改为共享大核池 `c3=[6,7]`（mask `c0`；三集群平台为全部非小核大核，如 `4-7`），交给内核负载均衡；仍保留每角色最多 1 个的限制，防止其它线程污染大核；
  - **短时尖峰 / 高唤醒识别**：未命中规则的 `UNKNOWN` / `WORK` 线程，除原有连续 3 窗均值 ≥35% 的路径外，新增连续 `THREAD_SPIKE_WINDOWS`（默认 2）个 1s 窗口 `raw >= THREAD_SPIKE_PCT`（默认 60%）即临时升共享大核 `c3`（`WORK` 仅走尖峰路径）；带冷却（`THREAD_MIGRATE_MIN`）、低负载回落（连续低占用窗口 + 冷却），同时占用上限默认 1、最多 2 个；
  - **按引擎特征识别 Unity 游戏**：进程线程名出现 `UnityMain` / `UnityGfxDeviceW` / `FMOD` / `Job.Worker` / `UnityChoreograph` 等特征时（不按包名枚举），走游戏共享池，动态上限自动放宽到 2 个；`sched thread` 会显示 `引擎特征: Unity（游戏共享池 c3，动态上限 2）`；
- **按应用「不接管线程」**：`conf/apps.conf` 支持第三列 `|nothread`（如 `com.tencent.KiHan|gaming|nothread`）；WebUI 应用页每行新增「线程接管 / 不接管线程」下拉，`sched app nothread <包名> on|off` 可切换，`sched app list` 与 `sched json` 同步显示；扫描到火影忍者手游（`com.tencent.KiHan`）时默认推荐 `gaming|nothread`；该应用在前台时释放全部内置线程绑定、清理采样 / 待确认，线程交还系统默认调度（模式切换与 CPU / GPU 调频不受影响），模式不会因此被改掉；
- **游戏模式 GPU 最低频上调**：`GPU_MIN_PCT=70 / GPU_MAX_PCT=100`（SM4375 为 590~700 MHz；下限从 305 MHz 抬高，避免掉到 200~300 MHz 反复拉扯，上限仍为 100% 不超频；老 kgsl 与新平台按各自频点表换算，显式 `GPU_MIN_MHZ` / `GPU_MAX_MHZ` 仍可覆盖）；
- **使用建议（中英文 README 同步）**：内置线程尚未适配所有游戏，异常时可直接关闭或对单个应用设「不接管线程」，改用外置线程模块；不要与外部 CPU 频率调度同时启用；
- 版本号 **v1.2.1 / versionCode 24**；WebUI 反馈卡片更新为 `Fnn v1.2.1`；回归测试扩到 **684 项断言**（线程开关默认关 / 开、共享大核池、尖峰识别、Unity 特征、按应用不接管线程、GPU 最低频与静态检查）。

## v1.2.0 更新摘要

- **WebUI 中英双语（管理器内可直接切换）**：
  - 头部新增语言按钮（中文模式显示「EN」，英文模式显示「中文」），状态页新增「语言 / Language」卡片（简体中文 / English），点击立即切换并记住选择（`localStorage` 的 `fnn_lang`）；
  - 首次打开跟随系统语言：非中文系统默认英文（`en-US`、`fr-FR` 等），中文系统默认中文；页面文案、提示、toast、确认框、动态状态行、平台名与「未真机验证」标注全部双语；
  - 测试与反馈卡片版本号更新为 `Fnn v1.2.0`；
- **补全骁龙 4 系 410 及以上平台（均按公开规格预填，未真机验证）**：新增 12 个平台文件——`msm8916.sh`（410 / 412）、`msm8929.sh`（415，兼容 `msm8939` 代号）、`msm8917.sh`（425）、`msm8920.sh`（427）、`sdm429.sh`（429）、`msm8937.sh`（430）、`msm8940.sh`（435）、`sdm439.sh`（439）、`sdm450.sh`（450）、`sm4250.sh`（460，`atoll`）、`sm4350.sh`（480）、`sm4350-ac.sh`（480+，`SM4350-AC`，且不会误判成 480）；连同已有的 4 Gen 1/2/4s Gen 2/4 Gen 4/4 Gen 5，骁龙 4 系 410 及以上全部覆盖；
- **补全骁龙 6 系全部带 Gen 型号（均按公开规格预填，未真机验证）**：新增 7 个平台文件——`sm6450.sh`（6 Gen 1，4+4，Adreno 710）、`sm6475.sh`（6 Gen 3，4+4，Adreno 710）、`sm6650.sh`（6 Gen 4，1×A720@2.3 + 3×A720@2.2 + 4×A520@1.8 三集群，Adreno 810）、`sm6115.sh`（6s 4G Gen 1，4×A73 + 4×A53，Adreno 610，同 SM6115 / 骁龙 662）、`sm6225.sh`（6s 4G Gen 2，4×A73@2.9 + 4×A53@1.9，Adreno 610，同 SM6225）、`sm6375.sh`（6s Gen 3，2×A78 + 6×A55，Adreno 619）、`sm6435.sh`（6s Gen 4，4×A78@2.4 + 4×A55@1.8，Adreno 710）；加上已有的 `sm6850.sh`（6 Gen 5），骁龙 6 系带 Gen 型号全部覆盖（6 系无 6 Gen 2，6s Gen 1 / Gen 2 仅 4G）；
- **多集群支持**：`apply_cpu_role` 现在会把最低频集群当小核，其余所有集群（含 6 Gen 4 的中间 3×A720 与最高 1×A720）都套用大核参数；`cpuset_clusters` 把所有非小核集群并入大核列表，cpuset 分组与线程调度的大核掩码 / 主核映射自动覆盖中间集群；
- **老平台自动降级**：
  - 单一 CPU 集群（无独立大核，如 410 / 412 / 425 / 427 / 429）：`cpuset_apply` 与线程自动选核检测到大小核列表相同后记 WARN 并跳过，不写 cpuset、不生成 `thread_active`；
  - 无 devfreq 的老 kgsl GPU：改用 `min_gpuclk` / `max_gpuclk` 与 `available_governors` 兜底，模式切换仍可调频；
- 版本号 **v1.2.0 / versionCode 23**；回归测试扩到 **602 项断言**（新增 13 个 4 系 + 7 个 6 系平台识别与防误判、单集群跳过 cpuset/线程、老 kgsl 调频、6 Gen 4 三集群 CPU/cpuset/线程映射、WebUI 双语静态检查与 v1.2.0 版本断言）。

## v1.1.4 更新摘要

- **适配骁龙 4 系全部正式带 Gen 的型号（均按公开规格预填，未真机验证）**：
  - 新增 `platforms/sm4450.sh`：骁龙 4 Gen 2（SM4450），2×A78 2.2GHz + 6×A55 2.0GHz，Adreno 613，FHD+ 120Hz；匹配 `sm4450` / `sd4gen2` / `4 gen 2` / `4gen2`；
  - 新增 `platforms/sm4450-af.sh`：骁龙 4 Gen 4（SM4450-AF），2×A78 2.3GHz + 6×A55 2.0GHz，Adreno 613，FHD+ 120Hz；匹配 `sm4450-af` / `sd4gen4` / `4 gen 4` / `accelerated edition`，且不会误判成 4 Gen 2；
  - 新增 `platforms/sm4635.sh`：骁龙 4s Gen 2（SM4635），2×A78 2.0GHz + 6×A55 1.8GHz，FHD+ 90Hz，代号 `pitti`；匹配 `sm4635` / `4s gen 2` / `pitti`；
  - 连同已有的 4 Gen 1（SM4375，已真机验证）与 4 Gen 5（SM4850），4 系正式带 Gen 的型号已全部覆盖（高通未正式发布 4 Gen 3）；
  - 新平台同样标注「未真机验证」，触控候选节点按高通常见路径预填，频点表 / 温控策略未知，首次使用请先看 `sched detect`；
- 版本号 **v1.1.4 / versionCode 22**；回归测试扩到 **517 项断言**（新增 SM4450 / SM4450-AF / SM4635 / `pitti` 识别与防误判断言）。

## v1.1.3 更新摘要

- **新增英文文档**：仓库根目录新增 `README_EN.md`（完整英文说明），中英文 README 顶部互相提供语言切换链接，英文 README 也会随模块打包进 zip；
- 版本号 **v1.1.3 / versionCode 21**（文档与发布整理版本，无功能改动）；
- 回归测试扩到 **507 项断言**（新增英文 README 存在、语言切换链接、反馈邮箱、版本静态检查）。

## v1.1.2 更新摘要

- **WebUI 精简**：移除调度页“内置调度”说明卡片与“应用独立模式”跳转卡片、状态页“本次操作”卡片，以及“版本更新”卡片底部说明文字，页面更清爽；
- **加入测试与反馈渠道**：状态页新增“测试与反馈”卡片，邮箱 `861741279@qq.com` 同步写入 `module.prop` 描述、安装提示、`sched` 帮助与 README；
- 版本号 **v1.1.2 / versionCode 20**（包含 v1.1.1 的 SM4850 / SM6850 预适配与 GPU 百分比化）；
- 回归测试扩到 **502 项断言**（新增 WebUI 精简检查与反馈邮箱、版本静态断言）。

## v1.1.1 更新摘要

- **新增骁龙 4 Gen 5（SM4850）与骁龙 6 Gen 5（SM6850）平台适配（未真机验证）**：
  - `platforms/sm4850.sh`：2×Cortex-A78 @2.4GHz + 6×Cortex-A55 @2.0GHz，Adreno 629，代号 `malabar`；匹配 `sm4850` / `4 gen 5` / `malabar`；
  - `platforms/sm6850.sh`：4×Cortex-A78 @2.6GHz + 4×Cortex-A55 @2.0GHz（4+4 拓扑），Adreno 812；匹配 `sm6850` / `6 gen 5`；大小核、cpuset、线程调度均按真机 cpufreq 自动探测，不写死核数；
  - 两个平台均**只按公开规格预填**，触控候选节点未逐机型核对、频点表/温控策略未知、实际表现未验证；`PLATFORM_NAME` 已标注「未真机验证」，`sched detect` 会直接显示；首次使用请先看 `sched detect` 输出；
- **GPU 内置参数由写死 MHz 改为百分比**（随平台最高频自动缩放）：`gaming` 改为 `GPU_MIN_PCT=100 / GPU_MAX_PCT=100` 锁最高档（SM4375 仍是 700MHz，SM4850 可到 840MHz，SM6850 用自身最高档，不再被 700MHz 封顶）；`normal` 用 24%~100%（SM4375 落到 400~700MHz）；`powersave` 用 0%~27%（SM4375 落到 305~410MHz）；显式 `GPU_MIN_MHZ` / `GPU_MAX_MHZ` 仍保留给用户配置覆盖；
- 平台识别新增 `malabar` 代号匹配；模块名由 `Fnn 调度模块 (SM4375)` 调整为 `Fnn 调度模块`，描述标注已真机验证 SM4375 与未验证的新平台；
- 回归测试扩到 **497 项断言**：新增 SM4850 / SM6850 / `malabar` 识别、未真机验证标注，以及新平台频点表（模拟最高 840MHz）下 gaming 锁最高档、normal 100%、powersave 27% 的 GPU 断言。

## v1.1.0 更新摘要

- **游戏模式线程调度升级为「保守分层 + 通用角色规则 + 仅补漏动态采样」**（`THREAD_MODE=auto`，默认）：不再需要给每个 App 写线程名规则，也不再让所有线程争抢两个大核：
  - 只处理**当前前台 App** 的 **top-app 线程**（读取 `/proc/<pid>/task/<tid>/cgroup`，逐行精确匹配 `:/top-app`，多行 / 嵌套 `/top-app/xx` 均可；cgroup 不可读时退回 `oom_score_adj<=0`，再不可读按允许）；后台 / 系统 / 受限 cgroup 线程一律落小核、不升级；
  - **角色规则**（只按线程名，不绑 App 名）：`MAIN`（主线程 `tid==pid`、`MAIN_THREAD`、`UnityMain`、`GameThread`）→ 最高大核 7（`80`）；`RENDER`（`RenderThread`、`RHIThread`、`UnityGfxDeviceW`、`GLThread`、`Vulkan*`、`Gfx*`、`Render*`）→ 次高大核 6（`40`）；每角色最多 1 个；`WORK`（Worker/Pool/Loading/Async/Download/IO…）与 `LOW`（GC / 音频 / AGC / binder / Bugly 等）与 `UNKNOWN` 默认小核 `0-5`（`3f`）；`LOW` 只降权：不 kill、不改 nice、不迁 cgroup；
  - **动态补漏**：只作用于未命中规则且角色 `UNKNOWN` 的 top-app 线程。守护进程每 1 秒一轮（仅线程调度启用时），读 `/proc/<pid>/task/*/stat` tick 增量并对比 `/proc/stat` 换算单轮原始占用；连续 3 窗 ≥25% 且均值 ≥35% 才升**共享大核** `c3=[6,7]`（`c0`，最多 1 个），不直接独占 6/7；单窗不达标清零（短命 / 低均值瞬发不升）；已升者连续 2 窗 <10% 且冷却 ≥3 秒才收回；
  - **规则优先**：`threads.conf` 命中的线程（默认内置 COD 实测规则）立即按规则固定分配，规则独占的大核不再分给角色 / 动态线程；
  - **迟滞与限流**：非规则大核归属（`tid:mask` 排序集合）连续 2 轮确认才换绑；新线程先落小核；同一 UNKNOWN 线程实际换绑（升/降）间隔 ≥3 秒；线程名变化重置窗口计数；
  - 切桌面 / 离开目标 App、线程退出时恢复全核并清理采样 / 待确认；`sched thread` 增加 `大核映射: 主 CPU 7 (mask 80) / 渲染 CPU 6 (mask 40)` 与动态参数；可把 `THREAD_RULES_FILE` 设为 `none` / 空来关闭固定规则、纯自动选核；
- **保留 `THREAD_MODE=rules` 固定规则模式**：完全沿用 v1.0.x 的按线程名绑核行为（目标为规则里的包），旧配置可按需切回；
- **健壮性**：`thread_active` / `thread_pending` 原子写（`.tmp` + `mv`）；线程调度加独立轻锁（`.lock-thread`）避免 daemon 与 CLI 并发写；守护进程同进程跨轮清理旧 tid 缓存（防止 tid 复用污染）；`cmd_thread` 采样展示兼容新增字段；
- **状态 / JSON / 页面**：摘要改为「线程调度」行（自动模式显示 `自动选核 / N 条固定规则 · 前台 xxx，当前绑定 K 个线程`）；`sched thread` 新增模式、自动参数、前台与平滑占用前 5 名；`sched json` 的 `thread` 对象新增 `mode` / `target`；WebUI 状态页「线程调度」行与游戏描述同步；`sched detect` 展示当前线程调度模式；
- **WebUI 状态页新增「版本更新」卡片（无需服务器）**：点「检查更新」由页面直接请求 GitHub 公开 Release 接口 `api.github.com/repos/hao553/Fnn/releases/latest`，把 `tag_name` 与当前 `sched json` 的 `version` 做数字段比较；四种结果：已是最新 / 发现新版本（显示 Release 说明 + 下载 ZIP / 打开 Release 按钮）/ 当前版本高于线上最新版 / 无法连接 GitHub（附 Releases 兜底链接）；主接口失败时回退 `raw.githubusercontent.com` → `cdn.jsdelivr.net` 读取 `module.prop` 的 `version`；外部链接只允许 `https://github.com/hao553/Fnn/...`，真机用 `am start` 交系统浏览器打开；
- **状态文件**：`thread_sample`（采样：首行 `总tick|目标包名|时间戳`，随后 `tid|ticks|平滑占用|线程名|角色|up|usum|dn|lchg`）、`thread_pending`、`thread_fg`，退出 / `restore` 一并清理；
- 回归测试扩到 **488 项断言**：角色分层（MAIN/RENDER/WORK/UNKNOWN）、未知线程 3 窗动态升 `c0` 与 2 轮确认、降级冷却与限流、WORK 高占用不升、短命 / 瞬发不升、comm 变化重置窗口、tid 复用不继承计数、top-app cgroup 门控（background / 多行 / `/top-app2` / oom 兜底）、规则优先、旧 6 字段 active 与旧 4 字段 sample 兼容、`rules` 模式兼容、`THREAD_RULES_FILE=none` 纯自动、JSON 的 `mode` / `target`；WebUI 更新卡片五种状态另用无头浏览器验证。

## v1.0.3 更新摘要

- **按实测线程负载重排默认规则**（`profiles/threads.conf`，使命召唤手游）：`UnityMain`（主线程，峰值 85.9%）独占大核 **7**（mask `80`），`UnityGfxDeviceW`（渲染设备线程，峰值 58.6%）独占大核 **6**（mask `40`），两个重线程不再共享同一对大核、消除互相抢核；`binder:*` 保持全核（mask `ff`）；其余线程（`Worker Thread`、`NativeThread`、`AGCThread`、`AudioTrack`、`HeapTaskDaemon`、`RenderThread`、`VKSharedThread`、`Thread-122/95`、加载等）全部落小核 `0-5`（mask `3f`）；
- 线程名白名单放宽支持冒号，可写 `binder:*` 这类线程名规则；`web.awk` 的规则统计与白名单同步更新；
- 回归测试扩到 **400 项断言**（新增 binder 线程 mock 与独占核心断言）；README 与接续摘要同步；
- 其余功能与 v1.0.2 一致（线程规则启用时 `top-app` 放开为 `all`、守护进程每 2 秒轮询补绑、退出/`restore` 恢复全核等）。

## v1.0.2 更新摘要

- **游戏模式新增线程级绑核（按线程名）**：在 cpuset 分组基础上，对游戏进程内的具体线程用 `taskset -p <掩码> <tid>` 设置亲和性。默认内置使命召唤手游规则：`UnityMain` / `UnityGfxDeviceW` 两个重负载线程独占大核 `6-7`，该游戏其余线程（Worker、GC、音频、网络等）落小核 `0-5`；
- **自动放开 `top-app` cpuset**：线程规则启用时把 `top-app` 临时放开为 `all`（`0-7`），避免 cpuset 组级掩码把小核线程截回大核（两者取交集）；无 `taskset`、无规则文件或关闭线程规则时自动退回原 `CPUSET_TOP_APP="big"`（`6-7`）的 cpuset 方案；
- **`profiles/threads.conf` 规则格式**：`包名{线程名}=核心表达式`（线程级，线程名支持 `*` / `?` 通配），`包名=核心表达式`（该包其他线程的默认规则）；核心表达式复用 cpuset 解析（`big` / `little` / `little:0-3` / `all` / `0-3,6-7` / 逗号组合）；线程级规则优先于包默认规则；`conf/threads.conf` 优先于模块自带的 `profiles/threads.conf`，覆盖更新不丢规则；
- **新命令 `sched thread [status|apply]`**：查看线程规则、目标进程与当前已绑定线程明细，或手动触发一次绑定；`sched detect` / 模式摘要 / `sched json`（新增 `thread` 对象）/ WebUI（游戏描述追加规则条数、状态页新增「线程规则」行）同步展示；
- **守护进程维护线程绑定**：主循环新增第 5 步，每 2 秒轮询一次游戏进程线程，运行中新出现的线程（如 `LateThread`）自动补绑、已退出或改名的线程恢复全核；每 15 轮强制重写一次；切离 gaming / 关闭模块 / `sched restore` 时全部恢复到全核掩码并清理状态；
- **修复**：守护进程此前未加载 `lib/cpuset.sh`，本轮补上 `cpuset.sh` 与 `threads.sh`；`sched restore` 把线程恢复前移到解除 SurfaceFlinger 强制覆盖之前，恢复顺序更合理；
- 回归测试扩到 **390 项断言**：线程掩码换算（`c0` / `3f` / `ff`）、默认规则下 4 个线程绑定值、运行中新线程补绑、退出恢复、`conf/threads.conf` 覆盖与 `Unity*` 通配、无游戏进程不报错、切离 gaming / benchmark / restore / daemon 路径、`json` 的 `thread` 对象、WebUI 状态行；WebUI 端到端同步验证；
- **修复：手动选择全局模式后被应用规则切回普通**：扫描过的用户应用默认都是 `pkg|normal` 规则，回到 KernelSU 管理器/WebUI 宿主或其它普通应用时，守护进程按默认规则接管并把模式改回 `normal`，重进 WebUI 就看到模式变回普通。现在手动切模式会写入 `state/app_skip=*` 暂停应用自动接管（调度页提示「全局模式已锁定」、应用页说明、状态页显示「已手动锁定」），改任意应用规则或重开应用独立模式开关即恢复；开机初始化和跑分超时定时器使用 `--no-lock`，不会误锁。

## v1.0.1 更新摘要

- **清理文档与描述**：`module.prop` 的 description、README 中的命名说明不再提及角色名或作品名，只保留正式名称 `Fnn`；功能、参数、测试与 v1.0.0 完全相同；
- 回归测试 **326 项断言**通过。

## v1.0.0 更新摘要

- **正式版 1.0：更名为 `Fnn`**：模块显示名、zip 名、WebUI 标题与品牌、CLI 版本输出、文档统一为 Fnn；模块 `id` 与数据目录仍保留 `perf-sched`，旧版可直接覆盖升级，无需卸载；
- **开源准备**：新增 `LICENSE`（MIT）、`.gitignore`、GitHub Actions 测试工作流（`.github/workflows/tests.yml`）；README 增加开源协议、AI 辅助声明与免责声明；zip 内一并附带 `LICENSE`；
- 功能与参数与 v0.4.7 相同：四模式（普通 / 省电 / 游戏 / 跑分）+ 刷新率/触控 + 内存 vm 微调 + 应用独立管理 + 游戏模式 cpuset；回归测试 **326 项断言**全部通过。

## v0.4.7 更新摘要

- **游戏模式新增线程亲和性（cpuset）**：把 `top-app`（游戏主线程、渲染线程等重负载）绑到大核 `6-7`，`ui` / `foreground` 绑到小核前 4 个 `0-3`，`background` / `system-background` / `restricted` 绑到小核后 2 个 `4-5`；切离 gaming（normal / powersave / benchmark）时自动恢复到首次启用前记录的基线；守护进程会把 cpuset 节点一并纳入 `guard.spec` 定期核对重写；`/dev/cpuset` 不存在或不可写时自动跳过、不影响调频；
- 新增 `lib/cpuset.sh`：CPU 表达式解析（`big` / `little` / `little:0-3` / `big:0` / `all` / 显式 `0-3,6-7` / 逗号组合如 `big,little:0-3`），从 cpufreq `related_cpus` 读出大小核编号（不写死），`state/cpuset_baseline` 单独保存原值；
- `profiles/gaming.conf` 增加 `CPUSET_ENABLED` 与六个 cpuset 组的配置项，改配置即可调整分配；`sched detect` / 模式摘要 / `sched json` / WebUI（游戏模式描述 + 状态页「线程亲和性」行）均同步展示；
- 回归测试扩到 **326 项断言**：cpuset 表达式解析、gaming 六个组的写入值、normal / powersave / benchmark 不启用、切离 gaming 恢复基线、restore 恢复并删除基线、守护规格含 cpuset、无 cpuset 目录时降级；WebUI 截图同步更新。

## v0.4.6 更新摘要

- **新增省电模式 `powersave`**：小核 300–1100 MHz（0–54%）、大核 500–1300 MHz（0–54%），schedutil 升频 2000µs / 降频 5000µs / hispeed 50% / boost 0；GPU 305–410 MHz；刷新率 60Hz、触控保持默认；内存 vm 保持系统默认；全局模式按钮、应用规则（`sched app set <包名> powersave`）、`sched json` 与守护进程/CLI 均已支持四模式；
- **普通模式 GPU 上调到 400–700 MHz**（`GPU_MIN_MHZ=400`、`GPU_MAX_MHZ=700`，真机频点表两档都精确命中）；
- **游戏模式改锁高频**：小核 1500–1800 MHz（80%–100%）、大核 1900–2000 MHz（93%–100%）、GPU 锁 700 MHz（下限与上限都是 700）；hispeed 调到 100%（负载突增直接到顶）；其余 schedutil 参数、触控/刷新率与内存微调不变；
- 回归测试扩到 **285 项断言**，新增省电模式整套用例（CPU/GPU/schedutil/60Hz/触控/vm 恢复、JSON profile、应用规则支持 powersave）；WebUI 四按钮布局与四页签截图同步更新。

## v0.4.5 更新摘要

- **取消应用「不接管」状态**：扫描到的用户应用一律默认普通模式（`pkg|normal` 自动写入 `conf/apps.conf`），每个应用都有模式；应用页下拉只保留 `普通 / 游戏 / 跑分` 三项；
- `sched app scan` 扫描后自动补齐缺失应用的默认普通规则；`sched app del <包名>` 对已扫描用户应用改为重置普通（仅对非用户包删除规则）；`sched app clear` 改为「全部重置为普通模式」；`sched init` 与守护进程启动时会为已有扫描结果做一次迁移补齐；
- **应用页显示应用名称**：新增 `bin/app-labels.jar`（源码在 `tools/app-labels/AppLabels.java`，app_process + PackageManager 批量取应用名），扫描时一次性取完并缓存到 `state/app_labels`；WebUI 应用列表按「应用名 + 包名」显示，搜索同时匹配名称与包名，前台条与状态页也显示名称；取不到名称时回退显示包名；
- `sched json` 新增 `labels` 字段（包名 → 应用名映射），仍保持只读；回归测试扩到 **257 项断言**，页面端到端 20 项检查通过（含按名称搜索、无「不接管」选项、下拉保存、重置二次确认、前台刷新显示名称）。

## v0.4.4 更新摘要

- **颗粒识别改用 `/sys/block/sda/device/vendor` + `/sys/block/sda/device/model`**：先读这两个节点并合并匹配（vendor 在前、model 在后），归一成 SK Hynix（海力士）/ Samsung（三星）/ Micron（美光）/ Kioxia（铠侠）/ SanDisk（闪迪）/ YMTC（长江存储）/ Western Digital（西数）等标签；节点不存在或读不到时回退 `ro.boot.ddr_*` 属性，仍可用 `conf/platform.local.sh` 的 `MEM_VENDOR` 覆盖；
- `sched detect` / `sched mem` / `sched json`（`mem.vendor`）与 WebUI 内存卡片、状态页使用同一识别结果；
- 回归测试扩到 **242 项断言**（新增 sda vendor/model 识别、vendor 为空时读 model、无节点回退 boot 属性）。

## v0.4.3 更新摘要

- **应用独立管理改为「自动扫描 + 点选模式」**：应用页进入时自动扫描用户层已安装应用（`pm list packages -3`，结果缓存到 `state/app_installed`，300 秒内不重复扫描，也可点「重新扫描」强制刷新），按包名列成列表，每行一个下拉选模式（v0.4.5 起只保留 普通 / 游戏 / 跑分，默认普通模式），选中即写入规则；带搜索框；规则里存在但扫描不到的系统应用/残留也会列出并管理；手动输入包名添加保留在下方；
- 新增 `sched app scan [--force]` 子命令；`sched app list` 显示已扫描用户应用数量；`sched app off/on`、`app clear` 不再清掉 `state/app_fg`，页面始终能显示当前前台；
- `sched json` 新增 `installed`（已扫描包名数组）与 `installed_at`（上次扫描时间），仍然只读；`APP_SCAN_TTL` 可配置缓存有效期；
- 回归测试扩到 **239 项断言**，端到端补了自动扫描 / 下拉选模式 / 取消接管 / 搜索 / 重新扫描 / 手动添加等交互。

## v0.4.2 更新摘要

- **WebUI 不再卡顿**：`sched json` 改为「单个 awk 进程输出全部 JSON」，每次刷新 fork 的外部进程从 **471 个降到约 28 个**、耗时从约 0.47s 降到 **约 0.03s**；页面去掉 `backdrop-filter`、大面积渐变背景、发光与入场动画，轮询时**只重绘当前页签**、DOM 用 diff 写入；前台包名由守护进程/打开页面时缓存到 `state/app_fg`，不再每次 `dumpsys`。
- **频率表调整**：
  - normal：小核下限不变（15% → 700MHz）、上限拉到 **100%（1800MHz）**；大核保持 900–1900MHz；GPU 下限不变 305MHz、上限目标 **650MHz**，真机频点表没有 650 时落到「不超过 650 的最高档」**590MHz**；
  - gaming：小核 / 大核 / GPU 的**上限全部 100% 拉满**，下限保持原默认（小核 30%→900MHz、大核 40%→1100MHz、GPU 40%→500MHz）；
  - benchmark：不变（全核 performance 锁最高频）。
- **纯内置调度**：删除外部管理器检测、委托、同步逻辑（`adapters/`、`lib/manager.sh`），CPU/GPU 永远由本模块直接写节点，不读写 fas-rs / Uperf / Scene 的文件。
- **代码清理**：合并 `refresh/touch` 公共逻辑为 `cmd_override`；`read_val/read_list` 改纯 shell 内建读；`foreground_pkg` 单次 `dumpsys` 解析；显示模式列表缓存到 `state/display_modes`；删除早期的 `web/panel-mockup.html`。

## 它做什么

| 能力 | 说明 |
|---|---|
| 四模式 | `normal` 普通（日常均衡）/ `powersave` 省电（低频 + 60Hz）/ `gaming` 游戏（锁高频 + 线程亲和性）/ `benchmark` 跑分（默认 600 秒后自动回退 normal） |
| 线程亲和性（线程扩展） | 由 **Fnn 线程模块 1.0** 提供：游戏模式下按 cpuset 分组绑定 CPU：`top-app` 跑大核、`ui`/`foreground` 跑 4 个小核、`background`/`system-background`/`restricted` 跑 2 个小核，并按线程名 / 自动选核绑定线程；其他模式恢复基线；扩展内 `profiles/gaming.conf` 或 `conf/ext/thread/gaming.conf` 可改（`CPUSET_*`） |
| CPU | 按百分比映射到实际可用频点表设置每个集群的 governor / min / max，可调 schedutil 参数；不写死 policy 编号与频点 |
| GPU | kgsl/devfreq 的 governor / min / max、adrenoboost、force_clk_on 等 |
| 刷新率 | `max`（最高可用）/ `auto`（系统默认）/ 指定数值（如 60、90、120）；`settings` + `SurfaceFlinger` 双通道写入；`sched refresh off|on` 整层开关 |
| 触控采样率 | 按平台候选节点表写「游戏模式开关 / 采样率」节点；命中不到就跳过；`sched touch off|on` 整层开关 |
| 内存（轻量，内存扩展） | 由 **Fnn 内存优化模块 1.0** 提供：只微调 6 个 `/proc/sys/vm` 参数（swappiness / 脏页阈值与回写周期 / vfs_cache_pressure）；normal 恢复系统默认；不改 zram 容量、不清缓存、不杀后台 |
| 扩展模块（v2.0） | 线程 / 内存为纯扩展包（`/data/adb/fnn-ext/<id>/`，不占模块列表）：在核心 WebUI「扩展模块」卡片点「选择 zip 文件」从文件管理器选包安装（或填路径后点「添加扩展」），或 `sched ext install` 安装；两个包互不包含对方逻辑；`sched ext install|remove|check|list|status|api|new`；不装扩展时核心照常工作并给出添加提示；第三方可按 `EXT_API=1` 编写扩展 |
| 应用独立模式 | 自动扫描用户层已安装应用（`pm list packages -3`）并读取应用名，页面按「应用名 + 包名」列出；每个应用都有模式（默认普通，可选 普通 / 省电 / 游戏 / 跑分），规则写入 `conf/apps.conf`；进入该 App 自动切模式，离开恢复进入前的模式；内置 `sched app` 增删查、扫描与总开关 |
| 内置调度 | CPU / GPU 始终由本模块直接写入；不检测外部管理器，不委托，也不改外部模块的配置文件 |
| 内置 WebUI | `webroot/index.html` 单页控制面板（调度〔含刷新率/触控显示层〕/ 应用 / 状态 / 我的 四个页签），**简体中文 / English 双语**（顶部按钮与「我的」页语言卡片即时切换，首次跟随系统语言），KernelSU / APatch 模块页直接打开；调度页底部「扩展模块」卡片可点「选择 zip 文件」从系统文件管理器选包安装（也支持手动填路径），并显示已装线程 / 内存扩展与「移除」按钮；「我的」页含项目链接（hao553 · 点击即进入我的项目）、语言切换、检查更新、测试与反馈；全部读写走 `sched json` 与现有子命令内联执行，无需额外 App；仅「我的」页「检查更新」会直连 GitHub 公开接口（可不用） |
| 可恢复 | 首次运行前抓基线快照（含 cpuset 原值），`sched restore` 或 Magisk 卸载时全部还原 |

## 目录结构

```
Fnn/
├── LICENSE                # MIT 许可证
├── README_EN.md           # 英文 README（English documentation）
├── .gitignore             # 忽略 dist/ 与本地文件
├── .github/workflows/tests.yml  # CI：推送 / PR 时跑回归测试
├── sched                  # 主入口（CLI）
├── daemon.sh              # 守护进程：外部切模式 / 跑分超时 / 应用自动切模式 / 关键节点守护
├── lib/
│   ├── common.sh          # 日志、sysfs 读写、平台探测、基线快照、开关默认值
│   ├── cpu.sh             # CPU 集群探测与调频
│   ├── gpu.sh             # GPU（kgsl/devfreq）调频
│   ├── display.sh         # 刷新率（settings + SurfaceFlinger 1035）+ 显示模式缓存
│   ├── touch.sh           # 触控采样率节点
│   ├── mem.sh             # 内存基础信息（容量/颗粒/zram 展示）
│   ├── ext.sh             # 扩展框架：扫描 / 隔离调用 / 安装卸载校验 / sched ext / 接口自描述
│   ├── app.sh             # 应用独立模式：前台识别、规则匹配、自动切/恢复、sched app
│   ├── web.sh             # sched json：收集只读状态并交给 web.awk
│   ├── web.awk            # 单进程计算频点并输出 JSON（避免上百次 fork）
│   └── mode.sh            # 模式加载、apply 流程、各 CLI 子命令
├── platforms/
│   ├── sm4375.sh          # 骁龙 4 Gen 1（SM4375 / holi，共用代号）/ 红米 Note 12 5G：拓扑、触控候选节点（已真机验证）
│   ├── sm4250.sh          # 骁龙 460（SM4250 / atoll）：按公开规格预填（未真机验证）
│   ├── sm4350.sh          # 骁龙 480（SM4350）：按公开规格预填（未真机验证）
│   ├── sm4350-ac.sh       # 骁龙 480+（SM4350-AC）：按公开规格预填（未真机验证）
│   ├── sm4450.sh          # 骁龙 4 Gen 2（SM4450）：按公开规格预填（未真机验证）
│   ├── sm4450-af.sh       # 骁龙 4 Gen 4（SM4450-AF）：按公开规格预填（未真机验证）
│   ├── sm4635.sh          # 骁龙 4s Gen 2（SM4635）：按公开规格预填（未真机验证）
│   ├── sm4850.sh          # 骁龙 4 Gen 5（SM4850）：按公开规格预填（未真机验证）
│   ├── sm6115.sh          # 骁龙 6s 4G Gen 1（SM6115-AC）：按公开规格预填（未真机验证）
│   ├── sm6225.sh          # 骁龙 6s 4G Gen 2（SM6225-AF）：按公开规格预填（未真机验证）
│   ├── sm6375.sh          # 骁龙 6s Gen 3（SM6375）：按公开规格预填（未真机验证）
│   ├── sm6435.sh          # 骁龙 6s Gen 4（SM6435-AA）：按公开规格预填（未真机验证）
│   ├── sm6450.sh          # 骁龙 6 Gen 1（SM6450）：按公开规格预填（未真机验证）
│   ├── sm6475.sh          # 骁龙 6 Gen 3（SM6475）：按公开规格预填（未真机验证）
│   ├── sm6650.sh          # 骁龙 6 Gen 4（SM6650，1+3+4）：按公开规格预填（未真机验证）
│   ├── sm6850.sh          # 骁龙 6 Gen 5（SM6850）：按公开规格预填（未真机验证）
│   ├── msm8936.sh         # 骁龙 610（MSM8936，单集群 4 核）：按公开规格预填（未真机验证）
│   ├── msm8939.sh         # 骁龙 615 / 616（MSM8939）：按公开规格预填（未真机验证）
│   ├── msm8952.sh         # 骁龙 617（MSM8952）：按公开规格预填（未真机验证）
│   ├── msm8953.sh         # 骁龙 625 / 626（MSM8953，单集群 8 核）：按公开规格预填（未真机验证）
│   ├── sdm630.sh          # 骁龙 630（SDM630）：按公开规格预填（未真机验证）
│   ├── sdm632.sh          # 骁龙 632（SDM632）：按公开规格预填（未真机验证）
│   ├── sdm636.sh          # 骁龙 636（SDM636）：按公开规格预填（未真机验证）
│   ├── msm8956.sh         # 骁龙 650（MSM8956，2+4）：按公开规格预填（未真机验证）
│   ├── msm8976.sh         # 骁龙 652 / 653（MSM8976）：按公开规格预填（未真机验证）
│   ├── sdm660.sh          # 骁龙 660（SDM660）：按公开规格预填（未真机验证）
│   ├── sm6125.sh          # 骁龙 665（SM6125）：按公开规格预填（未真机验证）
│   ├── sdm670.sh          # 骁龙 670（SDM670，2+6）：按公开规格预填（未真机验证）
│   ├── sm6150.sh          # 骁龙 675（SM6150，2+6）：按公开规格预填（未真机验证）
│   ├── sm6150-ac.sh       # 骁龙 678（SM6150-AC，2+6）：按公开规格预填（未真机验证）
│   ├── sm6350.sh          # 骁龙 690（SM6350，2+6）：按公开规格预填（未真机验证）
│   ├── msm8916.sh         # 骁龙 410 / 412（MSM8916，单集群）：按公开规格预填（未真机验证）
│   ├── msm8929.sh         # 骁龙 415（MSM8929）：按公开规格预填（未真机验证）
│   ├── msm8917.sh         # 骁龙 425（MSM8917，单集群）：按公开规格预填（未真机验证）
│   ├── msm8920.sh         # 骁龙 427（MSM8920，单集群）：按公开规格预填（未真机验证）
│   ├── sdm429.sh          # 骁龙 429（SDM429，单集群）：按公开规格预填（未真机验证）
│   ├── msm8937.sh         # 骁龙 430（MSM8937）：按公开规格预填（未真机验证）
│   ├── msm8940.sh         # 骁龙 435（MSM8940）：按公开规格预填（未真机验证）
│   ├── sdm439.sh          # 骁龙 439（SDM439）：按公开规格预填（未真机验证）
│   ├── sdm450.sh          # 骁龙 450（SDM450）：按公开规格预填（未真机验证）
│   └── generic.sh         # 通用兜底：自动按频率分大小核，同样可用
├── profiles/
│   ├── normal.conf        # 普通模式参数
│   ├── powersave.conf     # 省电模式参数
│   ├── gaming.conf        # 游戏模式参数（CPU / GPU / 刷新率 / 触控；GPU_MIN_MHZ=490）
│   └── benchmark.conf     # 跑分模式参数
├── ext/
│   ├── thread/            # Fnn 线程模块 1.0（ext.conf / ext.sh / lib/cpuset.sh / lib/threads.sh / lib/thread_json.awk / profiles）
│   └── mem/               # Fnn 内存优化模块 1.0（ext.conf / ext.sh / profiles）
├── docs/
│   ├── ext-api.md         # 扩展接口规范（中文，EXT_API=1）
│   └── ext-api.en.md      # Extension API specification (English)
├── bin/
│   └── app-labels.jar     # 扫描时批量取应用名（app_process + dex，约 2 KB）
├── magisk/                # module.prop / customize.sh / service.sh / uninstall.sh
│   └── webroot/index.html # 模块内置 WebUI 控制面板（单文件，无外部依赖）
├── tools/
│   ├── build-magisk.sh    # 打核心 zip（dist/Fnn-v2.2.1.zip）
│   ├── build-ext.sh       # 打纯扩展 zip（dist/Fnn-ext-<id>-v<ver>.zip：根为 ext.conf / ext.sh / lib / profiles，无 module.prop）
│   ├── ext-template/      # 第三方扩展模板（ext.conf / ext.sh）
│   └── app-labels/AppLabels.java # 应用名 dex 源码（用 d8 编译后替换 bin/app-labels.jar）
├── tests/run-tests.sh     # 模拟 sysfs 测试（1115 项断言）
├── screenshots/           # WebUI 四页签参考截图（不进 zip）
└── dist/                  # 打包产物
```

## 快速上手

### 方式 A：Magisk 刷入（推荐）

1. 手机已 Root 并装好 Magisk / KernelSU / APatch；
2. 把 `dist/Fnn-v2.2.1.zip` 刷入，重启；
3. 开机会自动 `init`（抓基线）+ 进入 `normal` 模式 + 拉起守护进程；
4. **按需添加扩展**（可选，不装扩展核心照常工作）：`dist/Fnn-ext-thread-v1.0.0.zip`（Fnn 线程模块 1.0）和 `dist/Fnn-ext-mem-v1.0.0.zip`（Fnn 内存优化模块 1.0）是**纯扩展包**，两种方式任选：
   - **核心 WebUI 内添加（推荐）**：打开 Fnn WebUI → 调度页底部「扩展模块」卡片 → 点「选择 zip 文件」，在系统文件管理器中选中扩展 zip（如 `Fnn-ext-thread-v1.0.0.zip`）即可自动安装；也可以手动填写路径（`/sdcard/Download/...`，或直接填 `thread` / `mem`）后点「添加扩展」。装好后卡片中显示已装扩展与「移除」按钮。
   - **终端命令**：`su -c 'sh /data/adb/modules/perf-sched/sched ext install /sdcard/Download/Fnn-ext-thread-v1.0.0.zip'`（内存同理），随后 `sched ext list` 查看。

   > 扩展不作为独立模块刷入，也不占模块列表；检测到非法包/不兼容核心时会直接拒绝并给出原因。首次启用会自动迁移旧版线程/内存状态。
5. **打开控制面板**：KernelSU / APatch 在模块页点「打开 / 操作」即可进 WebUI；原生 Magisk 没有自带 WebView，
   用 KsuWebUI 或 MMRL 选中本模块打开同一个页面（详见下文「内置 WebUI 控制面板」）；
6. 也可以用终端切模式（需要 `su`）：

```sh
su -c 'sh /data/adb/modules/perf-sched/sched status'
su -c 'sh /data/adb/modules/perf-sched/sched mode gaming'
su -c 'sh /data/adb/modules/perf-sched/sched refresh 120'
```

### 方式 B：不刷模块，直接用

把整个 `Fnn/` 目录推到有 root 权限的位置（如 `/data/local/tmp/Fnn`），然后：

```sh
su -c 'sh /data/local/tmp/Fnn/sched init'
su -c 'sh /data/local/tmp/Fnn/sched mode gaming'
```

数据目录默认是 `/data/adb/perf-sched`（可用环境变量 `SCHED_HOME` 改）。

### 常用命令

```sh
sched mode [normal|powersave|gaming|benchmark] [--no-timeout]   # 查看 / 切换模式
sched refresh [on|off|max|auto|60|90|120|reset]      # 刷新率覆盖与开关（off=关闭该层并恢复系统默认）
sched touch [on|off|max|normal|reset]                 # 触控采样率覆盖与开关（off=关闭并恢复基线）
sched app [list|scan [--force]|set <包名> <模式>|nothread <包名> on|off|del <包名>|clear|on|off|fg]  # 应用独立模式管理（全部应用默认普通模式；可按应用不接管线程）
sched mem                                            # 内存状态：装内存扩展显示 vm 参数；未装只显示容量/颗粒/zram 并提示安装
sched status                                         # 状态摘要
sched ext [list|status|install <zip|目录>|remove <id>|check <zip|目录>|api [--json]|new <id> [目录]]
                                                     # 扩展管理：安装/卸载/校验/查看/接口/脚手架
sched thread [status|apply|on|off]                   # 线程调度：查看 / 手动触发一轮 / 开关线程调度（默认关，实验性；需装线程模块）
sched compile [on [秒]|off|status]                    # 编译窗口（自动识别着色器编译默认开，也可手动；默认 300s；需装线程模块且线程调度开启）
sched json                                           # 输出完整状态 JSON（只读，含 extensions，供内置 WebUI 使用）
sched detect                                         # 探测：平台 / CPU / GPU / 显示模式 / 触控节点 / 内存 / 扩展
sched restore                                        # 恢复到首次运行前的基线（核心 + 各扩展）
sched init                                           # 初始化 + 抓基线
sched daemon                                         # 前台跑守护（调试用）
```

## 四个模式的默认参数

百分比语义：**0% = 该集群最低频点，100% = 最高频点**，再按机器实际的 `scaling_available_frequencies` 取最近一档
（min 向上取、max 向下取），所以换机型不用改频率数字。GPU 也可以直接写显式 MHz 目标（优先于百分比）。

| 项目 | normal 普通 | powersave 省电 | gaming 游戏 | benchmark 跑分 |
|---|---|---|---|---|
| 小核 governor | schedutil | schedutil | schedutil | performance |
| 小核 min ~ max | 15% ~ 100%（4 Gen 1：700 ~ 1800 MHz） | 0% ~ 54%（300 ~ 1100 MHz） | 80% ~ 100%（1500 ~ 1800 MHz） | 100% 锁满（1800 MHz） |
| 大核 governor | schedutil | schedutil | schedutil | performance |
| 大核 min ~ max | 20% ~ 94%（900 ~ 1900 MHz） | 0% ~ 54%（500 ~ 1300 MHz） | 93% ~ 100%（1900 ~ 2000 MHz） | 100% 锁满（2000 MHz） |
| schedutil 升/降频间隔 | 系统默认 | up 2000us / down 5000us | up 500us / down 20000us | — |
| schedutil hispeed | 系统默认 | 50% 档 | 100% 档 | — |
| schedutil boost | 系统默认 | 0 | 1 | — |
| GPU governor | msm-adreno-tz | msm-adreno-tz | msm-adreno-tz | performance |
| GPU min ~ max | 400 ~ 700 MHz（显式目标，两档都精确命中） | 305 ~ 410 MHz（显式目标） | 490 ~ 700 MHz（显式 `GPU_MIN_MHZ=490`，无精确档时取不低于 490 的最近档；上限仍 100%） | 100% 锁满（700 MHz） |
| adrenoboost | 0 | 0 | 2 | 3 |
| GPU force_clk_on 等 | 0 | 0 | 0 | 1 |
| 刷新率 | max（最高可用，如 120Hz） | 60Hz | max | max |
| 触控采样率 | normal（默认值） | normal（默认值） | max（最高） | max（最高） |
| 内存 vm | 全部保持系统默认 | 全部保持系统默认 | swappiness 60；dirty_ratio 15 / dirty_background_ratio 5；回写 300cs / 过期 2000cs；vfs_cache_pressure 120 | swappiness 20；dirty_ratio 10 / dirty_background_ratio 3；回写 200cs / 过期 1000cs；vfs_cache_pressure 150 |
| 线程亲和性 | 游戏模式下**内置线程调度默认关闭**（实验性；需 `sched thread on` 或 WebUI 开关开启）：开启后针对当前前台 App 的 top-app 线程，两级分级（小核簇 vs 共享大核 `c0=[6,7]`，无中核）；MAIN/RENDER 关键线程**即时共享大核**（每角色最多 1 个）；前台 WORK 落小核 `[0-3]`（`f`），后台/LOW（GC/音频/AGC/binder）落小核 `[4-5]`（`30`）且不升大核；UNKNOWN 观察 2s（250ms 采样，峰值≥60% 或均值≥30%）后分类、已分类不重审；WORK/UNKNOWN-small 按 500ms 短窗尖峰（峰值≥60% 或唤醒≥20）临时升共享大核（默认 1 个，Unity 特征 2 个，冷却 3s，低载 2 窗回落）；`threads.conf` 命中规则仍最优先；`top-app` 放开为 `0-7`；设为「不接管线程」的应用释放全部绑定；关闭 / 无大小核时回退基线；其他模式恢复基线 |
| 自动回退 | — | — | — | 600 秒后回 normal |

**线程亲和性（cpuset，仅 gaming）配置**（`profiles/gaming.conf`）：

```
CPUSET_ENABLED=1
CPUSET_TOP_APP="big"            # 游戏主线程 / 渲染线程等重负载 → 大核 6-7
CPUSET_UI="little:0-3"          # SystemUI（有 ui 分组时）→ 小核 0-3
CPUSET_FOREGROUND="little:0-3"  # 其它前台进程 → 小核前 4 个
CPUSET_BACKGROUND="little:4-5"  # 后台进程 → 小核后 2 个
CPUSET_SYSTEM_BACKGROUND="little:4-5"
CPUSET_RESTRICTED="little:4-5"
```

- 值是 CPU 选择表达式，可用逗号组合：`big`（全部大核）、`little`（全部小核）、`little:0-3`（小核里第 0~3 个，0 基下标）、`big:0`、`all`、显式编号 `0-3,6-7`、组合 `big,little:0-3`；留空的组恢复基线；
- 大小核的 CPU 编号从 cpufreq 的 `related_cpus` 读出，不写死；cpuset 挂载点优先 `/dev/cpuset`，回退 `/sys/fs/cgroup/cpuset`；
- 首次启用前把各组 `cpus` 原值存入 `state/cpuset_baseline`，切离 gaming / `sched restore` 时恢复；`restore` 会连同基线文件一起清掉；
- 写入后的节点会进 `state/guard.spec`，开守护时每 3 秒核对，被系统改回就重写；
- **注意**：小核 0-3 与 4-5 同属一个 cpufreq 策略（共享频率），所以「2 个小核给后台」只是隔离时间片、避免后台抢前台的核，不会降低小核集群频率（gaming 下小核本来就是 1500–1800 MHz 保底）；
- 启用线程调度（见下节）时，`top-app` 会被临时放开为 `all`（`0-7`）——否则 cpuset 组级掩码 `6-7` 会与线程绑定的 `0-5` 求交集，落到小核的线程会被截回大核。没有 `taskset` 或把 `THREAD_ENABLED=0` 时，自动退回原来的 cpuset 方案（`top-app` → `6-7`）。

**线程调度（仅 gaming，默认启用）**（`lib/threads.sh` 与 `gaming.conf`）：

```conf
# gaming.conf
# 总开关在 conf/sched.conf 或 state/thread_engine（默认关，sched thread on 开启）
THREAD_ENABLED=1
THREAD_MODE="auto"          # auto=两级分级（小核簇 vs 共享大核池）；rules=完全按线程名固定规则（v1.0.x 行为）
THREAD_RULES_FILE="threads.conf"   # 固定规则文件；auto 下设为空或 none 可纯自动选核
THREAD_CONFIRM_ROUNDS=1     # 兼容保留（v1.2.2 起关键线程即时绑定、不再等待确认）
THREAD_RENDER_GUARD=1       # RENDER 角色（渲染线程）共享大核；0 = 关闭
# 短窗采样与未知观察（前台 top-app、未命中规则）
THREAD_SAMPLE_MS=500        # 短窗峰值/唤醒采样窗口（250~500ms）
THREAD_OBSERVE_MS=2000      # 未知线程观察期（ms）
THREAD_OBS_SAMPLE_MS=250    # 观察期子采样（ms）
THREAD_OBS_PEAK_PCT=60      # 观察期峰值门槛（%）
THREAD_OBS_AVG_PCT=30       # 观察期均值门槛（%）
THREAD_SPIKE_PCT=60         # 短窗峰值门槛（%）
THREAD_SPIKE_WAKE=20        # 短窗唤醒/上下文切换次数门槛（每采样窗）
THREAD_SPIKE_WINDOWS=1      # 连续尖峰窗口数（1 = 单窗生效）
THREAD_DYN_DOWN_PCT=10      # 低载判定（%）
THREAD_DYN_DOWN_WINDOWS=2   # 连续低载窗口数 → 回落小核
THREAD_MIGRATE_MIN=3        # 每线程换绑最小间隔（秒，冷却 3~5s）
THREAD_DYN_MAX=1            # 临时尖峰名额上限（1~2；Unity 游戏自动 2）
# 编译窗口（自动识别着色器编译默认开；也可 sched compile on [秒] / off 手动）
THREAD_COMPILE_MAX_MS=300000 # 编译窗口最长持续时间（ms，默认 300s）
THREAD_COMPILE_EXIT_CORES=1  # 低载退出阈值（核，非 LOW 线程占用合计）
THREAD_COMPILE_EXIT_WINDOWS=5 # 连续低载轮数（约 5s）→ 提前退出
THREAD_COMPILE_AUTO=1        # 自动识别着色器编译（0 关闭）
THREAD_COMPILE_AUTO_HINTS="shader compil spirv llvm clang glsl hlsl dxc pipeline pso"
THREAD_COMPILE_AUTO_HINT_PCT=25   # 特征线程名触发占用阈值（%）
THREAD_COMPILE_AUTO_BURST=3       # 并行高载突发线程数门槛（0 关闭该判定）
THREAD_COMPILE_AUTO_BURST_PCT=60  # 并行高载单线程阈值（%）
THREAD_COMPILE_AUTO_SUSTAIN=2     # 并行高载连续轮数
THREAD_COMPILE_AUTO_COOLDOWN=10   # 两次窗口最小间隔（秒）
```


- **自动选核（`THREAD_MODE=auto`，v1.2.2 两级分级：小核簇 vs 共享大核池；需总开关开启）**：
  - 目标只取**当前前台 App**（桌面、`SystemUI`、设置等系统界面不作为目标）；没有可调度目标时释放全部线程绑定并清理采样/观察记录；
  - **cgroup 门控**：逐线程读 `/proc/<pid>/task/<tid>/cgroup`（回退 `/proc/<pid>/cgroup`），逐行精确匹配 `:/top-app` 或 `:/top-app/…`（`/top-app2` 不算）；只有 top-app 线程能上大核 / 参与观察与尖峰；cgroup 不可读时退回 `oom_score_adj <= 0`，再不可读按允许处理；非 top-app 线程一律后台小核 `[4-5]`（`30`）；
  - **关键线程即时共享大核**：`MAIN`（`tid==pid` / `MAIN_THREAD` / `MainThread` / `UnityMain` / `GameThread`）与 `RENDER`（`RenderThread` / `RHI*` / `*RHIThread*` / `Gfx*` / `*GfxDevice*` / `UnityGfxDeviceW` / `GLThread*` / `Vulkan*`）共享大核 `c3`（SM4375 `6-7` = `c0`；三集群平台为全部非小核大核，如 `4-7` = `f0`），不再独占单核 6/7；首次出现即时绑定、不参与观察、不等确认；每角色最多 1 个（优先保留已在大核的，否则取平滑占用最高者）；
  - **小核分组**：前台 `WORK`（Worker / Pool / Job.Worker / TaskGraph / Loading / Loader / Async / Download / IO / FMOD / Choreograph）落小核前 4 核 `[0-3]`（mask `f`）；非 top-app 与 `LOW`（HeapTaskDaemon / GC Thread / Jit / Finalizer / ReferenceQueue / AudioTrack / FastMixer / AudioOut / AAudio / AGC / binder / Bugly）落后台小核 `[4-5]`（mask `30`）低优且永不升大核（不 kill / 不改 nice / 不迁 cgroup）；小核少于 5 个的平台后台组退回全部小核；
  - **未知线程观察**：`UNKNOWN`（top-app、未命中规则）首次出现先放任内核调度（观察期不写 affinity），观察 `THREAD_OBSERVE_MS`（默认 2000ms），每 `THREAD_OBS_SAMPLE_MS`（默认 250ms）读一次 ticks 与 `/proc/<pid>/task/<tid>/status` 的上下文切换次数；峰值 ≥ `THREAD_OBS_PEAK_PCT`（60%）或均值 ≥ `THREAD_OBS_AVG_PCT`（30%）→ 共享大核，否则前台小核 `[0-3]`；短命线程观察期内消失不处理；分类结果存 `state/thread_obs`（每行 `tid|comm|big/small`）；已分类线程不重审（均值再高也不重审），只有 comm 变化或 tid 重启（ticks 回绕）才重新观察；
  - **短窗尖峰补漏**：`WORK` 与已分类 small 的 `UNKNOWN` 每轮做一次 `THREAD_SAMPLE_MS`（默认 500ms）短窗采样（ticks 与上下文切换次数），窗口峰值 ≥ `THREAD_SPIKE_PCT`（60%）或唤醒 ≥ `THREAD_SPIKE_WAKE`（20）连续 `THREAD_SPIKE_WINDOWS`（默认 1 窗，单窗即生效）后成为候选；候选按分数（峰值×100+唤醒，同分取小 tid）取 `THREAD_DYN_MAX`（默认 1，**Unity 引擎特征**自动放宽到 2），临时升共享大核；冷却 `THREAD_MIGRATE_MIN`（默认 3s，建议 3~5s）；已临时升的线程连续 `THREAD_DYN_DOWN_WINDOWS`（默认 2）窗低载（峰值 < `THREAD_DYN_DOWN_PCT` 且唤醒低于门槛）且冷却到期才回落小核；临时状态用 `thread_sample` 的 `up` 字段（1=临时）跟踪，观察分类 big 的线程不受它影响；
  - **Unity 引擎特征**：线程名出现 `UnityMain` / `UnityGfxDeviceW` / `FMOD` / `Job.Worker` / `Choreograph` 等即识别（不按包名枚举）；Unity 游戏临时尖峰名额放宽到 2；`sched thread` 显示 `引擎特征: Unity（游戏共享池 c3，动态上限 2）`；
  - **编译窗口（自动识别着色器编译默认开 + 手动）**：自动识别规则见上文「新增与调整」；`sched compile on [秒]`（默认 300s）/ `off` / `status` 或 WebUI 线程卡片「开启编译窗口」「结束窗口」可手动控制。窗口有效期内对当前目标包：top-app 非 `LOW` 线程（`WORK` / 未知）→ 全核 `ff`（`[0-7]`），`MAIN` / `RENDER` 保持共享大核 `c0`，`LOW` / 后台线程保持 `[4-5]`（`30`），规则文件规则最优先；窗口内跳过未知 2s 观察与短窗采样，新未知线程也直接全核。开启后前 5s 为宽限；之后连续 5 轮非 LOW 占用合计 `<1 核`（自动窗口在特征线程仍活跃时除外）或到达截止时间即退出，恢复两级分级；窗口状态存 `state/thread_compile`（`pkg|start|until|lowcnt|src`），自动识别节奏存 `thread_compile_auto`（`目标包|连续轮数|armed`），冷却结束时间存 `thread_compile_end`，当前应用停用标记存 `thread_compile_suppress`；目标切换 / 离桌 / `nothread` / 线程关闭 / `sched restore` 清理；支持 `THREAD_MODE=auto` 且内置线程调度开启；
  - **规则优先**：`threads.conf` 命中的线程始终按规则绑定（规则为共享大核时预留整组大核），不参与观察 / 尖峰改写；
  - 守护进程内前台识别结果缓存 4 秒（`state/thread_fg`）；切桌面 / 离开目标 App、线程退出时恢复全核并清理采样 / 观察 / pending / 应用记录；观察期与短窗采样在守护进程轮询内同步完成（首次出现未知线程时该轮约多 2s，其余每轮约多 0.5s）；
  - `sched thread` 显示两级分级参数、`大核共享池: CPU 7 6 (mask c0)`、`小核分组: 前台工作 CPU 0 1 2 3 (mask f) · 后台/低优 CPU 4 5 (mask 30)`、引擎特征、前台、目标进程、已绑定线程与平滑占用前 5；
- **固定规则模式（`THREAD_MODE=rules`，兼容 v1.0.x）**：
  - 语法：`包名{线程名}=核心表达式` 是线程级规则；`包名=核心表达式` 是该包其他线程的默认规则。线程名可用 `*` / `?` 通配（如 `Unity*`、`binder:*`），线程级规则优先于包默认规则；
  - 目标为规则里的包（不要求前台），扫描这些包的进程后逐个线程匹配；
  - 核心表达式与 cpuset 相同：`big` / `little` / `little:0-3` / `big:0` / `all` / `0-3,6-7` / 逗号组合；实际写入时换算成 `taskset` 十六进制位图（4 Gen 1 上小核 `0-5` = `3f`、大核 `6-7` = `c0`、大核 `6` = `40`、大核 `7` = `80`、全核 `0-7` = `ff`），全核掩码由 cpufreq `related_cpus` 探测，探测失败退回 `ff`；
- **规则文件位置**：优先读 `$SCHED_HOME/conf/threads.conf`，不存在则用模块自带 `profiles/threads.conf`，模块更新不会覆盖你的自定义规则；`THREAD_RULES_FILE` 可写绝对路径或文件名；`auto` 模式下设为 `none` / 空则纯自动选核；
- **进程与线程查找**：先用 `pidof`，不可用时扫描 `/proc/*/cmdline`；线程名读 `/proc/<pid>/task/*/comm`；`taskset -p <掩码> <tid>` 绑定；已绑定记录在 `state/thread_applied`（每行 `tid|掩码|线程名`）；
- **守护进程维护**：线程调度启用时每 1 秒轮询一次（其它模式仍 2 秒；每 15 轮强制重写一次）；运行中新线程自动补绑、已退出线程恢复全核；切离 gaming / 关闭模块 / `sched restore` 时全部恢复全核并清理 `thread_active`、`thread_applied`、`thread_sample`、`thread_pending`、`thread_fg`；线程调度使用独立轻锁（`.lock-thread`）避免守护进程与 CLI 并发写；
- **查看方式**：`sched thread` 显示模式（自动选核 / 固定规则）、自动参数、大核映射、前台、规则、目标进程、已绑定线程与平滑占用前 5 名；`sched thread apply` 手动触发一轮；`sched status` 摘要出现 `线程调度: 已启用（...）`；`sched json` 的 `thread` 对象包含 `enabled / mode / path / rules / apps / applied / target`。

**GPU 显式 MHz 目标匹配规则**（`normal.conf` 的 `GPU_MIN_MHZ=400` / `GPU_MAX_MHZ=700`）：

- 下限 `GPU_MIN_MHZ`：取 **不低于目标的最低可用档**（`up`）；高于全部频点时退回最高档；
- 上限 `GPU_MAX_MHZ`：取 **不超过目标的最高可用档**（`down`），保证不高于目标；目标低于全部频点时取最低档。
  4 Gen 1 的频点表是 `305 / 400 / 410 / 500 / 590 / 700`，所以 normal 的 400 与 700 都精确命中；
  如果以后把上限改成没有精确档的目标（例如 650），就会落到 590。

以上都在 `profiles/*.conf` 里，一行一个参数，可以直接改；`sh sched json` 会被控制页面用来原样显示这四套参数（只读）。

## 刷新率与触控采样率

### 刷新率（`sched refresh`）

写入走两个通道，能生效几个算几个：

1. **系统设置**：`settings put system peak_refresh_rate <fps>` / `min_refresh_rate <fps>`
   —— AOSP 原生字段（Pixel / 类原生有效，部分厂商 ROM 会忽略）；
2. **SurfaceFlinger backdoor**：先 `dumpsys SurfaceFlinger` 解析出显示模式列表，再
   `service call SurfaceFlinger 1035 i32 <configId>` 强制切到对应模式（需 root；`-1` 解除强制）。

- `max`：在解析到的模式里选 fps 最高的那个；
- `60` / `90` / `120` …：选最接近的模式（同距离优先不高于目标）；
- `auto`：恢复基线里的 settings 值并 `1035 i32 -1` 解除强制（即恢复系统默认）；
- `off`：关闭刷新率调整这一层，效果同上（恢复系统默认），并记住关闭状态；之后切模式也不会再写刷新率；
- `on`：重新打开刷新率调整（清除 `off` 覆盖，跟随当前模式的 `REFRESH`）；
- `reset`：删掉覆盖，回到当前模式配置里的 `REFRESH`（profile 默认是 `max`）。

覆盖值存在 `state/refresh_override`，切模式不会丢；`sched refresh` 不带参数可查看。
各模式自己的默认刷新率在 `profiles/*.conf` 的 `REFRESH=` 里（想让普通模式锁 60，就把 `normal.conf` 改成 `REFRESH=60`）。
显示模式列表第一次用 `dumpsys SurfaceFlinger` 解析后会缓存到 `state/display_modes`，`sched json` 与日常切换不再重复调用 `dumpsys`。

**开关**：`sched refresh off` 关闭整层（恢复系统默认，写 `state/refresh_override=off`），`sched refresh on` 重新启用；
也可以在 `conf/sched.conf` 写 `REFRESH_ENABLED=0` 永久关闭（此时 CLI 的 `on` 不会生效，必须把这个值改回 1）。

### 触控采样率（`sched touch`）

各机型触控驱动节点差异很大，所以不做「猜路径」，而是用平台文件里的候选表 `TOUCH_NODES`，
每行 `节点路径|激进值|默认值`，节点不存在自动跳过。`sched detect` 会打印每个候选是「命中」还是「无」，`json` 里给出命中数统计。

**开关**：`sched touch off` 关闭整层，把命中节点的基线值写回去（摘要显示「已关闭（恢复基线，命中 N 个节点）」）；
`sched touch on` 重新启用并按当前模式写入；也可在 `conf/sched.conf` 写 `TOUCH_ENABLED=0` 永久关闭（改回 1 后 `on` 才有效）。

SM4375 候选（`platforms/sm4375.sh`）：

```
/sys/class/touch/touch_dev/game_mode|1|0
/sys/class/touch/touch_dev/touch_game_mode|1|0
/sys/class/touch/touch_dev/game_switch|1|0
/sys/class/touchscreen/*/game_mode|1|0
/sys/module/touchpanel/parameters/game_mode|1|0
/sys/devices/virtual/touch/touch_dev/game_mode|1|0
```

自己机型是别的节点（例如某个 `sample_rate`），在 `/data/adb/perf-sched/conf/platform.local.sh` 里追加：

```sh
TOUCH_NODES="
$TOUCH_NODES
/sys/devices/platform/soc/xxxx.i2c/i2c-4/4-0038/game_mode|1|0
"
```

## 扩展模块（v2.0：Fnn 线程模块 1.0 / Fnn 内存优化模块 1.0）

v2.0 起线程调度与内存优化不再内置在核心里，而是两个**可单独安装**的扩展包：

| 扩展 | 包名（`dist/`） | id / kind | 版本 | 说明 |
|---|---|---|---|---|
| Fnn 线程模块 | `Fnn-ext-thread-v1.0.0.zip` | `thread` / `thread` | 1.0.0 | 两级分级线程调度 + cpuset 分组 + 自动识别着色器编译窗口 + 按应用 nothread（行为与 v1.2.2 内置一致，默认关闭） |
| Fnn 内存优化模块 | `Fnn-ext-mem-v1.0.0.zip` | `mem` / `mem` | 1.0.0 | 四模式轻量 vm 参数（gaming / benchmark 微调，normal / powersave 恢复系统默认） |

- **纯扩展包 + 核心内添加**：扩展 zip 顶层直接是 `ext.conf` / `ext.sh` / `lib/` / `profiles/`，不含 `module.prop`，不作为模块刷入、不占模块列表；在核心 WebUI「扩展模块」卡片点「选择 zip 文件」从系统文件管理器选包即可安装（也可填入 zip 路径，输入 `thread`/`mem` 自动映射到下载目录默认文件名），也可 `sched ext install <zip|目录>`；核心复制扩展本体到 `/data/adb/fnn-ext/<id>/`（兼容旧可刷包的 `payload/` 结构，只取扩展负载）；
- **各自独立**：线程包只含线程/cpuset 与线程配置（`profiles/gaming.conf`、`profiles/threads.conf`），内存包只含 vm 配置（`profiles/*.conf`）；两者互不包含对方逻辑与配置；
- **自动加载**：核心每次切模式 / 守护轮询 / WebUI 读取时自动扫描扩展目录并调用扩展钩子，不需要改任何配置；卸载扩展核心自动退回降级状态；
- **数据位置**：用户配置 `conf/ext/<id>/`（覆盖扩展内 `profiles/<mode>.conf`，升级扩展不丢）；运行状态 `state/ext/<id>/`（线程：`thread_active` / `thread_applied` / `thread_obs` / `thread_compile` / `thread_compile_auto` / `thread_compile_end` / `thread_compile_suppress` / `thread_engine` / `cpuset_baseline` 等；内存：`vm_baseline` / `applied`）；已装清单 `state/ext/installed`；
- **升级迁移**：首次启用线程模块会把旧 `state/thread_*`、`state/cpuset_baseline`、`conf/threads.conf` 迁入扩展目录；首次启用内存模块会从核心旧基线 `baseline.txt` 的 `vm|路径|值` 行迁移系统默认值，否则现场抓取 `/proc/sys/vm`；
- **未安装时**：核心照常调 CPU / GPU / 刷新率 / 触控；`sched json` 的 `thread` / `mem` 为 `null`；`sched thread` / `sched compile` 提示安装命令并返回 1；`sched mem` 只显示容量 / 可用 / zram / 颗粒并提示安装；WebUI 隐藏对应开关并在卡片内显示安装命令；
- **常用命令**：

```sh
sched ext list                                   # 已装扩展（id / kind / 版本 / 接口 / 状态）
sched ext install <zip|目录>                     # 安装或升级（校验 zip 路径安全、ext.conf、EXT_API、EXT_MIN_CORE、ext.sh 语法与必需函数）
sched ext check <zip|目录>                       # 只校验不安装
sched ext remove <id>                            # 卸载（先调用扩展 restore 恢复基线，再删代码并重新应用当前模式）
sched ext status                                 # 扩展摘要（同 sched status 里的扩展行）
sched ext api [--json]                           # 查看当前核心支持的接口与函数契约
sched ext new myext ./myext                      # 生成第三方扩展骨架（ext.conf + ext.sh）
```

- **第三方接入**：接口规范见 [`docs/ext-api.md`](docs/ext-api.md)（英文版 [`docs/ext-api.en.md`](docs/ext-api.en.md)）。`EXT_API=1` 要求 `ext.sh` 提供 `ext_apply` / `ext_poll` / `ext_status` / `ext_json` / `ext_cmd` / `ext_restore` / `ext_on_app_change`，可选 `ext_interval` / `ext_detect`；`sched ext check` 会做静态校验，`tools/build-ext.sh <id>` 打成纯扩展包 zip（顶层 `ext.conf` / `ext.sh` / `lib` / `profiles`）；也可直接 `sched ext install <扩展目录>`。核心在隔离子 shell 中调用扩展，扩展不能修改核心全局状态，只能通过 `state/ext/<id>/` 文件共享状态；
- **接口版本策略**：`EXT_API` 不匹配或 `EXT_MIN_CORE` 高于当前核心版本时扩展会被标记为不兼容并跳过（`sched ext list` 与 `sched json` 的 `extensions[].reason` 会写明原因），核心照常运行；未来核心大版本升级会在文档中说明 API 变更。

## 内存优化扩展（Fnn 内存优化模块 1.0）

> v2.0 起由 **Fnn 内存优化模块 1.0**（`mem` 扩展，`ext/mem/`）提供，需先 `sched ext install` 安装；参数在扩展的 `ext/mem/profiles/*.conf`，用户可在 `conf/ext/mem/*.conf` 覆盖；未安装时 `sched mem` 只显示基础内存信息。

针对 **8GB 内存（测试机为 SK Hynix 海力士颗粒）** 做的保守微调，只有 6 个 `/proc/sys/vm` 参数：

| 参数 | 作用 | powersave | gaming | benchmark |
|---|---|---|---|
| `VM_SWAPPINESS` | zram 换页倾向（系统默认 100）；调低 = 少换页、少解压卡顿 | 默认 | 60 | 20 |
| `VM_DIRTY_RATIO` | 脏页占总内存上限（默认 20） | 默认 | 15 | 10 |
| `VM_DIRTY_BACKGROUND_RATIO` | 超过该比例就开始后台回写（默认 10） | 默认 | 5 | 3 |
| `VM_DIRTY_WRITEBACK_CENTISECS` | 后台回写周期，1/100 秒（默认 500） | 默认 | 300 | 200 |
| `VM_DIRTY_EXPIRE_CENTISECS` | 脏页过期时间，1/100 秒（默认 3000） | 默认 | 2000 | 1000 |
| `VM_VFS_CACHE_PRESSURE` | 目录/索引缓存回收倾向（默认 100） | 默认 | 120 | 150 |

- **normal / powersave 全部留空 = 恢复首次运行前的基线值（系统默认）**；从 gaming / benchmark 切到 normal / powersave 时会把改过的 vm 参数写回去，
  不是「放着不管」。只有 profile 里显式写了的参数才进入守护规格，normal / powersave 下 vm 不受守护，交还给系统。
- 刻意不做的事：**不改 zram 容量 / 不重置 swap / 不 drop_caches / 不杀后台**。这些要么丢缓存、要么直接造成卡顿，
  对 8GB 且性能本来够用的机器收益为负。
- **颗粒品牌不影响参数**：海力士 / 三星 / 美光只是展示用。识别顺序：先读 `/sys/block/sda/device/vendor` 与 `/sys/block/sda/device/model`（都读，合并匹配），归一成
  「SK Hynix（海力士）」这类文本；节点不存在或未识别时回退 `ro.boot.ddr_manufacturer` 等 boot 属性；仍读不到就显示未检测到，可在 `conf/platform.local.sh` 里写 `MEM_VENDOR="SK Hynix（海力士）"` 覆盖。
- 查看现状：`sched mem`（容量档位、可用内存、zram、颗粒、当前 6 个 vm 值、当前模式生效的内存参数）。
- 想更保守：把扩展 `ext/mem/profiles/gaming.conf` 的 `VM_*` 整段删掉/留空，或在 `conf/ext/mem/gaming.conf` 写空值，就回到纯 CPU/GPU/显示层调度；
  想自己调，按上面的范围直接改值（swappiness 0–200、两个 ratio 0–100、两个 centisecs 0–60000、cache_pressure 0–1000，越界会被跳过并记日志）。

## 应用独立模式管理（按 App 自动切模式）

给某个包绑定一个模式，进入它时自动切过去，离开时自动回到进入前的模式。规则存在 `$SCHED_HOME/conf/apps.conf`，一行一条：

```
# 包名|模式（normal | powersave | gaming | benchmark），# 开头为注释
# 可选第三列 |nothread = 该应用在前台时不接管线程（模式切换 / CPU / GPU 调频不受影响）
com.example.game|gaming
com.antutu.ABenchMark|benchmark
com.tencent.KiHan|gaming|nothread
```

**自动扫描用户应用 + 自动取应用名**：不用手敲包名。`sched app scan`（或 WebUI 应用页进入时自动扫描 / 点「重新扫描」）会调用 `pm list packages -3` 列出用户安装的三方应用，写到 `state/app_installed`，结果默认缓存 `APP_SCAN_TTL`（300 秒）；扫描时通过 `bin/app-labels.jar`（`app_process` 调 `PackageManager.getApplicationLabel`）一次性批量取应用名，缓存到 `state/app_labels`。页面按「应用名 + 包名」列出全部用户应用：

- **每个应用都有模式**：扫描到的用户应用如果还没有规则，会自动补一条 `包名|normal`（默认普通模式）；
- **按应用「不接管线程」（独立于模式的第三列）**：某应用前台时释放内置线程的全部绑定、清理采样 / 待确认，线程交还系统默认调度，不写 affinity；该应用的模式、CPU / GPU 调频照常。扫描到火影忍者手游（`com.tencent.KiHan`）时默认推荐 `gaming|nothread`；其他 Unity 游戏掉帧也可在应用页把第二下拉设为「不接管线程」；
- 每行两个下拉：模式 `普通 / 省电 / 游戏 / 跑分` + 线程策略 `线程接管 / 不接管线程`，选完立即写入 `conf/apps.conf`，守护进程下一轮即接管；
- 搜索框同时匹配应用名与包名；应用名取不到（例如 app_process 不可用）时回退显示包名，不影响模式切换；
- 列表还包含规则里存在但扫描不到的包（系统应用、卸载残留），可继续管理；下方保留手动输入包名添加（适用于系统应用或想提前绑定的包）。应用图标只用首字母色块，不读图标资源、不联网。

用命令管理：

```sh
sched app scan [--force]                # 扫描用户层已安装应用（写 state/app_installed + 应用名缓存，TTL 内复用缓存）
sched app set com.example.game gaming   # 新增/覆盖一条规则（normal|powersave|gaming|benchmark）
sched app nothread com.example.game on  # 该应用前台时不接管线程（on|off；模式不变）
sched app del com.example.game          # 已扫描用户应用：重置为普通模式（并恢复接管线程）；其他包：删除规则
sched app clear                         # 全部重置为普通模式（已扫描用户应用重新补齐 pkg|normal）
sched app on / off                      # 打开/关闭应用独立模式管理（写入 state/app_auto，重启保留）
sched app list                          # 查看开关、已扫描应用数、规则、当前前台包名、是否正在被规则接管
sched app fg                            # 立即识别一次前台应用并更新 state/app_fg
```

行为约定：

- 守护进程按 `APP_POLL_INTERVAL`（默认 **4 秒**）通过 `dumpsys activity activities`（失败时退回 `dumpsys window`）取前台包名；
  命中规则就调用完整的模式切换流程（CPU / GPU / 刷新率 / 触控 / 内存全部按新模式走），并记住「进入前的模式」；
- 离开到未命中规则的 App（例如桌面）时，自动切回进入前的模式；在两个都命中规则的 App 之间直接切换时，保留最初那个返回模式；
- **手动切全局模式**（`sched mode ...` 或 WebUI 四个模式按钮）后，会暂停应用规则自动接管（`state/app_skip=*`，调度页提示「全局模式已锁定」），避免回到 KernelSU 管理器 / WebUI 宿主或其它默认普通应用时被规则切回 `normal`、导致重新进入 WebUI 看到模式变回普通；在应用页改任意应用规则、点开应用独立模式开关（`sched app set/del/clear`、`sched app on`）或执行 `sched mode ... --no-lock` 即可解除锁定并恢复自动接管；
- 跑分超时回退对 `apply_mode` 直接生效；`--no-lock` 仅供开机初始化、跑分超时定时器等内部调用使用，不会写全局锁定；开机 `service.sh` 会清掉上次留下的接管/锁定状态；
- `sched app off` 关闭开关时，若当前正被规则接管，会先恢复到进入前的模式再关闭；`sched app on` 打开后，若当前前台就有规则，会立即接管；
- 全局开关也可写 `conf/sched.conf` 的 `APP_MODE_ENABLED=0`（`state/app_auto` 存在时以它为准）；
- 规则只是把「四模式之一」绑定到 App，不支持每个 App 单独写频率参数；需要不同参数就调四个 profile 本身；
- 前台识别依赖 `dumpsys` 输出格式，识别不到时 `sched app list` 的「当前前台」会显示未检测到，此时不会自动切换，也不影响其他功能。

## 内置 WebUI 控制面板

控制页面已经直接写进模块：`magisk/webroot/index.html`，用户态零依赖（单个 HTML，无 CDN、无网络请求），随 zip 一起装到
`/data/adb/modules/perf-sched/webroot/`。**不需要单独装 App。**

> 界面参考图：`screenshots/webui-{perf,display,apps,status}.png` 是在红米 Note 12 5G 视口（393×873 dp，1080×2400 渲染）下截的旧版四页签（不进模块 zip）。v2.0 起「显示」卡片已并入「调度」页，底部页签为 **调度 / 应用 / 状态 / 我的** 四个。

| 调度 | 显示 |
|---|---|
| ![调度页](screenshots/webui-perf.png) | ![显示页](screenshots/webui-display.png) |

| 应用 | 状态 |
|---|---|
| ![应用页](screenshots/webui-apps.png) | ![状态页](screenshots/webui-status.png) |

### 怎么打开

| 环境 | 打开方式 |
|---|---|
| KernelSU / APatch（及各种衍生面具） | 模块列表 → `Fnn`（模块 id 仍为 `perf-sched`）→ 点「打开 / 操作」，直接进入 WebUI（管理器把 `window.ksu` 注入页面） |
| Magisk 原生 | Magisk 自身不带 WebView。装一个 WebUI 宿主（如 **KsuWebUI**、**MMRL**），在宿主里选中本模块打开同一个 `webroot/index.html`——它们注入同样签名的 `ksu` 全局对象，页面代码完全不用改 |
| 普通浏览器直接打开 HTML | 会停在「未检测到 Root WebUI 接口」提示页（不是白屏崩溃），说明需要从上面的宿主进入 |

### 页面能做什么

- **调度**（已并入刷新率 / 触控等显示层）：四模式分段切换（普通 / 省电 / 游戏 / 跑分，跑分页签内带剩余秒数倒计时）；**「内置线程调度」卡片与开关**（实验性、默认关闭；开启由 Fnn 写 cpuset + 绑线程；关闭后不写 cpuset、不绑线程，可接外部 fas-rs / Uperf / Scene 线程模块，勿与外部 CPU 频率调度同开）；线程卡片下方有**「开启编译窗口 / 结束窗口」**按钮与状态行（默认自动识别着色器编译并自动开启，状态行标注「自动识别」；也可手动开启 / 结束，默认 300s，窗口内工作线程全核、LOW 仍小核；线程调度关闭时禁用开启）；小核 / 大核 / GPU 当前频率区间进度条（按模式配置与设备实际频点绘制）；游戏模式下说明文字附带线程亲和性分配（前台重负载 → 大核、前台 → 小核 0-3、后台 → 小核 4-5；线程调度启用时追加自动选核 / 固定规则条数；关闭内置线程调度时提示交给外部模块）；内存微调 6 个 vm 值（底部「内置调度」说明与「应用独立模式」入口卡片已在 v1.1.2 移除，入口改走底部标签栏）；**扩展模块**卡片（列出已装线程/内存扩展并带「移除」按钮，点「选择 zip 文件」从系统文件管理器选包即可安装（也可手动填路径后点「添加扩展」），支持输入 `thread` / `mem` 自动映射下载目录默认包名）；**显示层**（刷新率总开关 + 档位胶囊 `max` / `auto` / 设备实际检测到的每个 fps 档，触控采样率总开关 + `max` / `normal`；关闭时胶囊自动置灰）；
- **应用**：应用独立模式总开关、当前前台（显示应用名 + 包名）与接管状态（可手动刷新）；用户应用卡片（进入时自动扫描 / 「重新扫描」、按应用名或包名搜索）列出所有用户层应用，每行显示应用名、包名与模式，含两个下拉：模式 `普通 / 省电 / 游戏 / 跑分` 与线程策略 `线程接管 / 不接管线程`，默认普通 + 接管线程，选中即保存规则；下方可手动输入包名添加（包名 + 模式，回车也可提交）、「全部重置为普通」（二次确认）；
- **状态**：设备/模式/守护摘要（含「调度引擎: 内置」与「线程亲和性」当前 cpuset 值、「线程调度」模式 / 目标前台 / 固定规则或绑定数量；关闭内置线程调度时显示「已关闭（使用外部线程模块）」）、运行日志尾部、恢复基线（二次确认）。
- **我的**：顶部项目卡片（`hao553` · 点击即进入我的项目 `https://github.com/hao553/Fnn`，整张卡片可点）、**语言切换（简体中文 / English）**、**版本更新检查**、**测试与反馈**（邮箱，版本号 `Fnn v2.2.1`）。

### 实现方式与安全

- 页面只通过 KernelSU WebUI 规范与设备通信：`window.ksu.exec(command, '{}', cb)` → 回调 `window[cb](errno, stdout, stderr)`；启动时用一小段 sh 在 `/data/adb/modules/perf-sched`（含 `modules_update` 备选）定位 `sched`，并调用一次 `sched app fg` 识别当前前台；
- 读取：一次 `sh <sched> json` 返回单对象 JSON（`lib/web.sh` 收集只读状态，`lib/web.awk` 单进程完成频点计算与 JSON 输出），聚合平台、模式、刷新率/触控命中、内存 6 项、CPU/GPU 实时与四套 profile 计算值（含各 profile 的 cpuset 配置）、当前 cpuset 分组值、线程调度 `thread` 对象（是否启用 / 模式 auto|rules / 规则文件 / 规则条数 / 目标应用 / 已绑定线程数 / 当前前台目标包名）与 `switches.thread`（内置线程调度总开关）、应用规则 `apps`、已扫描用户应用 `installed`、应用名映射 `labels` / `installed_at`、日志尾部——**只读**，不写 sysfs、不改状态文件、不写日志（测试里有断言）；扫描缓存由 `app scan` 单独写入；
- 写入：所有按钮都只是调用现有 CLI（如 `mode gaming`、`refresh 60`、`touch off`、`thread on/off`、`app set <包> <模式>`、`app fg`、`restore`），参数在 JS 里单引号转义，包名在 JS 与脚本两侧都做合法字符校验，杜绝命令注入；破坏性操作（清空规则、恢复基线）需二次点击确认；
- 状态同步：操作后重新拉取 `sched json`；后台每 10 秒静默轮询（不置忙、不打断点击，序号机制丢弃过期响应），切回前台时立即刷新；进入应用页时若扫描缓存缺失或过期（>300 秒）自动调一次 `app scan`；跑分倒计时只在页面内本地递减，到期自动刷新一次；
- **性能优化**：
  - 数据侧：`sched json` 不再用 shell 循环拼 JSON，频点换算全部在 `lib/web.awk` 内完成；外部进程从约 471 次降到约 28 次，单次约 0.03s（原约 0.47s）；显示模式与前台上一次结果分别缓存到 `state/display_modes`、`state/app_fg`，`json` 不再触发 `dumpsys`；
  - 页面侧：去掉模糊/大面积渐变/发光/入场动画；轮询只渲染当前页签，切页签才渲染对应页；文本与 HTML 写入做 diff 缓存，值没变不碰 DOM；后台轮询不触碰忙碌态与按钮；
- 屏幕适配：按红米 Note 12 5G 的 6.67 英寸 2400×1080 竖屏（约 393×873 dp）全屏设计；顶部设备名优先显示 `ro.product.marketname`（如「Redmi Note 12 5G」），读不到退回平台名；真机全屏（`window.ksu` 存在）时隐藏演示用假状态栏，底栏用 `env(safe-area-inset-bottom)` 留出手势条安全区；
- **中英双语**：顶部右侧语言按钮与「我的」页「语言 / Language」卡片都可以切换，静态文案通过 `data-en` 属性、动态文案通过 `L(zh, en)` 切换，当前语言保存在 `localStorage` 的 `fnn_lang`；首次打开读取 `navigator.language`，非中文系统默认英文（平台名里的「未真机验证」同步显示为 “not hardware-verified”）；切换语言后会立即重绘当前页签与更新卡片；
- 已知边界：WebUI 依赖宿主注入 `window.ksu`，若某些管理器版本签名不同，页面会提示未检测到接口而不是报错；真机 WebView 的 `ksu.exec` 回调行为与本项目端到端模拟环境可能有差异，遇到把现象发回即可适配。

## 自定义配置

- `$SCHED_HOME/conf/sched.conf`：`GUARD_ENABLED=1`、`GUARD_LOCK_FREQ=0`、`BENCHMARK_TIMEOUT=600`、`REFRESH_ENABLED=1`、`TOUCH_ENABLED=1`、`APP_MODE_ENABLED=1`、`THREAD_ENGINE_ENABLED=0`、`APP_POLL_INTERVAL=4`、`APP_SCAN_TTL=300`（后两项守卫说明：守护进程每 3 秒把被系统改回的 governor / schedutil 参数重写回去；`GUARD_LOCK_FREQ=1` 时连 min/max 频率也守护，对抗系统限频，但有过热风险；四个 `*_ENABLED` 分别是刷新率 / 触控 / 应用独立模式 / 内置线程调度的总开关，0 = 关闭；**内置线程调度默认 0（关，实验性）**；内置线程调度也可随时用 `sched thread on|off` 或 WebUI 调度页开关切换，状态存在 `state/thread_engine`；`APP_SCAN_TTL` 是已安装应用列表缓存秒数）
- `$SCHED_HOME/conf/platform.local.sh`：在平台文件之后加载，可覆盖 `TOUCH_NODES`、`MEM_VENDOR` 等任意变量
- `$SCHED_HOME/conf/apps.conf`：应用独立模式规则，`包名|normal|powersave|gaming|benchmark`，可选第三列 `|nothread`（不接管线程）；扫描到的用户应用默认 `normal`（火影忍者手游 `com.tencent.KiHan` 默认推荐 `gaming|nothread`），也推荐用 `sched app set/nothread/del` 维护
- `$SCHED_HOME/state/app_labels`：应用名缓存，每行 `包名<TAB>应用名`；由 `app scan` / `init` / 守护启动时用 `bin/app-labels.jar` 补齐，`json` 只读
- `profiles/*.conf` 字段：

| 字段 | 含义 |
|---|---|
| `LITTLE_GOVERNOR` / `BIG_GOVERNOR` | 目标 governor，不在 available 里会自动降级（schedutil → 第一个可用） |
| `LITTLE_MIN_PCT` / `_MAX_PCT`，`BIG_MIN_PCT` / `_MAX_PCT` | 频点百分比 |
| `SCHEDUTIL_UP_LIMIT_US` / `DOWN_LIMIT_US` / `HISPEED_PCT` / `BOOST` | 留空 = 不改 |
| `GPU_GOVERNOR` / `GPU_MIN_PCT` / `GPU_MAX_PCT` | GPU 调速器与频点百分比 |
| `GPU_MIN_MHZ` / `GPU_MAX_MHZ` | 显式 MHz 目标（优先于百分比）；min 取 ≥ 目标的最低档（无则最高档），max 取 ≤ 目标的最高档（目标低于全部频点时取最低档，无精确档时落到不超过目标的最高档） |
| `ADRENOBOOST`（0–3） | 高通 GPU boost 档位 |
| `GPU_FORCE_ON`（0/1） | 1 = 写 `force_clk_on / force_bus_on / force_rail_on = 1` |
| `REFRESH` | `max` / `auto` / 数字 |
| `TOUCH` | `normal` / `max` / `keep` |
| `VM_SWAPPINESS` | 留空 = 恢复基线（系统默认）；数字 = 目标 swappiness（0–200） |
| `VM_DIRTY_RATIO` / `VM_DIRTY_BACKGROUND_RATIO` | 脏页上限 / 后台回写阈值百分比（0–100） |
| `VM_DIRTY_WRITEBACK_CENTISECS` / `VM_DIRTY_EXPIRE_CENTISECS` | 回写周期 / 脏页过期，1/100 秒（0–60000） |
| `VM_VFS_CACHE_PRESSURE` | 缓存回收倾向（0–1000） |
| `BENCHMARK_TIMEOUT` | 秒；仅 benchmark 生效，0 = 不回退 |
| `THREAD_ENABLED`（0/1） | 仅 gaming 生效；1 = 启用线程调度（同时把 `top-app` 放开为 `all`）；0 = 不启用、走 cpuset |
| `THREAD_MODE` | `auto`（默认，前台 App 自动选核）/ `rules`（完全按线程名固定规则，v1.0.x 行为） |
| `THREAD_RULES_FILE` | 固定规则文件，默认 `threads.conf`（先找 `conf/threads.conf`，再找 `profiles/threads.conf`），也可填绝对路径；auto 模式下设为 `none` / 空 = 纯自动选核 |
| `THREAD_TOP_N` | v1.1.0 旧参数，兼容保留；auto 不再按名额竞争 |
| `THREAD_ACTIVE_PCT` | v1.1.0 旧参数，兼容保留；由动态参数取代 |
| `THREAD_CONFIRM_ROUNDS` | 兼容保留（v1.2.2 起关键线程即时绑定、观察 / 尖峰即时生效，不再等待 pending 确认） |
| `THREAD_RENDER_GUARD` | RENDER 角色（渲染线程）共享大核，默认 1；0 = 关闭 |
| `THREAD_SAMPLE_MS` | 短窗采样窗口（毫秒），默认 500（可配 100~1000，建议 250~500） |
| `THREAD_OBSERVE_MS` | 未知线程观察期（毫秒），默认 2000 |
| `THREAD_OBS_SAMPLE_MS` | 观察期子采样间隔（毫秒），默认 250 |
| `THREAD_OBS_PEAK_PCT` | 观察期峰值门槛（%），默认 60 |
| `THREAD_OBS_AVG_PCT` | 观察期均值门槛（%），默认 30 |
| `THREAD_SPIKE_PCT` | 短窗峰值门槛（%），默认 60 |
| `THREAD_SPIKE_WAKE` | 短窗唤醒/上下文切换次数门槛，默认 20 |
| `THREAD_SPIKE_WINDOWS` | 连续尖峰窗口数，默认 1（单窗即生效） |
| `THREAD_DYN_DOWN_PCT` | 低载判定（峰值 %），默认 10 |
| `THREAD_DYN_DOWN_WINDOWS` | 连续低载窗口数后回落小核，默认 2 |
| `THREAD_MIGRATE_MIN` | 同线程换绑最小间隔（秒），默认 3（建议 3~5s） |
| `THREAD_DYN_MAX` | 临时尖峰名额上限，默认 1（1~2；Unity 游戏自动 2） |
| `THREAD_COMPILE_MAX_MS` | 编译窗口（自动 / 手动）最长持续时间（ms），默认 300000（300s） |
| `THREAD_COMPILE_EXIT_CORES` | 编译窗口低载退出阈值（非 LOW 线程占用合计，核），默认 1 |
| `THREAD_COMPILE_EXIT_WINDOWS` | 编译窗口连续低载轮数（约 1s/轮），默认 5 |
| `THREAD_COMPILE_AUTO` | 自动识别着色器编译开关（0/1），默认 1 |
| `THREAD_COMPILE_AUTO_HINTS` | 编译特征线程名词表（小写子串，空格分隔），默认 `shader compil spirv llvm clang glsl hlsl dxc pipeline pso` |
| `THREAD_COMPILE_AUTO_HINT_PCT` | 特征线程触发占用阈值（%），默认 25 |
| `THREAD_COMPILE_AUTO_BURST` | 并行高载突发线程数门槛，默认 3（0 关闭该判定） |
| `THREAD_COMPILE_AUTO_BURST_PCT` | 并行高载单线程占用阈值（%），默认 60 |
| `THREAD_COMPILE_AUTO_SUSTAIN` | 并行高载连续轮数，默认 2 |
| `THREAD_COMPILE_AUTO_COOLDOWN` | 两次编译窗口最小间隔（秒），默认 10 |
| `THREAD_DYN_WINDOWS` / `THREAD_DYN_WIN_PCT` / `THREAD_DYN_AVG_PCT` | v1.2.1 旧动态参数，兼容保留，v1.2.2 不再用于 UNKNOWN 审核 |

### 加一个新平台

1. 复制 `platforms/generic.sh` 为 `platforms/<id>.sh`（如 `sm8550.sh`）；
2. 填 `PLATFORM_ID` / `PLATFORM_NAME` / `PLATFORM_MATCH`（匹配 `ro.soc.model` / `ro.board.platform` 等，正则）以及 `TOUCH_NODES`；新平台请按 `sm4850.sh` / `sm6850.sh` / `sm4450.sh` / `sm4350.sh` 的写法在 `PLATFORM_NAME` 与注释里标明「未真机验证」；单集群老平台（无独立大核）照 `msm8917.sh` 写 `CPU_BIG_CORES=0` 即可，cpuset 与线程调度会自动跳过；三集群（如 6 Gen 4 的 1+3+4）无需额外配置，按 `sm6650.sh` 写清各集群规格即可，运行时自动把中间集群并入大核；
3. 其余不用动：大小核按 `cpuinfo_max_freq` 自动识别（支持 4+4 / 6+2 等任意两集群拓扑），CPU/GPU 频点都按百分比映射，profile 参数与平台无关；
4. 可先按公开规格预填，但未真机核对前不要写成「已适配」，避免误导。

## 守护进程（daemon）

`daemon.sh` 主循环每 2 秒检查一次（线程调度启用时 1 秒一轮），做五件事：

1. **外部切模式**：`state/mode_target` 和 `state/mode_applied` 不一致就 apply（外部脚本只要
   `echo gaming > /data/adb/perf-sched/state/mode_target` 就能切模式，无需调用 `sched`）；
2. **跑分超时**：benchmark 的 `state/benchmark_deadline` 到期自动回 normal（没有守护进程时，CLI 会起一个定时器兜底）；
3. **应用独立模式**：按 `conf/apps.conf` 每 `APP_POLL_INTERVAL` 秒（默认 4 秒）识别一次前台包名，进入规则 App 自动切模式、离开恢复（`sched app on|off` 或 `APP_MODE_ENABLED=0` 可关）；
4. **关键节点守护**：`GUARD_ENABLED=1` 时，把 `state/guard.spec` 里记录的 governor / schedutil / GPU / vm / cpuset 参数每 3 秒核对一遍，不对就重写；
5. **线程调度维护**：`state/thread_active` 存在时每轮（约 1 秒）按当前模式维护——`auto` 模式做关键线程即时共享、小核分组、未知线程 2s 观察（250ms 采样）、WORK 短窗尖峰（500ms 采样）与低载回落、新线程补绑、退出恢复；`rules` 模式按规则补绑 / 恢复；每 15 轮强制重写一次；`state/thread_active` 不在但 `state/thread_applied` 还有残留记录时调用 `thread_disable` 收尾。

状态文件都在 `$SCHED_HOME/state/`：`mode_target`、`mode_applied`、`refresh_override`、`touch_override`、
`guard.spec`、`benchmark_deadline`、`summary.txt`、`daemon.pid`、`baseline.txt`（基线）、`cpuset_baseline`（cpuset 原值）、`display_modes`（显示模式缓存）、`platform.cache`（平台探测缓存：`版本|平台文件名`，`sched detect` 绕过、`sched json` 只读不写）、`thread_active`（生效配置：`auto|规则文件或-|名额|门槛|确认|保护|旧动态窗|旧单窗%|旧均值%|冷却s|降%|降窗|动态上限|尖峰%|尖峰窗|短窗ms|观察ms|观察采样ms|观察峰值%|观察均值%|尖峰唤醒|编译上限ms|低载核|低载轮|自动识别开关|特征词|特征阈值|突发数|突发阈值|连续轮|冷却s` 或 `rules|规则文件`，旧格式自动格式仍可解析、新参数走默认）、`thread_applied`（已绑定线程记录，每行 `tid|掩码|线程名`）、`thread_sample`（自动选核采样：首行 `总tick|目标包名|时间戳`，随后 `tid|ticks|平滑占用|线程名|角色|up(临时尖峰标记)|usum|dn|lchg|spk`，旧 4 字段格式仍可读取）、`thread_obs`（未知线程观察分类：每行 `tid|comm|big/small`，已分类不重审）、`thread_compile`（编译窗口：`目标包|开始时间戳|截止时间戳|连续低载计数|来源(manual/auto)`，无窗口时不存在）、`thread_compile_auto`（自动识别突发状态：`目标包|连续轮数|armed(0/1)`）、`thread_compile_end`（上次窗口结束时间戳，用于冷却）、`thread_compile_suppress`（`sched compile off` 停用自动识别的当前应用包名）、`thread_pending`（兼容保留，v1.2.2 起不再写入并每轮清理）、`thread_fg`（前台识别缓存：`时间戳|包名`，`-` 表示无目标），
应用接管相关有 `app_auto`、`app_active`、`app_return_mode`、`app_fg`、`app_skip`，以及应用扫描缓存 `app_installed`、`app_installed_ts` 和应用名缓存 `app_labels`；
日志在 `$SCHED_HOME/log/sched.log`。

## 排障

- 先跑 `sched detect`：确认平台识别成 `sm4375`（或新平台 `msm8916` / `msm8929` / `msm8917` / `msm8920` / `sdm429` / `msm8937` / `msm8940` / `sdm439` / `sdm450` / `sm4250` / `sm4350` / `sm4350-ac` / `sm4450` / `sm4450-af` / `sm4635` / `sm4850` / `sm6115` / `sm6225` / `sm6375` / `sm6435` / `sm6450` / `sm6475` / `sm6650` / `sm6850`，会标注未真机验证）、磁盘上能看到的显示模式列表、触控节点命中情况、GPU 频点表、内存情况；
- 刷新率不生效：看 `detect` 里有没有显示模式列表（有些 ROM 的 `dumpsys SurfaceFlinger` 输出格式不同/被裁剪），
  以及 `settings` 是否被厂商忽略；可以试 `sched refresh 60` 看 SurfaceFlinger 那条有没有生效；缓存了旧列表时删掉 `state/display_modes` 再 `sched detect`；
- 切了模式 CPU / GPU 没变：现在没有外部管理器委托逻辑，CPU / GPU 一定由本模块直接写；先看 `sched detect` 里节点是否存在、是否可写，再看 `log/sched.log` 里的 `SKIP/WARN`；
- GPU 上限不是配置里的原值：按规则取档——min 取不低于目标的最低档、max 取不超过目标的最高档；内置配置用百分比（随平台频点表自动缩放），SM4375 频点表为 `305 / 400 / 410 / 500 / 590 / 700`，normal 约 24%~100% 落到 400–700MHz，powersave 约 0%~27% 落到 305–410MHz，gaming 显式下限 490MHz（`GPU_MIN_MHZ=490`，SM4375 落到 490MHz 档；测试频点表无 490 时取最近档 500MHz）~ 上限 100%（700MHz，不超频；避免掉 200~300MHz 反复拉扯，新平台按各自频点表换算）；
- 触控没命中：`sched detect` 会标 `[无]`，按上面的 `platform.local.sh` 例子补自己机型的节点；
- 内存参数没生效或想核对：`sched mem` 看 6 个 vm 当前值；`sched detect` 里也有 `vm:` 一行和内存概况；读不到 `MemTotal` 说明 `/proc/meminfo` 不可读，但 vm 写入与恢复不受影响；
- 想全部退回原样：`sched restore`（会还原 CPU/GPU 频率、刷新率设置与 SF 强制、触控节点、内存 vm 参数、线程亲和性（cpuset 与线程级绑定）、应用接管状态）；
- 刷新率 / 触控不想让它动：`sched refresh off`、`sched touch off`（恢复默认并停用该层），或 `conf/sched.conf` 里 `REFRESH_ENABLED=0` / `TOUCH_ENABLED=0`；
- 应用自动切模式没触发：先 `sched app list` 看「当前前台」是否能识别到包名、规则是否写成 `包名|模式`、开关是否为开启；前台识别失败多为 ROM 的 `dumpsys activity` 输出格式不同，把 `dumpsys activity activities` 前几行发我适配解析规则；WebUI 里可点应用页的「刷新」（即 `sched app fg`）立即重查一次；若 `sched app list` 提示「已暂停自动接管（手动选择了全局模式）」，说明之前手动切过全局模式，改任意应用规则或执行 `sched app on`（或在应用页点一下应用独立模式开关）即可恢复；
- 在调度页选了模式，退出重进又变回普通：这是旧版 bug，扫描后默认 `pkg|normal` 的 App（尤其 WebUI 宿主/管理器）会把手动选的全局模式接管回 `normal`；v1.0.2 起手动切模式会锁定全局模式并暂停应用自动接管，更新后重新选一次即可，如仍复现请把 `sched app list` 与 `sched status` 输出发来；
- 跑分模式：默认 600 秒回退；`--no-timeout` 可以关掉这次的回退；
- 游戏模式线程亲和性没生效 / 想确认落点：`sched detect` 看 `cpuset:` 段（根路径与各组当前 `cpus` 与基线），或看模式摘要里的「线程亲和性」行；`/dev/cpuset` 不存在或节点不可写会记一条 WARN 并跳过，调频不受影响；如果游戏反而更卡，把 `gaming.conf` 的 `CPUSET_TOP_APP` 改成 `"big,little:0-3"` 或 `CPUSET_ENABLED=0` 后重新 `sched mode gaming`；
- **游戏帧率低 / 抖动大（CPU 已满频、温度正常）**：内置线程调度默认就是关闭的（`THREAD_ENGINE_ENABLED=0`），如果你手动开启过，先 `sched thread off`（或 WebUI 调度页「内置线程调度」开关）关闭；也可只对单个游戏设「不接管线程」（WebUI 应用页第二下拉，或 `sched app nothread <包名> on`）。关闭后不再写 cpuset、不绑线程，CPU / GPU / 显示 / 内存仍由 Fnn 调节，可接入外部线程模块（fas-rs / Uperf / Scene 等的线程部分），但不要再同时开启外部 CPU 频率调度；`sched thread` 第一行会显示当前是「内置（开）」还是「已关闭（使用外部线程模块）」；
- **游戏内「编译着色器」/大更新后加载慢**：内置线程调度开启并切到 gaming 后，默认会自动识别（特征线程名活跃，或多 WORK/未知线程并行高载突发）并开启编译窗口；若未命中你的游戏，可执行 `sched compile on`（默认 300s）或点 WebUI 线程卡片「开启编译窗口」手动开启。窗口内工作/未知线程临时放开全核 `[0-7]`（关键线程仍共享大核、LOW 仍小核），连续低载约 5s 或到点自动退出；`sched compile status` 查看剩余时间，`sched compile off` 提前结束并停用当前应用的自动识别；可在 `conf/ext/thread/gaming.conf` 调整 `THREAD_COMPILE_AUTO*`（设 `THREAD_COMPILE_AUTO=0` 关闭自动识别）；
- **线程调度没生效 / 想确认绑定**：先 `sched thread` 看当前模式、两级分级参数、大核共享池、小核分组、前台、目标进程、已绑定线程与占用前 5；如果设备是单集群小核（如 410 / 425 / 429），日志会写「单一 CPU 集群（无独立大核），线程调度不启用」，属正常降级；自动模式下关键线程即时共享大核，未知线程观察 2s（250ms 采样；峰值≥60% 或均值≥30% 升大核，否则小核 `[0-3]`），WORK 与已分类 small 的 UNKNOWN 按 500ms 短窗尖峰（峰值≥60% 或唤醒≥20，1 窗生效）临时升大核，带冷却（3s）与低载 2 窗回落；观察期与采样会让 `thread apply` 多等最多 ~2s（仅在首次看到未知线程时）；短命线程不处理、已分类不重审，不是没生效；再 `sched detect` 看 `cpuset:` 与线程调度段；也可直接 `taskset -p <pid>` 或 `cat /proc/<pid>/task/*/comm`、`cat /proc/<pid>/task/*/cgroup` 对照；没绑定上常见原因：`/system/bin/taskset` 不存在（`which taskset` 确认）、`/proc` 不可读、当前前台是桌面/系统界面（自动模式不接管）、应用被设为「不接管线程」、线程 cgroup 不在 `top-app`（后台小核 30，不上大核）、`pidof` 不可用且 `/proc` 扫描不到；调参 `THREAD_SAMPLE_MS` / `THREAD_OBS_PEAK_PCT` / `THREAD_OBS_AVG_PCT` / `THREAD_SPIKE_PCT` / `THREAD_SPIKE_WAKE` / `THREAD_SPIKE_WINDOWS` / `THREAD_DYN_MAX` / `THREAD_MIGRATE_MIN`，不想自动就设 `THREAD_MODE="rules"`；固定规则模式线程名不一致时注意 Android 线程名限 15 字符会被截断；`sched mode gaming` 后 `top-app` 应是 `0-7`、离开目标/退出后恢复为全核；
- 页面卡顿/迟钝排查：确认刷新的是新版（页脚/版本号 v2.2.1）；单次 `sched json` 在模拟环境约 0.02s，如明显偏慢，看是否 `state/platform.cache` 缺失（首次探测要遍历平台文件，守护进程启动或任意 `sched mode ...` 会写回缓存）或 `state/display_modes` 缺失触发了 `dumpsys` 回退（`sched detect` 一次可生成显示模式缓存）；

## 测试

```sh
sh tests/run-tests.sh
```

在临时目录里搭一棵假 sysfs（2 个 CPU 集群 + kgsl GPU + 触控节点 + 8GB meminfo / 3GB zram / 6 个 vm 节点）并 mock 掉 `getprop` / `settings` / `service` / `dumpsys` / `pm`，
直接跑真实脚本（v2.0 起测试环境会把 `ext/thread`、`ext/mem` 复制到临时扩展目录并导出 `SCHED_EXT_DIR`，线程/内存用例改为经扩展执行，状态读写 `state/ext/<id>/`），覆盖：核心与扩展两层——无扩展时 `thread`/`mem` 为 `null`、安装/卸载/校验/版本拒装/路径穿越/缺函数/模板安装/迁移旧状态/隔离调用/JSON `extensions` 等，以及四个模式的频点/governor/GPU/schedutil/触控/内存 vm 结果（含省电模式 60Hz 与 vm 恢复）、GPU 频点匹配（650→590 示例、精确档、越界、up/down 规则）、刷新率覆盖（60 / auto / reset / 非法值）、
刷新率与触控的 `off` / `on` 开关及配置层 `REFRESH_ENABLED=0` / `TOUCH_ENABLED=0`、
`mem` 与 `detect` 的内存展示、`restore` 基线（含 vm 参数与 cpuset）、内置调度（不修改 fas-rs / Uperf 文件、摘要不含 delegate）、
线程亲和性（cpuset 表达式解析、gaming 六个组写入值、normal/powersave/benchmark 不启用、切离 gaming 恢复基线、restore 恢复并删除基线、guard.spec 含 cpuset、无 cpuset 目录时降级）、
线程级调度（掩码换算 `80` / `40` / `3f` / `c0` / `ff`、默认 COD 规则在自动模式下固定优先、`sched thread` 输出、`conf/threads.conf` 覆盖与 `Unity*` 通配、无游戏进程不报错、守护进程运行中新建线程自动补绑、切 benchmark / restore / daemon 恢复全核并清理状态、`json` 的 `thread` 对象；自动选核：MAIN/RENDER 共享大核池 `c0`、WORK/UNKNOWN 默认 `3f`、WORK 连续尖峰 2 窗确认后升 `c0`、UNKNOWN 连续 3 窗动态升 `c0` 与 2 轮确认、降级冷却与 3s 限流、新线程立即落小核、切桌面恢复全核并清理状态 / 采样 / pending、桌面不作为目标、Unity 线程名特征识别与 FMOD 特征、`THREAD_MODE=rules` 兼容旧固定规则、`THREAD_RULES_FILE=none` 纯自动、自动 JSON 的 `mode` / `target`；审查补丁：top-app cgroup 门控（background / 多行 / `/top-app2` / `oom_score_adj` 兜底）、短命与瞬发不升、comm 变化重置窗口、同进程 tid 复用不继承计数、规则优先、旧 6 字段 active / 旧 4 字段 sample 兼容、`sched thread` 采样展示不串字段、daemon 1s 轮询静态检查）、
守护进程的外部切模式、跑分超时回退（含切回 normal 后 vm 还原）、
应用独立模式（规则校验/列表、`app scan` 扫描用户应用 / 缓存复用 / `--force` 重扫、扫描后默认补齐普通规则、应用名缓存与无重复抓取、`app del` 对用户应用重置普通、`app clear` 重置为普通、进入映射 App 自动切模式、离开恢复、手动切全局模式后暂停接管 / 回普通应用不被切回 / 改规则与 `app on` 恢复接管、`app off/on` 开关、`app fg`、`--no-lock` 不写锁定）、
`sched json`（字段与四套 profile 计算值、含 powersave、游戏 profile 的 cpuset 配置与当前 cpuset 值、`thread` 对象（启用 / 模式 / 规则文件 / 规则数 / 应用 / 已绑定数 / 目标包名 / 未启用状态）与 `switches.thread`、应用规则支持 powersave、机型市场名 `device.model`、无外部管理器字段、`apps` 默认普通规则、`installed` / `labels` / `installed_at`、只读不改状态、日志大小不变、`bench_remaining` 与 `app_return`、可被 `python3 -m json.tool` 解析）、
内置线程调度开关（**默认关闭**；默认 gaming 不生成 `thread_active`、cpuset 保持原值、CPU/GPU 调频照常、`summary` / `status` / `json` / `detect` 显示关闭；`sched thread on` 后生成线程调度与 cpuset；`sched thread off` 恢复 cpuset 基线、解除线程绑定、清理 sample / applied；关闭状态下 `thread apply` 拒绝；无激活模式时也能开关）、按应用「不接管线程」（规则第三列 `nothread`、app list / json 显示、前台时释放全部线程到 `ff`、清理采样与待确认、重复轮询不写 affinity、关闭后恢复接管、火影扫描推荐 `gaming|nothread`）、共享大核池与 GPU 下限（gaming 显式 490MHz）以及静态检查；v1.2.2 新增两级分级 / 即时关键线程 / WORK 前台小核 f / LOW 后台 30 不升 / 未知 2s 观察（峰值、均值、短命 gone）/ 分类不重审 / comm 与 tid 重启重审 / 500ms 尖峰峰值与唤醒路径 / 低载回落 / 尖峰名额上限 2 / 已分类 big 保持 / 旧格式默认值 / 手动编译窗口（on/off/status、窗口内 WORK 与未知 ff、关键线程 c0、LOW 30、新未知不观察、高载重置低载计数、5 轮低载退出、超时退出、目标切换清理、JSON compile 字段、非法参数与未开线程调度拒绝） / 自动识别着色器编译（特征线程名阈值触发与低载不触发、WORK/未知全核与关键线程保护、特征活跃不计低载、冷却与重开、compile off 停用与切换应用恢复、并行高载突发连续 2 轮触发、armed 防重复、THREAD_COMPILE_AUTO=0 关闭、JSON src 与状态标注自动）等。当前 **1072 项断言**全部通过（Linux 的 `dash`）。

页面另做过端到端交互验证：本地起 `http.server` 注入模拟 `window.ksu`（把 `exec` 转给 `sh -c` 执行真实 `sched`），
用 Playwright 依次点过四个页签的交互（四按钮模式切换、点击游戏发出 `mode gaming` 且描述出现「线程亲和性：前台重负载 大核、前台 小核 0-3、后台 小核 4-5」、状态页显示当前线程亲和性行、点省电发出 `mode powersave`、应用页自动扫描用户应用并显示中文应用名、行内与添加下拉均含普通/省电/游戏/跑分、改模式、全部重置为普通二次确认、刷新率/触控开关与档位、恢复基线二次确认、轮询刷新），无控制台报错。
v1.2.0 另用 Playwright 验证了中英双语：中文 / 英文 / 跟随系统（`en-US` 默认英文、`zh-CN` 默认中文、`fr-FR` 默认英文）三种入口，头部按钮与状态页卡片切换、页面全部文案无中文残留、英文排版无溢出，均通过。
v1.2.1 的线程开关默认关闭、按应用「不接管线程」与共享大核池改动已更新静态断言与 JSON 字段检查；v1.2.2 的两级分级 / 观察 / 短窗尖峰 / GPU 490MHz 同样只做了静态断言与 JSON 字段检查（尚未重新跑 Playwright E2E）。
这部分不进仓库，仅作开发验证。

## 已知限制

- 逻辑只在模拟环境验证过，真机行为取决于内核节点与厂商 ROM；首次使用建议先 `mode normal` → `detect` → 观察状态，再试 powersave / gaming / benchmark；
- 刷新率与触控采样率在部分机型上可能被系统服务接管或节点不同，属正常，能写多少算多少；
- 内存调度只动用户态可见的 `/proc/sys/vm` 六个参数，不涉及 zram 容量、LMKD、PSI / memory cgroup；实际手感差异取决于内核与 ROM，8GB 机上属于小幅优化而非「清内存」；`sched mem` 的颗粒识别优先读 `/sys/block/sda/device/{vendor,model}`，读不到时回退 `ro.boot.ddr_*` 属性，识别不到不影响任何功能；
- **内置线程调度为实验性功能，默认关闭**；开启后仅在 gaming 模式生效，且尚未适配所有游戏（个别 Unity 游戏可能出现掉帧，可在应用页设为「不接管线程」或 `sched thread off` 关闭）。**线程调度**通过 `/system/bin/taskset -p` 设置单独线程的 CPU 亲和性（依赖系统自带 toybox/busybox 的 `taskset`，没有则自动跳过并回退 cpuset），靠守护进程（线程启用时 1 秒、其它模式 2 秒）轮询 `/proc` 采样与补绑，不是内核级实时钩子：角色识别按线程名（主线程额外按 `tid==pid`），关键线程即时共享大核；未知线程观察 2s（峰值≥60% 或均值≥30%）后分类，WORK/UNKNOWN-small 按 500ms 短窗尖峰（峰值≥60% 或唤醒≥20）临时升共享大核，短命线程不处理，名称不规范的线程可能落小核；非 top-app cgroup 的线程不会上大核；线程名超过 15 字符会被 Android 截断，固定规则按截断后的名字匹配；**cpuset 分组**调整 `/dev/cpuset` 下 `top-app` / `ui` / `foreground` / `background` / `system-background` / `restricted` 的 `cpus`（线程调度启用时 `top-app` 被放开为 `all`）；Android 系统或厂商 perf 服务可能重写 cpuset，开守护时可被纠正；小核 4 个前台 + 2 个后台共享同一个调频簇，主要作用是隔离核与时间片，不降低小核频率；
- 应用独立模式依赖 `dumpsys activity activities` / `dumpsys window` 解析前台包名，部分 ROM 的格式差异可能导致识别不到；它只按四个预设模式整体切换，不提供单应用独立频率表；App 切换在守护进程 4 秒轮询内生效，不是即时钩子；自动扫描只列用户安装的三方应用（`pm list packages -3`），系统预装应用需要手动输入包名绑定，部分 ROM 可能仍把少量预装/卸载残留列在 `-3` 里；应用名通过 `app_process` 调 `PackageManager` 批量读取，个别 ROM 若限制 app_process 会回退显示包名（功能与模式切换不受影响）；
- WebUI 需要宿主注入 KernelSU 的 `ksu` 全局对象（KernelSU / APatch 原生支持，原生 Magisk 需要 KsuWebUI / MMRL 这类宿主）；页面交互只在模拟环境里验证过，未在真机 WebView 里点过；
- 修改调度/频率会增加耗电与发热，跑分模式已做超时回退，请勿长时间开启；本模块为纯内置调度，**不要同时启用 fas-rs / Uperf / Scene 的 CPU 调度**，否则会互相覆盖；内置线程调度默认已关闭；如果只想用外部模块的线程 / 绑核功能，保持关闭即可（仍由 Fnn 调 CPU / GPU / 显示 / 内存），但**不要同时启用外部 CPU 频率调度**（fas-rs / Uperf / Scene 等的调频部分），否则会互相覆盖；
- 需要 root（Magisk 或 `su`）。刷机有风险，请自行评估。

## 开源协议与声明

- **许可证**：MIT，见 [LICENSE](LICENSE)，Copyright (c) 2026 hao553。
- **支持范围**：已真机验证 **高通骁龙 4 Gen 1（SM4375 / 4g1）**；按公开规格预适配 **骁龙 4 系 410 及以上全部型号**——410 / 412（MSM8916）、415（MSM8929）、425（MSM8917）、427（MSM8920）、429（SDM429）、430（MSM8937）、435（MSM8940）、439（SDM439）、450（SDM450）、460（SM4250）、480（SM4350）、480+（SM4350-AC）、4 Gen 2（SM4450）、4s Gen 2（SM4635）、4 Gen 4（SM4450-AF）、4 Gen 5（SM4850）——以及 **骁龙 6 系全部型号**：带 Gen 型号 6 Gen 1（SM6450）、6 Gen 3（SM6475）、6 Gen 4（SM6650）、6 Gen 5（SM6850）、6s 4G Gen 1（SM6115-AC）、6s 4G Gen 2（SM6225-AF）、6s Gen 3（SM6375）、6s Gen 4（SM6435-AA）；经典数字型号 610（MSM8936）、615 / 616（MSM8939）、617（MSM8952）、625 / 626（MSM8953）、630（SDM630）、632（SDM632）、636（SDM636）、650（MSM8956）、652 / 653（MSM8976）、660（SDM660）、662（SM6115）、665（SM6125）、670（SDM670）、675（SM6150）、678（SM6150-AC）、680 / 685（SM6225-AD）、690（SM6350）、695（SM6375-AC）（除 4 Gen 1 外均**未真机验证**，表现未知，出问题请反馈，联系邮箱 861741279@qq.com）；高通未正式发布 4 Gen 3，6 系无 6 Gen 2，骁龙 600（2013 年 32 位平台）不在支持范围。其他未列出的骁龙 4 系 / 6 系机型，以及联发科、Mali、麒麟等其他平台不支持，均不保证可用，请勿在其他机型上刷入。
- **AI 辅助声明**：本项目部分代码与文档由 AI 工具辅助生成，需求、参数、测试与真机验证由作者完成与审阅。
- **免责声明**：本项目会修改 CPU/GPU 频率、刷新率、触控、内存 vm 与线程亲和性等系统参数，需要 root 权限。刷机与使用风险由使用者自行承担；使用前请备份，并确认了解如何通过 `sched restore` 或卸载模块恢复基线。请勿将本模块与其他性能调度模块（fas-rs / Uperf / Scene 的 CPU 调度等）同时启用。
