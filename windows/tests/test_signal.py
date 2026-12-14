"""Señal de prueba de Capta para Windows y su verificador.

Archivo de 90 s, 48 kHz, 24 bit estéreo. En cada segundo s = 1..89 suena un bip
de 30 ms (ventana Hann, pico -6,02 dBFS) cuya frecuencia codifica el segundo:
f = 400 + 40·s Hz. Segundos terminados en 3: solo izquierda. Terminados en 6: solo derecha.

    python3 test_signal.py make  salida.wav
    python3 test_signal.py check captura.wav
"""
import sys
import numpy as np

SR = 48000
LEN_S = 90
BURST = 0.030
AMP = 0.5


def freq_of(s):
    return 400.0 + 40.0 * s


def side_of(s):
    return "L" if s % 10 == 3 else "R" if s % 10 == 6 else "LR"


def burst(sr, f):
    n = int(round(BURST * sr))
    t = np.arange(n) / sr
    return AMP * np.hanning(n) * np.sin(2 * np.pi * f * t)


def make():
    x = np.zeros((LEN_S * SR, 2))
    for s in range(1, LEN_S):
        b = burst(SR, freq_of(s))
        i = s * SR
        if "L" in side_of(s): x[i:i + len(b), 0] = b
        if "R" in side_of(s): x[i:i + len(b), 1] = b
    return x


def write24(path, x, sr):
    q = np.clip(np.round(x * 8388608), -8388608, 8388607).astype("<i4")
    b = q.reshape(-1).view(np.uint8).reshape(-1, 4)[:, :3].tobytes()
    import struct
    hdr = b"RIFF" + struct.pack("<I", 36 + len(b)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 2, sr, sr * 6, 6, 24)
    with open(path, "wb") as f:
        f.write(hdr + b"data" + struct.pack("<I", len(b)) + b)


