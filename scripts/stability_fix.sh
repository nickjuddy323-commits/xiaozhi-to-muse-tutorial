#!/bin/sh
# stability_fix.sh —— 小智/小乐音箱 Muse 移植的稳定性综合修复
#
# 一次性解决四个问题（按根因优先级）：
#   ① 内存耗尽 → OOM 崩溃 / SSH 僵死（核心）
#   ② 语音 turn 偶发超时
#   ③ ONNX Runtime 推理崩溃（无法根治，通过减少崩溃触发缓解）
#   ④ DNS 被 dhcpcd 重置
#
# 用法（在设备上，root）：
#   sh /userdata/musegadget/stability_fix.sh
#
# 建议执行后物理重启一次，让所有改动生效。

D=/userdata/musegadget
LOG="$D/stability_fix.log"
exec >"$LOG" 2>&1

echo "=== stability_fix $(date -u) ==="

# ------------------------------------------------------------------
# ① 内存优化：语音模式下停掉 bluetoothd
#    方式：生成一个独立的 boot-hook 片段，让 wrapper 在启动 muse_voice.py
#    之前 source 它。这样不依赖 sed 多行注入（BusyBox sed 兼容性问题）。
# ------------------------------------------------------------------
echo "--- [1/4] 语音模式停 bluetoothd ---"

HOOK="$D/boot_hook.sh"
cat > "$HOOK" <<'EOF'
#!/bin/sh
# stability_fix boot hook: stop bluetoothd in voice mode.
# BLE is only needed at pairing time; muse_voice.py does NOT use bluetooth.
if [ -f /userdata/musegadget/autoboot_muse ]; then
    killall bluetoothd 2>/dev/null
    sleep 1
    killall bluetoothd 2>/dev/null
    echo "muse_boot: bluetoothd stopped (stability_fix)" >> /userdata/musegadget/stability_fix.log 2>/dev/null
    # also pin DNS on every boot
    printf 'nameserver 8.8.8.8\nnameserver 223.5.5.5\n' > /etc/resolv.conf 2>/dev/null
fi
EOF
chmod +x "$HOOK"
echo "  wrote $HOOK"

# 在 wrapper 里注入一行 source（如果还没有）
WRAP=/oem/bin/speaker_app
if [ -f "$WRAP" ]; then
    if ! grep -q "boot_hook.sh" "$WRAP" 2>/dev/null; then
        # 在「# 4. Run Muse voice daemon」这一行之前插入 source
        # 用 sed 按行号替换：找到 marker 行，在其前插一行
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

# 本次立即生效：停掉正在跑的 bluetoothd
if pidof bluetoothd >/dev/null 2>&1; then
    killall bluetoothd 2>/dev/null
    echo "  killed running bluetoothd now"
fi

# ------------------------------------------------------------------
# ② 语音 turn 超时：40s → 60s
# ------------------------------------------------------------------
echo "--- [2/4] 语音回复超时 40s -> 60s ---"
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
# ③ ONNX 崩溃缓解：说明 + 确认 KWS 单线程配置
# ------------------------------------------------------------------
echo "--- [3/4] ONNX/KWS 配置确认 ---"
if [ -f "$VOICE" ]; then
    echo "  $(grep -o -- '--kws-threads[^,]*default=[0-9]*' "$VOICE" | head -1)"
    echo "  $(grep -o -- '--kws-max-active[^,]*default=[0-9]*' "$VOICE" | head -1)"
fi
echo "  ONNX GetElementType 崩溃来自原厂只读 sherpa 库/模型版本不匹配，"
echo "  设备端无法根治；内存充足后崩溃会显著减少，supervisor 会兜底重启。"

# ------------------------------------------------------------------
# ④ DNS 固化（本次立即生效）
# ------------------------------------------------------------------
echo "--- [4/4] 固化 DNS ---"
printf 'nameserver 8.8.8.8\nnameserver 223.5.5.5\n' > /etc/resolv.conf 2>/dev/null || echo "  WARN: /etc/resolv.conf 不可写"
echo "  current /etc/resolv.conf:"
cat /etc/resolv.conf 2>/dev/null

echo ""
echo "=== stability_fix done ==="
echo "提示：建议物理断电重启一次，让 wrapper 注入 + 停 bluetoothd 全部生效。"
