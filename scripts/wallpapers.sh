#!/bin/bash
# Берёт стандартные обои из официальной прошивки iOS 13.7 для iPhone SE (2-го поколения)
# и кладёт их в пакет. Только для личного использования, в репозитории картинки не хранятся.
set -eu
ROOT="$PWD"
OUT="$ROOT/layout/Library/OldWallpaper15"
WORK=$(mktemp -d)
cd "$WORK"
mkdir mnt

# новый Homebrew требует явно доверять формулам из стороннего репозитория
brew tap blacktop/tap
brew trust --formula blacktop/tap/ipsw blacktop/tap/ipsw-frida || true
brew install blacktop/tap/ipsw
URL=$(ipsw download ipsw --device iPhone12,8 --version 13.7 --urls | grep -Eo 'https://[^ "]+\.ipsw' | head -1)
echo "$URL"
case "$URL" in https://updates.cdn-apple.com/*|https://*.apple.com/*) ;; *) echo "not an Apple URL"; exit 1;; esac
curl -sSfL -o fw.ipsw "$URL"
DMG=$(unzip -l fw.ipsw | awk '$4 ~ /\.dmg$/ {print $1" "$4}' | sort -rn | head -1 | cut -d' ' -f2)
unzip -q fw.ipsw "$DMG" && rm fw.ipsw
hdiutil attach -readonly -nobrowse -mountpoint "$WORK/mnt" "$DMG"
W="$WORK/mnt/Library/Wallpaper"
mkdir -p "$OUT/Stills" "$OUT/Live"

# первый файл по шаблону; пропуск файла считается ошибкой
pick() {
    local f
    f=$(find "$1" -type f -name "$2" ! -name "$3" | sort | head -1)
    [ -n "$f" ] || { echo "missing $2 in $1" >&2; exit 1; }
    echo "$f"
}
put() { cp "$1" "$2.${1##*.}"; }
folder() {
    local d
    d=$(find "$W/$1/iPhone" -maxdepth 1 -type d -name "$2.*" | head -1)
    [ -n "$d" ] || { echo "missing wallpaper $2" >&2; exit 1; }
    echo "$d"
}

# порядок как на экране Stills в iOS 13
n=0
for id in 1210 1230 1220 1240 500 395 365 370 375 380 385 390 1370 1375 1380 1405 1410 1415 400 335 340 345 350 355 360 305 310 315; do
    d=$(folder Stills "$id")
    n=$((n + 1))
    p="$OUT/Stills/$(printf '%02d' "$n")"
    if [ -n "$(find "$d" -name '*_Dark-375w*')" ]; then
        f=$(pick "$d" '*_Light-375w*' '*thumbnail*'); put "$f" "$p"
        f=$(pick "$d" '*_Dark-375w*' '*thumbnail*'); put "$f" "$p~dark"
        f=$(pick "$d" '*_Light.thumbnail*' '*.plist'); put "$f" "$p~thumb"
        f=$(pick "$d" '*_Dark.thumbnail*' '*.plist'); put "$f" "$p~darkthumb"
    else
        f=$(pick "$d" '*-375w-667h*' '*thumbnail*'); put "$f" "$p"
        f=$(pick "$d" '*.thumbnail*' '*.plist'); put "$f" "$p~thumb"
    fi
done

n=0
for id in 1100 1105 1110; do
    d=$(folder Live "$id")
    n=$((n + 1))
    p="$OUT/Live/$(printf '%02d' "$n")"
    f=$(pick "$d" '*.jpg' '*thumbnail*'); put "$f" "$p"
    f=$(pick "$d" '*.m4v' '*thumbnail*'); put "$f" "$p"
    f=$(pick "$d" '*.thumbnail*' '*.plist'); put "$f" "$p~thumb"
done

