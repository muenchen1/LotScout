#!/bin/sh
# LotScout bauen: Universal (Intel und Apple Silicon), App-Paket, Ad-hoc-Signatur, ZIP.
set -e
cd "$(dirname "$0")"
VERSION=$(plutil -extract CFBundleShortVersionString raw Info.plist)
KENNUNG=$(plutil -extract CFBundleIdentifier raw Info.plist)
swift build -c release --triple x86_64-apple-macosx14.0 --scratch-path .build/x86_64
swift build -c release --triple arm64-apple-macosx14.0 --scratch-path .build/arm64
rm -rf build; A=build/LotScout.app
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources/de.lproj"
lipo -create .build/x86_64/x86_64-apple-macosx/release/Auktionsarchiv .build/arm64/arm64-apple-macosx/release/Auktionsarchiv -output "$A/Contents/MacOS/Auktionsarchiv"
cp Info.plist "$A/Contents/Info.plist"
cp Ressourcen/LotScout.icns "$A/Contents/Resources/LotScout.icns"
codesign --force -s - -r="designated => identifier \"$KENNUNG\"" "$A"
codesign --verify "$A"
( cd build && ditto -c -k --keepParent LotScout.app "LotScout-$VERSION.zip" )
echo "Fertig: build/LotScout.app und build/LotScout-$VERSION.zip ($(lipo -archs "$A/Contents/MacOS/Auktionsarchiv"))"
