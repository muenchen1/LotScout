#!/bin/sh
# LotScout bauen: Universal (Intel und Apple Silicon), App-Paket, Ad-hoc-Signatur, ZIP.
set -e
cd "$(dirname "$0")"
VERSION=$(plutil -extract CFBundleShortVersionString raw Info.plist)
KENNUNG=$(plutil -extract CFBundleIdentifier raw Info.plist)
# Zwischendateien außerhalb des Projektordners (rund 600 MB), damit sie nicht mit Cloud-Ordnern abgeglichen werden
C="${LOTSCOUT_BAU:-$HOME/Library/Caches/LotScout-Bau}"
swift build -c release --triple x86_64-apple-macosx14.0 --scratch-path "$C/x86_64"
swift build -c release --triple arm64-apple-macosx14.0 --scratch-path "$C/arm64"
rm -rf build; A=build/LotScout.app
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources/de.lproj"
lipo -create "$C/x86_64/x86_64-apple-macosx/release/Auktionsarchiv" "$C/arm64/arm64-apple-macosx/release/Auktionsarchiv" -output "$A/Contents/MacOS/Auktionsarchiv"
cp Info.plist "$A/Contents/Info.plist"
# Buildnummer = Bauzeitpunkt JJJJMMTT.HHMM, im Fenster "Über LotScout" in Klammern hinter der Version sichtbar
BUILD=$(date +%Y%m%d.%H%M); plutil -replace CFBundleVersion -string "$BUILD" "$A/Contents/Info.plist"
cp Ressourcen/LotScout.icns "$A/Contents/Resources/LotScout.icns"
codesign --force -s - -r="designated => identifier \"$KENNUNG\"" "$A"
codesign --verify "$A"
( cd build && ditto -c -k --keepParent LotScout.app "LotScout-$VERSION.zip" )
echo "Fertig: build/LotScout.app und build/LotScout-$VERSION.zip (Build $BUILD, $(lipo -archs "$A/Contents/MacOS/Auktionsarchiv"))"
