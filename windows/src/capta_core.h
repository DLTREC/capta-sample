/* Capta (Windows) — núcleo portable: buffer de los últimos N segundos,
 * relleno de silencio cuando el loopback no manda audio, y WAV 24 bit.
 * Sin dependencias de Windows: se prueba en cualquier sistema.
 *
 * Tiempos en unidades de 100 ns (las mismas que usa WASAPI en u64QPCPosition). */
#ifndef CAPTA_CORE_H
#define CAPTA_CORE_H

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

/* ---------- Buffer circular estéreo (L,R intercalado, float) ---------- */

typedef struct {
    float  *data;     /* cap * 2 floats */
    int64_t cap;      /* en frames */
    int64_t widx;     /* próximo frame a escribir */
    int64_t filled;   /* frames válidos (<= cap) */
} Ring;

static int ring_init(Ring *r, int64_t frames) {
    r->cap = frames > 0 ? frames : 1;
    r->data = (float *)calloc((size_t)r->cap * 2, sizeof(float));
    r->widx = 0;
    r->filled = 0;
    return r->data != NULL;
}

static void ring_free(Ring *r) { free(r->data); r->data = NULL; }

/* Escribe frames estéreo intercalados. src == NULL escribe silencio. */
static void ring_write(Ring *r, const float *src, int64_t n) {
    while (n > 0) {
        int64_t chunk = r->cap - r->widx;
        if (chunk > n) chunk = n;
        float *dst = r->data + r->widx * 2;
        if (src) { memcpy(dst, src, (size_t)chunk * 2 * sizeof(float)); src += chunk * 2; }
        else     { memset(dst, 0, (size_t)chunk * 2 * sizeof(float)); }
        r->widx += chunk;
        if (r->widx == r->cap) r->widx = 0;
        r->filled += chunk;
        if (r->filled > r->cap) r->filled = r->cap;
        n -= chunk;
    }
}

/* Deshace los últimos n frames escritos (solo se usa sobre silencio de relleno). */
static void ring_rewind(Ring *r, int64_t n) {
    if (n <= 0) return;
    if (n > r->filled) n = r->filled;
    r->widx = ((r->widx - n) % r->cap + r->cap) % r->cap;
    r->filled -= n;
}

/* Copia los últimos `want` frames (o los que haya). Devuelve frames copiados. */
static int64_t ring_snapshot(const Ring *r, float *out, int64_t want) {
    if (want > r->filled) want = r->filled;
    int64_t start = r->widx - want;
    if (start < 0) start += r->cap;
    int64_t first = r->cap - start;
    if (first > want) first = want;
    memcpy(out, r->data + start * 2, (size_t)first * 2 * sizeof(float));
    if (want > first)
        memcpy(out + first * 2, r->data, (size_t)(want - first) * 2 * sizeof(float));
    return want;
}

/* ---------- Línea de tiempo: huecos de silencio ----------
 * El loopback de Windows deja de mandar paquetes cuando nada suena.
 * Para que "los últimos 60 s" sean los últimos 60 s reales, rellenamos con
 * silencio según el reloj, y al volver el audio corregimos con la marca de
 * tiempo exacta del primer paquete (agregando o deshaciendo relleno). */

typedef struct {
    double  sr;
    int64_t last_end;      /* 100 ns: fin del último audio escrito (real o silencio confirmado) */
    int64_t pending;       /* frames de silencio provisorio escritos desde last_end */
    /* estadística */
    int64_t packets, silent_packets, discontinuities;
    int64_t gaps, gap_frames;       /* huecos confirmados */
    int64_t rewinds, rewind_frames; /* relleno deshecho al volver el audio */
    int64_t small_gaps;             /* huecos cortos dentro del audio (posible glitch) */
} Timeline;

#define CAPTA_HNS 10000000.0  /* unidades de 100 ns por segundo */

static void timeline_init(Timeline *t, double sr, int64_t now) {
    memset(t, 0, sizeof *t);
    t->sr = sr;
    t->last_end = now;
}

static int64_t hns_to_frames(const Timeline *t, int64_t hns) {
    return (int64_t)llround((double)hns * t->sr / CAPTA_HNS);
}

