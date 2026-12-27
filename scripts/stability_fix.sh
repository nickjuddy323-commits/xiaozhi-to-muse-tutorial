#!/bin/sh
# stability_fix.sh —— 小智/小乐音箱 Muse 移植的稳定性修复
#
# 修复两个实际问题：
#   ① 语音 turn 偶发超时（代理节点 WebSocket 抖动导致 40s 内未回复）
#   ② DNS 被 dhcpcd 重置（导致 Muse API 域名解析失败）
#
# 关于内存与蓝牙（重要勘误）：
#   - muse_voice.py 占 ~71MB 是内存主体，但它必须加载 sherpa-onnx 模型，无法再省。
#   - bluetoothd 实际只占 ~1.5MB，【不需要停】。蓝牙音箱功能应保留。
#   - 设备内存不足时靠 S99speaker.sh supervisor 兜底重启即可恢复。
#
# 用法（在设备上，root）：
#   sh /userdata/musegadget/stability_fix.sh
#
# 建议执行后物理重启一次，让 DNS 固化在每次开机都生效。

D=/userdata/musegadget
LOG="$D/stability_fix.log"
exec >"$LOG" 2>&1

echo "=== stability_fix $(date -u) ==="

# ------------------------------------------------------------------
# ① 语音 turn 超时：40s → 60s
# ------------------------------------------------------------------
echo "--- [1/2] 语音回复超时 40s -> 60s ---"
VOICE="$D/muse_voice.py"
if [ -f "$VOICE" ]; then
    if grep -q "wait_timeout_s: float = 40.0" "$VOICE"; then
        sed -i 's/wait_timeout_s: float = 40.0/wait_timeout_s: float = 60.0/' "$VOICE"
        echo "  muse_voice.py: wait_timeout_s 40.0 -> 60.0"
    elif grep -q "wait_timeout_s: float = 60.0" "$VOICE"; then
        echo "  muse_voice.py: already 60.0 (skip)"
    else
        echo "  WARN: wait_timeout_s not found"
    fi
else
    echo "  WARN: $VOICE not found"
fi

# ------------------------------------------------------------------
# ② DNS 固化：8.8.8.8 / 223.5.5.5，且开机自动重新写入
# ------------------------------------------------------------------
echo "--- [2/2] 固化 DNS ---"

# 本次立即生效
DNS1="8.8.8.8"
DNS2="223.5.5.5"
printf 'nameserver %s\nnameserver %s\n' "$DNS1" "$DNS2" > /etc/resolv.conf 2>/dev/null \
    || echo "  WARN: /etc/resolv.conf 不可写"

# 开机自动固化：生成 boot-hook，让 wrapper 每次开机 source 它
HOOK="$D/boot_hook.sh"
cat > "$HOOK" <<'EOF'
#!/bin/sh
# stability_fix boot hook: pin DNS on every boot (dhcpcd rewrites /etc/resolv.conf)
if [ -f /userdata/musegadget/autoboot_muse ]; then
    printf 'nameserver 8.8.8.8\nnameserver 223.5.5.5\n' > /etc/resolv.conf 2>/dev/null
fi
EOF
chmod +x "$HOOK"
echo "  wrote $HOOK (DNS pin only, keeps bluetooth intact)"

WRAP=/oem/bin/speaker_app
if [ -f "$WRAP" ]; then
    if ! grep -q "boot_hook.sh" "$WRAP" 2>/dev/null; then
        MARK=$(grep -n '# 4. Run Muse voice daemon' "$WRAP" | head -1 | cut -d: -f1)
        if [ -n "$MARK" ]; then
            sed -i "${MARK}i\\. /userdata/musegadget/boot_hook.sh" "$WRAP"
            echo "  wrapper: injected '. /userdata/musegadget/boot_hook.sh' before line $MARK"
        else
            echo "  WARN: wrapper marker not found; manual inject needed"
        fi
    else
        echo "  wrapper: already has boot_hook.sh (skip)"
    fi
else
    echo "  WARN: $WRAP not found"
fi

echo "  current /etc/resolv.conf:"
cat /etc/resolv.conf 2>/dev/null

echo ""
echo "=== stability_fix done ==="
echo "提示：建议物理断电重启一次，让 DNS 固化 hook 生效。"
echo "注意：本脚本已修正——不再停 bluetoothd（它只占 ~1.5MB，蓝牙音箱功能应保留）。"
