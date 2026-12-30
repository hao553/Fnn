# Fnn WebUI 数据接口（单进程 awk 实现）
#
# 由 lib/web.sh 设置 PS_* 环境变量后调用：awk -f lib/web.awk
# 一次完成：读取状态文件 / 计算三套 profile 的频点结果 / 输出 JSON 单对象。
# 只读：不写任何文件。避免每次刷新启动上百个子进程（原实现约 470 次 fork）。

function trim(s) {
  gsub(/^[ \t\r]+/, "", s)
  gsub(/[ \t\r]+$/, "", s)
  return s
}

function jesc(s,   t) {
  t = s
  gsub(/\\/, "\\\\", t)
  gsub(/"/, "\\\"", t)
  gsub(/\t/, " ", t)
  gsub(/\r/, "", t)
  gsub(/\n/, " ", t)
  return t
}

function jstr(s) { return "\"" jesc(s) "\"" }

function isu(s) { return (s ~ /^[0-9]+$/) }

function jnum(s) {
  if (isu(s)) return sprintf("%.0f", s + 0)
  return "0"
}

function jbool(v) {
  return (v == "1" || v == "true" || v == "on" || v == "yes") ? "true" : "false"
}

function pctval(s,   p) {
  if (isu(s)) return s + 0
  p = s
  sub(/\..*$/, "", p)
  if (isu(p)) return p + 0
  return 0
}

function file_read(f,   line, out) {
  out = ""
  if ((getline line < f) > 0) {
    out = line
    while ((getline line < f) > 0) out = out "\n" line
  }
  close(f)
  return out
}

function file_val(f,   v) {
  v = ""
  if ((getline v < f) > 0) { }
  close(f)
  return trim(v)
}

function file_read_or(f, dflt,   v) {
  v = ""
  if ((getline v < f) > 0) { close(f); return trim(v) }
  close(f)
  return dflt
}

function nums(str, arr,   n, tmp, i, x) {
  n = 0
  gsub(/[\r\n\t]/, " ", str)
  split(str, tmp, " ")
  for (i = 1; i in tmp; i++) {
    x = tmp[i]
    if (x ~ /^[0-9]+$/) arr[++n] = x + 0
  }
  return n
}

function sort_num(a, n,   i, j, key) {
  for (i = 2; i <= n; i++) {
    key = a[i]
    j = i - 1
    while (j >= 1 && a[j] > key) {
      a[j + 1] = a[j]
      j--
    }
    a[j + 1] = key
  }
}

function arr_json(a, n,   i, out) {
  out = ""
  for (i = 1; i <= n; i++) out = out (i > 1 ? "," : "") sprintf("%.0f", a[i] + 0)
  return out
}

function pickp_up(a, n, lo, hi, pct,   t, best, i, v) {
  t = lo + (hi - lo) * pct / 100
  best = ""
  for (i = 1; i <= n; i++) {
    v = a[i] + 0
    if (v >= t - 0.5 && (best == "" || v < best)) best = v
  }
  return best
}

function pickp_down(a, n, lo, hi, pct,   t, best, i, v) {
  t = lo + (hi - lo) * pct / 100
  best = ""
  for (i = 1; i <= n; i++) {
    v = a[i] + 0
    if (v <= t + 0.5 && (best == "" || v > best)) best = v
  }
  return best
}

# 不低于目标的最小可用档
function picku_up(a, n, target,   best, i, v) {
  best = ""
  for (i = 1; i <= n; i++) {
    v = a[i] + 0
    if (v >= target && (best == "" || v < best)) best = v
  }
  return best
}

# 不高于目标的最大可用档；目标低于全部频点时取最低档
function picku_down(a, n, target,   best, lo, i, v) {
  best = ""
  lo = ""
  for (i = 1; i <= n; i++) {
    v = a[i] + 0
    if (v <= target && (best == "" || v > best)) best = v
    if (lo == "" || v < lo) lo = v
  }
  if (best == "") best = lo
  return best
}

# 与 cpu.sh 的 pick_governor / gpu.sh 的 pick_gpu_governor 保持同样的候选顺序
function pick_gov(want, avail, isgpu,   s, A, n, i, j, C, cand, nc) {
  s = avail
  gsub(/[\r\n\t]/, " ", s)
  gsub(/[ ]+/, " ", s)
  if (substr(s, 1, 1) == " ") s = substr(s, 2)
  if (s != "" && substr(s, length(s), 1) == " ") s = substr(s, 1, length(s) - 1)
  if (s == "") return want
  n = split(s, A, " ")
  if (isgpu) cand = want " msm-adreno-tz simple_ondemand performance powersave"
  else cand = want " schedutil interactive conservative ondemand performance powersave"
  nc = split(cand, C, " ")
  for (i = 1; i <= nc; i++) {
    if (C[i] == "") continue
    for (j = 1; j <= n; j++) if (A[j] == C[i]) return C[i]
  }
  return A[1]
}

