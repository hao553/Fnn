#!/system/bin/sh
# Magisk 安装钩子（由 Magisk 在刷入时执行）

ui_print "- Fnn 调度模块（已真机验证骁龙 4 Gen 1 / SM4375；覆盖骁龙 4 系 410 及以上全部型号与骁龙 6 系全部带 Gen 型号，其余未真机验证）"

set_perm_recursive "$MODPATH" 0 0 0755 0644
# webroot 的权限与 SELinux 上下文由 KernelSU / APatch 安装时自动设置
set_perm "$MODPATH/sched" 0 0 0755
set_perm "$MODPATH/daemon.sh" 0 0 0755
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755

ui_print "- 测试 / 新机型适配 / 问题反馈请联系：861741279@qq.com"
ui_print "- 安装完成，重启后生效"
ui_print "- 内置 WebUI：KernelSU / APatch 在模块页点「打开」即可操作（无需额外 App，支持简体中文 / English）"
ui_print "- 覆盖：CPU/GPU 频率、刷新率、触控采样率、轻量内存 vm 参数、按 App 自动切模式"
ui_print "- 游戏模式线程调度（实验性，默认关闭）：sched thread on 开启后按前台 App 线程占用自动选核（MAIN/RENDER 共享大核池，尖峰识别 + Unity 特征共享池）；固定规则仍优先（profiles/threads.conf）"
ui_print "- 支持 sched refresh off/on、sched touch off/on、sched app list/set/nothread/on/off、sched thread on/off（默认关闭内置线程调度，交给外部线程模块；勿与外部 CPU 频率调度同开）"
ui_print "- 开机默认进入 normal 模式，之后可用终端命令切换："
ui_print "    sh $MODPATH/sched status"
ui_print "    sh $MODPATH/sched mode gaming"
ui_print "    sh $MODPATH/sched refresh 120"
