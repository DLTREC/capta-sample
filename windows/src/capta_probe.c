#define __USE_MINGW_ANSI_STDIO 1
/* capta-probe — Build 1 de Capta para Windows.
 * Captura todo lo que suena (WASAPI loopback del dispositivo de salida por defecto),
 * guarda siempre los últimos 60 s y los exporta en WAV 24 bit a la frecuencia original.
 *
 *   C  capturar los últimos 60 s
 *   R  grabar desde ahora / parar
 *   Q  salir
 *
 * Deja todo en "Capta Capturas" junto al .exe, con un log para verificar. */
#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <initguid.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <propsys.h>
#include <conio.h>
#include <wchar.h>
#include "capta_core.h"

#define BUFFER_SECONDS 60.0
#define IDLE_MARGIN_HNS 200000   /* 20 ms */
#define IDLE_AFTER_HNS  500000   /* 50 ms sin paquetes = hueco */

static const GUID C_CLSID_MMDeviceEnumerator = {0xBCDE0395, 0xE52F, 0x467C, {0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E}};
static const GUID C_IID_IMMDeviceEnumerator = {0xA95664D2, 0x9614, 0x4F35, {0xA7, 0x46, 0xDE, 0x8D, 0xB6, 0x36, 0x17, 0xE6}};
static const GUID C_IID_IAudioClient = {0x1CB9AD4C, 0xDBFA, 0x4C32, {0xB1, 0x78, 0xC2, 0xF5, 0x68, 0xA7, 0x03, 0xB2}};
static const GUID C_IID_IAudioCaptureClient = {0xC8ADBD64, 0xE71E, 0x48A0, {0xA4, 0xDE, 0x18, 0x5C, 0x39, 0x5C, 0xD3, 0x17}};
static const GUID C_SUBTYPE_FLOAT = {0x00000003, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71}};
static const GUID C_SUBTYPE_PCM = {0x00000001, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71}};
static const PROPERTYKEY C_PKEY_FriendlyName = {{0xA45C254E, 0xDF1C, 0x4EFD, {0x80, 0x20, 0x67, 0xD1, 0x46, 0xA8, 0x50, 0xE0}}, 14};

/* ---------- estado compartido ---------- */
static CRITICAL_SECTION g_cs;
static Ring g_ring;
static Timeline g_tl;
static double g_sr = 0;
static int g_channels = 0, g_bits = 0, g_isfloat = 0;
static wchar_t g_devname[256] = L"?";
static volatile LONG g_running = 1, g_ready = 0, g_restarts = 0;
static volatile float g_peakL = 0, g_peakR = 0;
static char g_fail[256] = "";

static int g_recording = 0;
static float *g_rec = NULL;
static int64_t g_rec_frames = 0, g_rec_cap = 0;

static wchar_t g_outdir[MAX_PATH];
static FILE *g_log = NULL;

static int64_t now_hns(void) {
    static LARGE_INTEGER f = {0};
    LARGE_INTEGER c;
    if (!f.QuadPart) QueryPerformanceFrequency(&f);
    QueryPerformanceCounter(&c);
    return (int64_t)((double)c.QuadPart * CAPTA_HNS / (double)f.QuadPart);
}

static void logf_(const char *fmt, ...) {
    if (!g_log) return;
    SYSTEMTIME st; GetLocalTime(&st);
    fprintf(g_log, "%04d-%02d-%02d %02d:%02d:%02d.%03d  ", st.wYear, st.wMonth, st.wDay,
            st.wHour, st.wMinute, st.wSecond, st.wMilliseconds);
    va_list ap; va_start(ap, fmt); vfprintf(g_log, fmt, ap); va_end(ap);
    fputc('\n', g_log); fflush(g_log);
}

/* ---------- conversión a estéreo float ---------- */
static float sample_at(const BYTE *p, int i) {
    if (g_isfloat) return ((const float *)p)[i];
    switch (g_bits) {
    case 16: return ((const int16_t *)p)[i] / 32768.0f;
    case 24: { const BYTE *b = p + i * 3; int32_t v = (b[0] | (b[1] << 8) | (b[2] << 16)); if (v & 0x800000) v |= ~0xFFFFFF; return v / 8388608.0f; }
    case 32: return ((const int32_t *)p)[i] / 2147483648.0f;
    }
    return 0;
}

