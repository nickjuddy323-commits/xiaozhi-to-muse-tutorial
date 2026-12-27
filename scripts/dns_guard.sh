#!/bin/sh
# dns_guard.sh —— 常驻 DNS 守护
#
# 背景：/etc/resolv.conf 是软链接指向 /tmp/resolv.conf，可写；
#       但 dhcpcd 会在 WiFi 租约续期时反复把它写回网关 DNS（如 192.168.137.1），
#       导致 Muse API 域名解析失败。本脚本每 20s 检查并强制覆盖为公共 DNS。
#
# 用法：由 boot_hook.sh 在开机时用 nohup 后台拉起，无需手动执行。

DNS1=8.8.8.8
DNS2=223.5.5.5
while true; do
    cur=$(grep -m1 '^nameserver' /etc/resolv.conf 2>/dev/null)
    if [ "$cur" != "nameserver $DNS1" ]; then
        printf 'nameserver %s\nnameserver %s\n' "$DNS1" "$DNS2" > /etc/resolv.conf 2>/dev/null
    fi
    sleep 20
done
