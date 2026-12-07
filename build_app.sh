#!/bin/bash
# Compila Capta y arma Capta.app en esta carpeta.
# Uso: abrí la Terminal, arrastrá este archivo adentro y apretá Enter.
set -e
cd "$(dirname "$0")"

if ! xcrun --find swift >/dev/null 2>&1; then
  echo "Faltan las herramientas de Apple. Se abre el instalador: aceptá y volvé a correr este script."
  xcode-select --install
  exit 1
fi

echo "▶︎ Compilando Capta (la primera vez tarda un par de minutos)…"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/Capta"

APP="Capta.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Capta"
cp Support/Info.plist "$APP/Contents/Info.plist"

# Firma local (gratis). Alcanza para usarla vos y para pasársela a amigos.
codesign --force --sign - "$APP"

# Zip listo para mandar
rm -f Capta.zip
ditto -c -k --keepParent "$APP" Capta.zip

echo ""
echo "✅ Listo: Capta.app (y Capta.zip para compartir)."
echo "   Abrila con doble clic. La primera vez macOS te pide permisos: aceptalos."
open -R "$APP"
