# Capta para Windows · prueba de captura 1

> **Esto todavía no es Capta para Windows.** Es una prueba técnica sin interfaz para comprobar que la captura del audio del sistema funciona bien en PCs reales antes de construir la app. **Todavía no se validó en una PC física con Windows.** Si buscás la app de Mac, está en la rama `main`.

## Qué hace

- Captura todo lo que suena en la PC (la salida de audio predeterminada), sin micrófono.
- Guarda siempre los últimos 60 segundos, aunque en el medio haya habido silencio.
- Exporta en WAV 24 bit a la frecuencia original.

| Tecla | Acción |
|---|---|
| C | Capturar los últimos 60 s |
| R | Grabar desde ahora / parar |
| Q | Salir |

Todo queda en la carpeta **Capta Capturas**, al lado del `.exe`, junto con `capta-probe-log.txt`.

Todavía no tiene BPM, tonalidad, slicer, arrastre ni interfaz: vienen cuando esta prueba pase.

## Cómo probarla

1. Bajá el zip de la versión preliminar **"Windows · prueba de captura 1"** en [Releases](../../releases) y descomprimilo en una carpeta común (no lo abras desde adentro del zip).
2. Volumen de Windows y del reproductor al 100 %. Si te molesta, bajá los parlantes o la perilla de la placa, no Windows. Desactivá las *Mejoras de audio* y el *Sonido espacial*. Cerrá todo lo que pueda sonar.
3. Abrí `capta-probe.exe`. Como no está firmado, Windows puede mostrar *"Windows protegió su PC"*: tocá **Más información** → **Ejecutar de todas formas**.
4. **Prueba 1:** reproducí `Capta prueba 90s.wav` y, cuando vaya por 1:15, apretá **C**.
5. **Prueba 2 (la más importante):** reproducilo de nuevo hasta el final, esperá unos 20 s sin que suene nada y apretá **C**. La captura tiene que terminar con ~20 s de silencio.
6. **Prueba 3 (opcional):** **R**, reproducí cualquier cosa 10 s, **R** otra vez.
7. Apretá **Q** y mandá todo lo que haya en *Capta Capturas*, más qué PC y qué placa o salida de audio usaste.

**Requisitos:** Windows 10 (versión 2004 o más nueva) u 11, 64 bits.

## Qué se verifica

El archivo de prueba tiene un bip por segundo cuya frecuencia indica el número de segundo (algunos van solo a la izquierda o solo a la derecha). Con `tests/test_signal.py check captura.wav` se comprueba:

- duración exacta y frecuencia de muestreo,
- que no haya saltos, cortes ni repeticiones (intervalo entre bips),
- L/R en su lugar,
- nivel y recortes,
- que el silencio de la pausa esté.

## Cómo está hecha

C contra WASAPI (loopback), sin librerías externas: un `.exe` de ~60 KB. GitHub Actions lo compila en Windows y corre las pruebas en cada cambio de esta carpeta (`.github/workflows/windows.yml`). El núcleo (`src/capta_core.h`: buffer, línea de tiempo con relleno de silencio, WAV 24 bit) es independiente de Windows y tiene pruebas en `tests/`.

```bash
bash windows/build.sh   # necesita mingw-w64; compila el .exe y corre las pruebas
```

La app completa se va a hacer en Rust sobre la misma API, portando el análisis de BPM, tono, loudness y slicer de la versión de Mac.

---

Hecha por **Cacique** · [DLT Records](https://github.com/DLTREC) · con ayuda de Claude. Licencia MIT.
