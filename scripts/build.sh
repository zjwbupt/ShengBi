#!/bin/zsh
# 编译并打包 build/ShengBi.app；加 --install 会装到 /Applications 并启动。
set -euo pipefail
cd "${0:A:h}/.."
V=vendor/llama
[[ -f $V/lib/libmtmd.a ]] || ./scripts/build-llama.sh
A=build/ShengBi.app
rm -rf $A; mkdir -p $A/Contents/{MacOS,Resources}
if [[ ! -f build/AppIcon.icns ]]; then
  swift scripts/icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
clang++ -std=c++17 -O2 -Wno-deprecated-declarations -mmacosx-version-min=14.0 -I $V/include -c Sources/QwenASR.cpp -o build/QwenASR.o
swiftc -O -swift-version 5 -file-prefix-map "$PWD/=" -parse-as-library -target arm64-apple-macos14.0 -suppress-warnings \
  -import-objc-header Sources/Bridge.h Sources/*.swift build/QwenASR.o $V/lib/*.a -lc++ \
  -framework Metal -framework MetalKit -framework Accelerate -framework CryptoKit -o $A/Contents/MacOS/ShengBi
cp Info.plist $A/Contents/; cp build/AppIcon.icns LICENSE THIRD_PARTY_NOTICES.txt $A/Contents/Resources/
# 用固定证书签名，这样重新编译后系统权限不会失效；没有证书就用临时签名。
# 签名会包含证书里的邮箱；要公开分发又不想暴露，用 SIGN_ID=- 改成临时签名。
ID=${SIGN_ID:-$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID/{print $2; exit}')}
codesign --force --sign "${ID:--}" $A
codesign --verify --strict $A && echo "已生成 $PWD/$A"
if [[ "${1:-}" == --install ]]; then
  pkill -x ShengBi || true
  rm -rf /Applications/ShengBi.app; ditto $A /Applications/ShengBi.app
  open /Applications/ShengBi.app; echo "已安装并启动 /Applications/ShengBi.app"
fi
