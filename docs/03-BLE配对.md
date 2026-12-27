# 03 · BLE 配对（接入 Muse 云端）

> 目标：通过手机 Muse App 的 BLE 配对，让设备拿到 Muse 云端的 access_token，完成设备注册。
> 配对**只做一次**，成功后日常不再需要蓝牙。

---

## 3.1 配对原理

Muse 的配对走 BLE：

1. 设备作为 BLE 外设广播，名字形如 `MuseGadget2BF840`
2. 手机 Muse App 扫描并连接
3. 通过 GATT 写入配对数据（含一个 **512 字节的单次 ATT Write：`provision_v2`**）
4. 手机 App 通过 BLE 传 access_token + refresh_token
5. 设备用 access_token 调 `/fetch_vms` 验证，配对完成

---

## 3.2 已知 bug：BlueZ 5.68

这台小智音箱自带的 BlueZ 5.68 有两个问题会让配对卡死：

1. `bluetoothd` 存在 `provision_v2` 的 ATT status=13 bug（GATT 写入大块数据失败）
2. `ble_server.py` 的 GATT 服务 handle 数量问题

**修复**：用补丁版 bluetoothd（3 字节补丁）+ ble_server.py 的 6-handle 垫片补丁（`0000f00d` UUID）。

补丁脚本见上游 `device/tools/patch_bluetoothd.py` 和 `patch_ble_server.py`。

---

## 3.3 配对步骤

### 1. 准备 token 和证书

```sh
# 设备上准备（SDK token 从 Meta Muse 开发者渠道获取）
mkdir -p /userdata/musegadget
# 写入 sdk_token（mgst_ 开头），权限 600
# 放 ca-bundle.pem（从 certifi 提取）
```

### 2. 启动补丁版 bluetoothd

```sh
# 停原厂 bluetoothd，启动补丁版
killall bluetoothd
/userdata/musegadget/bluetoothd-patched -n &
```

### 3. 打开配对窗口

```sh
# 打开 600 秒配对窗口
sh /userdata/musegadget/pair.sh --timeout 600
```

### 4. 手机操作

打开手机 Muse App → 添加设备 → 扫描到 `MuseGadget2BF840` → 连接配对。

### 5. 验证配对结果

配对成功后，`/userdata/musegadget/pairing.json` 会生成，包含：

```json
{
  "access_token": "muse-secret-scoped-...",
  "refresh_token": "ABRA....",
  "token_type": "device",
  "node_id": "gadget-XXXX",
  "preferred_vm_id": "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx",
  "api_url": "https://hatch-api.meta.ai",
  "noise_host": "hatch.metaaivm.com"
}
```

日志确认：

```
setup complete
auth_ok
VM fetch: 1 VMs
```

---

## 3.4 关键坑

### 坑 1：DNS 不解析导致配对 auth_failed

配对最后一步调 `fetch_vms` 验证 token，如果设备 DNS 不解析，会报：

```
provisioning failed: auth_failed
device token check failed (HTTP None, 0 VMs)
```

**修复**：先修 DNS（见 `docs/06`）：

```sh
printf 'nameserver 8.8.8.8\nnameserver 223.5.5.5\n' > /etc/resolv.conf
```

### 坑 2：大陆网络连不上 Meta

即使 DNS 好了，TLS 握手仍可能被 GFW 阻断。**大陆用户配对前必须先配好代理**（见 `docs/06`）。

### 坑 3：内存

配对涉及蓝牙栈，**配对期间不要同时跑别的 Python 进程**（见 `docs/08`）。

---

## 3.5 配对成功后

- **关掉蓝牙**（配对只做一次，日常不需要，还能省内存）
- 保留 `pairing.json`（含 access_token，是后续语音模式连云端的关键）
- 保留 `identity.json`（设备 MAC）