# миниатюры светлой и тёмной темы с экрана «Экран и яркость» iOS 13
mkdir -p "$OUT/Appearance"
CAR="$WORK/mnt/System/Library/PrivateFrameworks/Settings/DisplayAndBrightnessSettings.framework/Assets.car"
[ -f "$CAR" ] || { echo "missing appearance assets" >&2; exit 1; }
clang -fobjc-arc -framework AppKit "$ROOT/scripts/carpng.m" -o "$WORK/carpng"
"$WORK/carpng" "$CAR" "$OUT/Appearance"
# значки плеера iOS 13
mkdir -p "$OUT/Player"
GLYPHS="$WORK/mnt/System/Library/CoreServices/CoreGlyphs.bundle/Assets.car"
[ -f "$GLYPHS" ] || { echo "missing symbol assets" >&2; exit 1; }
"$WORK/carpng" "$GLYPHS" "$OUT/Player" glyphs
# значки Пункта управления iOS 13
mkdir -p "$OUT/Control"
BUNDLES="$WORK/mnt/System/Library/ControlCenter/Bundles"
"$WORK/carpng" "$BUNDLES/ConnectivityModule.bundle/Assets.car" "$OUT/Control" named AirplaneGlyph
"$WORK/carpng" "$BUNDLES/FlashlightModule.bundle/Assets.car" "$OUT/Control" named FlashlightOn FlashlightOff
# значок камеры лежит в наборе модуля под именем AppIcon
"$WORK/carpng" "$BUNDLES/CameraModule.bundle/Assets.car" "$OUT/Control" named AppIcon
mv "$OUT/Control/AppIcon@2x.png" "$OUT/Control/CameraGlyph@2x.png"
# значок AirPlay в углу маленького плеера пункта управления: Core Animation-пакет из MediaControls (для CC12)
cp -R "$WORK/mnt/System/Library/PrivateFrameworks/MediaControls.framework/AudioRoutingCorner.ca" "$OUT/Control/"
test -f "$OUT/Control/AudioRoutingCorner.ca/main.caml"
# молния справа от батареи при зарядке на iPhone с кнопкой «Домой» (для CC12)
"$WORK/carpng" "$WORK/mnt/System/Library/PrivateFrameworks/UIKitCore.framework/Artwork.bundle/Assets.car" "$OUT/Control" named Black_lightning
# крестик развёрнутого уведомления из PlatterKit
"$WORK/carpng" "$WORK/mnt/System/Library/PrivateFrameworks/PlatterKit.framework/Assets.car" "$OUT/Control" named x
mv "$OUT/Control/x@2x.png" "$OUT/Control/DismissX@2x.png"
# значки устройств из списка AirPlay iOS 13 (MediaPlayer.framework), для CC12 и плеера на экране блокировки
mkdir -p "$OUT/Routes"
for name in iphone airpods speaker genericBluetooth headphones appleTV homePod; do
    "$WORK/carpng" "$WORK/mnt/System/Library/Frameworks/MediaPlayer.framework/Assets.car" "$OUT/Routes" named "$name" || echo "no route icon $name" >&2
done
test -f "$OUT/Routes/iphone@2x.png"
# значки главного списка настроек: пока только перечень имён в сводку сборки
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    for car in PrivateFrameworks/PreferencesUI.framework PrivateFrameworks/Preferences.framework; do
        d="$WORK/mnt/System/Library/$car"
        { echo "### names $car"; echo '~~~'; ls "$d" | grep -v lproj; [ -f "$d/Assets.car" ] && xcrun assetutil --info "$d/Assets.car" | grep '"Name"' | sort -u; echo '~~~'; } >> "$GITHUB_STEP_SUMMARY" || true
    done
    { echo "### names Preferences.app"; echo '~~~'; ls "$WORK/mnt/Applications/Preferences.app" | grep -v lproj; xcrun assetutil --info "$WORK/mnt/Applications/Preferences.app/Assets.car" | grep '"Name"' | sort -u; echo '~~~'; } >> "$GITHUB_STEP_SUMMARY" || true
fi
# значки разделов настроек iOS 13
mkdir -p "$OUT/Settings"
cp "$WORK/mnt/System/Library/PrivateFrameworks/Preferences.framework/iconCache@2x.artwork" "$OUT/Settings/"
# плитка «Dynamic» в выборе обоев, вариант для экрана 4,7 дюйма
mkdir -p "$OUT/Dynamic"
cp "$WORK/mnt/System/Library/ProceduralWallpaper/ProceduralWallpapers.bundle/NewBokeh-Dark-Mixed_thumb-667h.png" "$OUT/Dynamic/tile.png"
# динамические обои iOS 13: картинки кружков (файлов с цветами вариантов в прошивке нет)
mkdir -p "$OUT/Bokeh"
find "$WORK/mnt/System/Library" -type f -name 'bokehCircle*.png' -exec cp {} "$OUT/Bokeh/" \;
for f in bokehCircle{,_2,_4,_6,_12,_15,_20}.png; do
    [ -f "$OUT/Bokeh/$f" ] || { echo "missing $f" >&2; exit 1; }
