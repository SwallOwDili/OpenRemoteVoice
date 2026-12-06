#!/bin/zsh
# 撤销 bt-voice-fast.sh：只删 LE 分组（不动配对兼容模式的 SMP 分组），重启系统蓝牙服务。
set -e
if [ "$(id -u)" != "0" ]; then echo "请用 sudo 运行"; exit 1; fi
for f in /Library/Preferences/com.apple.MobileBluetooth.debug /var/root/Library/Preferences/com.apple.MobileBluetooth.debug; do
  /usr/libexec/PlistBuddy -c "Delete :LE" "$f.plist" 2>/dev/null && echo "已删除 $f 的 LE 分组" || echo "$f 本来就没有"
done
killall cfprefsd 2>/dev/null || true
killall bluetoothd
echo "已恢复，系统蓝牙服务已重启。"
