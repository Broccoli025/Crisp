#!/bin/bash
# 编译并打包成 高清屏.app（需要 Xcode 命令行工具：xcode-select --install）
set -euo pipefail
cd "$(dirname "$0")"
swiftc -swift-version 5 -O -import-objc-header Bridge.h main.swift \
  -framework AppKit -framework ServiceManagement -o HiDPI
A="build/高清屏.app"
rm -rf "$A"
mkdir -p "$A/Contents/MacOS"
mv HiDPI "$A/Contents/MacOS/HiDPI"
cp Info.plist "$A/Contents/Info.plist"
codesign --force --deep -s - "$A"
echo "已生成 $A ，拖进“应用程序”文件夹即可使用"
