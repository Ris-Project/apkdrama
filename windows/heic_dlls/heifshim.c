// heifshim: meratakan C API libheif menjadi "signature sepenuhnya flat", untuk dipanggil Dart FFI.
//
// Kenapa tidak langsung memanggil library heif: semua C API libheif mengembalikan heif_error by value
// struct. Dart FFI di Windows AOT (release) lewat ABI pengembalian struct mengalami access violation
// (di JIT normal, sangat mudah lolos dari test). File ini meratakan error menjadi "handle sesi + kode balikan int +
// "buffer pesan error", hanya mengekspor 3 fungsi flat.
//
// Satu sumber yang sama untuk Windows (MSVC, heifshim.dll) dan Linux (gcc, libheifshim.so)
// build, hanya makro ekspor dan safe string copy yang bercabang menurut platform. Perintah build lihat tool/build_heic_dlls.md.
// Hanya dekode, tanpa jalur encoding apa pun.
#include <libheif/heif.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <stdint.h>

#if defined(_WIN32)
#define HEIFSHIM_EXPORT __declspec(dllexport)
#else
#define HEIFSHIM_EXPORT __attribute__((visibility("default")))
#endif

typedef struct ShimSession {
    heif_context* ctx;
    heif_image_handle* handle;
    heif_image* image;
    const uint8_t* plane;
    size_t stride;
    int width;
    int height;
} ShimSession;

HEIFSHIM_EXPORT void heifshim_release(uint64_t session);

static void set_err(char* errbuf, size_t cap, const char* msg) {
    if (errbuf && cap > 0) {
#if defined(_WIN32)
        strncpy_s(errbuf, cap, msg ? msg : "unknown", _TRUNCATE);
#else
        snprintf(errbuf, cap, "%s", msg ? msg : "unknown");
#endif
    }
}

// Dekode file HEIF di memori, kembalikan handle sesi; gagal mengembalikan 0 dan menulis sebabnya ke errbuf.
HEIFSHIM_EXPORT uint64_t heifshim_decode(
    const uint8_t* data, size_t size,
    int* out_width, int* out_height,
    char* errbuf, size_t errbuf_cap)
{
    ShimSession* s = (ShimSession*)calloc(1, sizeof(ShimSession));
    if (!s) { set_err(errbuf, errbuf_cap, "oom"); return 0; }

    struct heif_error err;
    s->ctx = heif_context_alloc();
    if (!s->ctx) { free(s); set_err(errbuf, errbuf_cap, "ctx alloc failed"); return 0; }

    err = heif_context_read_from_memory_without_copy(s->ctx, data, size, NULL);
    if (err.code) { set_err(errbuf, errbuf_cap, err.message); heifshim_release((uint64_t)(uintptr_t)s); return 0; }

    err = heif_context_get_primary_image_handle(s->ctx, &s->handle);
    if (err.code) { set_err(errbuf, errbuf_cap, err.message); heifshim_release((uint64_t)(uintptr_t)s); return 0; }

    err = heif_decode_image(s->handle, &s->image,
                            heif_colorspace_RGB, heif_chroma_interleaved_RGBA, NULL);
    if (err.code) { set_err(errbuf, errbuf_cap, err.message); heifshim_release((uint64_t)(uintptr_t)s); return 0; }

    s->width = heif_image_get_width(s->image, heif_channel_interleaved);
    s->height = heif_image_get_height(s->image, heif_channel_interleaved);
    size_t stride = 0;
    s->plane = heif_image_get_plane_readonly2(s->image, heif_channel_interleaved, &stride);
    if (!s->plane || s->width <= 0 || s->height <= 0 || stride < (size_t)s->width * 4) {
        set_err(errbuf, errbuf_cap, "invalid plane/size");
        heifshim_release((uint64_t)(uintptr_t)s);
        return 0;
    }
    s->stride = stride;
    if (out_width) *out_width = s->width;
    if (out_height) *out_height = s->height;
    return (uint64_t)(uintptr_t)s;
}

// Menyalin hasil dekode sebagai RGBA tersusun rapat ke buffer penelepon.
HEIFSHIM_EXPORT int heifshim_copy_rgba(uint64_t session,
                                             uint8_t* dst, size_t dst_len)
{
    ShimSession* s = (ShimSession*)(uintptr_t)session;
    if (!s || !s->image) return -1;
    size_t row = (size_t)s->width * 4;
    size_t need = row * (size_t)s->height;
    if (dst_len < need) return -2;
    for (int y = 0; y < s->height; y++) {
        memcpy(dst + (size_t)y * row, s->plane + (size_t)y * s->stride, row);
    }
    return 0;
}

HEIFSHIM_EXPORT void heifshim_release(uint64_t session)
{
    ShimSession* s = (ShimSession*)(uintptr_t)session;
    if (!s) return;
    if (s->image) heif_image_release(s->image);
    if (s->handle) heif_image_handle_release(s->handle);
    if (s->ctx) heif_context_free(s->ctx);
    free(s);
}
