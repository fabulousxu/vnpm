// Anonymous, immutable Linux backing for an HTTP request body. The child
// reads a procfs descriptor path. Headers (including auth) remain on stdin.
#define _GNU_SOURCE
#include <lean/lean.h>
#include <errno.h>
#include <stdint.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

LEAN_EXPORT lean_obj_res vnpm_payload_open(b_lean_obj_arg data, lean_obj_arg world) {
    int fd = (int)syscall(SYS_memfd_create, "vnpm-body", MFD_CLOEXEC | MFD_ALLOW_SEALING);
    if (fd < 0) goto failed;
    if (fchmod(fd, S_IRUSR) != 0) goto failed;
    const uint8_t *bytes = lean_sarray_cptr(data);
    size_t remaining = lean_sarray_size(data);
    while (remaining) {
        ssize_t n = write(fd, bytes, remaining);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) goto failed;
        remaining -= (size_t)n;
        bytes += n;
    }
    int seals = F_SEAL_GROW | F_SEAL_SHRINK | F_SEAL_WRITE | F_SEAL_SEAL;
    if (fcntl(fd, F_ADD_SEALS, seals) < 0 || lseek(fd, 0, SEEK_SET) < 0) goto failed;
    return lean_io_result_mk_ok(lean_box_uint32((uint32_t)fd + 1));
failed:
    if (fd >= 0) close(fd);
    return lean_io_result_mk_ok(lean_box_uint32(0));
}

LEAN_EXPORT lean_obj_res vnpm_payload_close(uint32_t token, lean_obj_arg world) {
    int status = close((int)(token - 1));
    return lean_io_result_mk_ok(lean_box_uint32(status == 0));
}
