/* SPDX-License-Identifier: Apache-2.0 */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/vm_sockets.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <unistd.h>

enum { WEB_VSOCK = 3091, CONTROL_VSOCK = 3092, WEB_TCP = 3090, MAX_CONNECTIONS = 48 };
static _Atomic unsigned int active;

struct connection {
    int guest;
    unsigned int port;
};

struct flow {
    char data[16 * 1024];
    size_t position;
    size_t size;
    bool eof;
};

static int listen_vsock(unsigned int port)
{
    const struct sockaddr_vm address = {
        .svm_family = AF_VSOCK,
        .svm_cid = VMADDR_CID_ANY,
        .svm_port = port,
    };
    int fd = socket(AF_VSOCK, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
    if (fd < 0)
        return -1;
    if (bind(fd, (const struct sockaddr *)&address, sizeof(address)) == 0 &&
        listen(fd, 32) == 0)
        return fd;
    close(fd);
    return -1;
}

static int connect_loopback(unsigned int port)
{
    const struct sockaddr_in address = {
        .sin_family = AF_INET,
        .sin_port = htons(port),
        .sin_addr.s_addr = htonl(INADDR_LOOPBACK),
    };
    int fd = socket(AF_INET, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
    if (fd < 0)
        return -1;
    if (connect(fd, (const struct sockaddr *)&address, sizeof(address)) == 0)
        return fd;
    if (errno == EINPROGRESS) {
        struct pollfd wait = { .fd = fd, .events = POLLOUT };
        int error = 0;
        socklen_t length = sizeof(error);
        if (poll(&wait, 1, 2000) == 1 &&
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0 && error == 0)
            return fd;
    }
    close(fd);
    return -1;
}

static bool fill(int fd, struct flow *flow)
{
    ssize_t count = read(fd, flow->data, sizeof(flow->data));
    if (count == 0) {
        flow->eof = true;
        return true;
    }
    if (count < 0)
        return errno == EINTR || errno == EAGAIN;
    flow->position = 0;
    flow->size = (size_t)count;
    return true;
}

static bool drain(int fd, struct flow *flow)
{
    ssize_t count = write(fd, flow->data + flow->position, flow->size - flow->position);
    if (count <= 0)
        return count < 0 && (errno == EINTR || errno == EAGAIN);
    flow->position += (size_t)count;
    if (flow->position == flow->size)
        flow->size = 0;
    return true;
}

static void relay(int guest, int local, unsigned int port)
{
    struct flow from_host = { 0 }, from_guest = { 0 };
    bool local_write_closed = false;
    int timeout_ms = port == CONTROL_VSOCK ? 10000 : 300000;
    for (;;) {
        struct pollfd wait[2] = {
            { .fd = guest, .events = (!from_host.eof && !from_host.size ? POLLIN : 0) |
                                   (from_guest.size ? POLLOUT : 0) },
            { .fd = local, .events = (!from_guest.eof && !from_guest.size ? POLLIN : 0) |
                                   (from_host.size ? POLLOUT : 0) },
        };
        if (from_guest.eof && !from_guest.size)
            return;
        if (from_host.eof && !from_host.size && !local_write_closed) {
            shutdown(local, SHUT_WR);
            local_write_closed = true;
        }
        if (local_write_closed && !from_guest.size)
            wait[0].fd = -1;
        int count = poll(wait, 2, timeout_ms);
        if (count < 0 && errno == EINTR)
            continue;
        if (count <= 0)
            return;
        if ((wait[0].revents | wait[1].revents) & (POLLERR | POLLNVAL))
            return;
        if ((wait[0].revents & POLLOUT) && !drain(guest, &from_guest))
            return;
        if ((wait[1].revents & POLLOUT) && !drain(local, &from_host))
            return;
        if (!from_host.eof && !from_host.size && (wait[0].revents & (POLLIN | POLLHUP)) &&
            !fill(guest, &from_host))
            return;
        if (!from_guest.eof && !from_guest.size && (wait[1].revents & (POLLIN | POLLHUP)) &&
            !fill(local, &from_guest))
            return;
    }
}

static void *handle_connection(void *argument)
{
    const struct connection connection = *(struct connection *)argument;
    free(argument);
    int local = connect_loopback(connection.port);
    if (local >= 0) {
        relay(connection.guest, local, connection.port);
        close(local);
    }
    close(connection.guest);
    atomic_fetch_sub(&active, 1);
    return NULL;
}

static void accept_connection(int listener, unsigned int port, const pthread_attr_t *attributes)
{
    struct sockaddr_vm peer = { 0 };
    socklen_t length = sizeof(peer);
    pthread_t thread;
    int guest = accept4(listener, (struct sockaddr *)&peer, &length, SOCK_CLOEXEC | SOCK_NONBLOCK);
    if (guest < 0)
        return;
    if (length < sizeof(peer) || peer.svm_family != AF_VSOCK || peer.svm_cid != VMADDR_CID_HOST ||
        atomic_load(&active) >= MAX_CONNECTIONS) {
        close(guest);
        return;
    }
    struct connection *connection = malloc(sizeof(*connection));
    if (!connection) {
        close(guest);
        return;
    }
    *connection = (struct connection){ .guest = guest, .port = port };
    atomic_fetch_add(&active, 1);
    if (pthread_create(&thread, attributes, handle_connection, connection) != 0) {
        atomic_fetch_sub(&active, 1);
        free(connection);
        close(guest);
    }
}

int main(int argc, char **argv)
{
    if (argc != 2)
        return 2;
    signal(SIGPIPE, SIG_IGN);
    struct pollfd wait[2] = {
        { .fd = listen_vsock(WEB_VSOCK), .events = POLLIN },
        { .fd = listen_vsock(CONTROL_VSOCK), .events = POLLIN },
    };
    if (wait[0].fd < 0 || wait[1].fd < 0) {
        fputs("AGENT_OS_GUEST_VSOCK_BIND_FAILED\n", stderr);
        return 1;
    }
    pthread_attr_t attributes;
    if (pthread_attr_init(&attributes) != 0 ||
        pthread_attr_setstacksize(&attributes, 256 * 1024) != 0 ||
        pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED) != 0)
        return 1;

    int ready = open(argv[1], O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    if (ready < 0)
        return 1;
    close(ready);
    for (;;) {
        int count = poll(wait, 2, -1);
        if (count < 0 && errno == EINTR)
            continue;
        if (count < 0 || (wait[0].revents | wait[1].revents) & (POLLERR | POLLHUP | POLLNVAL))
            return 1;
        if (wait[0].revents & POLLIN)
            accept_connection(wait[0].fd, WEB_TCP, &attributes);
        if (wait[1].revents & POLLIN)
            accept_connection(wait[1].fd, CONTROL_VSOCK, &attributes);
    }
}