done
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    { echo "### bokeh files"; echo '~~~'; ls -l "$OUT/Bokeh"; sips -g pixelWidth -g pixelHeight "$OUT/Bokeh"/*.png
      echo '~~~'; } >> "$GITHUB_STEP_SUMMARY" || true
fi
# в сводку сборки: чтобы посмотреть картинки, не скачивая пакет
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    for f in "$OUT"/Control/*.png "$OUT"/Dynamic/*.png; do
        { echo "### tile $(basename "$f")"; echo '~~~'; sips -Z 200 "$f" --out "$WORK/small.png" >/dev/null; base64 -i "$WORK/small.png"; echo '~~~'; } >> "$GITHUB_STEP_SUMMARY"
    done
fi

hdiutil detach "$WORK/mnt" || true
rm -f "$WORK/$DMG"

# значок камеры экрана блокировки и значок «Карт» берутся из самой iOS 13.4.1
URL=$(ipsw download ipsw --device iPhone12,8 --version 13.4.1 --urls | grep -Eo 'https?://[^ "]+\.ipsw' | head -1)
echo "$URL"
case "$URL" in https://updates.cdn-apple.com/*|https://*.apple.com/*|http://updates-http.cdn-apple.com/*|http://*.apple.com/*) ;; *) echo "not an Apple URL"; exit 1;; esac
curl -sSfL --retry 3 -o fw.ipsw "$URL"
DMG=$(unzip -l fw.ipsw | awk '$4 ~ /\.dmg$/ {print $1" "$4}' | sort -rn | head -1 | cut -d' ' -f2)
unzip -q fw.ipsw "$DMG" && rm fw.ipsw
hdiutil attach -readonly -nobrowse -mountpoint "$WORK/mnt" "$DMG"
# значки вкладок «Телефона» iOS 13.4.1
mkdir -p "$OUT/Phone"
"$WORK/carpng" "$WORK/mnt/Applications/MobilePhone.app/Assets.car" "$OUT/Phone" named tabbar_keypad
test -f "$OUT/Phone/tabbar_keypad@2x.png"
# остальные значки вкладок «Телефона» 13.4.1: Избранное, Недавние, Контакты — из общего набора UIKit, Голосовая почта — своя
"$WORK/carpng" "$WORK/mnt/Applications/MobilePhone.app/Assets.car" "$OUT/Phone" named tabbar_voicemail || echo "no tabbar_voicemail" >&2
for name in UITabBarFavoritesTemplate UITabBarHistoryTemplate UITabBarRecentsTemplate UITabBarContactsTemplate; do
    "$WORK/carpng" "$WORK/mnt/System/Library/PrivateFrameworks/UIKitCore.framework/Artwork.bundle/Assets.car" "$OUT/Phone" named "$name" || echo "no $name" >&2
done
mkdir -p "$OUT/Home"
"$WORK/carpng" "$WORK/mnt/System/Library/PrivateFrameworks/CoverSheet.framework/Assets.car" "$OUT/Home" named SBCameraPageIndicator
# крестик удаления значка из режима редактирования iOS 13.4.1
"$WORK/carpng" "$WORK/mnt/System/Library/PrivateFrameworks/SpringBoardHome.framework/Assets.car" "$OUT/Home" named IconCloseBoxX
test -f "$OUT/Home/IconCloseBoxX@2x.png"
# значки статус-бара iOS 13.4.1: набор системных символов и картинки геопозиции и VPN
mkdir -p "$OUT/Status"
for glyphs in CoreGlyphs CoreGlyphsPrivate; do
    from="$WORK/mnt/System/Library/CoreServices/$glyphs.bundle"
    [ -f "$from/Assets.car" ] || { echo "no $glyphs" >&2; continue; }
    mkdir -p "$OUT/Status/$glyphs.bundle"
    cp "$from/Assets.car" "$from/Info.plist" "$OUT/Status/$glyphs.bundle/"
done
test -f "$OUT/Status/CoreGlyphs.bundle/Assets.car"
# галочка списка устройств — рисунок из самой iOS 13.4.1: по имени iOS 17 подставляет свой
"$WORK/carpng" "$OUT/Status/CoreGlyphs.bundle/Assets.car" "$OUT/Player" check
test -f "$OUT/Player/checkmark.png"
# значок AirPlay карточки плеера — анимированный пакет из iOS 13.4.1 с состоянием «playpause»
# (-[MediaControlsRoutingButtonView _updateGlyphState]): он же рисует ⏯, пока открыт список
MC="$WORK/mnt/System/Library/PrivateFrameworks/MediaControls.framework"
ditto "$MC/AudioRoutingControl-Dark.ca" "$OUT/Player/AudioRoutingControl-Dark.ca"
test -f "$OUT/Player/AudioRoutingControl-Dark.ca/main.caml"
grep -q playpause "$OUT/Player/AudioRoutingControl-Dark.ca/main.caml"
du -sh "$OUT"/Status/*
"$WORK/carpng" "$WORK/mnt/System/Library/PrivateFrameworks/UIKitCore.framework/Artwork.bundle/Assets.car" "$OUT/Status" named Black_Location Black_Geofence Black_VPN
test -f "$OUT/Status/Black_Location@2x.png"
# «Карты» — удаляемое приложение, поэтому может лежать не в /Applications
MAPS=$(find "$WORK/mnt/Applications" "$WORK/mnt/private/var" -type d -name Maps.app 2>/dev/null | head -1)
[ -n "$MAPS" ] || { echo "missing Maps.app" >&2; exit 1; }
echo "$MAPS"; ls "$MAPS" | grep -iE 'icon|Assets' || true
if [ -f "$MAPS/AppIcon60x60@2x.png" ]; then
    cp "$MAPS/AppIcon60x60@2x.png" "$OUT/Home/Maps@2x.png"
else
    "$WORK/carpng" "$MAPS/Assets.car" "$OUT/Home" named AppIcon
    mv "$OUT/Home/AppIcon@2x.png" "$OUT/Home/Maps@2x.png"
fi
# значки всех системных приложений iOS 13.4.1 (по идентификатору приложения): картинка 60x60@2x лежит рядом с
# приложением или в его Assets.car под именем значка; «Календарь» и «Часы» рисуются в самом твике
mkdir -p "$OUT/Home/Icons"
find "$WORK/mnt/Applications" "$WORK/mnt/private/var/staged_system_apps" -maxdepth 2 -type d -name '*.app' 2>/dev/null | while IFS= read -r APP; do
    ID=$(plutil -extract CFBundleIdentifier raw -o - "$APP/Info.plist" 2>/dev/null) || continue
    case "$ID" in com.apple.mobilecal|com.apple.mobiletimer) continue;; com.apple.*) ;; *) continue;; esac
    NAME=$(plutil -extract CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName raw -o - "$APP/Info.plist" 2>/dev/null) || NAME=AppIcon
    DEST="$OUT/Home/Icons/$ID@2x.png"
    LOOSE=$(find "$APP" -maxdepth 1 -type f -name '*60x60@2x*.png' 2>/dev/null | head -1)
    if [ -n "$LOOSE" ]; then
        cp "$LOOSE" "$DEST"
    elif [ -f "$APP/Assets.car" ]; then
        TMP=$(mktemp -d)
        if "$WORK/carpng" "$APP/Assets.car" "$TMP" named "$NAME" && [ -f "$TMP/$NAME@2x.png" ]; then
            mv "$TMP/$NAME@2x.png" "$DEST"
        else
            echo "no icon $NAME in $APP" >&2
        fi
        rm -rf "$TMP"
    else
        echo "no icon files in $APP" >&2
    fi
done || true
echo "app icons: $(ls "$OUT/Home/Icons" | wc -l)"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    { echo "### app icons"; echo '~~~'; ls "$OUT/Home/Icons"; echo '~~~'; } >> "${GITHUB_STEP_SUMMARY:-}" || true
fi
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    for f in "$OUT"/Home/*.png; do
        { echo "### home $(basename "$f")"; echo '~~~'; sips -g pixelWidth -g pixelHeight "$f"; sips -s format png "$f" --out "$WORK/small.png" >/dev/null; base64 -i "$WORK/small.png"; echo '~~~'; } >> "$GITHUB_STEP_SUMMARY" || true
    done
fi

hdiutil detach "$WORK/mnt" || true
rm -rf "$WORK" || true
ls -l "$OUT/Stills" "$OUT/Live" "$OUT/Appearance" "$OUT/Player" "$OUT/Control" "$OUT/Dynamic" "$OUT/Home"
