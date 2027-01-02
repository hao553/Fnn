# Fnn Extension API Specification (EXT_API = 1)

> Applies to Fnn core v2.0.0 and later. Chinese: [ext-api.md](ext-api.md)
> Official reference implementations: `ext/thread/` (Fnn Thread Module 1.0) and `ext/mem/` (Fnn Memory Module 1.0)
> Minimal template: `tools/ext-template/`; scaffold: `sched ext new <id> [dir]`

Since v2.0, thread scheduling and memory tuning are no longer built into the core. They ship as two
separately installable **extension packages**. The core keeps CPU / GPU / display / touch scaling, modes,
per-app modes, the daemon, the WebUI and this extension API. Installed extensions are discovered and
called automatically. Extension status is shown by `sched ext list`, `sched status` and the WebUI.
Third parties may build extensions following this document; the official reference implementations and
template can be read and copied.

Extensions are distributed as **plain extension packages** (official `Fnn-ext-<id>-v<ver>.zip` built by
`tools/build-ext.sh`):
- The zip root is `ext.conf` / `ext.sh` / `lib/` / `profiles/` with **no `module.prop`**; it is not flashed as a
  standalone module and adds no entry to the module list;
- Install: in the Fnn core WebUI **Extension modules** card, tap **Choose zip file** to pick the zip (or enter its path and tap **Add extension**)
  (which runs `sched ext install <zip>`), or run `sched ext install <zip|dir>` in a root terminal; the core installs
  into `/data/adb/fnn-ext/<id>/` and the module list still shows only Fnn;
- The core scans the extension directory on every mode switch, daemon poll and WebUI read and calls extension hooks,
  with no reboot needed;
- Remove: `sched ext remove <id>` (calls `ext_restore` first, then deletes code/config/state);
- Legacy flashable module packages (`payload/ext.conf` + `payload/ext.sh`) remain readable: only the payload is copied.

## 1. Directories and data

| Path | Purpose |
|---|---|
| `/data/adb/fnn-ext/<id>/` | Extension code and default profiles (`ext.conf`, `ext.sh`, `lib/`, `profiles/`) |
| `/data/adb/perf-sched/conf/ext/<id>/` | User overrides (preserved across extension upgrades) |
| `/data/adb/perf-sched/state/ext/<id>/` | Runtime state (cleared by the extension in `ext_restore`) |
| `/data/adb/perf-sched/state/ext/installed` | Installed list maintained by the core: `id\|version\|api\|kind\|sha256\|source\|installed_at` |

Environment override (for tests / relocation): `SCHED_EXT_DIR` (default `/data/adb/fnn-ext`).

## 2. Package format

- A zip file (a directory is also accepted by `sched ext check/install` for development);
- Layout: `ext.conf` + `ext.sh` at the root (one top-level directory or the legacy `payload/` layout is also
  accepted); an extension package contains no `module.prop`;
- No absolute paths, `..` segments or backslashes;
- Recommended name: `Fnn-ext-<id>-v<version>.zip`;
- Install: `sched ext install <zip>`; upgrade = install again (code is replaced atomically; `conf/ext` and
  `state/ext` are kept);
- Remove: `sched ext remove <id>` (calls `ext_restore` first, then removes code/config/state);
- After install/upgrade/remove the core re-applies the current mode automatically;
  `sched ext check <zip|dir>` validates without installing.

`ext.conf` fields (shell `KEY=VALUE` lines, optional quotes, no inline comments):

| Field | Required | Meaning |
|---|---|---|
| `EXT_ID` | yes | Unique id: `[a-z0-9_-]`, not starting with `.`, ≤32 chars; also the directory name and namespace |
| `EXT_NAME` | yes | Display name (e.g. "Thread scheduling") |
| `EXT_KIND` | yes | `thread` (thread scheduling) or `mem` (memory tuning); controls `sched thread/compile` vs `sched mem` forwarding |
| `EXT_API` | yes | Extension API major version; currently only `1` is supported |
| `EXT_VERSION` | yes | Extension version (semantic, e.g. `1.0.0`) |
| `EXT_MIN_CORE` | yes | Minimum core version, compared numerically with core `SCHED_VERSION`; incompatible extensions are not loaded and are flagged by `sched ext list` |
| `EXT_DESC` | no | Short description |

## 3. `ext.sh` function contract

