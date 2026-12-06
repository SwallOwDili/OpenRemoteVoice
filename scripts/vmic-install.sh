#!/bin/zsh
# 安装虚拟声卡 BlackHole 2ch（用管理员权限运行）：参数是已下载的官方安装包路径和它应有的 SHA-256。
# 安装前以 root 身份再核对一遍：SHA-256 一致、安装包由 Existential Audio 的 Apple 开发者证书签名。任何一项不对就不装。
set -euo pipefail
pkg="$1"; want="$2"
team="Developer ID Installer: Existential Audio Inc. (Q5C99V536K)"
got="$(shasum -a 256 "$pkg" | awk '{print $1}')"
[[ "$got" == "$want" ]] || { print -u2 "安装包校验不符（SHA-256 不一致），没有安装。"; exit 1; }
pkgutil --check-signature "$pkg" | grep -qF "$team" || { print -u2 "安装包签名不是 Existential Audio，没有安装。"; exit 1; }
/usr/sbin/installer -pkg "$pkg" -target /
# 重启系统音频服务，新声卡才会出现（正在播放的声音会断一下）。
killall coreaudiod 2>/dev/null || true
