#!/usr/bin/env bash
# Android 构建：在装有 Flutter 的机器上执行（Windows 用 Git Bash / WSL 也可）
set -euo pipefail
cd "$(dirname "$0")/../app"

flutter --version
flutter pub get

# 分架构瘦身：仅打包真机 arm64-v8a 与老机 armeabi-v7a（剔除无用 x86_64），并剥离调试符号
flutter build apk --release --split-per-abi \
  --target-platform android-arm64,android-arm \
  --split-debug-info=build/app/outputs/symbols

echo
echo "产物："
ls -lh build/app/outputs/flutter-apk/*.apk