The core loads `ext.sh` and calls its functions in an **isolated subshell**: changes to shell variables or
functions do not leak back to the core; persist state under `$EXT_STATE_ROOT/<id>/`. Before most hooks the
core has already ensured directories, loaded platform detection and CPU/GPU topology (except
`ext_json` / `ext_status` / `ext_interval`, which stay lightweight and read-only).

| Function | When called | Contract |
|---|---|---|
| `ext_apply <mode>` | After the core writes CPU/GPU/display/touch parameters (end of mode apply) | Apply this mode's extension settings. May call `guard_record` to register nodes to guard (the core freezes `guard.spec` afterwards). Failures are logged but never block the core |
| `ext_poll [force]` | Every daemon iteration | Poll/maintain bindings. `force=1` every 15 iterations requests a forced rewrite. May be a no-op |
| `ext_status` | `sched status`, summary generation | Print status lines appended to the summary. Do not call `say` (it would duplicate log lines) |
| `ext_json` | On demand (`sched ext json <id>` / debugging) | Print a **single JSON object** (without the outer key). The core's `sched json` reads `state/ext/<id>/` compatibility state for `thread`/`mem` |
| `ext_cmd <sub> [args...]` | `sched thread|compile` (thread) or `sched mem` (mem) | Handle the forwarded subcommand; return codes 0/1/2 as usual. When no extension of that kind is installed the core prints an install hint and returns 1 |
| `ext_restore` | `sched restore`, before removing an extension | Restore baselines and clear runtime state under `state/ext/<id>/`; failure does not block the core |
| `ext_on_app_change <event> <pkg> <mode>` | After foreground app changes / leaves / `nothread` decisions | Events: `enter`, `leave`, `nothread`, `target-change` |
| `ext_interval` (optional) | Every daemon iteration | Print the desired polling interval in seconds (1–5, default 2); the core uses the minimum across extensions. The thread extension returns 1 while active, otherwise 2 |
| `ext_detect` (optional) | `sched detect` | Print additional detection lines (e.g. cpuset/thread state, current vm values) |

Restrictions: do not fork long-running daemons, do not write `/data/adb/modules`, do not modify other
extensions' or core state files, and keep `ext_apply` fast (do periodic work in `ext_poll`). Extensions
run as **root**.

## 4. Capabilities provided by the core

The isolated process sources the core libraries (same implementations as core commands), so extensions can use:

- Variables: `PLATFORM_ID`, `PLATFORM_NAME`, `POLICY_LITTLE`, `POLICY_BIG`, `SCHED_HOME`, `SCHED_ROOT`,
  `STATE_DIR`, `CONF_DIR`, `LOG_DIR`, `LOG_FILE`, `SCHED_VERSION`, `SCHED_SYS`, `SCHED_PROC`, `SCHED_DEV`,
  `SCHED_EXT_ROOT`, `EXT_CONF_ROOT` (`$CONF_DIR/ext`), `EXT_STATE_ROOT` (`$STATE_DIR/ext`), `EXT_DIR`,
  `EXT_ID`, `EXT_NAME`, `EXT_KIND`, `EXT_API`, `EXT_VERSION`, `EXT_MIN_CORE`, `EXT_DESC`;
- Functions: `getprop`, `read_val`, `write_val`, `read_list`, `log`, `say`, `err`, `ensure_dirs`, `is_uint`,
  `ver_cmp`/`ver_ge`, `json_escape`, `guard_record`, `baseline_get`, `detect_cpu_clusters`, `find_gpu`,
  `load_platform`, `app_thread_is_nothread`, `reapply_current`, and other shared core library helpers;
- Platform/CPU/GPU detection is already loaded before `ext_apply`, `ext_poll`, `ext_cmd`, `ext_restore`,
  `ext_on_app_change`, `ext_detect`; `ext_json` / `ext_status` / `ext_interval` skip platform loading to keep
  `sched json` read-only and fast — call `load_platform` yourself if needed;
- The core exports `THREAD_IN_DAEMON=1` when polling from the daemon.

## 5. State files and JSON conventions

Status files for the `thread` / `mem` kinds live in `state/ext/<id>/` and keep the v1.2.2 file names so the
core's `sched json` and WebUI can read them directly:

- thread: `thread_active`, `thread_applied` (`tid|mask|comm`), `thread_sample` (header `total|target|ts`,
  then `tid|ticks|smooth|comm|role|up|usum|dn|lchg|spk`), `thread_obs`, `thread_compile`
  (`pkg|start|until|lowcnt`), `thread_engine` (`1/0` switch), `cpuset_baseline`;
