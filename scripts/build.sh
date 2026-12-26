#!/bin/bash
# Собирает build/Tunnels.app. С ключом --install ставит приложение в ~/Applications.
# SIGN_IDENTITY — необязательный сертификат для подписи; по умолчанию подпись локальная («-»).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Tunnels
binary="$(swift build -c release --show-bin-path)/Tunnels"
app="build/Tunnels.app"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/Tunnels"
# Имена функций в готовом приложении не нужны; заодно из файла уходят пути этого компьютера.
strip -Sx "$app/Contents/MacOS/Tunnels"
cp Resources/Info.plist "$app/Contents/Info.plist"

# Иконка рисуется кодом один раз; чтобы перерисовать, удалите Resources/AppIcon.icns.
if [ ! -f Resources/AppIcon.icns ]; then
    swift scripts/make-icon.swift build/AppIcon.iconset
    iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
echo "Готово: $app"

if [ "${1:-}" = "--install" ]; then
    target="$HOME/Applications/Tunnels.app"
    # Работающую копию закрываем обычным способом: она сама остановит свои ssh.
    if pkill -TERM -f "^$target/Contents/MacOS/Tunnels"; then
        for _ in $(seq 50); do pgrep -f "^$target/Contents/MacOS/Tunnels" >/dev/null || break; sleep 0.1; done
    fi
    mkdir -p "$HOME/Applications"
    rm -rf "$target"
    ditto "$app" "$target"
    echo "Установлено: $target"
fi