# ---------------- CPU 集群 ----------------
function load_cpu(tag, dir,   s, tmp, n, i, lo, hi) {
  CPU_EXISTS[tag] = 0
  CPU_DIR[tag] = ""; CPU_GOV[tag] = ""; CPU_GOVS[tag] = ""
  CPU_LIVE_MIN[tag] = ""; CPU_LIVE_MAX[tag] = ""
  CPU_RLO[tag] = "0"; CPU_RHI[tag] = "0"
  CPU_LO[tag] = ""; CPU_HI[tag] = ""; CPU_CI_LO[tag] = ""; CPU_CI_HI[tag] = ""
  CPU_N[tag] = 0
  if (dir == "") return
  CPU_EXISTS[tag] = 1
  CPU_DIR[tag] = dir
  CPU_GOV[tag] = file_val(dir "/scaling_governor")
  CPU_GOVS[tag] = file_read(dir "/scaling_available_governors")
  CPU_LIVE_MIN[tag] = file_val(dir "/scaling_min_freq")
  CPU_LIVE_MAX[tag] = file_val(dir "/scaling_max_freq")
  CPU_RLO[tag] = file_val(dir "/cpuinfo_min_freq"); if (!isu(CPU_RLO[tag])) CPU_RLO[tag] = "0"
  CPU_RHI[tag] = file_val(dir "/cpuinfo_max_freq"); if (!isu(CPU_RHI[tag])) CPU_RHI[tag] = "0"
  CPU_CI_LO[tag] = file_val(dir "/cpuinfo_min_freq"); if (!isu(CPU_CI_LO[tag])) CPU_CI_LO[tag] = ""
  CPU_CI_HI[tag] = file_val(dir "/cpuinfo_max_freq"); if (!isu(CPU_CI_HI[tag])) CPU_CI_HI[tag] = ""

  lo = CPU_CI_LO[tag]
  if (lo == "") { lo = file_val(dir "/scaling_min_freq"); if (!isu(lo)) lo = "" }
  hi = CPU_CI_HI[tag]
  if (hi == "") { hi = file_val(dir "/scaling_max_freq"); if (!isu(hi)) hi = "" }
  if (lo == "" || hi == "") return
  CPU_LO[tag] = lo + 0
  CPU_HI[tag] = hi + 0
  s = file_read(dir "/scaling_available_frequencies")
  n = nums(s, tmp)
  if (n == 0) { tmp[1] = lo + 0; tmp[2] = hi + 0; n = 2 }
  for (i = 1; i <= n; i++) CPU_F[tag "_" i] = tmp[i]
  CPU_N[tag] = n
}

function cpu_pick(tag, pct, dir,   n, lo, hi, t, best, i, v) {
  n = CPU_N[tag]
  if (n <= 0) return ""
  lo = CPU_LO[tag]
  hi = CPU_HI[tag]
  t = lo + (hi - lo) * pct / 100
  best = ""
  for (i = 1; i <= n; i++) {
    v = CPU_F[tag "_" i] + 0
    if (dir == "up") {
      if (v >= t - 0.5 && (best == "" || v < best)) best = v
    } else {
      if (v <= t + 0.5 && (best == "" || v > best)) best = v
    }
  }
  return best
}

function cpu_live_json(tag,   gov, mn, mx) {
  if (!CPU_EXISTS[tag]) return "{\"dir\":\"\",\"governor\":\"\",\"min\":0,\"max\":0,\"range\":[0,0]}"
  return "{\"dir\":" jstr(CPU_DIR[tag]) \
    ",\"governor\":" jstr(CPU_GOV[tag]) \
    ",\"min\":" jnum(CPU_LIVE_MIN[tag]) \
    ",\"max\":" jnum(CPU_LIVE_MAX[tag]) \
    ",\"range\":[" jnum(CPU_RLO[tag]) "," jnum(CPU_RHI[tag]) "]}"
}

# ---------------- GPU ----------------
function load_gpu(   dev, base, s, tmp, n, i) {
  GPU_EXISTS = 0
  GPU_OK = 0
  GPU_N = 0
  GPU_GOV = ""; GPU_GOVS = ""
  GPU_LIVE_MIN = ""; GPU_LIVE_MAX = ""
  GPU_BOOST_CUR = ""; GPU_FORCE_CUR = ""
  dev = ENVIRON["PS_GPU_DEV"]
  base = ENVIRON["PS_GPU_BASE"]
  if (dev == "") return
  GPU_EXISTS = 1
  GPU_GOV = file_val(dev "/governor")
  GPU_GOVS = file_read(dev "/available_governors")
  GPU_LIVE_MIN = file_val(dev "/min_freq")
  GPU_LIVE_MAX = file_val(dev "/max_freq")
  s = file_read(dev "/available_frequencies")
  if (s == "") { if (base != "") s = file_read(base "/gpu_available_frequencies") }
  if (s == "") { s = file_val(dev "/min_freq") " " file_val(dev "/max_freq") }
  n = nums(s, tmp)
  sort_num(tmp, n)
  for (i = 1; i <= n; i++) GPU_F[i] = tmp[i]
  GPU_N = n
  if (n > 0) GPU_OK = 1
  GPU_BOOST_CUR = file_val(dev "/adrenoboost")
  if (GPU_BOOST_CUR == "" && base != "") GPU_BOOST_CUR = file_val(base "/adrenoboost")
  if (base != "") GPU_FORCE_CUR = file_val(base "/force_clk_on")
}

