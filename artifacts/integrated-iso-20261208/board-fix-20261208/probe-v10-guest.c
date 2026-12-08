// SPDX-License-Identifier: Apache-2.0
// Exercise the installed V10 Guest Agent on a controlled test board.
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>
#include <linux/vm_sockets.h>

static int transfer(int fd, void *buffer, size_t length, int writing) {
    char *bytes = buffer;
    while (length > 0) {
        ssize_t finished = writing ? write(fd, bytes, length) : read(fd, bytes, length);
        if (finished < 0 && errno == EINTR) {
            continue;
        }
        if (finished <= 0) {
            return -1;
        }
        bytes += finished;
        length -= (size_t) finished;
    }
    return 0;
}

int main(int argc, char **argv) {
    char network_check[] = "{\"cmd\":\"exec\",\"command\":\"ip -4 -br addr; ip -4 route; "
        "curl --noproxy '*' --max-time 15 -sS -o /dev/null -w 'HTTPS_STATUS=%{http_code}' "
        "https://api.deepseek.com/models\",\"isRoot\":false}";
    char poweroff[] = "{\"cmd\":\"exec\",\"command\":\"poweroff\",\"isRoot\":true}";
    char *end = NULL;
    if (argc != 3) {
        fprintf(stderr, "Usage: %s CID network-check|poweroff\n", argv[0]);
        return 2;
    }
    unsigned long cid = strtoul(argv[1], &end, 10);
    if (!end || *end != '\0' || cid < 2048 || cid > 65535) {
        return 2;
    }
    char *request;
    if (strcmp(argv[2], "network-check") == 0) {
        request = network_check;
    } else if (strcmp(argv[2], "poweroff") == 0) {
        request = poweroff;
    } else {
        return 2;
    }

    const struct sockaddr_vm guest = {
        .svm_family = AF_VSOCK,
        .svm_cid = (uint32_t) cid,
        .svm_port = 5002,
    };
    int fd = socket(AF_VSOCK, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0 || connect(fd, (const struct sockaddr *) &guest, sizeof guest) < 0) {
        perror("V10 Guest Agent connect");
        return 1;
    }
    const struct timeval timeout = {.tv_sec = 18};
    if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout) != 0 ||
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof timeout) != 0) {
        perror("V10 Guest Agent timeout");
        return 1;
    }
    const uint32_t size = (uint32_t) strlen(request);
    unsigned char header[8] = {4, 0, 0, 0, size, size >> 8, size >> 16, size >> 24};
    if (transfer(fd, header, sizeof header, 1) != 0 || transfer(fd, request, size, 1) != 0) {
        perror("V10 Guest Agent request");
        return 1;
    }
    if (request == poweroff) {
        close(fd);
        puts("Guest poweroff request sent");
        return 0;
    }

    if (transfer(fd, header, sizeof header, 0) != 0) {
        perror("V10 Guest Agent response header");
        return 1;
    }
    const uint32_t response_size = (uint32_t) header[4] | (uint32_t) header[5] << 8 |
        (uint32_t) header[6] << 16 | (uint32_t) header[7] << 24;
    char response[4096];
    if (response_size == 0 || response_size >= sizeof response ||
        transfer(fd, response, response_size, 0) != 0) {
        fputs("Unexpected V10 Guest Agent response size or content\n", stderr);
        return 1;
    }
    response[response_size] = '\0';
    close(fd);
    puts(response);
    return strstr(response, "HTTPS_STATUS=401") ? 0 : 1;
}
