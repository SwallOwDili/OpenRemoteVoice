#!/bin/zsh
# 让遥控器的语音完整送到 Mac（实验）。
#
# 遥控器每秒产生约 300 条语音报告，但 macOS 给它的蓝牙连接间隔是 15 毫秒，每次只送 2 条，三分之二的声音被遥控器丢掉。
# 系统蓝牙服务有两个调试设置能改连接间隔（反汇编 bluetoothd 确认，都在 LE 分组下，和 DisableCTKD 是同一套读法）：
#   AllowAllConnectionParameterUpdates  非 0：接受外设自己请求的连接参数（遥控器的固件是按 7.5 毫秒设计的）
#   DefaultConnectionInterval           毫秒，8～1000：所有低功耗蓝牙连接的默认间隔（影响所有设备，耗电略增）
#
# 用法：sudo zsh scripts/bt-voice-fast.sh          只开第一个
#       sudo zsh scripts/bt-voice-fast.sh 8        两个都开，默认间隔 8 毫秒
# 恢复：sudo zsh scripts/bt-voice-fast-restore.sh
# 会重启系统蓝牙服务，蓝牙键盘鼠标断开几秒后自动重连。
set -e
if [ "$(id -u)" != "0" ]; then echo "请用 sudo 运行"; exit 1; fi
for f in /Library/Preferences/com.apple.MobileBluetooth.debug /var/root/Library/Preferences/com.apple.MobileBluetooth.debug; do
  defaults write "$f" LE -dict-add AllowAllConnectionParameterUpdates -int 1
  if [ -n "$1" ]; then
    defaults write "$f" LE -dict-add DefaultConnectionInterval -int "$1"
  else
    /usr/libexec/PlistBuddy -c "Delete :LE:DefaultConnectionInterval" "$f.plist" 2>/dev/null || true
  fi
  echo "已写入 $f"
done
killall cfprefsd 2>/dev/null || true
killall bluetoothd
echo "系统蓝牙服务已重启。等遥控器重连（按一下任意键）后，按住语音键说几秒话。"