static float *g_conv = NULL;
static int64_t g_conv_cap = 0;

static const float *to_stereo(const BYTE *data, UINT32 n) {
    if ((int64_t)n > g_conv_cap) {
        free(g_conv); g_conv_cap = n * 2; g_conv = (float *)malloc((size_t)g_conv_cap * 2 * sizeof(float));
    }
    int ch = g_channels;
    float pl = 0, pr = 0;
    for (UINT32 i = 0; i < n; i++) {
        float l = sample_at(data, i * ch);
        float r = ch > 1 ? sample_at(data, i * ch + 1) : l;   /* canales 1-2, mono duplicado */
        g_conv[i * 2] = l; g_conv[i * 2 + 1] = r;
        if (fabsf(l) > pl) pl = fabsf(l);
        if (fabsf(r) > pr) pr = fabsf(r);
    }
    if (pl > g_peakL) g_peakL = pl;
    if (pr > g_peakR) g_peakR = pr;
    return g_conv;
}

static void rec_append(const float *src, int64_t n) {
    if (!g_recording) return;
    if (g_rec_frames + n > g_rec_cap) {
        int64_t nc = g_rec_cap ? g_rec_cap * 2 : (int64_t)(g_sr * 30);
        while (nc < g_rec_frames + n) nc *= 2;
        float *p = (float *)realloc(g_rec, (size_t)nc * 2 * sizeof(float));
        if (!p) { g_recording = 0; logf_("ERROR: sin memoria para seguir grabando"); return; }
        g_rec = p; g_rec_cap = nc;
    }
    if (src) memcpy(g_rec + g_rec_frames * 2, src, (size_t)n * 2 * sizeof(float));
    else memset(g_rec + g_rec_frames * 2, 0, (size_t)n * 2 * sizeof(float));
    g_rec_frames += n;
}

