// SPDX-License-Identifier: Apache-2.0
// Read Agent OS control state or check reachability against a deliberately absent release.
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <linux/vm_sockets.h>
#include <unistd.h>

int main(int argc, char *argv[]) {
    static const char status[] = "STATUS\n";
    static const char network_check[] =
        "UPDATE https://github.com/TomGoh/deepseek-harness v0.0.0-agentos-netcheck-20261208\n";
    if (argc != 3 || (strcmp(argv[2], "status") && strcmp(argv[2], "network-check"))) {
        fprintf(stderr, "Usage: %s CID status|network-check\n", argv[0]);
        return 2;
    }

    char *end = NULL;
    errno = 0;
    unsigned long cid = strtoul(argv[1], &end, 10);
    if (errno != 0 || end == argv[1] || *end != '\0' || cid < 2048 || cid > 65535) {
        fprintf(stderr, "Invalid AVF guest CID\n");
        return 2;
    }

    const char *request = strcmp(argv[2], "status") == 0 ? status : network_check;
    struct sockaddr_vm address = {
        .svm_family = AF_VSOCK,
        .svm_cid = (uint32_t)cid,
        .svm_port = 3092,
    };
    alarm(6);
    int fd = socket(AF_VSOCK, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0 || connect(fd, (struct sockaddr *)&address, sizeof(address)) != 0) {
        perror("Agent OS vsock connect");
        return 1;
    }
    size_t length = strlen(request);
    if (send(fd, request, length, MSG_NOSIGNAL) != (ssize_t)length) {
        perror("Agent OS control write");
        return 1;
    }

    char response[4096];
    size_t used = 0;
    while (used < sizeof(response)) {
        ssize_t count = read(fd, response + used, sizeof(response) - used);
        if (count <= 0) break;
        const char *newline = memchr(response + used, '\n', (size_t)count);
        if (newline) {
            fwrite(response, 1, (size_t)(newline + 1 - response), stdout);
            close(fd);
            return 0;
        }
        used += (size_t)count;
    }
    close(fd);
    fprintf(stderr, "No complete Agent OS control response\n");
    return 1;
}
