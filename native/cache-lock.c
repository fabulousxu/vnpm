// Linux descriptor boundary for the npx cache lock. Keep the opened
// directory live so an inode number cannot be reused while checking it.
#define _GNU_SOURCE
#include <lean/lean.h>
#include <fcntl.h>
#include <stdint.h>
#include <sys/stat.h>
#include <unistd.h>

LEAN_EXPORT lean_obj_res vnpm_lock_open(b_lean_obj_arg path, lean_obj_arg world) {
    int fd = open(lean_string_cstr(path), O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    return lean_io_result_mk_ok(lean_box_uint32((uint32_t)fd + 1));
}

static uint64_t stamp(const struct stat *s) {
    if (s->st_mtim.tv_sec < 0) return 1;
    return 1 + (uint64_t)s->st_mtim.tv_sec * 1000000000 + s->st_mtim.tv_nsec;
}

// A zero result denotes a lost lock or failed system call. With a
// nonzero expected time, touch only our own descriptor after matching
// both identity and timestamp. Never follow a substituted symbolic link.
LEAN_EXPORT lean_obj_res vnpm_lock_stamp(b_lean_obj_arg path, uint32_t token, uint64_t expected,
                                         lean_obj_arg world) {
    struct stat held, current;
    int fd = (int)(token - 1);
    uint64_t value = 0;
    if (!fstat(fd, &held) && !lstat(lean_string_cstr(path), &current)
        && held.st_dev == current.st_dev && held.st_ino == current.st_ino) {
        if (!expected) value = stamp(&held);
        else if (stamp(&held) == expected && !futimens(fd, NULL) && !fstat(fd, &held))
            value = stamp(&held);
    }
    return lean_io_result_mk_ok(lean_box_uint64(value));
}

LEAN_EXPORT lean_obj_res vnpm_lock_close(uint32_t token, lean_obj_arg world) {
    close((int)(token - 1));
    return lean_io_result_mk_ok(lean_box(0));
}
