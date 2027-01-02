#!/system/bin/sh
# Magisk 安装钩子（由 Magisk 在刷入时执行）

ui_print "- Fnn 调度模块 v2.2（核心）：CPU/GPU 调频、刷新率、触控、应用独立模式、扩展接口"
ui_print "- 已真机验证骁龙 4 Gen 1 / SM4375；覆盖骁龙 4 系 410 及以上、骁龙 6 系全部带 Gen 型号与 610 起经典数字型号（其余未真机验证）"

set_perm_recursive "$MODPATH" 0 0 0755 0644
# webroot 的权限与 SELinux 上下文由 KernelSU / APatch 安装时自动设置
set_perm "$MODPATH/sched" 0 0 0755
set_perm "$MODPATH/daemon.sh" 0 0 0755
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755

ui_print "- 线程调度与内存优化为两个纯扩展包（Fnn 线程模块 1.0 / Fnn 内存优化模块 1.0），不占模块列表："
ui_print "    在 WebUI「扩展模块」卡片点「选择 zip 文件」选中扩展包即可安装（也可填路径）"
ui_print "    或终端执行: sh $MODPATH/sched ext install <Fnn-ext-thread-v1.0.0.zip>"
ui_print "                sh $MODPATH/sched ext install <Fnn-ext-mem-v1.0.0.zip>"
ui_print "    查看扩展/接口: sh $MODPATH/sched ext list ; sh $MODPATH/sched ext api"
ui_print "- 未安装扩展时核心照常工作；sched thread / compile / mem 会提示安装命令"
ui_print "- 线程模块（Fnn 线程模块 1.0）：两级分级（小核簇 vs 共享大核池）、关键线程即时共享大核、"
ui_print "  未知线程 2s 观察、500ms 短窗尖峰补漏、编译窗口（自动识别着色器编译默认开 sched compile on / off，300s）；默认关、按应用 nothread"
ui_print "- 内存模块（Fnn 内存优化模块 1.0）：四模式轻量 vm 参数（normal/powersave 保持系统默认）"
ui_print "- 内置 WebUI：KernelSU / APatch 在模块页点「打开」即可操作（无需额外 App，支持简体中文 / English）"
ui_print "- 覆盖：CPU/GPU 频率、刷新率、触控采样率、按 App 自动切模式；扩展添加后在核心内生效"
ui_print "- 开机默认进入 normal 模式，之后可用终端命令切换："
ui_print "    sh $MODPATH/sched status"
ui_print "    sh $MODPATH/sched mode gaming"
ui_print "    sh $MODPATH/sched refresh 120"
ui_print "- 测试 / 新机型适配 / 问题反馈请联系：861741279@qq.com"
