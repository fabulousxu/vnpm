// Optional system libcurl transport for direct HTTP package reads.
// The caller supplies the same validated URL and header list as the CLI.
// Creating a fresh handle per read keeps request state local to that read.
#include <lean/lean.h>
#include <stdint.h>

#if __has_include(<curl/curl.h>)
#include <curl/curl.h>
#endif

#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075500
#include <dlfcn.h>
#include <pthread.h>
#include <string.h>

struct curl_api {
    __typeof__(&curl_easy_init) init;
    __typeof__(&curl_easy_setopt) set;
    __typeof__(&curl_easy_perform) perform;
    __typeof__(&curl_easy_cleanup) cleanup;
    __typeof__(&curl_slist_append) append;
    __typeof__(&curl_slist_free_all) free_all;
};

static struct curl_api api;
static pthread_once_t once = PTHREAD_ONCE_INIT;

static void load_curl(void) {
    const char *paths[] = {
#if defined(__x86_64__)
        "/usr/lib/x86_64-linux-gnu/libcurl.so.4",
#elif defined(__aarch64__)
        "/usr/lib/aarch64-linux-gnu/libcurl.so.4",
#endif
        "/usr/lib64/libcurl.so.4", "/usr/lib/libcurl.so.4", NULL
    };
    for (int i = 0; paths[i]; ++i) {
        void *lib = dlopen(paths[i], RTLD_NOW | RTLD_LOCAL);
        if (!lib) continue;
        __typeof__(&curl_global_init) start = (__typeof__(start))dlsym(lib, "curl_global_init");
        struct curl_api f = {
            .init = (__typeof__(f.init))dlsym(lib, "curl_easy_init"),
            .set = (__typeof__(f.set))dlsym(lib, "curl_easy_setopt"),
            .perform = (__typeof__(f.perform))dlsym(lib, "curl_easy_perform"),
            .cleanup = (__typeof__(f.cleanup))dlsym(lib, "curl_easy_cleanup"),
            .append = (__typeof__(f.append))dlsym(lib, "curl_slist_append"),
            .free_all = (__typeof__(f.free_all))dlsym(lib, "curl_slist_free_all")
        };
        if (start && f.init && f.set && f.perform && f.cleanup && f.append && f.free_all &&
            start(CURL_GLOBAL_DEFAULT) == CURLE_OK) {
            api = f;
            return;
        }
        dlclose(lib);
    }
}

struct buffer {
    lean_object *bytes;
    size_t used;
    size_t capacity;
};

static size_t collect(char *ptr, size_t element, size_t count, void *user) {
    struct buffer *out = user;
    const size_t limit = SIZE_MAX / 2;
    if (!element || !count || count > (limit - out->used) / element) return 0;
    size_t n = element * count;
    if (out->used + n > out->capacity) {
        size_t cap = out->capacity;
        while (cap < out->used + n) cap = cap > limit / 2 ? limit : cap * 2;
        lean_object *next = lean_alloc_sarray(1, 0, cap);
        memcpy(lean_sarray_cptr(next), lean_sarray_cptr(out->bytes), out->used);
        lean_dec(out->bytes);
        out->bytes = next;
        out->capacity = cap;
    }
    memcpy(lean_sarray_cptr(out->bytes) + out->used, ptr, n);
    out->used += n;
    return n;
}

// None means no transfer started. Errors after perform must be reported
// to the same Lean retry and diagnostic logic as a curl process exit.
static lean_object *transfer(CURL *handle, const char *url, b_lean_obj_arg fields,
                             uint32_t timeout, struct curl_slist **headers, struct buffer *out) {
    for (size_t i = 0; i < lean_array_size(fields); ++i) {
        const char *field = lean_string_cstr(lean_array_get_core(fields, i));
        struct curl_slist *next = api.append(*headers, field);
        if (!next) return lean_box(0);
        *headers = next;
    }
    if (api.set(handle, CURLOPT_PROTOCOLS_STR, "http") ||
        api.set(handle, CURLOPT_URL, url) ||
        api.set(handle, CURLOPT_HTTPGET, 1L) ||
        api.set(handle, CURLOPT_HTTP_VERSION, (long)CURL_HTTP_VERSION_1_1) ||
        api.set(handle, CURLOPT_PROXY, "") ||
        api.set(handle, CURLOPT_NETRC, (long)CURL_NETRC_IGNORED) ||
        api.set(handle, CURLOPT_FOLLOWLOCATION, 0L) ||
        api.set(handle, CURLOPT_NOSIGNAL, 1L) ||
        api.set(handle, CURLOPT_TIMEOUT_MS, (long)timeout) ||
        api.set(handle, CURLOPT_HTTPHEADER, *headers) ||
        api.set(handle, CURLOPT_ACCEPT_ENCODING, "") ||
        api.set(handle, CURLOPT_HEADER, 1L) ||
        api.set(handle, CURLOPT_WRITEFUNCTION, collect) ||
        api.set(handle, CURLOPT_WRITEDATA, out)) return lean_box(0);

    out->bytes = lean_alloc_sarray(1, 0, out->capacity);
    CURLcode rc = api.perform(handle);
    if (rc == CURLE_OK) {
        lean_sarray_set_size(out->bytes, out->used);
    } else {
        lean_dec(out->bytes);
        out->bytes = lean_alloc_sarray(1, 0, 0);
    }
    lean_object *pair = lean_alloc_ctor(0, 2, 0);
    lean_ctor_set(pair, 0, lean_box_uint32((uint32_t)rc));
    lean_ctor_set(pair, 1, out->bytes);
    lean_object *some = lean_alloc_ctor(1, 1, 0);
    lean_ctor_set(some, 0, pair);
    return some;
}
#endif

LEAN_EXPORT lean_obj_res vnpm_http_get(b_lean_obj_arg url, b_lean_obj_arg headers, uint32_t timeout) {
#if defined(LIBCURL_VERSION_NUM) && LIBCURL_VERSION_NUM >= 0x075500
    if (pthread_once(&once, load_curl) != 0 || !api.init)
        return lean_io_result_mk_ok(lean_box(0));
    CURL *handle = api.init();
    if (!handle) return lean_io_result_mk_ok(lean_box(0));
    struct curl_slist *fields = NULL;
    struct buffer out = {NULL, 0, 16384};
    lean_object *result = transfer(handle, lean_string_cstr(url), headers, timeout, &fields, &out);
    api.cleanup(handle);
    api.free_all(fields);
    return lean_io_result_mk_ok(result);
#else
    (void)url;
    (void)headers;
    (void)timeout;
    return lean_io_result_mk_ok(lean_box(0));
#endif
}
