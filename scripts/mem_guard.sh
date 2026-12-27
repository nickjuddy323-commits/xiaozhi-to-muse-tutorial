#!/bin/sh
# mem_guard.sh —— 常驻内存守护
#
# 背景：RK3308 设备仅 116MB 内存，无 swap（内核未编译 CONFIG_SWAP），
#       内核 CommitLimit 仅 ~56MB，但语音进程+系统已 committed 135MB+，
#       内存峰值时内核会触发 OOM 杀进程。
#
# 本脚本做三件事（开销极小，不杀语音主进程）：
#   1) 每 30s 检查 available 内存，低于 12MB 时 drop_caches 释放缓存
#   2) 定期清理 /tmp 残留的 mp3/下载脚本（Muse 下发放歌后残留，吃 tmpfs 内存）
#   3) 保持内核 OOM 策略（精准杀申请内存的进程，保护 muse_voice.py）
#
# 用法：由 boot_hook.sh 在开机时用 nohup 后台拉起，无需手动执行。

while true; do
    avail=$(awk '/MemAvailable/{print $2}' /proc/meminfo 2>/dev/null)
    # available 低于 12MB 时强制 drop_caches
    if [ -n "$avail" ] && [ "$avail" -lt 12288 ]; then
        echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
    fi
    # 没有 mpg123 在播放时，清理残留 mp3（Muse 下发放歌的临时文件）
    if ! pidof mpg123 >/dev/null 2>&1; then
        rm -f /tmp/*.mp3 /tmp/dl*.py /tmp/playlist.sh /tmp/music.log 2>/dev/null
    fi
    sleep 30
done