/* Llamar cuando no llegan paquetes. Rellena hasta (now - margen). */
static void timeline_idle(Timeline *t, Ring *r, int64_t now, int64_t margin_hns) {
    int64_t target = hns_to_frames(t, now - margin_hns - t->last_end);
    if (target > t->pending) {
        ring_write(r, NULL, target - t->pending);
        t->pending = target;
    }
}

/* Llamar con cada paquete real. pos = tiempo (100 ns) del primer frame del paquete.
 * src = estéreo intercalado, o NULL si el paquete viene marcado como silencio. */
static void timeline_packet(Timeline *t, Ring *r, int64_t pos, const float *src, int64_t n,
                            int64_t tolerance_frames) {
    int64_t gap = hns_to_frames(t, pos - t->last_end);
    if (t->pending > 0) {
        /* Volvió el audio después de un hueco: dejamos el silencio con el largo exacto. */
        int64_t diff = gap - t->pending;
        if (diff > 0) ring_write(r, NULL, diff);
        else if (diff < 0) {
            int64_t undo = -diff;
            if (undo > t->pending) undo = t->pending;
            ring_rewind(r, undo);
            t->rewinds++; t->rewind_frames += undo;
        }
        if (gap > 0) { t->gaps++; t->gap_frames += gap; }
    } else if (gap > tolerance_frames) {
        /* Hueco sin relleno previo (corto): lo completamos igual. */
        ring_write(r, NULL, gap);
        t->small_gaps++; t->gap_frames += gap;
    }
    int64_t dur = (int64_t)llround((double)n * CAPTA_HNS / t->sr);
    int resync = t->pending > 0 || gap > tolerance_frames || t->packets == 0;
    t->pending = 0;
    ring_write(r, src, n);
    t->packets++;
    if (!src) t->silent_packets++;
    if (resync) {
        /* Después de un hueco: anclamos a la marca exacta del paquete. */
        t->last_end = pos + dur;
    } else {
        /* Audio seguido: avanzamos por frames y corregimos 1/64 hacia la marca de WASAPI.
         * Sigue la deriva entre relojes sin heredar el jitter de cada paquete. */
        int64_t expected = t->last_end;
        t->last_end = expected + (pos - expected) / 64 + dur;
    }
}

/* ---------- WAV 24 bit estéreo ---------- */

static void put_u32(FILE *f, uint32_t v) { uint8_t b[4] = {v, v >> 8, v >> 16, v >> 24}; fwrite(b, 1, 4, f); }
static void put_u16(FILE *f, uint16_t v) { uint8_t b[2] = {v, v >> 8}; fwrite(b, 1, 2, f); }

/* Devuelve 0 si salió bien. *clipped = muestras recortadas. */
static int wav_write24(FILE *f, const float *x, int64_t frames, uint32_t sr, int64_t *clipped) {
    uint64_t data_bytes = (uint64_t)frames * 2 * 3;
    if (data_bytes > 0xFFFFFFFFull - 36) return -1;
    fwrite("RIFF", 1, 4, f); put_u32(f, (uint32_t)(36 + data_bytes)); fwrite("WAVE", 1, 4, f);
    fwrite("fmt ", 1, 4, f); put_u32(f, 16); put_u16(f, 1); put_u16(f, 2);
    put_u32(f, sr); put_u32(f, sr * 2 * 3); put_u16(f, 2 * 3); put_u16(f, 24);
    fwrite("data", 1, 4, f); put_u32(f, (uint32_t)data_bytes);
    int64_t clip = 0;
    uint8_t buf[3 * 2 * 1024];
    int64_t total = frames * 2, i = 0;
    while (i < total) {
        int k = 0;
        for (; k < 2 * 1024 && i < total; k++, i++) {
            double v = (double)x[i] * 8388608.0;
            long s = lrint(v);
            if (s > 8388607) { s = 8388607; clip++; }
            else if (s < -8388608) { s = -8388608; clip++; }
            buf[k * 3] = (uint8_t)s; buf[k * 3 + 1] = (uint8_t)(s >> 8); buf[k * 3 + 2] = (uint8_t)(s >> 16);
        }
        fwrite(buf, 1, (size_t)k * 3, f);
    }
    if (clipped) *clipped = clip;
    return ferror(f) ? -1 : 0;
}

#endif
