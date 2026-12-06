#!/bin/zsh
# 撤销 bt-ctkd-off.sh 的改动：只删它写入的几个分组（不动"语音完整传输"的 LE 分组），重启系统蓝牙服务。已经配对好的设备不受影响。
set -e
if [ "$(id -u)" != "0" ]; then echo "请用 sudo 运行"; exit 1; fi
for f in /Library/Preferences/com.apple.MobileBluetooth.debug /var/root/Library/Preferences/com.apple.MobileBluetooth.debug; do
  for section in SMP StackSettings ServiceSettings; do
    /usr/libexec/PlistBuddy -c "Delete :$section" "$f.plist" 2>/dev/null || true
  done
  echo "已清理 $f"
done
killall cfprefsd 2>/dev/null || true
killall bluetoothd
echo "已恢复，系统蓝牙服务已重启。"