/* ---------- hilo de captura ---------- */
static DWORD WINAPI capture_thread(LPVOID arg) {
    (void)arg;
    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    while (g_running) {
        IMMDeviceEnumerator *en = NULL; IMMDevice *dev = NULL; IAudioClient *ac = NULL;
        IAudioCaptureClient *cc = NULL; WAVEFORMATEX *wf = NULL; IPropertyStore *ps = NULL;
        HRESULT hr = CoCreateInstance(&C_CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL, &C_IID_IMMDeviceEnumerator, (void **)&en);
        if (SUCCEEDED(hr)) hr = IMMDeviceEnumerator_GetDefaultAudioEndpoint(en, eRender, eConsole, &dev);
        if (SUCCEEDED(hr) && SUCCEEDED(IMMDevice_OpenPropertyStore(dev, STGM_READ, &ps))) {
            PROPVARIANT pv; PropVariantInit(&pv);
            if (SUCCEEDED(IPropertyStore_GetValue(ps, &C_PKEY_FriendlyName, &pv)) && pv.vt == VT_LPWSTR)
                wcsncpy(g_devname, pv.pwszVal, 255);
            PropVariantClear(&pv); IPropertyStore_Release(ps);
        }
        if (SUCCEEDED(hr)) hr = IMMDevice_Activate(dev, &C_IID_IAudioClient, CLSCTX_ALL, NULL, (void **)&ac);
        if (SUCCEEDED(hr)) hr = IAudioClient_GetMixFormat(ac, &wf);
        if (SUCCEEDED(hr)) hr = IAudioClient_Initialize(ac, AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_LOOPBACK,
                                                        10000000 /* 1 s de colchón */, 0, wf, NULL);
        if (SUCCEEDED(hr)) hr = IAudioClient_GetService(ac, &C_IID_IAudioCaptureClient, (void **)&cc);
        if (SUCCEEDED(hr)) {
            int isfloat = 0, bits = wf->wBitsPerSample;
            if (wf->wFormatTag == WAVE_FORMAT_IEEE_FLOAT) isfloat = 1;
            else if (wf->wFormatTag == WAVE_FORMAT_EXTENSIBLE) {
                WAVEFORMATEXTENSIBLE *x = (WAVEFORMATEXTENSIBLE *)wf;
                if (IsEqualGUID(&x->SubFormat, &C_SUBTYPE_FLOAT)) isfloat = 1;
                else if (!IsEqualGUID(&x->SubFormat, &C_SUBTYPE_PCM)) hr = E_FAIL;
                if (x->Samples.wValidBitsPerSample && !isfloat && bits == 32 && x->Samples.wValidBitsPerSample == 24) bits = 32; /* 24 en contenedor de 32 */
            } else if (wf->wFormatTag != WAVE_FORMAT_PCM) hr = E_FAIL;
            if (FAILED(hr)) snprintf(g_fail, sizeof g_fail, "Formato de mezcla no soportado (tag %u)", wf->wFormatTag);
            else {
                EnterCriticalSection(&g_cs);
                int same = g_ring.data && g_sr == (double)wf->nSamplesPerSec;
                g_isfloat = isfloat; g_bits = bits; g_channels = wf->nChannels;
                if (!same) {
                    if (g_ring.data) { ring_free(&g_ring); logf_("La frecuencia cambió: se reinicia el buffer"); }
                    g_sr = wf->nSamplesPerSec;
                    ring_init(&g_ring, (int64_t)(g_sr * BUFFER_SECONDS));
                    timeline_init(&g_tl, g_sr, now_hns());
                }
                LeaveCriticalSection(&g_cs);
                char name[512]; WideCharToMultiByte(CP_UTF8, 0, g_devname, -1, name, sizeof name, NULL, NULL);
                logf_("Captura: \"%s\" | %d Hz | %d canales | %s %d bit%s", name, (int)g_sr, g_channels,
                      g_isfloat ? "float" : "PCM", g_bits, g_channels > 2 ? " | se usan canales 1-2" : "");
                hr = IAudioClient_Start(ac);
            }
        }
        if (FAILED(hr)) {
            if (!g_fail[0]) snprintf(g_fail, sizeof g_fail, "No se pudo abrir la salida de audio (0x%08lX)", (unsigned long)hr);
            logf_("ERROR: %s", g_fail);
        } else {
            g_fail[0] = 0;
            InterlockedExchange(&g_ready, 1);
            while (g_running) {
                UINT32 next = 0;
                hr = IAudioCaptureClient_GetNextPacketSize(cc, &next);
                if (FAILED(hr)) break;
                if (next == 0) {
                    int64_t now = now_hns();
                    EnterCriticalSection(&g_cs);
                    if (now - g_tl.last_end > IDLE_AFTER_HNS) {
                        int64_t before = g_tl.pending;
                        timeline_idle(&g_tl, &g_ring, now, IDLE_MARGIN_HNS);
                        if (g_recording && g_tl.pending > before) rec_append(NULL, g_tl.pending - before);
                    }
                    LeaveCriticalSection(&g_cs);
                    Sleep(5);
                    continue;
                }
                BYTE *data; UINT32 n; DWORD flags; UINT64 devpos, qpc;
                hr = IAudioCaptureClient_GetBuffer(cc, &data, &n, &flags, &devpos, &qpc);
                if (FAILED(hr)) break;
                int64_t pos = qpc ? (int64_t)qpc : now_hns() - (int64_t)(n * CAPTA_HNS / g_sr);
                const float *st = (flags & AUDCLNT_BUFFERFLAGS_SILENT) ? NULL : to_stereo(data, n);
                EnterCriticalSection(&g_cs);
                int64_t pend = g_tl.pending;
                int64_t gaps_before = g_tl.gap_frames;
                if (flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY) g_tl.discontinuities++;
                timeline_packet(&g_tl, &g_ring, pos, st, n, (int64_t)(g_sr * 0.005));
                if (g_recording) {
                    /* el Rec sigue la misma línea de tiempo (ajuste del hueco + paquete) */
                    int64_t gapf = g_tl.gap_frames - gaps_before;
                    int64_t adj = gapf - pend;
                    if (adj > 0) rec_append(NULL, adj);
                    else if (adj < 0) { g_rec_frames += adj; if (g_rec_frames < 0) g_rec_frames = 0; }
                    rec_append(st, n);
                }
                if (pend > 0) logf_("Hueco sin audio: %.3f s (relleno con silencio)", (double)(g_tl.gap_frames - gaps_before) / g_sr);
                LeaveCriticalSection(&g_cs);
                IAudioCaptureClient_ReleaseBuffer(cc, n);
            }
            if (g_running) logf_("La captura se cortó (0x%08lX), se reabre el dispositivo", (unsigned long)hr);
        }
        InterlockedExchange(&g_ready, 0);
        if (ac) IAudioClient_Stop(ac);
        if (cc) IAudioCaptureClient_Release(cc);
        if (wf) CoTaskMemFree(wf);
        if (ac) IAudioClient_Release(ac);
        if (dev) IMMDevice_Release(dev);
        if (en) IMMDeviceEnumerator_Release(en);
        if (g_running) { InterlockedIncrement(&g_restarts); Sleep(500); }
    }
    CoUninitialize();
    return 0;
}

