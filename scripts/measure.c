// Linux-only benchmark driver. Fork after loading this small image so
// wait4's ru_maxrss doesn't include the Python test runner's high water mark.
#define _GNU_SOURCE
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static long long ns(void) {
  struct timespec t;
  if (clock_gettime(CLOCK_MONOTONIC, &t)) {
    perror("clock_gettime");
    exit(125);
  }
  return (long long)t.tv_sec * 1000000000 + t.tv_nsec;
}

int main(int argc, char **argv) {
  if (argc < 3) return 125;
  long long start = ns();
  pid_t child = fork();
  if (child < 0) { perror("fork"); return 125; }
  if (child == 0) {
    execv(argv[2], &argv[2]);
    perror("execv");
    _exit(126);
  }
  struct rusage usage;
  int status;
  pid_t done;
  do {
    done = wait4(child, &status, 0, &usage);
  } while (done < 0 && errno == EINTR);
  long long elapsed = ns() - start;
  if (done < 0) { perror("wait4"); return 125; }
  if (!WIFEXITED(status) && !WIFSIGNALED(status)) return 125;
  FILE *out = fopen(argv[1], "wx");
  if (!out) { perror("results"); return 125; }
  int code = WIFEXITED(status) ? WEXITSTATUS(status) : -WTERMSIG(status);
  int n = fprintf(out,
    "{\"status\":%d,\"ns\":%lld,\"rssKiB\":%ld,\"majorFaults\":%ld,\"minorFaults\":%ld,"
    "\"userUs\":%lld,\"systemUs\":%lld}\n",
    code, elapsed, usage.ru_maxrss, usage.ru_majflt, usage.ru_minflt,
    1000000LL * usage.ru_utime.tv_sec + usage.ru_utime.tv_usec,
    1000000LL * usage.ru_stime.tv_sec + usage.ru_stime.tv_usec);
  if (n < 0 || fclose(out)) return 125;
  return 0;
}