function gpu_live_json(   rlo, rhi) {
  if (!GPU_EXISTS) return "{\"governor\":\"\",\"min\":0,\"max\":0,\"available\":[],\"range\":[0,0],\"adrenoboost\":\"\",\"force_clk\":\"\"}"
  if (GPU_N > 0) { rlo = sprintf("%.0f", GPU_F[1] + 0); rhi = sprintf("%.0f", GPU_F[GPU_N] + 0) }
  else { rlo = "0"; rhi = "0" }
  return "{\"governor\":" jstr(GPU_GOV) \
    ",\"min\":" jnum(GPU_LIVE_MIN) \
    ",\"max\":" jnum(GPU_LIVE_MAX) \
    ",\"available\":[" arr_json(GPU_F, GPU_N) "]" \
    ",\"range\":[" rlo "," rhi "]" \
    ",\"adrenoboost\":" jstr(GPU_BOOST_CUR) \
    ",\"force_clk\":" jstr(GPU_FORCE_CUR) "}"
}

# ---------------- profile ----------------
function prof_clear() {
  P_LITTLE_GOV = "schedutil"; P_LITTLE_MIN_PCT = "15"; P_LITTLE_MAX_PCT = "70"
  P_BIG_GOV = "schedutil"; P_BIG_MIN_PCT = "20"; P_BIG_MAX_PCT = "75"
  P_UP = ""; P_DOWN = ""; P_HISPEED = ""; P_BOOST = ""
  P_GPU_GOV = "msm-adreno-tz"; P_GPU_MIN_PCT = "0"; P_GPU_MAX_PCT = "55"
  P_GPU_MIN_MHZ = ""; P_GPU_MAX_MHZ = ""
  P_BOOST_RAW = "0"; P_FORCE = "0"
  P_REFRESH = "max"; P_TOUCH = "normal"; P_BTIMEOUT = "0"
  P_VM_SWAPPINESS = ""; P_VM_DIRTY_RATIO = ""; P_VM_DIRTY_BG = ""
  P_VM_WRITEBACK = ""; P_VM_EXPIRE = ""; P_VM_VFS = ""
  P_CPUSET_ON = "0"
  P_CPUSET_TOP = ""; P_CPUSET_UI = ""; P_CPUSET_FG = ""
  P_CPUSET_BG = ""; P_CPUSET_SBG = ""; P_CPUSET_RES = ""
  split("", PC)
}