/* ---------- guardar ---------- */
static double db(float v) { return v > 0 ? 20.0 * log10(v) : -999.0; }

static void save(const float *x, int64_t frames, const wchar_t *kind) {
    SYSTEMTIME st; GetLocalTime(&st);
    wchar_t path[MAX_PATH];
    _snwprintf(path, MAX_PATH, L"%ls\\Capta %ls %04d-%02d-%02d %02d-%02d-%02d.wav", g_outdir, kind,
               st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond);
    FILE *f = _wfopen(path, L"wb");
    if (!f) { printf("\n  No se pudo crear el archivo.\n"); logf_("ERROR: no se pudo crear el WAV"); return; }
    int64_t clipped = 0;
    int err = wav_write24(f, x, frames, (uint32_t)g_sr, &clipped);
    fclose(f);
    float pl = 0, pr = 0;
    for (int64_t i = 0; i < frames; i++) { if (fabsf(x[i * 2]) > pl) pl = fabsf(x[i * 2]); if (fabsf(x[i * 2 + 1]) > pr) pr = fabsf(x[i * 2 + 1]); }
    char name[MAX_PATH * 3]; WideCharToMultiByte(CP_UTF8, 0, wcsrchr(path, L'\\') + 1, -1, name, sizeof name, NULL, NULL);
    printf("\n  %s %s  (%.3f s, %d Hz, 24 bit)\n", err ? "ERROR al guardar" : "Guardado:", name, frames / g_sr, (int)g_sr);
    logf_("%s \"%s\" | %lld frames = %.6f s | %d Hz | pico L %.2f dBFS, R %.2f dBFS | muestras recortadas: %lld",
          err ? "ERROR guardando" : "Guardado", name, (long long)frames, frames / g_sr, (int)g_sr, db(pl), db(pr), (long long)clipped);
    logf_("  Estado: paquetes %lld (silenciosos %lld) | discontinuidades %lld | huecos %lld (%.3f s en total) | huecos cortos %lld | relleno deshecho %lld (%.1f ms) | reaperturas %ld",
          (long long)g_tl.packets, (long long)g_tl.silent_packets, (long long)g_tl.discontinuities, (long long)g_tl.gaps,
          g_tl.gap_frames / g_sr, (long long)g_tl.small_gaps, (long long)g_tl.rewinds, g_tl.rewind_frames * 1000.0 / g_sr, g_restarts);
}

