# Capta Sample

**Sampleá todo lo que suena en tu Mac.** Spotify, Tidal, YouTube, Ableton, Logic, el navegador o tu placa de audio: si suena, Capta lo agarra en calidad original, te dice el BPM y la tonalidad, y lo arrastrás directo a tu sesión.

Hecha por un productor, para productores. Gratis y de código abierto. **Versión beta** — se va mejorando con el uso.

> 🇬🇧 *Capta is a free, open-source macOS app to sample anything playing on your Mac (streaming apps, browser, DAW or audio interface). It keeps the last 60 seconds in a buffer so you can capture what already played, detects BPM and key, slices by transients or grid, matches tempo and key to your project, and lets you drag the result straight into your DAW.*

---

## Qué hace

- **Captura lo que ya sonó.** Capta escucha siempre en segundo plano y guarda los últimos 60 segundos. Escuchás algo que te vuela la cabeza y tocás *Capturar* después — como el Capture Recording de Logic.
- **Calidad digital, sin micrófono.** Graba directo de la salida de la Mac, en WAV 24 bit a la frecuencia original. También graba desde el micrófono o las entradas de tu placa.
- **BPM y tonalidad** al instante (con ÷2 / ×2 y la relativa a un clic).
- **Recortá y arrastrá**: marcás la parte que querés en la onda y la soltás en Ableton, Logic o el Finder, con BPM y tono en el nombre del archivo.
- **Slicer** por transientes, por grilla (1/4 a 1/32, con ajuste a transientes), en partes iguales o a mano. Tocás los slices con las teclas 1–9.
- **Randomizar**: rechopea los slices en otro orden manteniendo el groove. Arrastrás el rechopeo o exportás todos los slices para un Drum Rack o la Maschine.
- **Llevar a tu proyecto**: escribís el BPM y la tonalidad de tu sesión y Capta estira y transpone el sample (modo Stretch o Re-Pitch tipo MPC).
- **Medidores**: pico, RMS, LUFS short-term e integrado (BS.1770), luz de clip, y **normalizar** a -1 dBFS o por LUFS.
- **Visor en vivo** estilo MiniMeters: espectro con nota y cents al pasar el mouse, y vectorscopio con correlación.
- **Onda multibanda**: graves en rojo, medios en verde, agudos en azul.
- **Biblioteca** solo con lo que guardás, con búsqueda por nombre, BPM o tono, y filtro de tonalidades compatibles.
- Modo **diurno / nocturno**, look de apps de Apple.
- **⌃⌥⌘C** abre y cierra Capta desde cualquier app. Arranca escondida en la barra de menú al prender la Mac.

## Atajos

| Acción | Tecla |
|---|---|
| Abrir / cerrar Capta | ⌃⌥⌘C |
| Capturar lo que sonó | C |
| Grabar desde ahora / parar | R |
| Play / stop | Espacio |
| Guardar en la biblioteca | ⌘S |
| Tocar slices | 1–9 |
| Randomizar slices | X |

---

## Instalar (la forma fácil)

1. Bajá **Capta.zip** desde [Releases](../../releases) y descomprimilo.
2. Arrastrá **Capta.app** a Aplicaciones y abrila.
3. macOS va a decir que no puede verificar al desarrollador (la app no está firmada por Apple, eso cuesta USD 99 al año). Andá a **Ajustes del Sistema › Privacidad y seguridad**, bajá hasta abajo y tocá **"Abrir igual"**. Es una sola vez.
4. La primera vez te pide permiso para **grabar el audio del sistema**. Aceptalo.

**Requisitos:** macOS 14.2 (Sonoma) o más nuevo, Mac con Apple Silicon (M1 en adelante).

## Compilarla vos (desde el código)

Solo necesitás las herramientas gratis de Apple (no hace falta Xcode):

```bash
xcode-select --install          # una sola vez
git clone https://github.com/DLTREC/capta-sample.git
cd capta-sample
bash build_app.sh
```

El script compila, arma `Capta.app` y `Capta.zip`, y abre la app.

## Tips

- **¿Suena bajo?** Desactivá la normalización de volumen de tu app de streaming (Tidal, Spotify), dejá su volumen al 100% y no uses el "modo exclusivo". Si tu placa tiene muchos canales, dejá activada la **Captura directa** en Ajustes.
- **Stems:** todavía no están (vienen en una próxima versión). Mientras tanto, el Stem Splitter de Logic Pro funciona muy bien con lo que capturás.
- Usá lo que sampleás con responsabilidad: si vas a publicar música con samples de terceros, necesitás clearance.

## Cómo está hecha

App nativa en Swift / SwiftUI. Captura con *process taps* de Core Audio (macOS 14.2+), análisis de BPM, tonalidad, loudness y slicing con código propio (sin librerías con licencias restrictivas), ajuste de tempo y tono con los procesadores de audio de macOS.

```
Sources/Capta/
  Audio/        captura (sistema y entradas), buffer, WAV, reproductor
  Analysis      BPM y tonalidad
  Loudness      medición BS.1770 / EBU R128
  Slicer        transientes, grilla, rechopeo
  ProjectMatch  stretch y re-pitch al proyecto
  Analyzer      espectro y estéreo en vivo
  Views/        pantallas
```

## Roadmap

- Tonalidad más precisa y acordes
- Audio a MIDI
- Separación en stems
- Espectrograma de la captura

¿Ideas o bugs? Abrí un *issue*.

---

Hecha por **Cacique** · [DLT Records](https://github.com/DLTREC) · con ayuda de Claude.
Licencia MIT.
