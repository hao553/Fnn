# Fnn 扩展接口规范（EXT_API = 1）

> 适用：Fnn 核心 v2.0.0 及以上。English: [ext-api.en.md](ext-api.en.md)
> 官方参考实现：`ext/thread/`（Fnn 线程模块 1.0）、`ext/mem/`（Fnn 内存优化模块 1.0）
> 最小模板：`tools/ext-template/`；脚手架：`sched ext new <id> [目录]`

Fnn v2.0 起，线程调度与内存优化不再是核心内置代码，而是两个可单独安装的**扩展包**：
核心只保留 CPU / GPU / 显示 / 触控调频、模式、应用独立模式、守护进程、WebUI 与扩展接口；
安装扩展后核心自动扫描并并入执行流程。扩展的安装状态由 `sched ext list`、`sched status` 与 WebUI 显示。
第三方可以按本规范编写扩展，官方参考实现与模板可直接阅读、复制。

扩展包为**纯扩展包**（官方 `tools/build-ext.sh` 生成的 `Fnn-ext-<id>-v<ver>.zip`）：
- zip 根目录直接是 `ext.conf` / `ext.sh` / `lib/` / `profiles/`，**不含 `module.prop`**，不作为独立模块刷入、不占模块列表；
- 安装方式：在 Fnn 核心 WebUI 的「扩展模块」卡片点「选择 zip 文件」从系统文件管理器选包（或填入完整路径后点「添加扩展」，底层执行 `sched ext install <zip>`），
  或在 root 终端执行 `sched ext install <zip|目录>`；核心把扩展装进 `/data/adb/fnn-ext/<id>/`，模块列表始终只显示 Fnn 一个；
- 核心在切模式 / 守护轮询 / WebUI 读取时自动扫描扩展目录并调用扩展钩子，不需要重启；
- 卸载：`sched ext remove <id>`（先调用 `ext_restore` 恢复基线，再删除代码/配置/状态）；
- 兼容读取旧格式的可刷模块包（`payload/ext.conf` + `payload/ext.sh`）：只复制扩展负载，不复制模块外壳。

## 1. 目录与数据

| 位置 | 用途 |
|---|---|
| `/data/adb/fnn-ext/<id>/` | 扩展代码与默认配置（`ext.conf`、`ext.sh`、`lib/`、`profiles/`） |
| `/data/adb/perf-sched/conf/ext/<id>/` | 用户覆盖配置（扩展升级不丢） |
| `/data/adb/perf-sched/state/ext/<id>/` | 扩展运行状态（核心 `restore` / 卸载扩展时由扩展自行清理） |
| `/data/adb/perf-sched/state/ext/installed` | 核心维护的已安装清单：`id\|version\|api\|kind\|sha256\|source\|installed_at` |

环境变量（测试/重定向）：`SCHED_EXT_DIR` 覆盖扩展根目录（默认 `/data/adb/fnn-ext`）。

## 2. 扩展包格式

- zip 文件（也支持直接传目录给 `sched ext check/install`，便于开发调试）；
- 包结构：顶层为 `ext.conf` + `ext.sh`（也兼容一层目录或旧格式 `payload/`）；扩展包不含 `module.prop`；
- 不得包含绝对路径、`..` 或反斜杠路径；
- 命名建议：`Fnn-ext-<id>-v<version>.zip`；
- 安装命令：`sched ext install <zip>`；升级 = 再次安装（代码原子替换，保留 `conf/ext` 与 `state/ext`）；
- 卸载：`sched ext remove <id>`（先调用 `ext_restore` 恢复基线，再清理代码/配置/状态）；
- 安装/升级/卸载后核心会自动按当前模式重新应用一次；`sched ext check <zip|目录>` 只校验不安装。

`ext.conf` 字段（shell `KEY=VALUE` 形式，值可用引号包裹，不支持行内注释）：

| 字段 | 必填 | 说明 |
|---|---|---|
| `EXT_ID` | 是 | 唯一 id：小写字母/数字/`_`/`-`，不以 `.` 开头，≤32 字符；决定目录名与配置/状态命名空间 |
| `EXT_NAME` | 是 | 展示名称（如“线程调度”） |
| `EXT_KIND` | 是 | `thread`（线程调度）或 `mem`（内存优化）；核心据此决定转发 `sched thread/compile` 或 `sched mem` |
| `EXT_API` | 是 | 扩展接口主版本；当前只支持 `1` |
| `EXT_VERSION` | 是 | 扩展版本（建议语义化，如 `1.0.0`） |
| `EXT_MIN_CORE` | 是 | 最低核心版本（与核心 `SCHED_VERSION` 按点分段数字比较；不满足时不加载并在 `sched ext list` 标记不兼容） |
| `EXT_DESC` | 否 | 说明文本 |

## 3. `ext.sh` 函数契约

