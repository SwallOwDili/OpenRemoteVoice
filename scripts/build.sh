#!/bin/zsh
# 编译并打包成 build/OpenRemoteVoice.app，签名后装进 /Applications/OpenRemoteVoice.app。
# 对外名字是 OpenRemoteVoice；包名、程序文件名（进程名）、配置位置仍沿用 OpenRemote，改名不丢配置和授权。
# 用法: ./build.sh [run]     加 run 则装好后（重新）启动；不加 run 时，原来开着的也会用新版重新打开
# 装到 /Applications 不需要 sudo（管理员账户对它有写权限）；没有写权限时只打包，不安装。
#
# 环境变量：
#   OPENREMOTE_SIGNING_IDENTITY  签名证书名（钥匙串里的），默认「OpenRemoteVoice Signing」；找不到就失败，没有兜底。
#   OPENREMOTE_ARCH              arm64 / x86_64 / universal，默认本机架构。
#   OPENREMOTE_VERSION           发版版本号（如 v0.2.0），写进 Info.plist；不设时为「分支-提交号」或 draft。
#   OPENREMOTE_PACKAGE_ONLY=1    只打包不安装（发版流水线用）。
set -euo pipefail
project_dir="${0:A:h:h}"
cd "$project_dir"

# 签名：系统认"包名 + 签名证书"来保留输入监控、辅助功能、蓝牙授权。证书一换，这些权限全部要重新授权，
# 所以这里没有任何兜底：找不到指定的证书就报错退出，不会退回临时签名（ad-hoc）或别的证书。
# 默认用作者的自签名证书「OpenRemoteVoice Signing」；自己编译时用 OPENREMOTE_SIGNING_IDENTITY 指定你自己的证书，
# 并且以后一直用同一张。
name="${OPENREMOTE_SIGNING_IDENTITY:-OpenRemoteVoice Signing}"
if ! security find-identity -p codesigning 2>/dev/null | grep -qF "\"$name\""; then
  print -u2 "钥匙串里找不到签名证书「$name」，不签名、不安装。"
  print -u2 "自己编译：打开「钥匙串访问 → 证书助理 → 创建证书」，证书类型选「代码签名」，建一张自签名证书，"
  print -u2 "然后运行：OPENREMOTE_SIGNING_IDENTITY=\"你的证书名\" ./build.sh run"
  print -u2 "以后每次都用同一张证书，升级后权限就不用重新授权。"
  exit 1
fi

# 按架构分别编译（只需命令行工具，不需要完整 Xcode），universal 时再用 lipo 合并。
archs=("${OPENREMOTE_ARCH:-$(uname -m)}")
[[ "${archs[1]}" == "universal" ]] && archs=(arm64 x86_64)
app="$project_dir/build/OpenRemoteVoice.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
bins=()
for a in "${archs[@]}"; do
  [[ "$a" == "arm64" || "$a" == "x86_64" ]] || { print -u2 "不支持的架构：$a（可选 arm64 / x86_64 / universal）"; exit 1; }
  if [[ "$a" == "$(uname -m)" ]]; then
    scratch=(); else scratch=(--triple "$a-apple-macosx13.0" --scratch-path ".build/$a"); fi
  swift build -c release --product OpenRemote "${scratch[@]}"
  bins+=("$(swift build -c release --product OpenRemote "${scratch[@]}" --show-bin-path)/OpenRemote")
done
if (( ${#bins} > 1 )); then
  lipo -create "${bins[@]}" -output "$app/Contents/MacOS/OpenRemote"
else
  cp "${bins[1]}" "$app/Contents/MacOS/OpenRemote"
fi
cp Resources/Info.plist "$app/Contents/Info.plist"
# 版本号：发版时由 OPENREMOTE_VERSION（Release 标签）注入；本地编译写成「分支-提交号」或 draft。应用内更新靠它判断新旧。
python3 scripts/version.py --plist "$app/Contents/Info.plist" >/dev/null
mkdir -p "$app/Contents/Resources"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp LICENSE NOTICE LICENSE.zh-CN.txt NOTICE.zh-CN.txt "$app/Contents/Resources/"
# 蓝牙配对兼容模式的开关脚本：设置里的开关用管理员权限运行它们（和手动 sudo 运行的是同一份）。
cp scripts/bt-ctkd-off.sh scripts/bt-ctkd-restore.sh scripts/bt-voice-fast.sh scripts/bt-voice-fast-restore.sh scripts/bt-auto-recover-on.sh scripts/bt-auto-recover-off.sh scripts/vmic-install.sh "$app/Contents/Resources/"

# 签名（证书在编译前已检查）
codesign --force --sign "$name" --identifier io.github.SwallOwDili.OpenRemote "$app"
codesign --verify --deep --strict "$app"
codesign -d -r- "$app" 2>&1 | grep designated
echo "$app"

# 发版流水线（OPENREMOTE_PACKAGE_ONLY=1）只打包，不装进本机、不启动。
[[ "${OPENREMOTE_PACKAGE_ONLY:-0}" == "1" ]] && exit 0

# 安装：先退出正在运行的（运行中的程序文件被换掉，系统会因签名对不上把它杀掉），换成新版，原来开着的再打开。
installed="/Applications/OpenRemoteVoice.app"
old_installed="/Applications/OpenRemote.app"   # 改名前的旧版
was_running=false
pgrep -x OpenRemote >/dev/null && was_running=true
if [ -w /Applications ]; then
  if $was_running; then pkill -x OpenRemote; while pgrep -x OpenRemote >/dev/null; do sleep 0.1; done; fi
  rm -rf "$installed"
  ditto "$app" "$installed"
  if [ -d "$old_installed" ]; then rm -rf "$old_installed"; echo "已删除改名前的旧版 $old_installed"; fi
  echo "已安装 → $installed"
  launch="$installed"
else
  echo "没有 /Applications 的写权限，只打包不安装"
  launch="$app"
  if $was_running && [ "${1:-}" = "run" ]; then pkill -x OpenRemote; sleep 0.5; fi
fi
if [ "${1:-}" = "run" ] || $was_running; then open "$launch"; fi
