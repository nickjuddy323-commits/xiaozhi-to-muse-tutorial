#!/bin/sh
# boot_hook.sh —— 开机统一初始化（由 /oem/bin/speaker_app wrapper source）
#
# 只在 Muse 语音模式（autoboot_muse 标志存在）下执行，避免影响原厂模式：
#   1) DNS 钉住公共 DNS（防 dhcpcd 续约时覆盖 /tmp/resolv.conf）
#   2) 内核 OOM 精准杀策略（oom_kill_allocating_task=1，保护语音主进程）
#   3) 清理 /tmp 下的播放/下载残留（tmpfs 直接吃内存）
#   4) 默认音量 4（/tmp/muse_volume + ALSA softvol 'Master Playback Volume'）
#   5) 拉起统一自愈看门狗 watchdog.sh（单实例，避免双守护吃内存）
#   6) 关闭 Muse 模式不需要的后台守护（bluealsa/adbd/lircd/irqbalance），
#      保留 bluetoothd 供 BLE 配网、保留 powerkeyd 供物理按键
#
# 部署位置：/userdata/musegadget/boot_hook.sh
# 调用方式：在 /oem/bin/speaker_app 的 `exec muse_voice.py` 之前加一行
#           [ -f /userdata/musegadget/boot_hook.sh ] && . /userdata/musegadget/boot_hook.sh

if [ -f /userdata/musegadget/autoboot_muse ]; then
    printf 'nameserver 8.8.8.8\nnameserver 223.5.5.5\n' > /etc/resolv.conf 2>/dev/null
    echo 1 > /proc/sys/vm/oom_kill_allocating_task 2>/dev/null
    echo 1 > /proc/sys/vm/overcommit_memory 2>/dev/null
    rm -f /tmp/*.mp3 /tmp/dl*.py /tmp/playlist.sh /tmp/music.log 2>/dev/null

    # 开机默认音量 4（tmpfs 重启会丢，这里固化）。
    # 播放走 ALSA 'default' -> softvol（Master Playback Volume, 0..99, -40..0dB）；
    # softvol 控件在首次打开 default 时创建，先播 20ms 静音触发它。
    echo 4 > /tmp/muse_volume 2>/dev/null
    dd if=/dev/zero bs=1920 count=1 2>/dev/null | aplay -q -D default -t raw -r 48000 -f S16_LE -c 2 >/dev/null 2>&1 || true
    amixer -c 0 cset name='Speaker Switch' on >/dev/null 2>&1 || true
    amixer -c 0 cset name='DAC HPMIX Left Volume' 1 >/dev/null 2>&1 || true
    amixer -c 0 cset name='DAC HPMIX Right Volume' 1 >/dev/null 2>&1 || true
    amixer -c 0 cset name='DAC LINEOUT Left Volume' 3 >/dev/null 2>&1 || true
    amixer -c 0 cset name='DAC LINEOUT Right Volume' 3 >/dev/null 2>&1 || true
    amixer -c 0 cset name='DAC HPOUT Left Volume' 15 >/dev/null 2>&1 || true
    amixer -c 0 cset name='DAC HPOUT Right Volume' 15 >/dev/null 2>&1 || true
    amixer -c 0 cset name='Master Playback Volume' 4 >/dev/null 2>&1 || true

    # Muse 语音模式不需要蓝牙音频(bluealsa，还会导致 ALSA PCM 报错刷屏)、
    # USB 调试(adbd)、红外(lircd)、多核 IRQ 均衡(irqbalance)；停掉省内存与 CPU 抖动。
    for svc in bluealsa usbdevice adbd lircd irqbalance; do
        killall "$svc" >/dev/null 2>&1 || true
    done

    if ! pidof watchdog.sh >/dev/null 2>&1; then
        nohup /userdata/musegadget/watchdog.sh >/dev/null 2>&1 &
    fi
fi