核心在**隔离子进程**中加载 `ext.sh` 并调用函数：扩展对全局变量/函数的修改不会污染核心进程，
持久化状态请写入 `$EXT_STATE_ROOT/<id>/`。核心保证调用前已 `ensure_dirs`、加载平台与 CPU/GPU 拓扑，
并（除 `ext_json` / `ext_status` / `ext_interval` 外）已加载平台探测结果。

| 函数 | 何时调用 | 说明 |
|---|---|---|
| `ext_apply <mode>` | 核心完成 CPU/GPU/显示/触控参数写入后（`mode apply` 末尾） | 应用本模式的扩展参数；可调用 `guard_record` 登记需要守护的节点（核心随后固化 `guard.spec`）；失败只记日志，不阻断核心 |
| `ext_poll [force]` | 守护进程每轮（间隔见下） | 轮询与补绑/维护；`force=1` 表示每 15 轮一次的强制重写；无轮询需求可空实现 |
| `ext_status` | `sched status` / `write_summary` / `sched json` 相关 | 输出若干行状态文本（追加到状态摘要）；不要调用 `say`（会重复写日志） |
| `ext_json` | 需要扩展 JSON 时（`sched ext json <id>` / 调试 / 核心可选） | 输出**单个 JSON 对象**（不含外层键名）；核心 `sched json` 对 `thread`/`mem` 亦直接读取 `state/ext/<id>/` 兼容状态 |
| `ext_cmd <sub> [args...]` | `sched thread|compile`（thread）或 `sched mem`（mem）转发 | 子命令由扩展解析；返回码 0/1/2 与核心一致；未安装扩展时核心直接提示安装命令并返回 1 |
| `ext_restore` | `sched restore`、卸载扩展前 | 恢复本扩展基线并清理 `state/ext/<id>/` 下运行状态；失败不阻断核心 |
| `ext_on_app_change <event> <pkg> <mode>` | 应用切换 / 离开 / `nothread` 判定后 | 事件：`enter`、`leave`、`nothread`、`target-change` |
| `ext_interval`（可选） | 守护进程每轮 | 输出期望的核心轮询间隔秒数（1~5，默认 2）；核心取所有扩展最小值。线程扩展 `active` 时返回 `1`，否则 `2` |
| `ext_detect`（可选） | `sched detect` | 输出附加探测行（如 cpuset/线程状态、vm 当前值） |

限制：不得 fork 常驻进程、不得写 `/data/adb/modules`、不得修改其它扩展/核心状态文件、不得把 `ext_apply`
当作长耗时任务（应尽快返回，周期维护放 `ext_poll`）。扩展以 root 运行。

## 4. 核心提供的能力

隔离进程里已加载核心公共库（与核心命令同一套实现），扩展可直接使用：

- 变量：`PLATFORM_ID`、`PLATFORM_NAME`、`POLICY_LITTLE`、`POLICY_BIG`、`SCHED_HOME`、`SCHED_ROOT`、
  `STATE_DIR`、`CONF_DIR`、`LOG_DIR`、`LOG_FILE`、`SCHED_VERSION`、`SCHED_SYS`、`SCHED_PROC`、`SCHED_DEV`、
  `SCHED_EXT_ROOT`、`EXT_CONF_ROOT`（`$CONF_DIR/ext`）、`EXT_STATE_ROOT`（`$STATE_DIR/ext`）、`EXT_DIR`、
  `EXT_ID`、`EXT_NAME`、`EXT_KIND`、`EXT_API`、`EXT_VERSION`、`EXT_MIN_CORE`、`EXT_DESC`；
- 函数：`getprop`、`read_val`、`write_val`、`read_list`、`log`、`say`、`err`、`ensure_dirs`、`is_uint`、
  `ver_cmp`/`ver_ge`、`json_escape`、`guard_record`、`baseline_get`、`detect_cpu_clusters`、`find_gpu`、
  `load_platform`、`app_thread_is_nothread`、`reapply_current` 等核心公共库函数；
- `load_platform` / `detect_cpu_clusters` / `find_gpu` 在调用 `ext_apply`、`ext_poll`、`ext_cmd`、
  `ext_restore`、`ext_on_app_change`、`ext_detect` 前已执行；`ext_json`/`ext_status`/`ext_interval` 不加载平台
  （保持 `sched json` 只读、低开销），需要时自行调用 `load_platform`；
- 核心维护 `THREAD_IN_DAEMON=1`（守护进程内调用时）等测试兼容环境变量；
  扩展若需要读取守护状态，请使用 `$STATE_DIR/daemon.pid` 或 `STATE_APP_ACTIVE` 等核心状态文件。

## 5. 状态文件与 JSON 约定

`thread` / `mem` 两类扩展的状态路径固定为 `state/ext/<id>/`，文件名与 v1.2.2 保持一致，核心 `sched json`
与 WebUI 直接读取（保持旧前端兼容）：