int wmain(void) {
    SetConsoleOutputCP(CP_UTF8);
    wchar_t exe[MAX_PATH]; GetModuleFileNameW(NULL, exe, MAX_PATH);
    wchar_t *slash = wcsrchr(exe, L'\\'); if (slash) *slash = 0;
    _snwprintf(g_outdir, MAX_PATH, L"%ls\\Capta Capturas", exe);
    CreateDirectoryW(g_outdir, NULL);
    wchar_t logp[MAX_PATH]; _snwprintf(logp, MAX_PATH, L"%ls\\capta-probe-log.txt", g_outdir);
    g_log = _wfopen(logp, L"a");

    OSVERSIONINFOW ov = {sizeof ov};
    typedef LONG(WINAPI * RtlGetVersionF)(OSVERSIONINFOW *);
    RtlGetVersionF rgv = (RtlGetVersionF)(void *)GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "RtlGetVersion");
    if (rgv) rgv(&ov);
    SYSTEM_INFO si; GetNativeSystemInfo(&si);
    logf_("===== capta-probe build 1 | Windows %lu.%lu.%lu | %s =====", ov.dwMajorVersion, ov.dwMinorVersion, ov.dwBuildNumber,
          si.wProcessorArchitecture == PROCESSOR_ARCHITECTURE_ARM64 ? "ARM64" : "x64");

    InitializeCriticalSection(&g_cs);
    HANDLE th = CreateThread(NULL, 0, capture_thread, NULL, 0, NULL);
    SetThreadPriority(th, THREAD_PRIORITY_TIME_CRITICAL);

    printf("Capta para Windows · prueba de captura (build 1)\n");
    printf("C = capturar los últimos 60 s · R = grabar/parar · Q = salir\n");
    char outdir[MAX_PATH * 3]; WideCharToMultiByte(CP_UTF8, 0, g_outdir, -1, outdir, sizeof outdir, NULL, NULL);
    printf("Los archivos quedan en: %s\n\n", outdir);

    int64_t rec_started = 0;
    for (;;) {
        if (_kbhit()) {
            int k = _getch();
            if (k == 'q' || k == 'Q') break;
            if ((k == 'c' || k == 'C') && g_ready) {
                EnterCriticalSection(&g_cs);
                int64_t want = g_ring.filled;
                float *buf = (float *)malloc((size_t)(want > 0 ? want : 1) * 2 * sizeof(float));
                int64_t got = buf ? ring_snapshot(&g_ring, buf, want) : 0;
                LeaveCriticalSection(&g_cs);
                if (got > 0) save(buf, got, L"captura"); else printf("\n  Todavía no hay audio en el buffer.\n");
                free(buf);
            }
            if ((k == 'r' || k == 'R') && g_ready) {
                EnterCriticalSection(&g_cs);
                if (!g_recording) {
                    g_rec_frames = 0; g_recording = 1; rec_started = now_hns();
                    LeaveCriticalSection(&g_cs);
                    printf("\n  Grabando… (R para parar)\n"); logf_("Rec: empieza");
                } else {
                    g_recording = 0;
                    float *buf = g_rec; int64_t n = g_rec_frames;
                    g_rec = NULL; g_rec_frames = g_rec_cap = 0;
                    LeaveCriticalSection(&g_cs);
                    logf_("Rec: para (reloj de la PC: %.3f s)", (now_hns() - rec_started) / CAPTA_HNS);
                    if (n > 0) save(buf, n, L"rec");
                    free(buf);
                }
            }
        }
        float pl = g_peakL, pr = g_peakR; g_peakL = g_peakR = 0;
        double secs = 0; EnterCriticalSection(&g_cs); if (g_sr > 0) secs = g_ring.filled / g_sr; LeaveCriticalSection(&g_cs);
        if (g_ready) {
            char name[512]; WideCharToMultiByte(CP_UTF8, 0, g_devname, -1, name, sizeof name, NULL, NULL);
            printf("\r%-28.28s %d Hz %dch | buffer %5.1f s | L %6.1f dB  R %6.1f dB %s   ", name, (int)g_sr, g_channels,
                   secs, pl > 0 ? db(pl) : -99.9, pr > 0 ? db(pr) : -99.9, g_recording ? "● REC" : "     ");
        } else {
            printf("\r%-90s", g_fail[0] ? g_fail : "Abriendo la salida de audio…");
        }
        fflush(stdout);
        Sleep(100);
    }
    g_running = 0;
    WaitForSingleObject(th, 3000);
    logf_("Fin de la sesión");
    if (g_log) fclose(g_log);
    printf("\n");
    return 0;
}
