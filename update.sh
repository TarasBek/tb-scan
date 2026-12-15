#!/bin/bash
# TB Scan — встановлення / оновлення з GitHub
# Перший раз:  curl -fsSL https://raw.githubusercontent.com/TarasBek/tb-scan/main/update.sh | bash
set -e
REPO="https://github.com/TarasBek/tb-scan.git"
SRC="$HOME/Library/Application Support/TB Scan/src"
mkdir -p "$(dirname "$SRC")"

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Потрібні Command Line Tools від Apple. Встанови їх і запусти ще раз."
  xcode-select --install || true
  exit 1
fi

if [ -d "$SRC/.git" ]; then
  OLD=$(git -C "$SRC" rev-parse HEAD)
  git -C "$SRC" fetch --quiet origin
  git -C "$SRC" reset --quiet --hard origin/main
  NEW=$(git -C "$SRC" rev-parse HEAD)
  if [ "$OLD" = "$NEW" ] && [ -d "/Applications/TB Scan.app" -o -d "$HOME/Applications/TB Scan.app" ] && [ "$1" != "--force" ]; then
    echo "У тебе вже остання версія."
    exit 10
  fi
else
  rm -rf "$SRC"
  git clone --quiet "$REPO" "$SRC"
fi

echo "Нові зміни:"
git -C "$SRC" log -5 --pretty="  • %s" || true
bash "$SRC/install.sh"