- thread：`thread_active`（生效配置）、`thread_applied`（`tid|mask|comm`）、`thread_sample`
  （首行 `total|target|ts`，随后 `tid|ticks|smooth|comm|role|up|usum|dn|lchg|spk`）、`thread_obs`、`thread_compile`
  （`pkg|start|until|lowcnt`）、`thread_engine`（`1/0` 总开关）、`cpuset_baseline`；
- mem：`applied`（当前模式生效结果文本）、`vm_baseline`（系统默认值 `路径|值`）。

`sched json` 中 `thread` / `mem` 对象结构见 `ext/thread/lib/thread_json.awk` 与 `ext/mem/ext.sh` 的 `ext_json`；
未安装对应扩展或 `EXT_API` / `EXT_MIN_CORE` 不兼容时，核心输出 `"thread":null` / `"mem":null`。
`sched json` 另含 `"ext_api":1` 与 `"extensions":[{id,kind,version,api,installed,compatible,sha256,reason?}]`。

## 6. 版本与兼容政策

- `EXT_API=1` 内只新增**可选**字段/函数，不改变现有函数语义与调用顺序；核心按函数存在性调用可选函数；
- 破坏性变更提升 `EXT_API` 主版本；当前核心只接受 `EXT_API=1`，不匹配时拒绝安装/不加载并提示；
- 扩展必须声明 `EXT_MIN_CORE`；核心版本低于该值时不加载，`sched ext list` / WebUI 标记不兼容原因；
- 官方参考实现与 Release 中的扩展 zip 一一对应，随仓库公开（`ext/thread/`、`ext/mem/`）。

## 7. 快速开始

```sh
# 1) 用核心生成骨架（默认生成 ./fnn-ext-<id>/ext.conf 与 ext.sh，含全部必需函数空实现与注释）
sched ext new myext
# 2) 按本规范修改 EXT_NAME / EXT_KIND / EXT_DESC 与 ext.sh
# 3) 只校验不安装（结构、字段、必需函数、路径安全、接口/最低核心版本）
sched ext check ./fnn-ext-myext
# 4) 打包为纯扩展包（可选，直接 zip 目录）
cd ./fnn-ext-myext && zip -r ../Fnn-ext-myext-v1.0.0.zip . && cd ..
#    官方扩展用 tools/build-ext.sh <id> 打纯扩展包（顶层 ext.conf / ext.sh / lib / profiles）
# 5) 安装 / 查看 / 调试 / 卸载（也可在核心 WebUI「扩展模块」卡片选 zip 文件添加）
sched ext install ./Fnn-ext-myext-v1.0.0.zip
sched ext list
sched ext api --json
sched ext remove myext
```

最小 `ext.sh` 骨架：

```sh
#!/system/bin/sh
EXT_STATE_DIR="$EXT_STATE_ROOT/${EXT_ID:-myext}"
EXT_CONF_DIR="$EXT_CONF_ROOT/${EXT_ID:-myext}"

ext_apply() { mkdir -p "$EXT_STATE_DIR" "$EXT_CONF_DIR" 2>/dev/null; log "ext($EXT_ID): apply mode=$1"; return 0; }
ext_poll() { return 0; }
ext_status() { printf '扩展 %s: 已加载\n' "$EXT_ID"; return 0; }
ext_json() { printf '{"id":"%s","ok":true}' "$EXT_ID"; }
ext_cmd() { [ "${1:-}" = "status" ] && { printf 'OK\n'; return 0; }; return 2; }
ext_restore() { rm -f "$EXT_STATE_DIR"/* 2>/dev/null; return 0; }
ext_on_app_change() { return 0; }
```

## 8. 安全声明

- 扩展以 **root** 身份执行，可读写设备节点与 `/data/adb`；只安装你信任来源的扩展包；
- Fnn 不做扩展市场、不验证作者身份；`sched ext install` 只校验包结构与接口/核心版本兼容，
  并在 `state/ext/installed` 记录 zip 的 `sha256` 供事后核对（`sched ext list` 可查看）；
- `sched ext install` 解压到 `/data/adb/fnn-ext/<id>/`，不写 `/data/adb/modules`；模块列表始终只显示 Fnn；
- 卸载核心时默认保留 `/data/adb/fnn-ext` 与用户数据，便于重装；彻底清理请手动删除这两个目录。

## 9. 参考实现与文档

- 线程调度扩展：`ext/thread/`（`ext_apply` 加载 `profiles/<mode>.conf` → `thread_prepare` → `cpuset_sync` →
  `thread_sync_mode`；`ext_poll` → `thread_runtime_poll`；状态文件 `state/ext/thread/`）
- 内存优化扩展：`ext/mem/`（`ext_apply` 加载 `profiles/<mode>.conf` → 迁移/建立 `vm_baseline` → `apply_mem`；
  `ext_restore` 恢复 `vm_baseline`）
- 模板：`tools/ext-template/`；打包脚本：`tools/build-ext.sh <id>`；仓库：<https://github.com/hao553/Fnn>
