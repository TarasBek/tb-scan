#!/bin/bash
# TB Scan — встановлення на Mac (Apple Silicon)
set -e
cd "$(dirname "$0")"
echo "=== TB Scan: встановлення ==="

# 1. Інструменти розробника Apple (потрібні для збирання програми)
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Потрібні Command Line Tools від Apple."
  echo "Зараз відкриється вікно — натисни «Встановити», дочекайся кінця і запусти цей скрипт ще раз."
  xcode-select --install || true
  exit 1
fi

# 2. Homebrew
if ! command -v brew >/dev/null 2>&1; then
  if [ -x /opt/homebrew/bin/brew ]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  else
    echo "Встановлюю Homebrew (попросить пароль від Mac)…"
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    eval "$(/opt/homebrew/bin/brew shellenv)"
  fi
fi

# 3. SANE — драйвер, який працює з Canon LiDE 210 без драйвера Canon
if ! brew list sane-backends >/dev/null 2>&1; then
  echo "Встановлюю sane-backends…"
  brew install sane-backends
fi

FIRST_INSTALL=1
if [ -d "/Applications/TB Scan.app" ] || [ -d "$HOME/Applications/TB Scan.app" ]; then FIRST_INSTALL=0; fi
if [ "$FIRST_INSTALL" = 1 ]; then
  echo ""
  echo "Шукаю сканер (він має бути підключений):"
  scanimage -L || true
  echo ""
fi

# 4. Збирання програми
APP="TB Scan.app"
rm -rf build
mkdir -p "build/$APP/Contents/MacOS" "build/$APP/Contents/Resources"
echo "Збираю програму…"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos13.0 \
  TBScan.swift -o "build/$APP/Contents/MacOS/TBScan"
cp Info.plist "build/$APP/Contents/Info.plist"

# Значок програми
ICONSET="build/AppIcon.iconset"
mkdir -p "$ICONSET"
for sz in 16 32 128 256 512; do
  sips -z $sz $sz icon.png --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
  sips -z $((sz*2)) $((sz*2)) icon.png --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "build/$APP/Contents/Resources/AppIcon.icns"
codesign --force --deep --sign - "build/$APP"

# 5. Закрити стару версію, якщо відкрита, і скопіювати в Програми
osascript -e 'quit app "TB Scan"' 2>/dev/null || true
sleep 1
pkill -x TBScan 2>/dev/null || true
if rm -rf "/Applications/$APP" 2>/dev/null && cp -R "build/$APP" /Applications/ 2>/dev/null; then
  DEST="/Applications/$APP"
else
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/$APP"
  cp -R "build/$APP" "$HOME/Applications/"
  DEST="$HOME/Applications/$APP"
fi
touch "$DEST"
if [ "$FIRST_INSTALL" = 1 ]; then killall Dock 2>/dev/null || true; fi   # оновити значок у Dock
echo ""
echo "Готово! Програма: $DEST"
open "$DEST"
