// Only the enum-derived digest name and bytes cross this I/O boundary.
// No provider, filename, properties or extra parameters come from a package.
#include <lean/lean.h>
#include <openssl/evp.h>
#include <dlfcn.h>
#include <pthread.h>

// Keep the library open for the process lifetime. Resolve only the system
// paths for the supported Linux distributions, independent of cwd and PATH.
static pthread_once_t once = PTHREAD_ONCE_INIT;
static __typeof__(&EVP_Q_digest) compute = NULL;

static void load_crypto(void) {
    const char *paths[] = {
#if defined(__x86_64__)
        "/usr/lib/x86_64-linux-gnu/libcrypto.so.3",
#elif defined(__aarch64__)
        "/usr/lib/aarch64-linux-gnu/libcrypto.so.3",
#endif
        "/usr/lib64/libcrypto.so.3", "/usr/lib/libcrypto.so.3", NULL
    };
    for (int i = 0; paths[i] != NULL; i++) {
        void *handle = dlopen(paths[i], RTLD_NOW | RTLD_LOCAL);
        if (!handle) continue;
        compute = (__typeof__(compute))dlsym(handle, "EVP_Q_digest");
        if (compute) return;
        dlclose(handle);
    }
}

LEAN_EXPORT lean_obj_res vnpm_evp_digest(b_lean_obj_arg alg, b_lean_obj_arg data) {
    if (pthread_once(&once, load_crypto) != 0 || !compute) {
        return lean_io_result_mk_error(lean_mk_io_user_error(
            lean_mk_string("Could not load EVP_Q_digest from the system OpenSSL 3 library")));
    }
    lean_obj_res out = lean_alloc_sarray(1, 0, EVP_MAX_MD_SIZE);
    size_t len = 0;
    if (compute(NULL, lean_string_cstr(alg), NULL, lean_sarray_cptr(data),
                     lean_sarray_size(data), lean_sarray_cptr(out), &len) != 1 ||
            len == 0 || len > EVP_MAX_MD_SIZE) {
        lean_dec(out);
        return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string("OpenSSL digest failed")));
    }
    lean_sarray_set_size(out, len);
    return lean_io_result_mk_ok(out);
}
