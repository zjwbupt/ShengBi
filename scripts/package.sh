#!/bin/zsh
# 打包 DMG 到 build/。默认不含模型（首次打开时下载），用临时签名，不带个人信息。
#   scripts/package.sh                 适合公开分发
#   scripts/package.sh --with-model    自带已安装的 1.7B 模型，约 2.5 GB，适合离线安装
set -euo pipefail
cd "${0:A:h}/.."
export SIGN_ID="${SIGN_ID:--}"
VER=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
./scripts/build.sh
D=build/dmg; OUT=build/ShengBi-$VER.dmg
rm -rf $D; mkdir -p $D; ditto build/ShengBi.app $D/ShengBi.app
if [[ "${1:-}" == --with-model ]]; then
  OUT=build/ShengBi-$VER-with-model.dmg
  M="$HOME/Library/Application Support/ShengBi/models/qwen3-asr-1.7b"
  [[ -f "$M/decoder.gguf" && -f "$M/mmproj.gguf" ]] || { echo "请先在 app 里下载 1.7B 模型"; exit 1 }
  cp -Rc "$M" $D/ShengBi.app/Contents/Resources/
  codesign --force --sign "$SIGN_ID" $D/ShengBi.app
fi
codesign --verify --strict $D/ShengBi.app
ln -s /Applications $D/Applications
cat > $D/安装说明.txt <<'T'
声笔：macOS 本地语音输入法

要求：Apple 芯片（M1 或更新）的 Mac，macOS 14 以上。

1. 把 ShengBi 拖到旁边的 Applications 文件夹，然后打开它。
2. 如果提示无法验证开发者：系统设置 → 隐私与安全性 → 拉到最下面点“仍要打开”。
3. 允许使用麦克风；再到 系统设置 → 隐私与安全性 → 辅助功能 里打开声笔。
4. 如果弹出模型选择窗口，选一个下载。之后识别不需要联网。
5. 按住 🎤（F5）或右 Option/Alt 说话，松开后文字出现在光标处。短按一下可免按，Esc 取消。
T
rm -f "$OUT"
hdiutil create -quiet -volname 声笔 -srcfolder $D -fs APFS -format ULFO "$OUT"
rm -rf $D
echo "已打包：$PWD/$OUT"
