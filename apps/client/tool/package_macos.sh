#!/usr/bin/env bash
# Упаковывает собранное приложение для macOS в образ диска (DMG) для раздачи с сайта.
# Сначала: tool/build_core_macos.sh && flutter build macos --release
# По умолчанию выпускает AstatVPN.dmg с оформлением «Терминал» (нужен dmgbuild).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/macos/Build/Products/Release/AstatVPN.app"
OUT="$ROOT/build/installer"
STYLE="${1:-terminal}"
NAME="AstatVPN"
DMGBUILD="${ASTAT_DMGBUILD:-dmgbuild}"
case "$STYLE" in
  terminal) VOLUME="AstatVPN" ;;
  orbit) VOLUME="AstatVPN — Орбита" ;;
  mono) VOLUME="AstatVPN — Монохром" ;;
  *) echo "Использование: $0 [terminal|orbit|mono]"; exit 2 ;;
esac
if [ -n "${1:-}" ]; then
  NAME="AstatVPN-$STYLE"
  if [ "$STYLE" = terminal ]; then
    VOLUME="AstatVPN — Терминал"
  fi
fi
if ! command -v "$DMGBUILD" >/dev/null; then
  echo "Для оформления DMG установите dmgbuild в Python-окружение."
  exit 1
fi
[ -d "$APP" ] || { echo "Нет $APP: сначала соберите приложение"; exit 1; }
[ -x "$APP/Contents/Resources/astat-helper" ] || { echo "В приложении нет службы: выполните tool/build_core_macos.sh и соберите заново"; exit 1; }
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
STAGED_APP="$STAGE/AstatVPN.app"
ditto "$APP" "$STAGED_APP"
# Flutter может пересобрать App.framework после последней подписи оболочки.
# Если подпись локальная, обновляем её перед упаковкой. Подпись Developer ID сохраняем.
if ! codesign --verify --deep --strict "$STAGED_APP" 2>/dev/null; then
  if codesign -dv "$STAGED_APP" 2>&1 | grep -qx 'Signature=adhoc'; then
    codesign --force --sign - --preserve-metadata=identifier,entitlements,flags,runtime "$STAGED_APP"
  fi
  codesign --verify --deep --strict "$STAGED_APP"
fi
mkdir -p "$OUT"
DESIGN="$ROOT/tool/macos_installer"
swift -module-cache-path "$STAGE/swift-cache" "$DESIGN/background.swift" "$STYLE" "$STAGE"
"$DMGBUILD" -s "$DESIGN/layout.py" -D "style=$STYLE" -D "stage=$STAGE" "$VOLUME" "$STAGE/AstatVPN.dmg"
mv -f "$STAGE/AstatVPN.dmg" "$OUT/$NAME.dmg"
echo "Готово: $OUT/$NAME.dmg"
