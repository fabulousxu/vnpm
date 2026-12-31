// POSIX process boundary. All argv, PATH candidates, environment
// values and the working directory are supplied by Lean. No command parsing.
#define _GNU_SOURCE
#include <lean/lean.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <spawn.h>
#include <sys/socket.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "signal forwarding requires lock-free int");
static atomic_flag busy = ATOMIC_FLAG_INIT;
static atomic_int target = -1, pending_int, pending_term, forwarding;

// A launcher observes execute permission without starting the candidate.
// No path containing a NUL may designate a shorter file at this boundary.
LEAN_EXPORT lean_obj_res vnpm_posix_executable(b_lean_obj_arg path) {
    const char *p = lean_string_cstr(path);
    int ok = strlen(p) + 1 == lean_string_size(path) &&
             faccessat(AT_FDCWD, p, X_OK, AT_EACCESS) == 0;
    return lean_io_result_mk_ok(lean_box(ok));
}

static void forward(int sig) {
    int saved = errno;
    atomic_fetch_add(&forwarding, 1);
    int pid = atomic_load(&target);
    if (pid == 0) {
        // The handler was installed but fork has not published its pid yet.
        atomic_int *pending = sig == SIGINT ? &pending_int : &pending_term;
        atomic_store(pending, 1);
        pid = atomic_load(&target);
        if (pid > 0 && !atomic_exchange(pending, 0)) pid = -1;
    }
    if (pid > 0) kill(pid, sig);
    atomic_fetch_sub(&forwarding, 1);
    errno = saved;
}

static char **strings(b_lean_obj_arg data) {
    size_t count = lean_array_size(data);
    char **out = calloc(count + 1, sizeof(char *));
    if (out)
        for (size_t i = 0; i < count; ++i)
            out[i] = (char *)lean_string_cstr(lean_array_get_core(data, i));
    return out;
}

// Keep control descriptors separate from stdio, even if one or more of
// the caller's standard streams have been closed.
static int separate_stdio(int fds[2]) {
    for (int i = 0; i < 2; ++i) {
        if (fds[i] >= 3) continue;
        int next = fcntl(fds[i], F_DUPFD_CLOEXEC, 3);
        if (next < 0) {
            int error = errno;
            close(fds[0]);
            close(fds[1]);
            return error;
        }
        close(fds[i]);
        fds[i] = next;
    }
    return 0;
}

static int make_pipe(int fds[2]) {
    if (pipe2(fds, O_CLOEXEC) < 0) return errno;
    return separate_stdio(fds);
}

static int exec_error(int fd) {
    int error = 0;
    ssize_t n;
    do { n = read(fd, &error, sizeof(error)); } while (n < 0 && errno == EINTR);
    return n == 0 || n == sizeof(error) ? error : EIO;
}

static uint32_t outcome(int status, int error) {
    if (error) return 512 + error;
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 256 + WTERMSIG(status);
    return 512 + ECHILD;
}

// No heap allocation or Lean runtime calls are allowed in the forked child.
static void execute(int fd, const char *cwd, char **paths, char **argv, char **env,
                    const int *streams) {
    struct sigaction reset = {.sa_handler = SIG_DFL};
    sigemptyset(&reset.sa_mask);
    for (int i = 1; i < NSIG; ++i)
        if (i != SIGKILL && i != SIGSTOP) sigaction(i, &reset, NULL);
    sigprocmask(SIG_SETMASK, &reset.sa_mask, NULL);
    int error = ENOENT;
    if (streams) {
        for (int i = 0; i < 3; ++i) {
            if (dup2(streams[i], i) < 0) {
                error = errno;
                goto failure;
            }
        }
    }
    if (chdir(cwd) < 0) {
        error = errno;
    } else {
        for (size_t i = 0; paths[i]; ++i) {
            execve(paths[i], argv, env);
            if (errno == EACCES) error = EACCES;
            else if (errno != ENOENT && errno != ENOTDIR) {
                error = errno;
                break;
            }
        }
    }
failure:;
    ssize_t n;
    do { n = write(fd, &error, sizeof(error)); } while (n < 0 && errno == EINTR);
    _exit(127);
}