function prof_parse_file(f,   line, i, k, v, c1, c2) {
  if (f == "") return
  while ((getline line < f) > 0) {
    sub(/\r$/, "", line)
    if (line ~ /^[ \t]*$/ || line ~ /^[ \t]*#/) continue
    i = index(line, "=")
    if (i == 0) continue
    k = trim(substr(line, 1, i - 1))
    v = trim(substr(line, i + 1))
    if (length(v) >= 2) {
      c1 = substr(v, 1, 1); c2 = substr(v, length(v), 1)
      if ((c1 == "\"" && c2 == "\"") || (c1 == "'" && c2 == "'")) v = substr(v, 2, length(v) - 2)
    }
    PC[k] = v
  }
  close(f)
}

function prof_load(mode) {
  prof_clear()
  prof_parse_file(ENVIRON["PS_PROFILES"] "/" mode ".conf")
  # v2.0：线程 / 内存扩展的参数来自扩展 profiles 与 conf/ext 用户覆盖
  if (ENVIRON["PS_THREAD_PROFILE_DIR"] != "") prof_parse_file(ENVIRON["PS_THREAD_PROFILE_DIR"] "/" mode ".conf")
  if (ENVIRON["PS_THREAD_CONF_DIR"] != "") prof_parse_file(ENVIRON["PS_THREAD_CONF_DIR"] "/" mode ".conf")
  if (ENVIRON["PS_MEM_PROFILE_DIR"] != "") prof_parse_file(ENVIRON["PS_MEM_PROFILE_DIR"] "/" mode ".conf")
  if (ENVIRON["PS_MEM_CONF_DIR"] != "") prof_parse_file(ENVIRON["PS_MEM_CONF_DIR"] "/" mode ".conf")

  if ("LITTLE_GOVERNOR" in PC) P_LITTLE_GOV = PC["LITTLE_GOVERNOR"]
  if ("LITTLE_MIN_PCT" in PC) P_LITTLE_MIN_PCT = PC["LITTLE_MIN_PCT"]
  if ("LITTLE_MAX_PCT" in PC) P_LITTLE_MAX_PCT = PC["LITTLE_MAX_PCT"]
  if ("BIG_GOVERNOR" in PC) P_BIG_GOV = PC["BIG_GOVERNOR"]
  if ("BIG_MIN_PCT" in PC) P_BIG_MIN_PCT = PC["BIG_MIN_PCT"]
  if ("BIG_MAX_PCT" in PC) P_BIG_MAX_PCT = PC["BIG_MAX_PCT"]
  if ("SCHEDUTIL_UP_LIMIT_US" in PC) P_UP = PC["SCHEDUTIL_UP_LIMIT_US"]
  if ("SCHEDUTIL_DOWN_LIMIT_US" in PC) P_DOWN = PC["SCHEDUTIL_DOWN_LIMIT_US"]
  if ("SCHEDUTIL_HISPEED_PCT" in PC) P_HISPEED = PC["SCHEDUTIL_HISPEED_PCT"]
  if ("SCHEDUTIL_BOOST" in PC) P_BOOST = PC["SCHEDUTIL_BOOST"]
  if ("GPU_GOVERNOR" in PC) P_GPU_GOV = PC["GPU_GOVERNOR"]
  if ("GPU_MIN_PCT" in PC) P_GPU_MIN_PCT = PC["GPU_MIN_PCT"]
  if ("GPU_MAX_PCT" in PC) P_GPU_MAX_PCT = PC["GPU_MAX_PCT"]
  if ("GPU_MIN_MHZ" in PC) P_GPU_MIN_MHZ = PC["GPU_MIN_MHZ"]
  if ("GPU_MAX_MHZ" in PC) P_GPU_MAX_MHZ = PC["GPU_MAX_MHZ"]
  if ("ADRENOBOOST" in PC) P_BOOST_RAW = PC["ADRENOBOOST"]
  if ("GPU_FORCE_ON" in PC) P_FORCE = PC["GPU_FORCE_ON"]
  if ("REFRESH" in PC) P_REFRESH = PC["REFRESH"]
  if ("TOUCH" in PC) P_TOUCH = PC["TOUCH"]
  if ("BENCHMARK_TIMEOUT" in PC) P_BTIMEOUT = PC["BENCHMARK_TIMEOUT"]
  if ("VM_SWAPPINESS" in PC) P_VM_SWAPPINESS = PC["VM_SWAPPINESS"]
  if ("VM_DIRTY_RATIO" in PC) P_VM_DIRTY_RATIO = PC["VM_DIRTY_RATIO"]
  if ("VM_DIRTY_BACKGROUND_RATIO" in PC) P_VM_DIRTY_BG = PC["VM_DIRTY_BACKGROUND_RATIO"]
  if ("VM_DIRTY_WRITEBACK_CENTISECS" in PC) P_VM_WRITEBACK = PC["VM_DIRTY_WRITEBACK_CENTISECS"]
  if ("VM_DIRTY_EXPIRE_CENTISECS" in PC) P_VM_EXPIRE = PC["VM_DIRTY_EXPIRE_CENTISECS"]
  if ("VM_VFS_CACHE_PRESSURE" in PC) P_VM_VFS = PC["VM_VFS_CACHE_PRESSURE"]
  if ("CPUSET_ENABLED" in PC) P_CPUSET_ON = PC["CPUSET_ENABLED"]
  if ("CPUSET_TOP_APP" in PC) P_CPUSET_TOP = PC["CPUSET_TOP_APP"]
  if ("CPUSET_UI" in PC) P_CPUSET_UI = PC["CPUSET_UI"]
  if ("CPUSET_FOREGROUND" in PC) P_CPUSET_FG = PC["CPUSET_FOREGROUND"]
  if ("CPUSET_BACKGROUND" in PC) P_CPUSET_BG = PC["CPUSET_BACKGROUND"]
  if ("CPUSET_SYSTEM_BACKGROUND" in PC) P_CPUSET_SBG = PC["CPUSET_SYSTEM_BACKGROUND"]
  if ("CPUSET_RESTRICTED" in PC) P_CPUSET_RES = PC["CPUSET_RESTRICTED"]
}

function cpu_plan(tag, govWanted, minPct, maxPct,   gov, mn, mx, hf, up, dn, bo) {
  gov = ""; mn = ""; mx = ""; hf = 0; up = ""; dn = ""; bo = ""
  if (CPU_EXISTS[tag]) {
    gov = pick_gov(govWanted, CPU_GOVS[tag], 0)
    mn = cpu_pick(tag, pctval(minPct), "up")
    mx = cpu_pick(tag, pctval(maxPct), "down")
    if (mn == "") mn = CPU_CI_LO[tag]
    if (mx == "") mx = CPU_CI_HI[tag]
    if (mn != "" && mx != "" && mn + 0 > mx + 0) mn = mx
    up = P_UP; dn = P_DOWN; bo = P_BOOST
    if (P_HISPEED != "") {
      hf = cpu_pick(tag, pctval(P_HISPEED), "up")
      if (!isu(hf)) hf = 0
    }
  }
  return gov "|" mn "|" mx "|" up "|" dn "|" hf "|" bo
}

function prof_eval(   lo, hi, mn, mx, hf, m, t, arr, n, i, parts, p) {
  PG_GOV = ""; PG_MIN = ""; PG_MAX = ""; PG_BOOST = ""
  PG_FORCE = jbool(P_FORCE)

  p = cpu_plan("L", P_LITTLE_GOV, P_LITTLE_MIN_PCT, P_LITTLE_MAX_PCT)
  split(p, parts, "|")
  PL_GOV = parts[1]; PL_MIN = parts[2]; PL_MAX = parts[3]
  PL_UP = parts[4]; PL_DOWN = parts[5]; PL_HF = parts[6]; PL_BOOST = parts[7]

  p = cpu_plan("B", P_BIG_GOV, P_BIG_MIN_PCT, P_BIG_MAX_PCT)
  split(p, parts, "|")
  PB_GOV = parts[1]; PB_MIN = parts[2]; PB_MAX = parts[3]
  PB_UP = parts[4]; PB_DOWN = parts[5]; PB_HF = parts[6]; PB_BOOST = parts[7]

  if (GPU_OK) {
    PG_GOV = pick_gov(P_GPU_GOV, GPU_GOVS, 1)
    n = GPU_N
    for (i = 1; i <= n; i++) arr[i] = GPU_F[i]
    lo = arr[1]; hi = arr[n]
    mn = pickp_up(arr, n, lo, hi, pctval(P_GPU_MIN_PCT))
    mx = pickp_down(arr, n, lo, hi, pctval(P_GPU_MAX_PCT))
    if (mn == "") mn = lo
    if (mx == "") mx = hi
    if (isu(P_GPU_MIN_MHZ) && P_GPU_MIN_MHZ + 0 > 0) {
      t = (P_GPU_MIN_MHZ + 0) * 1000000
      m = picku_up(arr, n, t)
      if (m == "") m = hi
      mn = m
    }
    if (isu(P_GPU_MAX_MHZ) && P_GPU_MAX_MHZ + 0 > 0) {
      t = (P_GPU_MAX_MHZ + 0) * 1000000
      m = picku_down(arr, n, t)
      if (m != "") mx = m
    }
    if (mn + 0 > mx + 0) mn = mx
    PG_MIN = mn
    PG_MAX = mx
    PG_BOOST = P_BOOST_RAW
  }
}

function cpu_plan_json(gov, mn, mx, up, dn, hf, bo) {
  return "{\"governor\":" jstr(gov) ",\"min\":" jnum(mn) ",\"max\":" jnum(mx) \
    ",\"up_limit\":" jstr(up) ",\"down_limit\":" jstr(dn) \
    ",\"hispeed\":" jnum(hf) ",\"boost\":" jstr(bo) "}"
}

function mode_json(mode, label,   s) {
  prof_load(mode)
  prof_eval()
  s = "{\"label\":" jstr(label) ","
  s = s "\"little\":" cpu_plan_json(PL_GOV, PL_MIN, PL_MAX, PL_UP, PL_DOWN, PL_HF, PL_BOOST) ","
  s = s "\"big\":" cpu_plan_json(PB_GOV, PB_MIN, PB_MAX, PB_UP, PB_DOWN, PB_HF, PB_BOOST) ","
  s = s "\"gpu\":{\"governor\":" jstr(PG_GOV) ",\"min\":" jnum(PG_MIN) ",\"max\":" jnum(PG_MAX) \
      ",\"adrenoboost\":" jstr(PG_BOOST) ",\"force_on\":" PG_FORCE "},"
  s = s "\"refresh\":" jstr(P_REFRESH) ",\"touch\":" jstr(P_TOUCH) ","
  s = s "\"vm\":[" jstr(P_VM_SWAPPINESS) "," jstr(P_VM_DIRTY_RATIO) "," jstr(P_VM_DIRTY_BG) "," \
      jstr(P_VM_WRITEBACK) "," jstr(P_VM_EXPIRE) "," jstr(P_VM_VFS) "],"
  s = s "\"benchmark_timeout\":" jnum(P_BTIMEOUT) ","
  s = s "\"cpuset\":{\"enabled\":" (P_CPUSET_ON == "1" ? "true" : "false") \
      ",\"top_app\":" jstr(P_CPUSET_TOP) ",\"ui\":" jstr(P_CPUSET_UI) \
      ",\"foreground\":" jstr(P_CPUSET_FG) ",\"background\":" jstr(P_CPUSET_BG) \
      ",\"system_background\":" jstr(P_CPUSET_SBG) ",\"restricted\":" jstr(P_CPUSET_RES) "}}"
  return jstr(mode) ":" s
}


# ---------------- 线程规则 ----------------
function thread_json(   marker, rf, line, n, apps, i, lhs, pkg, out, ac, applied, cr, trimline, mode, target, sf, parts, np, cf, cl, cparts, cp) {
  marker = ENVIRON["PS_THREAD_ACTIVE"]
  rf = ""; mode = ""; target = ""
  if (marker != "") {
    if ((getline line < marker) > 0) {
      line = trim(line)
      if (line ~ /^auto\|/) {
        mode = "auto"
        rf = line
        sub(/^auto\|/, "", rf)
        np = split(rf, parts, "|")
        rf = parts[1]
        if (rf == "-") rf = ""
      } else if (line ~ /^rules\|/) {
        mode = "rules"
        rf = line
        sub(/^rules\|/, "", rf)
      } else if (line != "") {
        mode = "rules"
        rf = line
      }
    }
    close(marker)
  }
  if (mode == "auto") {
    sf = ENVIRON["PS_THREAD_SAMPLE"]
    if (sf != "" && (getline line < sf) > 0) {
      np = split(line, parts, "|")
      if (np >= 2 && parts[2] ~ /^[A-Za-z0-9_.]+$/) target = parts[2]
    }
    if (sf != "") close(sf)
  }
  n = 0; apps = ""; applied = 0
  if (rf != "") {
    while ((getline line < rf) > 0) {
      sub(/\r$/, "", line)
      line = trim(line)
      if (line == "" || line ~ /^#/) continue
      i = index(line, "=")
      if (i <= 1) continue
      lhs = trim(substr(line, 1, i - 1))
      if (lhs !~ /^[A-Za-z0-9_.]+(\{[A-Za-z0-9_ *?:${}-]+\})?$/) continue
      pkg = lhs
      sub(/\{.*$/, "", pkg)
      if (pkg == "") continue
      n++
      if (!(pkg in TH_APP_SEEN)) { TH_APP_SEEN[pkg] = 1; apps = apps (apps == "" ? "" : ",") jstr(pkg) }
    }
    close(rf)
  }
  if (mode != "") {
    while ((getline line < ENVIRON["PS_THREAD_APPLIED"]) > 0) {
      if (line != "") applied++
    }
    close(ENVIRON["PS_THREAD_APPLIED"])
  }
  cp = "null"
  cf = ENVIRON["PS_THREAD_COMPILE"]
  if (cf != "") {
    if ((getline cl < cf) > 0) {
      split(cl, cparts, "|")
      if (cparts[1] ~ /^[A-Za-z0-9_.]+$/ && cparts[3] ~ /^[0-9]+$/) {
        cp = "{\"pkg\":" jstr(cparts[1]) ",\"until\":" cparts[3] ",\"low\":" (cparts[4] ~ /^[0-9]+$/ ? cparts[4] : "0") ",\"src\":\"" (cparts[5] == "auto" ? "auto" : "manual") "\"}"
      }
    }
    close(cf)
  }
  return "{\"enabled\":" (mode != "" ? "true" : "false") \
    ",\"mode\":" jstr(mode) ",\"path\":" jstr(rf) ",\"rules\":" n \
    ",\"apps\":[" apps "],\"applied\":" applied ",\"target\":" jstr(target) ",\"compile\":" cp "}"
}

# ---------------- 显示模式 / 应用规则 / 日志 ----------------
function modes_json(   s, lines, n, i, a, out) {
  s = file_read(ENVIRON["PS_STATE"] "/display_modes")
  if (s == "") s = ENVIRON["PS_MODES"]
  out = ""
  if (s == "") return out
  n = split(s, lines, "\n")
  for (i = 1; i <= n; i++) {
    split(trim(lines[i]), a, /[ \t]+/)
    if (a[1] ~ /^[0-9]+$/ && a[2] ~ /^[0-9]+(\.[0-9]+)?$/) {
      out = out (out == "" ? "" : ",") "[" a[1] "," a[2] "]"
    }
  }
  return out
}

function apps_json(   f, line, a, pkg, mode, nt, out) {
  out = ""
  f = ENVIRON["PS_APPS"]
  while ((getline line < f) > 0) {
    sub(/\r$/, "", line)
    if (line ~ /^[ \t]*$/ || line ~ /^[ \t]*#/) continue
    if (index(line, "|") == 0) continue
    split(line, a, "|")
    pkg = trim(a[1])
    mode = trim(a[2])
    nt = trim(a[3])
    if (pkg == "" || pkg ~ /^#/) continue
    if (mode != "normal" && mode != "gaming" && mode != "benchmark" && mode != "powersave") continue
    out = out (out == "" ? "" : ",") "{\"pkg\":" jstr(pkg) ",\"mode\":" jstr(mode) (nt == "nothread" ? ",\"nothread\":true" : "") "}"
  }
  close(f)
  return out
}

function installed_json(   f, line, out) {
  out = ""
  f = ENVIRON["PS_INSTALLED"]
  while ((getline line < f) > 0) {
    sub(/\r$/, "", line)
    if (line ~ /^[A-Za-z0-9_.]+$/) {
      out = out (out == "" ? "" : ",") jstr(line)
    }
  }
  close(f)
  return out
}

function labels_json(   f, line, tab, pkg, label, out, i) {
  out = ""
  f = ENVIRON["PS_LABELS"]
  if (f == "") return out
  while ((getline line < f) > 0) {
    sub(/\r$/, "", line)
    tab = index(line, "\t")
    if (tab <= 1) continue
    pkg = trim(substr(line, 1, tab - 1))
    label = trim(substr(line, tab + 1))
    if (pkg !~ /^[A-Za-z0-9_.]+$/ || label == "") continue
    if (!(pkg in LBL_SEEN)) { LBL_SEEN[pkg] = 1; LBL_N++; LBL_ORDER[LBL_N] = pkg }
    LBL_VAL[pkg] = label
  }
  close(f)
  for (i = 1; i <= LBL_N; i++) {
    pkg = LBL_ORDER[i]
    out = out (out == "" ? "" : ",") jstr(pkg) ":" jstr(LBL_VAL[pkg])
  }
  return out
}

function log_json(   s, lines, n, i, out) {
  s = ENVIRON["PS_LOGTAIL"]
  out = ""
  if (s == "") return out
  n = split(s, lines, "\n")
  for (i = 1; i <= n; i++) {
    if (lines[i] == "") continue
    out = out (out == "" ? "" : ",") jstr(lines[i])
  }
  return out
}

function ext_json(   s, items, n, i, a, out) {
  s = ENVIRON["PS_EXT_META"]; out = ""
  if (s == "") return out
  n = split(s, items, ";")
  for (i = 1; i <= n; i++) {
    if (items[i] == "") continue
    split(items[i], a, "|")
    if (a[1] == "") continue
    out = out (out == "" ? "" : ",") "{\"id\":" jstr(a[1]) ",\"kind\":" jstr(a[2]) \
      ",\"version\":" jstr(a[3]) ",\"api\":" jnum(a[4]) \
      ",\"installed\":true,\"compatible\":" (a[5] == "1" ? "true" : "false") \
      ",\"sha256\":" jstr(a[6]) (a[5] == "1" ? "" : ",\"reason\":" jstr(a[7])) "}"
  }
  return out
}

BEGIN {
  ST = ENVIRON["PS_STATE"]
  PROC = ENVIRON["PS_PROC"]

  load_cpu("L", ENVIRON["PS_LITTLE"])
  load_cpu("B", ENVIRON["PS_BIG"])
  load_gpu()

  # 状态文件（只读）
  applied = file_val(ST "/mode_applied")
  target = file_val(ST "/mode_target")
  initialized = (applied != "")

  dp = ENVIRON["PS_DPID"]
  daemon_running = (ENVIRON["PS_DAEMON"] == "1")

  dl = file_val(ST "/benchmark_deadline")
  if (isu(dl)) {
    left = dl + 0 - (ENVIRON["PS_NOW"] + 0)
    if (left < 0) left = 0
    bench = sprintf("%.0f", left)
  } else {
    bench = "-1"
  }

  fg = file_val(ST "/app_fg")

  ref_ov = file_val(ST "/refresh_override")
  touch_ov = file_val(ST "/touch_override")
  app_val = file_read_or(ST "/app_auto", ENVIRON["PS_APP_ON"])
  thread_val = file_read_or(ST "/ext/thread/thread_engine", ENVIRON["PS_THREAD_ON"])
  app_active = file_val(ST "/app_active")
  app_return = file_val(ST "/app_return_mode")
  app_skip = file_val(ST "/app_skip")

  ref_on = (ENVIRON["PS_REF_ON"] == "1" && ref_ov != "off") ? 1 : 0
  touch_on = (ENVIRON["PS_TOUCH_ON"] == "1" && touch_ov != "off") ? 1 : 0
  guard_on = (ENVIRON["PS_GUARD"] == "1") ? 1 : 0
  glock = (ENVIRON["PS_GLOCK"] == "1") ? 1 : 0

  # summary.txt（只取三行展示值）
  SUM_REFRESH = ""; SUM_TOUCH = ""; SUM_MEM = ""
  sf = ST "/summary.txt"
  while ((getline line < sf) > 0) {
    sub(/\r$/, "", line)
    if (line ~ /^刷新率: /) SUM_REFRESH = substr(line, length("刷新率: ") + 1)
    else if (line ~ /^触控采样率: /) SUM_TOUCH = substr(line, length("触控采样率: ") + 1)
    else if (line ~ /^内存调度: /) SUM_MEM = substr(line, length("内存调度: ") + 1)
  }
  close(sf)

  # meminfo
  mt = ""; ma = ""; mf = ""
  memf = PROC "/meminfo"
  while ((getline line < memf) > 0) {
    split(line, a, /[ \t]+/)
    if (a[1] == "MemTotal:") mt = a[2]
    else if (a[1] == "MemAvailable:") ma = a[2]
    else if (a[1] == "MemFree:") mf = a[2]
  }
  close(memf)
  if (ma == "") ma = mf
  if (!isu(ma)) ma = "0"
  if (!isu(mt)) mt = "0"
  total_gib = int(mt / 1048576) "." int(((mt % 1048576) * 10) / 1048576)
  if (mt + 0 > 0) cap_gb = int((mt + 524288) / 1048576)
  else cap_gb = 0

  # 当前 vm 值
  vmcur = ""
  split("swappiness dirty_ratio dirty_background_ratio dirty_writeback_centisecs dirty_expire_centisecs vfs_cache_pressure", KN, " ")
  for (i = 1; i <= 6; i++) {
    vmcur = vmcur (i > 1 ? "," : "") jstr(KN[i]) ":" jstr(file_val(PROC "/sys/vm/" KN[i]))
  }

  print "{"
  print "\"ok\":true,\"version\":" jstr(ENVIRON["PS_VER"]) ","
  print "\"ext_api\":" jnum(ENVIRON["PS_EXT_API"]) ",\"extensions\":[" ext_json() "],"
  print "\"platform\":{\"id\":" jstr(ENVIRON["PS_PLATFORM_ID"]) ",\"name\":" jstr(ENVIRON["PS_PLATFORM_NAME"]) "},"
  print "\"device\":{\"model\":" jstr(ENVIRON["PS_MODEL"]) ",\"brand\":" jstr(ENVIRON["PS_BRAND"]) "},"
  print "\"state\":{\"initialized\":" jbool(initialized) \
    ",\"mode_target\":" jstr(target) \
    ",\"mode_applied\":" jstr(applied) \
    ",\"daemon_running\":" jbool(daemon_running) \
    ",\"daemon_pid\":" jstr(dp) \
    ",\"bench_remaining\":" bench \
    ",\"foreground\":" jstr(fg) \
    ",\"app_auto\":" jbool(app_val) \
    ",\"app_active\":" jstr(app_active) \
    ",\"app_return\":" jstr(app_return) \
    ",\"app_skip\":" jstr(app_skip) "},"
  print "\"switches\":{\"refresh\":" jbool(ref_on) ",\"touch\":" jbool(touch_on) \
    ",\"app\":" jbool(app_val) ",\"thread\":" jbool(thread_val) \
    ",\"guard\":" jbool(guard_on) ",\"guard_lock_freq\":" jbool(glock) "},"
  print "\"refresh\":{\"override\":" jstr(ref_ov) ",\"applied\":" jstr(SUM_REFRESH) ",\"modes\":[" modes_json() "]},"
  print "\"touch\":{\"override\":" jstr(touch_ov) ",\"applied\":" jstr(SUM_TOUCH) \
    ",\"hits\":" jnum(ENVIRON["PS_HITS"]) ",\"candidates\":" jnum(ENVIRON["PS_CANDS"]) "},"
  if (ENVIRON["PS_EXT_HAS_MEM"] == "1") {
    print "\"mem\":{\"total_kb\":" jnum(mt) ",\"available_kb\":" jnum(ma) \
      ",\"total_gib\":" jstr(total_gib) ",\"capacity_gb\":" jnum(cap_gb) \
      ",\"vendor\":" jstr(ENVIRON["PS_VENDOR"]) ",\"zram\":" jstr(ENVIRON["PS_ZRAM"]) \
      ",\"applied\":" jstr(SUM_MEM) ",\"current\":{" vmcur "}},"
  } else {
    print "\"mem\":null,"
  }
  croot = ENVIRON["PS_CPUSET"]
  cset = ""
  if (croot != "") {
    split("top-app ui foreground background system-background restricted", CGS, " ")
    for (i = 1; i <= 6; i++) {
      v = file_val(croot "/" CGS[i] "/cpus")
      if (v != "") cset = cset (cset == "" ? "" : ",") jstr(CGS[i]) ":" jstr(v)
    }
  }
  print "\"cpuset\":{" cset "},"
  if (ENVIRON["PS_EXT_HAS_THREAD"] == "1") {
    print "\"thread\":" thread_json() ","
  } else {
    print "\"thread\":null,"
  }
  print "\"cpu\":{\"little\":" cpu_live_json("L") ",\"big\":" cpu_live_json("B") ",\"gpu\":" gpu_live_json() "},"
  print "\"profiles\":{" mode_json("normal", "普通") "," mode_json("gaming", "游戏") "," mode_json("benchmark", "跑分") "," mode_json("powersave", "省电") "},"
  print "\"apps\":[" apps_json() "],"
  print "\"installed\":[" installed_json() "],"
  print "\"labels\":{" labels_json() "},"
  print "\"installed_at\":" jnum(ENVIRON["PS_INSTALLED_TS"]) ","
  print "\"log_tail\":[" log_json() "]"
  print "}"
  exit 0
}