- mem: `applied` (active result text), `vm_baseline` (`path|value` system defaults).

The `thread` / `mem` JSON objects in `sched json` are illustrated by `ext/thread/lib/thread_json.awk` and
`ext/mem/ext.sh` (`ext_json`). When the extension is missing or incompatible the core outputs
`"thread":null` / `"mem":null`. `sched json` also includes `"ext_api":1` and
`"extensions":[{id,kind,version,api,installed,compatible,sha256,reason?}]`.

## 6. Versioning and compatibility policy

- Within `EXT_API=1` only **optional** fields/functions may be added; existing semantics and call order stay stable.
  Optional functions are detected by the core;
- Breaking changes bump the `EXT_API` major version. The current core accepts only `EXT_API=1` and rejects/does
  not load mismatching extensions with a clear message;
- Extensions must declare `EXT_MIN_CORE`; if the core is older the extension is not loaded, and
  `sched ext list` / the WebUI shows the incompatibility reason;
- Official reference implementations correspond 1:1 to the extension zips in Releases and are public in this
  repository (`ext/thread/`, `ext/mem/`).

## 7. Quick start

```sh
# 1) Scaffold (creates ./fnn-ext-<id>/ext.conf and ext.sh with all required stubs and comments)
sched ext new myext
# 2) Edit EXT_NAME / EXT_KIND / EXT_DESC and ext.sh
# 3) Validate only (layout, fields, required functions, path safety, API/core version)
sched ext check ./fnn-ext-myext
# 4) Package as a plain extension zip (optional; just zip the directory)
cd ./fnn-ext-myext && zip -r ../Fnn-ext-myext-v1.0.0.zip . && cd ..
#    Official extensions use tools/build-ext.sh <id> (root ext.conf / ext.sh / lib / profiles)
# 5) Install / inspect / debug / remove (or pick the zip in the core WebUI Extension modules card)
sched ext install ./Fnn-ext-myext-v1.0.0.zip
sched ext list
sched ext api --json
sched ext remove myext
```

Minimal `ext.sh`:

```sh
#!/system/bin/sh
EXT_STATE_DIR="$EXT_STATE_ROOT/${EXT_ID:-myext}"
EXT_CONF_DIR="$EXT_CONF_ROOT/${EXT_ID:-myext}"

ext_apply() { mkdir -p "$EXT_STATE_DIR" "$EXT_CONF_DIR" 2>/dev/null; log "ext($EXT_ID): apply mode=$1"; return 0; }
ext_poll() { return 0; }
ext_status() { printf 'Extension %s: loaded\n' "$EXT_ID"; return 0; }
ext_json() { printf '{"id":"%s","ok":true}' "$EXT_ID"; }
ext_cmd() { [ "${1:-}" = "status" ] && { printf 'OK\n'; return 0; }; return 2; }
ext_restore() { rm -f "$EXT_STATE_DIR"/* 2>/dev/null; return 0; }
ext_on_app_change() { return 0; }
```

## 8. Security notes

- Extensions execute as **root** and can read/write device nodes and `/data/adb`; only install packages from
  sources you trust;
- Fnn runs no extension marketplace and does not verify authors; `sched ext install` validates package layout
  and API/core compatibility and records the zip's `sha256` in `state/ext/installed` for later verification
  (`sched ext list` shows it);
- Installation extracts to `/data/adb/fnn-ext/<id>/` and never writes `/data/adb/modules`, so the module list
  keeps showing only Fnn;
- Uninstalling the core keeps `/data/adb/fnn-ext` and user data by default for easy reinstall; delete both
  directories manually to remove everything.

## 9. Reference implementations and docs

- Thread extension: `ext/thread/` (`ext_apply` loads `profiles/<mode>.conf` → `thread_prepare` →
  `cpuset_sync` → `thread_sync_mode`; `ext_poll` → `thread_runtime_poll`; state in `state/ext/thread/`)
- Memory extension: `ext/mem/` (`ext_apply` loads `profiles/<mode>.conf` → migrate/create `vm_baseline` →
  `apply_mem`; `ext_restore` restores `vm_baseline`)
- Template: `tools/ext-template/`; packaging: `tools/build-ext.sh <id>`; repository: <https://github.com/hao553/Fnn>
