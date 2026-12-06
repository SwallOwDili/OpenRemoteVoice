#!/bin/zsh
# 撤销 bt-auto-recover-on.sh 加的那条 sudo 规则。
set -e
if [ "$(id -u)" != "0" ]; then echo "请用 sudo 运行"; exit 1; fi
rm -f /etc/sudoers.d/openremote-bluetooth
echo "已撤销"
