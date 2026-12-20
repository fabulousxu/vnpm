// Foreground POSIX process boundary. All argv, PATH candidates, environment
// values and the working directory are supplied by Lean. No command parsing.
#define _GNU_SOURCE
#include <lean/lean.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>

_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "signal forwarding requires lock-free int");
static atomic_flag busy = ATOMIC_FLAG_INIT;
static atomic_int target = -1, pending_int, pending_term, forwarding;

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

// No heap allocation or Lean runtime calls are allowed in the forked child.
static void execute(int fd, const char *cwd, char **paths, char **argv, char **env) {
    struct sigaction reset = {.sa_handler = SIG_DFL};
    sigemptyset(&reset.sa_mask);
    for (int i = 1; i < NSIG; ++i)
        if (i != SIGKILL && i != SIGSTOP) sigaction(i, &reset, NULL);
    sigprocmask(SIG_SETMASK, &reset.sa_mask, NULL);
    int error = ENOENT;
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
    if (pipe2(pipefd, O_CLOEXEC) < 0) {
        error = errno;
        goto finish;
    }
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
        execute(pipefd[1], cwd, paths, argv, env);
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
        if (!error) {
            ssize_t n;
            do { n = read(pipefd[0], &error, sizeof(error)); } while (n < 0 && errno == EINTR);
            if (n != 0 && n != sizeof(error)) error = EIO;
        }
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
    if (error) return 512 + error;
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 256 + WTERMSIG(status);
    return 512 + ECHILD;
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
