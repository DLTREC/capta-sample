/* Prueba del núcleo con paquetes simulados como los de WASAPI loopback. */
#include "../src/capta_core.h"
#include <assert.h>

static int fails = 0;
#define CHECK(c, ...) do { if (!(c)) { fails++; printf("FALLA: "); printf(__VA_ARGS__); printf("\n"); } else { printf("ok: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

/* Señal de referencia: valor = índice de frame absoluto (en el tiempo real), codificado. */
static float sig(int64_t frame) { return (float)((frame % 100000) + 1) / 200000.0f; }

int main(void) {
    const double sr = 48000;
    Ring r; ring_init(&r, (int64_t)(sr * 60));
    Timeline t; int64_t t0 = 1000000000; timeline_init(&t, sr, t0);
    const int pk = 480;               /* paquetes de 10 ms */
    float buf[480 * 2];
    int64_t clock = t0;               /* reloj real en 100 ns */
    int64_t frame = 0;                /* frame absoluto del "audio real" */

    /* 1) 30 s de audio continuo, con jitter de ±0,3 ms en las marcas de tiempo */
    for (int i = 0; i < 3000; i++) {
        for (int k = 0; k < pk; k++) buf[k * 2] = buf[k * 2 + 1] = sig(frame + k);
        int64_t jitter = ((i * 7919) % 7 - 3) * 1000;  /* ±0,3 ms */
        int64_t pos = t0 + (int64_t)llround(frame * CAPTA_HNS / sr) + jitter;
        timeline_packet(&t, &r, pos, buf, pk, (int64_t)(sr * 0.005));
        frame += pk;
    }
    clock = t0 + (int64_t)llround(frame * CAPTA_HNS / sr);
    CHECK(t.small_gaps == 0 && t.gaps == 0, "30 s continuos con jitter: sin huecos falsos (huecos %lld, cortos %lld)",
          (long long)t.gaps, (long long)t.small_gaps);
    CHECK(llabs(r.filled - (int64_t)(30 * sr)) <= 2, "30 s continuos -> buffer %.4f s", r.filled / sr);

    /* 2) Pausa de 20 s: no llegan paquetes, el hilo consulta cada 5 ms */
    int64_t pause_start = clock;
    for (int64_t now = clock; now < pause_start + 20 * 10000000LL; now += 50000) {
        if (now - t.last_end > 500000) timeline_idle(&t, &r, now, 200000);
    }
    CHECK(t.pending > (int64_t)(19.9 * sr) && t.pending < (int64_t)(20 * sr), "durante la pausa el silencio avanza con el reloj (%.3f s)", t.pending / sr);

    /* 3) Vuelve el audio a los 20,000 s exactos: el silencio debe quedar de 20,000 s */
    int64_t resume = pause_start + 20 * 10000000LL;
    int64_t frame2 = 0;
    for (int i = 0; i < 1500; i++) {  /* 15 s */
        for (int k = 0; k < pk; k++) buf[k * 2] = buf[k * 2 + 1] = -sig(frame2 + k);
        int64_t pos = resume + (int64_t)llround(frame2 * CAPTA_HNS / sr);
        timeline_packet(&t, &r, pos, buf, pk, (int64_t)(sr * 0.005));
        frame2 += pk;
    }
    CHECK(t.gaps == 1 && llabs(t.gap_frames - (int64_t)(20 * sr)) <= (int64_t)(0.001 * sr),
          "hueco confirmado: %.6f s (esperado 20,000 ± 0,001)", t.gap_frames / sr);

    /* Snapshot de los últimos 60 s: ~25 s del primer audio + 20 s de silencio + 15 s del segundo */
    float *out = malloc(sizeof(float) * 2 * (size_t)(60 * sr));
    int64_t got = ring_snapshot(&r, out, (int64_t)(60 * sr));
    CHECK(got == (int64_t)(60 * sr), "captura de 60 s exactos: %lld frames = %.6f s", (long long)got, got / sr);
    /* el audio nuevo (negativo) tiene que ser los últimos 15 s exactos */
    int64_t new_start = got - frame2;
    int ok3 = 1;
    for (int64_t i = 0; i < frame2; i++) if (out[(new_start + i) * 2] != -sig(i)) { ok3 = 0; break; }
    /* silencio inmediatamente antes, ~20 s */
    int64_t sil0 = 0; for (int64_t i = new_start - 1; i >= 0 && out[i * 2] == 0; i--) sil0++;
    /* y antes de eso, audio previo continuo que termina en el último frame real */
    int64_t a_end = new_start - sil0;  /* exclusivo */
    int ok1 = 1;
    for (int64_t i = 0; i < a_end; i++) if (out[i * 2] != sig(frame - a_end + i)) { ok1 = 0; break; }
    CHECK(ok3, "el audio nuevo son los últimos 15 s exactos e intactos");
    CHECK(llabs(sil0 - (int64_t)(20 * sr)) <= (int64_t)(0.001 * sr), "silencio entre los dos: %.6f s (20 ± 0,001)", sil0 / sr);
    CHECK(ok1 && a_end > (int64_t)(24.99 * sr), "el audio previo (%.4f s) está intacto, en orden y sin cortes", a_end / sr);

    /* 4) Caso de rebote: el relleno se pasó (el reloj de la PC iba adelantado) y hay que deshacer */
    clock = resume + (int64_t)llround(frame2 * CAPTA_HNS / sr);
    for (int64_t now = clock; now < clock + 5 * 10000000LL; now += 50000)
        if (now - t.last_end > 500000) timeline_idle(&t, &r, now, 200000);
    int64_t filled_before = t.pending;
    int64_t resume2 = clock + (int64_t)(4.9 * 10000000LL);   /* el audio real volvió antes de lo rellenado */
    for (int k = 0; k < pk; k++) buf[k * 2] = buf[k * 2 + 1] = 0.5f;
    timeline_packet(&t, &r, resume2, buf, pk, (int64_t)(sr * 0.005));
    got = ring_snapshot(&r, out, (int64_t)(5.0 * sr));
    int64_t first_loud = -1;
    for (int64_t i = 0; i < got; i++) if (out[i * 2] == 0.5f) { first_loud = i; break; }
    CHECK(t.rewinds == 1 && llabs(got - first_loud - pk) == 0 && llabs((got - pk) - (int64_t)(4.9 * sr)) <= (int64_t)(0.1 * sr),
          "relleno de más se deshace (rellenado %.3f s, hueco real 4,900 s, deshecho %.1f ms)", filled_before / sr, t.rewind_frames * 1000 / sr);
    /* hueco exacto: entre el fin del audio previo y el paquete nuevo */
    int64_t sil = 0; for (int64_t i = first_loud - 1; i >= 0 && out[i * 2] == 0; i--) sil++;
    int64_t want_sil = (int64_t)llround(4.9 * sr);
    CHECK(sil >= want_sil - 1 && sil <= want_sil + 1 || sil == first_loud, "silencio antes del paquete: %.4f s (esperado 4,9000)", sil / sr);

    /* 5) WAV 24 bit: cabecera y redondeo */
    float w[8] = {0.0f, 1.0f, -1.0f, 0.5f, 1.5f, -2.0f, 1.0f / 8388608.0f, -0.25f};
    FILE *f = fopen("capta_test.wav", "wb"); int64_t clip = 0; wav_write24(f, w, 4, 48000, &clip); fclose(f);
    f = fopen("capta_test.wav", "rb"); uint8_t h[44 + 24]; size_t nr = fread(h, 1, sizeof h, f); fclose(f);
    int32_t s[8]; for (int i = 0; i < 8; i++) { int32_t v = h[44 + i * 3] | (h[45 + i * 3] << 8) | (h[46 + i * 3] << 16); if (v & 0x800000) v |= ~0xFFFFFF; s[i] = v; }
    CHECK(nr == 68 && !memcmp(h, "RIFF", 4) && !memcmp(h + 8, "WAVE", 4) && h[22] == 2 && h[34] == 24 && (h[24] | h[25] << 8 | h[26] << 16) == 48000,
          "cabecera WAV: estéreo, 24 bit, 48000 Hz");
    CHECK(s[0] == 0 && s[1] == 8388607 && s[2] == -8388608 && s[3] == 4194304 && s[4] == 8388607 && s[5] == -8388608 && s[6] == 1 && s[7] == -2097152 && clip == 3,
          "muestras 24 bit correctas y 3 recortes contados");

    printf(fails ? "\n%d FALLAS\n" : "\nTODO OK\n", fails);
    return fails != 0;
}
