/* SPDX-License-Identifier: Apache-2.0 */
#define main relay_main
#include "vsock-relay.c"
#undef main
#include <assert.h>
#include <string.h>

struct endpoints {
    int host;
    int guest;
};

static void *test_relay(void *argument)
{
    struct endpoints *endpoints = argument;
    relay(endpoints->host, endpoints->guest, CONTROL_VSOCK);
    close(endpoints->host);
    close(endpoints->guest);
    return NULL;
}

static void expect_bytes(int fd, const char *expected, size_t length)
{
    char actual[4096];
    while (length > 0) {
        size_t limit = length < sizeof(actual) ? length : sizeof(actual);
        ssize_t got = read(fd, actual, limit);
        assert(got > 0);
        assert(memcmp(actual, expected, (size_t)got) == 0);
        expected += got;
        length -= (size_t)got;
    }
}

int main(void)
{
    char request[80000];
    const char response[] = "{\"status\":\"READY\"}\n";
    int host[2], guest[2];
    pthread_t thread;
    memset(request, 'h', sizeof(request));
    assert(socketpair(AF_UNIX, SOCK_STREAM, 0, host) == 0);
    assert(socketpair(AF_UNIX, SOCK_STREAM, 0, guest) == 0);
    assert(fcntl(host[1], F_SETFL, O_NONBLOCK) == 0);
    assert(fcntl(guest[1], F_SETFL, O_NONBLOCK) == 0);
    struct endpoints endpoints = { .host = host[1], .guest = guest[1] };
    assert(pthread_create(&thread, NULL, test_relay, &endpoints) == 0);
    assert(write(host[0], request, sizeof(request)) == sizeof(request));
    assert(shutdown(host[0], SHUT_WR) == 0);
    expect_bytes(guest[0], request, sizeof(request));
    char eof;
    assert(read(guest[0], &eof, 1) == 0);
    assert(write(guest[0], response, sizeof(response)) == sizeof(response));
    close(guest[0]);
    expect_bytes(host[0], response, sizeof(response));
    assert(read(host[0], &eof, 1) == 0);
    close(host[0]);
    assert(pthread_join(thread, NULL) == 0);
    return 0;
}