def read(path):
    import struct
    d = open(path, "rb").read()
    assert d[:4] == b"RIFF" and d[8:12] == b"WAVE", "no es un WAV"
    i, fmt, data = 12, None, None
    while i + 8 <= len(d):
        cid, sz = d[i:i + 4], struct.unpack("<I", d[i + 4:i + 8])[0]
        body = d[i + 8:i + 8 + sz]
        if cid == b"fmt ": fmt = struct.unpack("<HHIIHH", body[:16])
        if cid == b"data": data = body
        i += 8 + sz + (sz & 1)
    tag, ch, sr, _, _, bits = fmt
    if bits == 24:
        a = np.frombuffer(data[: len(data) // 3 * 3], np.uint8).reshape(-1, 3)
        v = (a[:, 0].astype(np.int32) | (a[:, 1].astype(np.int32) << 8) | (a[:, 2].astype(np.int32) << 16))
        v = np.where(v & 0x800000, v - 0x1000000, v) / 8388608.0
    elif bits == 16:
        v = np.frombuffer(data, "<i2") / 32768.0
    elif bits == 32 and tag == 3:
        v = np.frombuffer(data, "<f4").astype(float)
    else:
        raise SystemExit(f"formato no soportado: tag {tag}, {bits} bit")
    v = v[: len(v) // ch * ch].reshape(-1, ch)
    if ch == 1: v = np.repeat(v, 2, axis=1)
    return v[:, :2], sr, bits


def db(v):
    return 20 * np.log10(v) if v > 0 else -np.inf


def check(path):
    x, sr, bits = read(path)
    n = len(x)
    out = []
    ok = True
    out.append(f"Archivo: {n} frames = {n / sr:.6f} s · {sr} Hz · {bits} bit")
    env = np.max(np.abs(x), axis=1)
    hot = env > 0.02
    # agrupar regiones activas
    idx = np.flatnonzero(hot)
    groups = []
    if len(idx):
        cuts = np.flatnonzero(np.diff(idx) > int(0.01 * sr))
        starts = np.r_[idx[0], idx[cuts + 1]]
        ends = np.r_[idx[cuts], idx[-1]] + 1
        groups = list(zip(starts, ends))
    bursts = []
    for a, b in groups:
        pad = int(0.010 * sr)
        a0, b0 = max(0, a - pad), min(n, b + pad)
        seg = x[a0:b0]
        e2 = np.sum(seg ** 2, axis=1)
        center = a0 + np.sum(np.arange(len(seg)) * e2) / max(e2.sum(), 1e-20)
        mono = seg[:, 0] + seg[:, 1]
        spec = np.abs(np.fft.rfft(mono * np.hanning(len(mono)), 1 << 16))
        f = np.argmax(spec) * sr / (1 << 16)
        s = int(round((f - 400) / 40))
        eL, eR = np.sum(seg[:, 0] ** 2), np.sum(seg[:, 1] ** 2)
        side = "LR" if min(eL, eR) > 0.25 * max(eL, eR) else ("L" if eL > eR else "R")
        sep = db(np.sqrt(min(eL, eR) / max(eL, eR))) if max(eL, eR) > 0 else 0
        full = (a0 > 0 and b0 < n)
        bursts.append(dict(t=center / sr - BURST / 2, s=s, side=side, sep=sep, peak=float(np.max(np.abs(seg))),
                           full=full, len=(b - a) / sr))
    if not bursts:
        out.append("NO HAY BIPS: la captura está vacía o muy baja (¿volumen del reproductor?).")
        return False, "\n".join(out)
    whole = [b for b in bursts if b["full"]]
    secs = [b["s"] for b in whole]
    out.append(f"Bips detectados: {len(whole)} completos · cubre los segundos {secs[0]} a {secs[-1]} del archivo de prueba")
    # 1) continuidad
    jumps = [(a["s"], b["s"]) for a, b in zip(whole, whole[1:]) if b["s"] - a["s"] != 1]
    bad_id = [b for b in whole if not 1 <= b["s"] <= 89]
    if jumps or bad_id:
        ok = False
        out.append(f"FALLA continuidad: saltos {jumps[:10]} · bips irreconocibles {len(bad_id)}")
    else:
        out.append("ok  Continuidad: todos los segundos en orden, sin saltos")
    # 2) tiempo entre bips
    if len(whole) > 2:
        d = np.diff([b["t"] for b in whole]) * 1000
        dev = d - 1000.0 * np.diff(secs)
        worst = float(np.max(np.abs(dev)))
        span = (whole[-1]["t"] - whole[0]["t"])
        drift_ppm = (span / (secs[-1] - secs[0]) - 1) * 1e6
        good = worst < 1.0
        ok &= good
        out.append(f"{'ok ' if good else 'FALLA'}  Tiempo entre bips: {np.mean(d):.3f} ms promedio · peor desvío {worst:.3f} ms · deriva {drift_ppm:+.0f} ppm"
                   + ("" if good else " (hay cortes, repeticiones o huecos dentro del audio)"))
    # 3) L/R
    wrong = [b for b in whole if b["side"] != side_of(b["s"])]
    if wrong:
        ok = False
        out.append(f"FALLA L/R: {len(wrong)} bips en el canal equivocado (ej. segundo {wrong[0]['s']}: esperado {side_of(wrong[0]['s'])}, llegó {wrong[0]['side']})")
    else:
        seps = [b["sep"] for b in whole if b["side"] != "LR"]
        out.append(f"ok  L/R correctos" + (f" · separación peor {max(seps):.0f} dB" if seps and np.isfinite(max(seps)) else " · separación total"))
    # 4) nivel
    pk = np.median([b["peak"] for b in whole])
    lvl = db(pk) + 6.02
    out.append(f"{'ok ' if abs(lvl) < 0.5 else 'ojo'}  Nivel: bips a {db(pk):.2f} dBFS (original -6,02) → diferencia {lvl:+.2f} dB"
               + ("" if abs(lvl) < 0.5 else " — revisar volumen de Windows/reproductor o mejoras de audio"))
    clip = int(np.sum(np.abs(x) >= 0.99999))
    out.append(f"{'ok ' if clip == 0 else 'FALLA'}  Recortes: {clip} muestras a 0 dBFS")
    ok &= clip == 0
    # 5) ruido fuera de los bips
    mask = np.ones(n, bool)
    for a, b in groups:
        mask[max(0, a - int(0.005 * sr)):min(n, b + int(0.005 * sr))] = False
    resid = float(np.max(np.abs(x[mask]))) if mask.any() else 0.0
    out.append(f"{'ok ' if resid < 0.01 else 'ojo'}  Fuera de los bips: pico {db(resid):.1f} dBFS" + ("" if resid < 0.01 else " (clicks o ruido inesperado)"))
    # 6) silencio al principio y al final
    first, last = bursts[0], bursts[-1]
    tail = n / sr - (last["t"] + BURST)
    head = first["t"]
    out.append(f"Silencio: {head:.3f} s antes del primer bip · {tail:.3f} s después del último bip")
    return ok, "\n".join(out)


if __name__ == "__main__":
    if sys.argv[1] == "make":
        write24(sys.argv[2], make(), SR)
        print("ok", sys.argv[2])
    else:
        good, rep = check(sys.argv[2])
        print(rep)
        print("\nRESULTADO:", "PASA" if good else "NO PASA")
