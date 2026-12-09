#!/bin/bash
# 编译并打包成 Crisp.app（需要 Xcode 命令行工具：xcode-select --install）
# 同时包含 Apple 芯片（arm64）和 Intel（x86_64）两种版本，支持 macOS 14 及以上
set -euo pipefail
cd "$(dirname "$0")"
for arch in arm64 x86_64; do
  swiftc -swift-version 5 -O -target ${arch}-apple-macos14.0 -import-objc-header Bridge.h main.swift DDC.swift \
    -framework AppKit -framework ServiceManagement -o Crisp-$arch
done
lipo -create Crisp-arm64 Crisp-x86_64 -output Crisp
rm -f Crisp-arm64 Crisp-x86_64
A="build/Crisp.app"
rm -rf "$A"
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
mv Crisp "$A/Contents/MacOS/Crisp"
cp icon/Crisp.icns "$A/Contents/Resources/Crisp.icns"
cp Info.plist "$A/Contents/Info.plist"
codesign --force --deep -s - "$A"
echo "已生成 $A ，拖进“应用程序”文件夹即可使用"
