#!/bin/zsh
# 让 OpenRemote 能在遥控器语音掉速时自动重启系统蓝牙服务（不用每次输密码）。
#
# 只加一条 sudo 规则：指定用户可以免密码运行这一条命令 `/usr/bin/killall bluetoothd`，别的命令照旧要密码。
# 写在 /etc/sudoers.d/openremote-bluetooth，先用 visudo 检查语法，通过了才放进去（写错 sudoers 会让 sudo 整个不能用）。
#
# 用法：sudo zsh scripts/bt-auto-recover-on.sh 用户名
# 撤销：sudo zsh scripts/bt-auto-recover-off.sh
set -e
if [ "$(id -u)" != "0" ]; then echo "请用 sudo 运行"; exit 1; fi
user="$1"
if [ -z "$user" ] || ! id "$user" >/dev/null 2>&1; then echo "用户名不对：$user"; exit 1; fi
tmp=$(mktemp /tmp/openremote-sudoers.XXXXXX)
print -r -- "$user ALL=(root) NOPASSWD: /usr/bin/killall bluetoothd" > "$tmp"
if ! /usr/sbin/visudo -cf "$tmp" >/dev/null; then rm -f "$tmp"; echo "规则语法检查没通过，没有改动"; exit 1; fi
chown root:wheel "$tmp"
chmod 440 "$tmp"
mv "$tmp" /etc/sudoers.d/openremote-bluetooth
echo "已允许 $user 免密码重启系统蓝牙服务"
