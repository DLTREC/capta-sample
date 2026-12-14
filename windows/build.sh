#!/bin/bash
# Compila capta-probe.exe desde Linux o macOS con mingw-w64 y corre las pruebas del núcleo.
#   Linux: apt install gcc-mingw-w64-x86-64    macOS: brew install mingw-w64
set -e
cd "$(dirname "$0")"
mkdir -p dist
x86_64-w64-mingw32-gcc -O2 -s -Wall -Wno-unused-function -municode -static \
  -o dist/capta-probe.exe src/capta_probe.c -lole32 -lm
cc -O2 -Wno-unused-function -o dist/test_core tests/test_core.c -lm && ./dist/test_core
cc -O2 -o dist/test_drift tests/test_drift.c -lm && ./dist/test_drift
python3 tests/test_signal.py make "dist/Capta prueba 90s.wav"
echo "Listo: dist/capta-probe.exe"
