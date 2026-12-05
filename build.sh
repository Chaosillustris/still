#!/bin/zsh
# Сборка Still.app без Xcode: ./build.sh  (ещё и установить в Программы: ./build.sh install)
set -e
cd "$(dirname "$0")"
APP=build/Still.app
rm -rf $APP
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
# универсальная сборка: Apple Silicon + Intel
ARCHS=(arm64 x86_64); FLAGS=()
# ./build.sh debug — быстрая тестовая сборка с «пультом» DebugHook (только arm64, в build/debug)
if [ "$1" = "debug" ]; then ARCHS=(arm64); FLAGS=(-D STILL_DEBUG); APP=build/debug/Still.app; rm -rf $APP; mkdir -p $APP/Contents/MacOS $APP/Contents/Resources; fi
for ARCH in $ARCHS; do
  swiftc -O -swift-version 5 $FLAGS -target $ARCH-apple-macos14.0 -parse-as-library \
    Sources/*.swift -o build/Still-$ARCH
done
lipo -create ${ARCHS/#/build/Still-} -output $APP/Contents/MacOS/Still
rm ${ARCHS/#/build/Still-}
cp Info.plist $APP/Contents/
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns $APP/Contents/Resources/
codesign --force --sign - $APP
echo "Собрано: $APP"
[ "$1" = "debug" ] && exit 0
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
