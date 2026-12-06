#!/bin/zsh
# 临时让系统蓝牙在配对时不带"跨传输密钥派生"标志位（老固件的遥控器会因为它拒绝配对）。
# 需要管理员权限。会重启系统蓝牙服务，蓝牙键盘鼠标会断开几秒后自动重连。
# 恢复: sudo zsh scripts/bt-ctkd-restore.sh
set -e
if [ "$(id -u)" != "0" ]; then echo "请用 sudo 运行"; exit 1; fi
for f in /Library/Preferences/com.apple.MobileBluetooth.debug /var/root/Library/Preferences/com.apple.MobileBluetooth.debug; do
  # 反汇编系统蓝牙服务确认：它读的是 SMP 分组下的 DisableCTKD。另两个分组是最初的猜测，留着无害。
  for section in SMP StackSettings ServiceSettings; do
    defaults write "$f" "$section" -dict-add DisableCTKD -bool true
  done
  echo "已写入 $f"
done
killall cfprefsd 2>/dev/null || true
killall bluetoothd
echo "系统蓝牙服务已重启，键盘鼠标几秒后会自动重连。"