// Status ranges are disjoint. A missing executable and "exit 127" must
// remain distinguishable, as must SIGTERM and "exit 143".
static uint32_t launch(const char *cwd, char **paths, char **argv, char **env) {
    if (!paths || !argv || !env) return 512 + ENOMEM;
    if (!paths[0] || !argv[0]) return 512 + EINVAL;
    if (atomic_flag_test_and_set(&busy)) return 512 + EBUSY;

    int pipefd[2], error = 0, status = 0;
    struct sigaction old_int, old_term, handler = {.sa_handler = forward, .sa_flags = SA_RESTART};
    sigemptyset(&handler.sa_mask);
    error = make_pipe(pipefd);
    if (error) goto finish;
    atomic_store(&pending_int, 0);
    atomic_store(&pending_term, 0);
    atomic_store(&target, 0);
    if (sigaction(SIGINT, &handler, &old_int) < 0) {
        error = errno;
        goto close_pipe;
    }
    if (sigaction(SIGTERM, &handler, &old_term) < 0) {
        error = errno;
        goto restore_int;
    }
    // The child must not receive a newly forwarded signal while it still
    // inherits the parent's forwarding handler. Unblock only after reset.
    sigset_t blocked, old_mask;
    sigemptyset(&blocked);
    sigaddset(&blocked, SIGINT);
    sigaddset(&blocked, SIGTERM);
    error = pthread_sigmask(SIG_BLOCK, &blocked, &old_mask);
    if (error) goto restore_term;
    pid_t pid = fork();
    if (pid == 0) {
        close(pipefd[0]);
        execute(pipefd[1], cwd, paths, argv, env, NULL);
    }
    if (pid < 0) error = errno;
    pthread_sigmask(SIG_SETMASK, &old_mask, NULL);
    if (pid > 0) {
        atomic_store(&target, pid);
        if (atomic_exchange(&pending_int, 0)) kill(pid, SIGINT);
        if (atomic_exchange(&pending_term, 0)) kill(pid, SIGTERM);
        close(pipefd[1]);
        pipefd[1] = -1;
        // Keep the pid reserved until a racing signal handler has finished.
        siginfo_t info;
        int waited;
        do { waited = waitid(P_PID, pid, &info, WEXITED | WNOWAIT); } while (waited < 0 && errno == EINTR);
        if (waited < 0) error = errno;
        atomic_store(&target, -1);
        while (atomic_load(&forwarding)) sched_yield();
        do { waited = waitpid(pid, &status, 0); } while (waited < 0 && errno == EINTR);
        if (waited < 0) error = errno;
        if (!error) error = exec_error(pipefd[0]);
    }
restore_term:
    sigaction(SIGTERM, &old_term, NULL);
restore_int:
    sigaction(SIGINT, &old_int, NULL);
close_pipe:
    atomic_store(&target, -1);
    close(pipefd[0]);
    if (pipefd[1] >= 0) close(pipefd[1]);
finish:
    atomic_flag_clear(&busy);
    return outcome(status, error);
}

LEAN_EXPORT lean_obj_res vnpm_posix_wait(b_lean_obj_arg cwd, b_lean_obj_arg candidates,
                                        b_lean_obj_arg args, b_lean_obj_arg environment) {
    char **paths = strings(candidates);
    char **argv = strings(args);
    char **env = strings(environment);
    uint32_t result = launch(lean_string_cstr(cwd), paths, argv, env);
    free(paths);
    free(argv);
    free(env);
    return lean_io_result_mk_ok(lean_box_uint32(result));
}

LEAN_EXPORT lean_obj_res vnpm_posix_raise(uint32_t sig) {
    if (sig > 0 && sig < NSIG) {
        struct sigaction reset = {.sa_handler = SIG_DFL};
        sigemptyset(&reset.sa_mask);
        sigaction(sig, &reset, NULL);
        sigaddset(&reset.sa_mask, sig);
        sigprocmask(SIG_UNBLOCK, &reset.sa_mask, NULL);
        raise(sig);
    }
    return lean_io_result_mk_ok(lean_box(0));
}

// Background hooks must drain both pipes concurrently, including when
// a child writes more than a pipe's capacity before touching the other.
static int drain(int out, int err, lean_object **data) {
    struct pollfd streams[2] = {{.fd = out, .events = POLLIN}, {.fd = err, .events = POLLIN}};
    while (streams[0].fd >= 0 || streams[1].fd >= 0) {
        int ready = poll(streams, 2, -1);
        if (ready < 0) {
            if (errno == EINTR) continue;
            return errno;
        }
        for (int i = 0; i < 2; ++i) {
            if (!streams[i].revents) continue;
            size_t used = lean_sarray_size(data[i]);
            size_t cap = lean_sarray_capacity(data[i]);
            if (used == cap) {
                if (cap > SIZE_MAX / 2 || lean_alloc_sarray_would_overflow(1, 2 * cap)) return ENOMEM;
                cap *= 2;
                lean_object *larger = lean_alloc_sarray(1, used, cap);
                memcpy(lean_sarray_cptr(larger), lean_sarray_cptr(data[i]), used);
                lean_dec(data[i]);
                data[i] = larger;
            }
            ssize_t n = read(streams[i].fd, lean_sarray_cptr(data[i]) + used, cap - used);
            if (n > 0) lean_sarray_set_size(data[i], used + n);
            else if (n == 0) streams[i].fd = -1;
            else if (errno != EINTR) return errno;
        }
    }
    return 0;
}

