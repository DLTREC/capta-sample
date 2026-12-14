**Prueba de captura, no es la app final. Todavía no se validó en una PC física con Windows:** esta versión es justamente para eso. Sirve para comprobar que la captura del audio del sistema funciona bien en PCs con Windows antes de construir Capta para Windows. La app de Mac está en la versión `v0.7-beta`.

### Qué hay en el zip
- `capta-probe.exe`: captura lo que suena en la PC y guarda siempre los últimos 60 s. **C** captura, **R** graba/para, **Q** sale. Exporta WAV 24 bit a la frecuencia original.
- `Capta prueba 90s.wav`: el archivo de prueba (un bip por segundo).
- `LEEME.txt`: los pasos.

### Cómo probarla
1. Descomprimí el zip en una carpeta común y abrí `capta-probe.exe`. Si aparece *"Windows protegió su PC"*: **Más información** → **Ejecutar de todas formas** (no está firmado).
2. Volumen de Windows y del reproductor al 100 %, sin *Mejoras de audio* ni *Sonido espacial*.
3. **Prueba 1:** reproducí el WAV de prueba y apretá **C** cuando vaya por 1:15.
4. **Prueba 2:** reproducilo hasta el final, esperá unos 20 s en silencio y apretá **C**.
5. Mandá todo lo que quede en la carpeta *Capta Capturas* y contá qué PC y qué placa usaste.

Requisitos: Windows 10 (2004 o más nuevo) u 11, 64 bits. Compilado con mingw-w64 a partir del código de la rama `windows`; las pruebas del núcleo pasan, pero la captura real todavía no se probó en una PC.
