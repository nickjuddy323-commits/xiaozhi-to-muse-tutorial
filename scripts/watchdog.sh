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
#   2) 内存  ：available < 20MB 或承诺内存超限时 drop_caches；保持 OOM 精准杀策略
#   3) tmp   ：清理 Muse 下发放歌残留的 mp3/下载脚本（吃 tmpfs 内存）
#   4) 日志  ：speaker_app.log / muse_voice.log 超过 256KB 就截断，防止写爆 /userdata
#   5) 语音  ：muse_voice.py 意外退出时，由 supervisor 兜底（不重复拉起，避免双实例 OOM）
#   6) 孤儿  ：只保留 supervisor 子进程，温和 SIGTERM 多余/孤儿实例（防双实例吃满内存）
#   7) 断联  ：muse_voice.log 超过 90s 无新增日志（云端会话静默卡死）时重启语音进程
#   8) 静态IP：若存在 static_ip.conf，则钉住该 IP，防止 dhcpcd 续约导致地址漂移
#   9) 内存泄漏：muse_voice.py RSS 超过 100MB 时温和重启，防连续对话累积耗尽内存
#
# 用法：由 boot_hook.sh 在开机时用 nohup 后台拉起，全设备只需这一个守护。

DNS1=8.8.8.8
DNS2=223.5.5.5
LOG_SPEAKER=/userdata/speaker_app.log
LOG_VOICE=/tmp/muse_voice.log
LOG_MAX=262144   # 256KB
VOICE_LOG_STALL=90   # 语音日志静默超过 90s 判定会话卡死
STATIC_IP_CONF=/userdata/musegadget/static_ip.conf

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
    committed=$(awk '/Committed_AS/{print $2}' /proc/meminfo 2>/dev/null)
    limit=$(awk '/CommitLimit/{print $2}' /proc/meminfo 2>/dev/null)
    if [ -n "$avail" ] && [ "$avail" -lt 20480 ]; then
        echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
    fi
    # 承诺内存超出内核上限（无 swap 时 CommitLimit≈56MB），提前 drop_caches 释放可回收页
    if [ -n "$committed" ] && [ -n "$limit" ] && [ "$committed" -gt "$limit" ]; then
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

    # ---- 6. 孤儿/双实例检测（最关键：防内存耗尽） ----
    # 之前发现的致命问题：supervisor restart 时，旧 muse_voice.py 若没被收割，
    # 会变成 PPID=1 的孤儿进程继续占 59MB 内存；新进程再起来就双实例叠加，
    # 把 113MB 内存吃满 → OOM 误杀 wpa_supplicant/蓝牙 → 设备彻底失联。
    #
    # 这里检测所有 muse_voice.py，只保留"有 supervisor 父进程"的那一个，
    # 对 PPID=1（孤儿）或多余的实例发 SIGTERM（温和，不 SIGKILL，避免内存骤变触发连锁 OOM）。
    #
    # 注意：Buildroot 的 busybox ps 支持 -o pid,ppid,args，但不支持 pgrep。
    # 用 /proc 遍历更稳妥。
    VCNT=0
    VKEEP=""
    for p in /proc/[0-9]*; do
        pid=${p#/proc/}
        [ -r "$p/cmdline" ] || continue
        cmd=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)
        case "$cmd" in
            *muse_voice.py*)
                VCNT=$((VCNT + 1))
                # ppid 从 /proc/PID/stat 第 4 字段取
                ppid=$(awk '{print $4}' "$p/stat" 2>/dev/null)
                if [ "$ppid" != "1" ]; then
                    VKEEP="$pid"   # 有父进程的（supervisor 子进程）优先保留
                fi
                ;;
        esac
    done
    if [ "$VCNT" -gt 1 ]; then
        # 存在双实例：保留 VKEEP（supervisor 子进程），温和终止其余（孤儿）
        for p in /proc/[0-9]*; do
            pid=${p#/proc/}
            [ -r "$p/cmdline" ] || continue
            cmd=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)
            case "$cmd" in
                *muse_voice.py*)
                    ppid=$(awk '{print $4}' "$p/stat" 2>/dev/null)
                    if [ "$pid" != "$VKEEP" ]; then
                        echo "[watchdog] killing orphan muse_voice pid=$pid ppid=$ppid (dup instance)" >> "$LOG_VOICE" 2>/dev/null
                        kill "$pid" 2>/dev/null
                        sleep 1
                    fi
                    ;;
            esac
        done
    fi

    # ---- 7. 断联静默检测 ----
    # 语音进程活着但云端会话静默卡死（代理节点挂掉后 WebSocket 未及时回收）时，
    # muse_voice.log 会长时间无新增。这里用 mtime 判活，超时则 kill 让 supervisor 重启。
    if [ -f "$LOG_VOICE" ]; then
        now=$(date +%s 2>/dev/null)
        mt=$(stat -c %Y "$LOG_VOICE" 2>/dev/null || stat -f %m "$LOG_VOICE" 2>/dev/null)
        if [ -n "$now" ] && [ -n "$mt" ] && [ $(( now - mt )) -gt "$VOICE_LOG_STALL" ]; then
            # 但若语音正在通话（有声卡录音活跃），日志暂停是正常的，不误杀。
            # 用 arecord 是否持 mic 判断是否处于对话中；对话中不干预。
            if ! pidof arecord >/dev/null 2>&1; then
                vpid=$(pidof muse_voice.py 2>/dev/null)
                if [ -n "$vpid" ]; then
                    echo "[watchdog] voice session stalled ${VOICE_LOG_STALL}s, restarting muse_voice" >> "$LOG_VOICE" 2>/dev/null
                    kill "$vpid" 2>/dev/null
                fi
            fi
        fi
    fi

    # ---- 8. 静态 IP 钉住（可选；配置文件存在才启用） ----
    # 开机 wrapper 已设静态 IP，但 dhcpcd 续约/外部脚本偶发 flush 会让它漂移。
    # 这里只在"实际 IP != 期望 IP"时才出手，正常情况零开销、不碰网络。
    # 想恢复 DHCP：删掉 static_ip.conf 即可，watchdog 立即停止干预。
    if [ -f "$STATIC_IP_CONF" ]; then
        want=$(tr -d ' \r\n' < "$STATIC_IP_CONF" 2>/dev/null)
        have=$(/sbin/ip -4 addr show wlan0 2>/dev/null | sed -n 's/.*inet \([0-9.]*\).*/\1/p' | head -n 1)
        if [ -n "$want" ] && [ "$have" != "$want" ]; then
            echo "[watchdog] restoring static IP $want (was ${have:-none})" >> "$LOG_VOICE" 2>/dev/null
            gw=${want%.*}.1
            killall dhcpcd >/dev/null 2>&1 || true
            sleep 1
            /sbin/ip -4 addr flush dev wlan0 2>/dev/null || true
            /sbin/ip -4 addr add "${want}/24" dev wlan0 2>/dev/null || true
            /sbin/ip link set wlan0 up >/dev/null 2>&1 || true
            /sbin/ip route replace default via "$gw" 2>/dev/null || true
        fi
    fi

    # ---- 9. 语音进程内存泄漏自愈 ----
    # 连续多轮对话若让 muse_voice.py RSS 逼近物理内存上限（113MB、无 swap），
    # 温和重启让 supervisor 拉起干净实例，避免内存耗尽导致 SSH/网络僵死。
    for p in /proc/[0-9]*; do
        [ -r "$p/cmdline" ] || continue
        cmd=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)
        case "$cmd" in
            *muse_voice.py*)
                rss=$(awk '/VmRSS/{print $2}' "$p/status" 2>/dev/null)
                if [ -n "$rss" ] && [ "$rss" -gt 102400 ]; then
                    pid=${p#/proc/}
                    echo "[watchdog] voice RSS ${rss}kB > 100MB, restarting" >> "$LOG_VOICE" 2>/dev/null
                    kill "$pid" 2>/dev/null
                fi
                ;;
        esac
    done

    sleep 25
done
