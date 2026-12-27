#!/bin/sh
# setup_proxy.sh —— 配置小智音箱走局域网代理（穿透 GFW 访问 Meta）
#
# 背景：
#   大陆网络访问 api.muse.ai / hatch-api.meta.ai 时，TLS 握手被 GFW 阻断（SNI 阻断），
#   设备无法直连 Meta 云端。本脚本让设备通过你电脑/软路由上的科学上网代理访问。
#
# 前提：
#   1. 电脑上有 Clash / V2Ray 等代理客户端，且已开启「允许局域网连接 / Allow LAN」
#      （监听 0.0.0.0，而不是 127.0.0.1）
#   2. 设备能 ping 通电脑的局域网 IP
#
# 用法（在设备上执行）：
#   PROXY_HOST=<电脑局域网IP> PROXY_PORT=7897 sh setup_proxy.sh
#
# 会把代理环境变量追加到 /userdata/runtime/musegadget-env.sh，重启语音模式后生效。

PROXY_HOST="${PROXY_HOST:?请设置 PROXY_HOST 为电脑局域网 IP}"
PROXY_PORT="${PROXY_PORT:-7897}"
ENV_FILE="/userdata/runtime/musegadget-env.sh"
PROXY_URL="http://${PROXY_HOST}:${PROXY_PORT}"

echo "setup_proxy: proxy = $PROXY_URL"

# 先移除旧的代理配置（幂等）
if grep -q "HTTP_PROXY" "$ENV_FILE" 2>/dev/null; then
  echo "setup_proxy: removing old proxy config"
  sed -i '/# Proxy for Meta API/,/export no_proxy=/d' "$ENV_FILE"
fi

# 追加代理环境变量
cat >> "$ENV_FILE" <<EOF

# Proxy for Meta API (GFW-blocked): route via LAN proxy (Allow LAN)
export HTTP_PROXY=$PROXY_URL
export HTTPS_PROXY=$PROXY_URL
export http_proxy=$PROXY_URL
export https_proxy=$PROXY_URL
export NO_PROXY=localhost,127.0.0.1,192.168.0.0/16
export no_proxy=localhost,127.0.0.1,192.168.0.0/16
EOF

echo "setup_proxy: done. 验证方法："
echo "  . /userdata/runtime/musegadget-env.sh"
echo "  /userdata/runtime/usr/bin/python3.9 -c \"import urllib.request; urllib.request.urlopen('https://api.muse.ai/fetch_vms', timeout=20)\""
echo "  # 返回 HTTP 401 即表示链路已通（没带 token 所以 401，正常）"
