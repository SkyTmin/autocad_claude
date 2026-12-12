#!/usr/bin/env bash
# Сборка MarkRect и упаковка в zip. Нужен .NET SDK 10 (Linux или Windows).
set -euo pipefail
cd "$(dirname "$0")"
DOTNET="${DOTNET:-dotnet}"
"$DOTNET" build src/MarkRect.csproj -c Release
OUT=dist/MarkRect
rm -rf dist && mkdir -p "$OUT/MarkRect.bundle/Contents"/{R24,R25,R26}
cp package/PackageContents.xml "$OUT/MarkRect.bundle/"
cp src/bin/Release/net48/MarkRect.dll           "$OUT/MarkRect.bundle/Contents/R24/"
cp src/bin/Release/net8.0-windows/MarkRect.dll  "$OUT/MarkRect.bundle/Contents/R25/"
cp src/bin/Release/net10.0-windows/MarkRect.dll "$OUT/MarkRect.bundle/Contents/R26/"
cp package/install.cmd package/uninstall.cmd package/README.txt "$OUT/"
(cd dist && zip -qr MarkRect.zip MarkRect)
cp dist/MarkRect.zip ../../../install/MarkRect.zip
echo "Готово: install/MarkRect.zip"
