#!/bin/bash
# Собирает Обои.app и ставит в /Applications. Запуск: ./build.sh
set -e
cd "$(dirname "$0")"
APP="build/Обои.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
  -o "$APP/Contents/MacOS/Oboi" Sources/*.swift
[ -f icon.icns ] || python3 icon.py
cp icon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force -s - "$APP"
# заменить установленную копию
pkill -x Oboi 2>/dev/null && sleep 1 || true
rm -rf "/Applications/Обои.app"
cp -R "$APP" /Applications/
echo "Готово: /Applications/Обои.app"
