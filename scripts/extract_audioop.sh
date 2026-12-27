#!/bin/sh
# extract_audioop.sh —— 从 Docker 镜像提取被误删的 audioop 模块
#
# 背景：
#   构建 arm64 Python 运行时瘦身时，可能误删 audioop 模块（wave 的硬依赖），
#   导致 muse_voice.py 启动报 "No module named 'audioop'"。
#   本脚本从构建镜像里重新提取单个 .so 并上传到设备。
#
# 用法（在电脑上执行）：
#   IMAGE=musegadget-runtime:latest \
#   DEVICE_IP=<设备IP> \
#   DEVICE_PASS=<设备密码> \
#   sh extract_audioop.sh
#
# 依赖：docker、scp、ssh（或 pscp/plink）

IMAGE="${IMAGE:-musegadget-runtime:latest}"
DEVICE_IP="${DEVICE_IP:?请设置 DEVICE_IP}"
DEVICE_PASS="${DEVICE_PASS:-123456}"
SO_NAME="audioop.cpython-39-aarch64-linux-gnu.so"
LOCAL_DIR="./build/fix"
REMOTE_DIR="/userdata/runtime/usr/lib/python3.9/lib-dynload"

mkdir -p "$LOCAL_DIR"

echo "=== 1. 从镜像提取 $SO_NAME ==="
docker run --rm --platform linux/arm64 --entrypoint sh "$IMAGE" \
  -c "cat /usr/lib/python3.9/lib-dynload/$SO_NAME" \
  > "$LOCAL_DIR/$SO_NAME"

# 校验 ELF 头（第二个字节应是 0x02 = EM_AARCH64）
echo "=== 2. 校验 ELF 头（应为 arm64） ==="
head -c 20 "$LOCAL_DIR/$SO_NAME" | xxd | head -2

echo "=== 3. 上传到设备 ==="
scp "$LOCAL_DIR/$SO_NAME" "root@${DEVICE_IP}:${REMOTE_DIR}/${SO_NAME}"

echo "=== 4. 验证导入 ==="
ssh "root@${DEVICE_IP}" "
. /userdata/runtime/musegadget-env.sh
/userdata/runtime/usr/bin/python3.9 -c 'import audioop, wave; print(\"audioop+wave OK\")'
"

echo "=== 完成 ==="
