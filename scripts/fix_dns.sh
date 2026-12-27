#!/bin/sh
# fix_dns.sh —— 修复小智音箱 DNS（重启后会重置，需开机调用）
#
# 用法：
#   1. 上传到设备：scp fix_dns.sh root@<IP>:/userdata/musegadget/fix_dns.sh
#   2. 手动执行：   sh /userdata/musegadget/fix_dns.sh
#   3. 开机自启：   在 /oem/bin/speaker_app wrapper 里「等待 wlan0」之后调用本脚本
#
# 说明：
#   设备默认 DNS（通常是网关）不解析域名，导致 Muse API 报 name resolution failure。
#   本脚本把 DNS 换成公共 DNS（Google + 阿里），修复域名解析。
#
# 注意：
#   /etc/resolv.conf 在部分固件上可写但重启会重置，因此必须开机时重新执行本脚本。

DNS1="8.8.8.8"
DNS2="223.5.5.5"

echo "fix_dns: writing nameservers $DNS1 $DNS2"

printf 'nameserver %s\nnameserver %s\n' "$DNS1" "$DNS2" > /etc/resolv.conf

# 验证
echo "fix_dns: current /etc/resolv.conf:"
cat /etc/resolv.conf
