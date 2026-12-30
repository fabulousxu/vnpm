// Full-duplex control channels. The API receives descriptor 3 from Node,
// while a custom initializer receives descriptor 3 from the Lean parent.
#define _GNU_SOURCE
#include <lean/lean.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/socket.h>
#include <unistd.h>

enum { channel = 3, max_chunk = 65536 };

static lean_obj_res failed(const char *msg) {
    return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string(msg)));
}

// Validate the endpoint and set close-on-exec before accepting any request.
// In particular the channel must not be inherited by build scripts.
LEAN_EXPORT lean_obj_res vnpm_api_open(void) {
    struct sockaddr_storage addr;
    socklen_t size = sizeof(addr);
    int type;
    socklen_t len = sizeof(type);
    int flags = fcntl(channel, F_GETFD);
    if (flags < 0 || fcntl(channel, F_SETFD, flags | FD_CLOEXEC) != 0 ||
        getpeername(channel, (struct sockaddr *)&addr, &size) != 0 ||
        size < sizeof(addr.ss_family) || addr.ss_family != AF_UNIX ||
        getsockopt(channel, SOL_SOCKET, SO_TYPE, &type, &len) != 0 ||
        len != sizeof(type) || type != SOCK_STREAM)
        return failed("Expected a private API socket");
    return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res vnpm_control_read(uint32_t fd, uint32_t count) {
    if (!count || count > max_chunk) return failed("Invalid API read length");
    lean_obj_res out = lean_alloc_sarray(1, 0, count);
    ssize_t n;
    do {
        n = recv(fd, lean_sarray_cptr(out), count, 0);
    } while (n < 0 && errno == EINTR);
    if (n < 0) {
        lean_dec(out);
        return failed("API socket read failed");
    }
    lean_sarray_set_size(out, (size_t)n);
    return lean_io_result_mk_ok(out);
}

LEAN_EXPORT lean_obj_res vnpm_control_write(uint32_t fd, b_lean_obj_arg data) {
    size_t remaining = lean_sarray_size(data);
    const uint8_t *p = lean_sarray_cptr(data);
    while (remaining) {
        ssize_t n = send(fd, p, remaining, MSG_NOSIGNAL);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return failed("API socket write failed");
        remaining -= (size_t)n;
        p += n;
    }
    return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res vnpm_api_read(uint32_t count) {
    return vnpm_control_read(channel, count);
}

LEAN_EXPORT lean_obj_res vnpm_api_write(b_lean_obj_arg data) {
    return vnpm_control_write(channel, data);
}
