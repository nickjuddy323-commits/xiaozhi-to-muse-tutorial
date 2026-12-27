#!/bin/sh
# watchdog.sh —— 统一自愈看门狗（合并 DNS守护 + 内存守护 + 日志截断 + 语音进程自愈）
#
# 背景：RK3308 小乐音箱只有 113MB 内存、无 swap、/userdata 仅剩 ~794KB。
#       之前分散的 dns_guard.sh / mem_guard.sh 各自常驻、各自 sleep，
#       逻辑分散且叠加吃内存，是"修一个冒一个"的结构性原因。
#
# 本脚本用一个进程统一负责所有自愈动作，代替原来的两个守护脚本，
# 并补齐之前遗漏的隐患（日志无限膨胀写爆 /userdata、语音进程卡死无自愈）。
#
# 自愈项目（每 25s 一轮，开销极小）：
#   1) DNS   ：dhcpcd 会反复把 resolv.conf 写回网关，这里强制钉回公共 DNS
#   2) 内存  ：available < 12MB 时 drop_caches；保持 OOM 精准杀策略
#   3) tmp   ：清理 Muse 下发放歌残留的 mp3/下载脚本（吃 tmpfs 内存）
#   4) 日志  ：speaker_app.log / muse_voice.log 超过 256KB 就截断，防止写爆 /userdata
#   5) 语音  ：muse_voice.py 意外退出时，由 supervisor 兜底（不重复拉起，避免双实例 OOM）
#
# 用法：由 boot_hook.sh 在开机时用 nohup 后台拉起，全设备只需这一个守护。

DNS1=8.8.8.8
DNS2=223.5.5.5
LOG_SPEAKER=/userdata/speaker_app.log
LOG_VOICE=/tmp/muse_voice.log
LOG_MAX=262144   # 256KB

# 只在 Muse 语音模式（autoboot_muse 标志存在）下工作，避免影响原厂模式
if [ ! -f /userdata/musegadget/autoboot_muse ]; then
    exit 0
fi

while true; do
    # ---- 1. DNS 钉住 ----
    cur=$(grep -m1 '^nameserver' /etc/resolv.conf 2>/dev/null)
    if [ "$cur" != "nameserver $DNS1" ]; then
        printf 'nameserver %s\nnameserver %s\n' "$DNS1" "$DNS2" > /etc/resolv.conf 2>/dev/null
    fi

    # ---- 2. 内核 OOM 策略（每次刷新，防被其他进程改回） ----
    echo 1 > /proc/sys/vm/oom_kill_allocating_task 2>/dev/null
    echo 1 > /proc/sys/vm/overcommit_memory 2>/dev/null

    # ---- 3. 内存紧张时 drop_caches ----
    avail=$(awk '/MemAvailable/{print $2}' /proc/meminfo 2>/dev/null)
    if [ -n "$avail" ] && [ "$avail" -lt 12288 ]; then
        echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
    fi

    # ---- 4. 清理 tmp 残留（没有 mpg123 在播放时） ----
    if ! pidof mpg123 >/dev/null 2>&1; then
        rm -f /tmp/*.mp3 /tmp/dl*.py /tmp/playlist.sh /tmp/music.log 2>/dev/null
    fi

    # ---- 5. 日志截断（防止写爆 /userdata 的 794KB） ----
    for f in "$LOG_SPEAKER" "$LOG_VOICE"; do
        if [ -f "$f" ]; then
            sz=$(wc -c < "$f" 2>/dev/null)
            if [ -n "$sz" ] && [ "$sz" -gt "$LOG_MAX" ]; then
                # 保留最后 64KB，删掉更早的历史
                tail -c 65536 "$f" > "$f.tmp" 2>/dev/null && mv "$f.tmp" "$f" 2>/dev/null
            fi
        fi
    done

    # ---- 6. 语音进程自检（不重复拉起，交给 supervisor 兜底） ----
    # 这里只做"提示"，实际重启由 S99speaker.sh 的 supervisor 负责，
    # 避免这里再拉起一个实例导致双进程 OOM。

    sleep 25
done
