/* One previously accepted loopback connection on stdin. No shell, system
 * users or path parsing. Only the temporary test key can request one of
 * two literal git-upload-pack commands in the private fixture directory. */
#include <libssh/callbacks.h>
#include <libssh/server.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

struct fixture {
    ssh_key client;
    bool authenticated;
    ssh_channel channel;
    struct ssh_channel_callbacks_struct callbacks;
    const char *repo;
};

static int authenticate(ssh_session session, const char *user, ssh_key key, char state, void *arg) {
    (void)session;
    struct fixture *f = arg;
    if (strcmp(user, "git") || ssh_key_cmp(key, f->client, SSH_KEY_CMP_PUBLIC))
        return SSH_AUTH_DENIED;
    if (state == SSH_PUBLICKEY_STATE_NONE) return SSH_AUTH_SUCCESS;
    if (state != SSH_PUBLICKEY_STATE_VALID) return SSH_AUTH_DENIED;
    f->authenticated = true;
    return SSH_AUTH_SUCCESS;
}

static ssh_channel open_channel(ssh_session session, void *arg) {
    struct fixture *f = arg;
    if (!f->authenticated || f->channel) return NULL;
    f->channel = ssh_channel_new(session);
    if (!f->channel || ssh_set_channel_callbacks(f->channel, &f->callbacks) != SSH_OK)
        return NULL;
    return f->channel;
}

static int select_repo(ssh_session session, ssh_channel channel, const char *cmd, void *arg) {
    (void)session;
    struct fixture *f = arg;
    if (!f->authenticated || f->repo || channel != f->channel) return 1;
    if (!strcmp(cmd, "git-upload-pack '/source'")) f->repo = "source/.git";
    else if (!strcmp(cmd, "git-upload-pack '/lib'")) f->repo = "lib/.git";
    else return 1;
    puts(cmd);
    fflush(stdout);
    return 0;
}

/* Small local repositories. Drain both directions until upload-pack exits. */
static int transfer(ssh_channel ch, int fd) {
    char buf[32768];
    bool eof = false;
    for (;;) {
        struct pollfd p = {.fd = fd, .events = POLLIN};
        int ready = poll(&p, 1, eof ? -1 : 5);
        if (ready < 0) return 1;
        if (ready) {
            ssize_t n = read(fd, buf, sizeof buf);
            if (n <= 0) return n != 0;
            for (ssize_t i = 0; i < n;) {
                int written = ssh_channel_write(ch, buf + i, n - i);
                if (written <= 0) return 1;
                i += written;
            }
        }
        if (eof) continue;
        int avail = ssh_channel_poll_timeout(ch, ready ? 0 : 5, 0);
        if (avail == SSH_EOF || (avail == 0 && ssh_channel_is_eof(ch))) {
            shutdown(fd, SHUT_WR);
            eof = true;
        } else if (avail > 0) {
            int n = ssh_channel_read(ch, buf, (size_t)avail < sizeof buf ? (size_t)avail : sizeof buf, 0);
            if (n <= 0) return 1;
            for (int i = 0; i < n;) {
                ssize_t written = write(fd, buf + i, n - i);
                if (written <= 0) return 1;
                i += written;
            }
        } else if (avail < 0 && avail != SSH_AGAIN) return 1;
    }
}

static int upload(struct fixture *f) {
    int sv[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, sv)) return 1;
    pid_t child = fork();
    if (child < 0) return 1;
    if (!child) {
        close(sv[0]);
        if (dup2(sv[1], 0) < 0 || dup2(sv[1], 1) < 0) _exit(1);
        close(sv[1]);
        execl("/usr/bin/git", "git", "upload-pack", "--strict", f->repo, (char *)NULL);
        _exit(1);
    }
    close(sv[1]);
    int failed = transfer(f->channel, sv[0]);
    close(sv[0]);
    int status;
    if (waitpid(child, &status, 0) != child || !WIFEXITED(status) || WEXITSTATUS(status)) return 1;
    return failed;
}

int main(void) {
    alarm(20);
    signal(SIGPIPE, SIG_IGN);
    struct fixture f = {0};
    ssh_bind bind = ssh_bind_new();
    ssh_session session = ssh_new();
    ssh_event loop = ssh_event_new();
    int no = 0;
    if (!bind || !session || !loop ||
        ssh_bind_options_set(bind, SSH_BIND_OPTIONS_PROCESS_CONFIG, &no) != SSH_OK ||
        ssh_bind_options_set(bind, SSH_BIND_OPTIONS_HOSTKEY, "host") != SSH_OK ||
        ssh_pki_import_pubkey_file("client.pub", &f.client) != SSH_OK ||
        ssh_bind_accept_fd(bind, session, STDIN_FILENO) != SSH_OK) return 2;
    struct ssh_server_callbacks_struct callbacks = {
        .userdata = &f, .auth_pubkey_function = authenticate,
        .channel_open_request_session_function = open_channel,
    };
    ssh_callbacks_init(&callbacks);
    f.callbacks.userdata = &f;
    f.callbacks.channel_exec_request_function = select_repo;
    ssh_callbacks_init(&f.callbacks);
    if (ssh_set_server_callbacks(session, &callbacks) != SSH_OK) return 2;
    ssh_set_auth_methods(session, SSH_AUTH_METHOD_PUBLICKEY);
    /* A client declining this host key will disconnect during negotiation. */
    if (ssh_handle_key_exchange(session) != SSH_OK) return 3;
    if (ssh_event_add_session(loop, session) != SSH_OK) return 2;
    while (!f.repo) {
        if (ssh_event_dopoll(loop, 500) == SSH_ERROR || !ssh_is_connected(session)) return 3;
    }
    ssh_event_remove_session(loop, session);
    ssh_event_free(loop);
    ssh_set_blocking(session, 1);
    int result = upload(&f);
    if (ssh_channel_request_send_exit_status(f.channel, result) != SSH_OK ||
        ssh_channel_send_eof(f.channel) != SSH_OK || ssh_channel_close(f.channel) != SSH_OK)
        return 4;
    ssh_channel_free(f.channel);
    ssh_disconnect(session);
    ssh_free(session);
    ssh_bind_free(bind);
    ssh_key_free(f.client);
    return result;
}
