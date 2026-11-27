#!/bin/zsh
# Přegeneruje Xcode projekt, sestaví podepsanou appku a spustí ji (běžící instanci předtím ukončí).
set -euo pipefail
cd "${0:A:h}/.."

APP="build/DerivedData/Build/Products/Debug/Networker.app"

echo "▸ xcodegen generate"
xcodegen generate --quiet

echo "▸ xcodebuild (Debug, podepsáno)"
xcodebuild -project Networker.xcodeproj -scheme Networker -configuration Debug \
  -derivedDataPath build/DerivedData -allowProvisioningUpdates -quiet build

if pgrep -xq Networker; then
  echo "▸ ukončuji běžící Networker"
  osascript -e 'tell application id "dev.networker.mac" to quit' >/dev/null 2>&1 || true
  for _ in {1..20}; do pgrep -xq Networker || break; sleep 0.25; done
  pkill -x Networker 2>/dev/null || true
fi

echo "▸ spouštím $APP"
open "$APP"