// No foreground signal handlers for captured processes. Stdin is an
// immediately closed pipe. All descriptors are close-on-exec except stdio.
static uint32_t capture(const char *cwd, char **paths, char **argv, char **env, lean_object **data) {
    if (!paths || !argv || !env) return 512 + ENOMEM;
    if (!paths[0] || !argv[0]) return 512 + EINVAL;
    int fds[4][2], status = 0, error = 0;
    for (int i = 0; i < 4; ++i) {
        error = make_pipe(fds[i]);
        if (error) {
            for (int j = 0; j < i; ++j) {
                close(fds[j][0]);
                close(fds[j][1]);
            }
            return 512 + error;
        }
    }
    pid_t pid = fork();
    if (pid == 0) {
        int stdio[3] = {fds[0][0], fds[1][1], fds[2][1]};
        execute(fds[3][1], cwd, paths, argv, env, stdio);
    }
    if (pid < 0) error = errno;
    for (int i = 0; i < 4; ++i) close(fds[i][1]);
    close(fds[0][0]);
    if (pid > 0) {
        error = exec_error(fds[3][0]);
        if (!error) error = drain(fds[1][0], fds[2][0], data);
    }
    for (int i = 1; i < 4; ++i) close(fds[i][0]);
    if (pid > 0) {
        pid_t waited;
        do { waited = waitpid(pid, &status, 0); } while (waited < 0 && errno == EINTR);
        if (waited < 0) error = errno;
    }
    return outcome(status, error);
}

static lean_object *pair(lean_object *first, lean_object *second) {
    lean_object *p = lean_alloc_ctor(0, 2, 0);
    lean_ctor_set(p, 0, first);
    lean_ctor_set(p, 1, second);
    return p;
}

LEAN_EXPORT lean_obj_res vnpm_posix_capture(b_lean_obj_arg cwd, b_lean_obj_arg candidates,
                                           b_lean_obj_arg args, b_lean_obj_arg environment) {
    char **paths = strings(candidates);
    char **argv = strings(args);
    char **env = strings(environment);
    lean_object *data[2] = {lean_alloc_sarray(1, 0, 4096), lean_alloc_sarray(1, 0, 4096)};
    uint32_t result = capture(lean_string_cstr(cwd), paths, argv, env, data);
    free(paths);
    free(argv);
    free(env);
    return lean_io_result_mk_ok(pair(lean_box_uint32(result), pair(data[0], data[1])));
}

// Start an interactive child with untouched standard streams. Only the
// child's end of the socket pair survives exec, on descriptor 3. The
// Lean caller supplies an absolute executable and an explicit environment.
LEAN_EXPORT lean_obj_res vnpm_control_spawn(b_lean_obj_arg args, b_lean_obj_arg environment) {
    char **argv = strings(args);
    char **env = strings(environment);
    int channels[2] = {-1, -1};
    int error = 0;
    pid_t pid = -1;
    if (!argv || !env || !argv[0] || argv[0][0] != '/') {
        error = EINVAL;
    } else if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, channels) < 0) {
        error = errno;
    } else if (!(error = separate_stdio(channels))) {
        posix_spawn_file_actions_t actions;
        error = posix_spawn_file_actions_init(&actions);
        if (!error) {
            // adddup2 also clears FD_CLOEXEC in the equal-fd case.
            error = posix_spawn_file_actions_adddup2(&actions, channels[1], 3);
            if (!error)
                error = posix_spawn(&pid, argv[0], &actions, NULL, argv, env);
            posix_spawn_file_actions_destroy(&actions);
        }
        close(channels[1]);
        if (error) close(channels[0]);
    }
    free(argv);
    free(env);
    if (error)
        return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string(strerror(error))));
    return lean_io_result_mk_ok(pair(lean_box_uint32(pid), lean_box_uint32(channels[0])));
}

// Exactly one matching finish per spawn, also for a failed exchange.
// No pid may be repurposed between checking ownership and cancellation.
LEAN_EXPORT lean_obj_res vnpm_control_finish(uint32_t child, uint32_t fd, uint8_t cancel) {
    int status = 0, error = 0;
    pid_t pid = (pid_t)child, waited = 0;
    if (pid <= 0) return lean_io_result_mk_ok(lean_box_uint32(512 + EINVAL));
    if (cancel) {
        // Keep the socket open until the child is gone. Otherwise a
        // blocked read can observe EOF and print a second exception.
        do { waited = waitpid(pid, &status, WNOHANG); } while (waited < 0 && errno == EINTR);
        if (waited == 0 && kill(pid, SIGKILL) < 0 && errno != ESRCH) error = errno;
    }
    if (!cancel || error) close(fd);
    if (waited == 0) {
        do { waited = waitpid(pid, &status, 0); } while (waited < 0 && errno == EINTR);
    }
    int wait_error = waited < 0 ? errno : 0;
    if (cancel && !error) close(fd);
    if (wait_error) error = wait_error;
    return lean_io_result_mk_ok(lean_box_uint32(outcome(status, error)));
}
