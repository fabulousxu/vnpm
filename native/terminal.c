// Trusted Linux terminal boundary. The editor, input validation, prompts and
// authentication decisions live in Lean. Only one reader may own stdin.
#define _GNU_SOURCE
#include <lean/lean.h>
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdatomic.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>

static atomic_flag busy = ATOMIC_FLAG_INIT;
static struct termios saved;
static const int signals[] = { SIGHUP, SIGINT, SIGTERM, SIGQUIT, SIGPIPE };
static struct sigaction prior[sizeof(signals) / sizeof(signals[0])];
static size_t installed;

// SA_RESETHAND restores the default disposition on entry. Restore the
// terminal before terminating with the same signal.
static void restore_and_raise(int sig) {
    int old = errno;
    tcsetattr(STDIN_FILENO, TCSANOW, &saved);
    kill(getpid(), sig);
    errno = old;
}

static int release(void) {
    int r;
    do { r = tcsetattr(STDIN_FILENO, TCSANOW, &saved); } while (r < 0 && errno == EINTR);
    while (installed) {
        size_t i = --installed;
        if (sigaction(signals[i], &prior[i], NULL) < 0) r = -1;
    }
    atomic_flag_clear(&busy);
    return r == 0;
}

static int acquire(void) {
    if (atomic_flag_test_and_set(&busy)) return 0;
    if (tcgetattr(STDIN_FILENO, &saved) < 0) {
        atomic_flag_clear(&busy);
        return 0;
    }
    struct termios input = saved;
    input.c_lflag &= ~(ECHO | ECHONL | ICANON | ISIG | IEXTEN);
    input.c_iflag &= ~(IXON | ICRNL | INLCR | IGNCR);
    input.c_cc[VMIN] = 1;
    input.c_cc[VTIME] = 0;
    struct sigaction handler = { .sa_handler = restore_and_raise, .sa_flags = SA_RESETHAND };
    sigfillset(&handler.sa_mask);
    for (; installed < sizeof(signals) / sizeof(signals[0]); ++installed) {
        if (sigaction(signals[installed], &handler, &prior[installed]) < 0) {
            release();
            return 0;
        }
    }
    if (tcsetattr(STDIN_FILENO, TCSANOW, &input) < 0) {
        release();
        return 0;
    }
    return 1;
}

LEAN_EXPORT lean_obj_res vnpm_term_acquire(void) {
    return lean_io_result_mk_ok(lean_box_uint32(acquire()));
}

LEAN_EXPORT lean_obj_res vnpm_term_release(void) {
    return lean_io_result_mk_ok(lean_box_uint32(release()));
}

// Node exposes no usable columns when the window size cannot be queried.
// Both that case and an explicit zero use the default width in npm-usage.
LEAN_EXPORT lean_obj_res vnpm_term_columns(void) {
    struct winsize size = {0};
    int r;
    do { r = ioctl(STDOUT_FILENO, TIOCGWINSZ, &size); } while (r < 0 && errno == EINTR);
    return lean_io_result_mk_ok(lean_box_uint32(r == 0 ? size.ws_col : 0));
}

LEAN_EXPORT lean_obj_res vnpm_term_read(uint32_t timeout) {
    struct pollfd desc = { .fd = STDIN_FILENO, .events = POLLIN };
    int n;
    do { n = poll(&desc, 1, (int)timeout); } while (n < 0 && errno == EINTR);
    if (n == 0) return lean_io_result_mk_ok(lean_box_uint32(257));
    unsigned char b;
    if (n > 0) {
        do { n = read(STDIN_FILENO, &b, 1); } while (n < 0 && errno == EINTR);
    }
    return lean_io_result_mk_ok(lean_box_uint32(n < 0 ? 258 : n == 0 ? 256 : b));
}
