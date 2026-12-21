// The caller selects gzip streams and supplies a hard limit in bytes.
// No archive paths or output files enter this decoder.
#include <lean/lean.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>
#include <string.h>
#include <zlib.h>

static struct {
    __typeof__(&inflateInit2_) init;
    __typeof__(&inflate) step;
    __typeof__(&inflateReset) reset;
    __typeof__(&inflateEnd) end;
} decoder;
static pthread_once_t once = PTHREAD_ONCE_INIT;

static void load_zlib(void) {
    const char *paths[] = {
#if defined(__x86_64__)
        "/usr/lib/x86_64-linux-gnu/libz.so.1",
#elif defined(__aarch64__)
        "/usr/lib/aarch64-linux-gnu/libz.so.1",
#endif
        "/usr/lib64/libz.so.1", "/usr/lib/libz.so.1", NULL
    };
    for (int i = 0; paths[i]; ++i) {
        void *lib = dlopen(paths[i], RTLD_NOW | RTLD_LOCAL);
        if (!lib) continue;
        __typeof__(decoder) api = {
            .init = (__typeof__(api.init))dlsym(lib, "inflateInit2_"),
            .step = (__typeof__(api.step))dlsym(lib, "inflate"),
            .reset = (__typeof__(api.reset))dlsym(lib, "inflateReset"),
            .end = (__typeof__(api.end))dlsym(lib, "inflateEnd")
        };
        if (api.init && api.step && api.reset && api.end) {
            decoder = api;
            return;
        }
        dlclose(lib);
    }
}

enum { VALID, TOO_LARGE, INVALID, UNAVAILABLE };

static lean_obj_res result(uint32_t code, lean_obj_arg bytes) {
    if (code == UNAVAILABLE) {
        lean_dec(bytes);
        return lean_io_result_mk_error(lean_mk_io_user_error(
            lean_mk_string("Could not initialize the system zlib decoder")));
    }
    if (code != VALID) {
        lean_dec(bytes);
        bytes = lean_alloc_sarray(1, 0, 0);
    }
    lean_object *pair = lean_alloc_ctor(0, 2, 0);
    lean_ctor_set(pair, 0, lean_box_uint32(code));
    lean_ctor_set(pair, 1, bytes);
    return lean_io_result_mk_ok(pair);
}

LEAN_EXPORT lean_obj_res vnpm_inflate(b_lean_obj_arg bytes, uint32_t bound) {
    size_t size = lean_sarray_size(bytes);
    if (size > bound) return result(TOO_LARGE, lean_alloc_sarray(1, 0, 0));
    z_stream s = {0};
    if (pthread_once(&once, load_zlib) != 0 || !decoder.init ||
        decoder.init(&s, 16 + MAX_WBITS, ZLIB_VERSION, sizeof(s)) != Z_OK)
        return result(UNAVAILABLE, lean_alloc_sarray(1, 0, 0));

    s.next_in = lean_sarray_cptr(bytes);
    s.avail_in = (uInt)size;
    size_t used = 0, cap = bound < 16384 ? bound : 16384;
    lean_object *out = lean_alloc_sarray(1, 0, cap);
    uint32_t status = INVALID;
    while (1) {
        if (used == cap && cap < bound) {
            cap = cap > bound / 2 ? bound : cap * 2;
            lean_object *next = lean_alloc_sarray(1, 0, cap);
            memcpy(lean_sarray_cptr(next), lean_sarray_cptr(out), used);
            lean_dec(out);
            out = next;
        }
        // At the limit, still consume the trailer and any empty members.
        // A single further output byte is sufficient to reject the stream.
        Bytef extra;
        uInt room = used == bound ? 1 : (uInt)(cap - used);
        s.next_out = used == bound ? &extra : lean_sarray_cptr(out) + used;
        s.avail_out = room;
        int rc = decoder.step(&s, Z_NO_FLUSH);
        if (room - s.avail_out > bound - used) {
            status = TOO_LARGE;
            break;
        }
        used += room - s.avail_out;
        if (rc == Z_OK) continue;
        if (rc != Z_STREAM_END) {
            if (rc == Z_MEM_ERROR || rc == Z_STREAM_ERROR) status = UNAVAILABLE;
            break;
        }
        // gzip -dc accepts adjacent members and all-zero terminal padding.
        if (s.avail_in == 0 || *s.next_in == 0) {
            while (s.avail_in && *s.next_in == 0) {
                --s.avail_in;
                ++s.next_in;
            }
            if (s.avail_in == 0) status = VALID;
            break;
        }
        if (decoder.reset(&s) != Z_OK) {
            status = UNAVAILABLE;
            break;
        }
    }
    if (decoder.end(&s) != Z_OK) status = UNAVAILABLE;
    lean_sarray_set_size(out, used);
    return result(status, out);
}
