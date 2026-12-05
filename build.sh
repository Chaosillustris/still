#!/bin/zsh
# Сборка Still.app без Xcode: ./build.sh  (ещё и установить в Программы: ./build.sh install)
set -e
cd "$(dirname "$0")"
APP=build/Still.app
rm -rf $APP
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
# универсальная сборка: Apple Silicon + Intel
for ARCH in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $ARCH-apple-macos14.0 -parse-as-library \
    Sources/*.swift -o build/Still-$ARCH
done
lipo -create build/Still-arm64 build/Still-x86_64 -output $APP/Contents/MacOS/Still
rm build/Still-arm64 build/Still-x86_64
cp Info.plist $APP/Contents/
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns $APP/Contents/Resources/
codesign --force --sign - $APP
echo "Собрано: $APP"
# архив для отправки (ditto сохраняет подпись и атрибуты)
rm -f build/Still.zip
ditto -c -k --keepParent $APP build/Still.zip
echo "Архив: build/Still.zip"
if [ "$1" = "install" ]; then
  rm -rf /Applications/Still.app
  cp -R $APP /Applications/
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Still.app
  echo "Установлено: /Applications/Still.app"
fi
