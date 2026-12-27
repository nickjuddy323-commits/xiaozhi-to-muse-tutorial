#!/bin/sh
# change_wakeword.sh —— 修改小智音箱的唤醒词
#
# 用法（在电脑上执行）：
#   KWS_KEYWORDS="n ǐ h ǎo m ò s ī @你好Moss" \
#   DEVICE_IP=<设备IP> \
#   DEVICE_PASS=<设备密码> \
#   sh change_wakeword.sh
#
# 说明：
#   唤醒词格式是 sherpa-onnx 中文 KWS 的「拼音 tokens @显示文字」。
#   拼音 tokens 是「声母 + 带声调韵母」逐个拆分的，例如：
#     - 你好贾维斯 = n ǐ h ǎo j iǎ w éi s ī
#     - 你好Moss(莫斯) = n ǐ h ǎo m ò s ī
#
#   本脚本直接改 muse_voice.py 里 --kws-keywords 的默认值（不用 voice_tuning.env 传参，
#   因为 wrapper 里 ${VOICE_EXTRA_ARGS:-} 未加引号，唤醒词空格会被 shell 拆散导致报错）。
#
# 依赖：ssh、scp

KWS_KEYWORDS="${KWS_KEYWORDS:?请设置 KWS_KEYWORDS，例如 \"n ǐ h ǎo m ò s ī @你好Moss\"}"
DEVICE_IP="${DEVICE_IP:?请设置 DEVICE_IP}"
DEVICE_PASS="${DEVICE_PASS:-123456}"

REMOTE_FILE="/userdata/musegadget/muse_voice.py"

echo "=== 1. 从设备拉取 muse_voice.py ==="
scp "root@${DEVICE_IP}:${REMOTE_FILE}" ./muse_voice.py

echo "=== 2. 修改 --kws-keywords 默认值 ==="
# 用 sed 替换 default 值。因为包含中文和拼音，用 python 更稳妥：
python3 - "$KWS_KEYWORDS" <<'PYEOF'
import sys, re
kws = sys.argv[1]
path = 'muse_voice.py'
s = open(path, encoding='utf-8').read()
# 匹配 --kws-keywords 的 default 参数
pat = re.compile(r'("--kws-keywords"\s*,\s*default=)"[^"]*"')
new = s.replace('--kws-keywords', '--kws-keywords', 1)
# 精确替换 default 字符串
pat2 = re.compile(r'(default=)"n[^"]*@[^"]*"')
m = pat2.search(s)
if not m:
    print('ERROR: 未找到 --kws-keywords 的 default，请手动修改')
    sys.exit(1)
s = s[:m.start()] + 'default="' + kws + '"' + s[m.end():]
open(path, 'w', encoding='utf-8').write(s)
print('已改为:', kws)
PYEOF

echo "=== 3. 上传回设备 ==="
scp ./muse_voice.py "root@${DEVICE_IP}:${REMOTE_FILE}"

echo "=== 4. 重启语音模式（只杀进程，让 supervisor 自动拉起） ==="
ssh "root@${DEVICE_IP}" "kill \$(ps w | grep 'muse_voice.py' | grep -v grep | awk '{print \$1}')"

echo "=== 5. 提示：等 40 秒后查看日志确认 ==="
echo "ssh root@${DEVICE_IP} \"tail -20 /tmp/muse_voice.log\""
echo "应看到：SherpaKwsDetector loaded (${KWS_KEYWORDS}) 和 Listening for '...'"
