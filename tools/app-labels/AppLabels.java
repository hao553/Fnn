package com.pfs;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.os.Looper;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.lang.reflect.Method;
import java.util.ArrayList;

/**
 * 通过 app_process 运行，批量用 PackageManager 取应用显示名（label）。
 * 用法: CLASSPATH=app-labels.jar app_process /system/bin com.pfs.AppLabels [包名...]
 *       不带参数时从 stdin 每行读一个包名。
 * 输出: 每行 "包名<TAB>应用名"；取不到名称时应用名留空。
 */
public final class AppLabels {
  public static void main(String[] args) {
    ArrayList<String> pkgs = new ArrayList<String>();
    try {
      if (args != null && args.length > 0) {
        for (String a : args) if (a != null && a.length() > 0) pkgs.add(a);
      } else {
        BufferedReader br = new BufferedReader(new InputStreamReader(System.in));
        String line;
        while ((line = br.readLine()) != null) {
          line = line.trim();
          if (line.length() > 0) pkgs.add(line);
        }
      }
    } catch (Throwable ignored) {}
    if (pkgs.isEmpty()) return;

    PackageManager pm = null;
    try {
      Class<?> at = Class.forName("android.app.ActivityThread");
      Object thread = null;
      try {
        Method cur = at.getDeclaredMethod("currentActivityThread");
        cur.setAccessible(true);
        thread = cur.invoke(null);
      } catch (Throwable ignored) {}
      if (thread == null) {
        try { Looper.prepareMainLooper(); } catch (Throwable ignored) {}
        Method sysMain = at.getDeclaredMethod("systemMain");
        sysMain.setAccessible(true);
        thread = sysMain.invoke(null);
      }
      Method getCtx = at.getDeclaredMethod("getSystemContext");
      getCtx.setAccessible(true);
      Context ctx = (Context) getCtx.invoke(thread);
      if (ctx != null) pm = ctx.getPackageManager();
    } catch (Throwable ignored) {}

    StringBuilder sb = new StringBuilder();
    for (String pkg : pkgs) {
      String label = "";
      if (pm != null) {
        try {
          ApplicationInfo ai = pm.getApplicationInfo(pkg, 0);
          if (ai != null) {
            if (ai.nonLocalizedLabel != null) label = ai.nonLocalizedLabel.toString();
            if (label.length() == 0) {
              CharSequence cs = pm.getApplicationLabel(ai);
              if (cs != null) label = cs.toString();
            }
          }
        } catch (Throwable ignored) {}
      }
      if (label == null) label = "";
      label = label.replace('\t', ' ').replace('\r', ' ').replace('\n', ' ').trim();
      sb.append(pkg).append('\t').append(label).append('\n');
    }
    System.out.print(sb.toString());
  }
}
