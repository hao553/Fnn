# Fnn 线程模块（thread 扩展）ext_json 输出：单个 JSON 对象（与核心 web.awk 的 thread 对象同构）
# 环境变量（由 ext/thread/ext.sh 设置）：
#   PS_THREAD_ACTIVE PS_THREAD_APPLIED PS_THREAD_SAMPLE PS_THREAD_COMPILE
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


BEGIN {
  print thread_json()
  exit 0
}
