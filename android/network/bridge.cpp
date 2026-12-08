// SPDX-License-Identifier: Apache-2.0

#include <arpa/inet.h>
#include <fcntl.h>
#include <linux/if_tun.h>
#include <net/if.h>
#include <poll.h>
#include <signal.h>
#include <sys/ioctl.h>
#include <sys/random.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

#ifdef __ANDROID__
#include <cutils/sockets.h>
#endif

#include <array>
#include <atomic>
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <string_view>
#include <thread>
#include <utility>

namespace {

constexpr char kTap[] = "xkdsh0";
constexpr char kGuestAddress[] = "10.0.2.15";
constexpr char kControlDisk[] = "/data/misc/agent_os_control/control.img";
constexpr char kControlSocket[] = "agent_os_guest_control";
constexpr uid_t kSystemUid = 1000;
constexpr int kBrowserPort = 13080;
constexpr int kGuestWebPort = 3091;
constexpr int kGuestControlPort = 3092;
constexpr int kConnectTimeoutMs = 3000;
constexpr int kWebIdleTimeoutMs = 300000;
constexpr unsigned kMaxWebClients = 32;
constexpr unsigned kMaxControlClients = 4;
constexpr size_t kMaxRequest = 1024;
constexpr size_t kMaxResponse = 4096;

class Socket {
  public:
    explicit Socket(int fd = -1) : fd_(fd) {}
    ~Socket() { if (fd_ >= 0) close(fd_); }
    Socket(const Socket&) = delete;
    Socket& operator=(const Socket&) = delete;
    Socket(Socket&& other) noexcept : fd_(other.fd_) { other.fd_ = -1; }
    int get() const { return fd_; }
    explicit operator bool() const { return fd_ >= 0; }

  private:
    int fd_;
};

sockaddr_in address(const char* host, int port) {
    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    inet_pton(AF_INET, host, &addr.sin_addr);
    return addr;
}

bool prepareTap() {
    // Android's IpServer assigns the address and manages routes for this TAP.
    if (if_nametoindex(kTap) != 0) return true;
    Socket tun(open("/dev/net/tun", O_RDWR | O_CLOEXEC));
    if (!tun) return false;
    ifreq req{};
    std::memcpy(req.ifr_name, kTap, sizeof(kTap));
    req.ifr_flags = IFF_TAP | IFF_NO_PI | IFF_VNET_HDR;
    return ioctl(tun.get(), TUNSETIFF, &req) == 0 &&
           ioctl(tun.get(), TUNSETOWNER, kSystemUid) == 0 &&
           ioctl(tun.get(), TUNSETPERSIST, 1) == 0;
}

bool writeAll(int fd, std::string_view data) {
    while (!data.empty()) {
        ssize_t written = write(fd, data.data(), data.size());
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) return false;
        data.remove_prefix(static_cast<size_t>(written));
    }
    return true;
}

std::string loadControlKey() {
    Socket image(open(kControlDisk, O_RDONLY | O_CLOEXEC | O_NOFOLLOW));
    if (!image) {
        if (errno != ENOENT) return {};
        std::array<unsigned char, 32> entropy{};
        if (getrandom(entropy.data(), entropy.size(), 0) != static_cast<ssize_t>(entropy.size())) return {};
        constexpr char hex[] = "0123456789abcdef";
        std::array<char, 4096> contents{};
        for (size_t i = 0; i < entropy.size(); ++i) {
            contents[2 * i] = hex[entropy[i] >> 4];
            contents[2 * i + 1] = hex[entropy[i] & 15];
        }
        contents[64] = '\n';
        char temp[] = "/data/misc/agent_os_control/control.XXXXXX";
        Socket output(mkostemp(temp, O_CLOEXEC));
        if (!output) return {};
        const bool saved = fchown(output.get(), 0, kSystemUid) == 0 &&
                           fchmod(output.get(), 0640) == 0 &&
                           writeAll(output.get(), {contents.data(), contents.size()}) &&
                           fsync(output.get()) == 0 && rename(temp, kControlDisk) == 0;
        if (!saved) {
            unlink(temp);
            return {};
        }
        return {contents.data(), 64};
    }
    struct stat stat{};
    std::array<char, 65> contents{};
    if (fstat(image.get(), &stat) != 0 || !S_ISREG(stat.st_mode) || stat.st_uid != 0 ||
        stat.st_gid != kSystemUid || (stat.st_mode & 0777) != 0640 || stat.st_size != 4096 ||
        read(image.get(), contents.data(), contents.size()) != static_cast<ssize_t>(contents.size()) ||
        contents.back() != '\n') return {};
    std::string key(contents.data(), 64);
    if (key.find_first_not_of("0123456789abcdef") != std::string::npos) return {};
    return key;
}

Socket browserListener() {
    Socket listener(socket(AF_INET, SOCK_STREAM | SOCK_CLOEXEC, 0));
    const sockaddr_in local = address("127.0.0.1", kBrowserPort);
    const int reuse = 1;
    if (!listener || setsockopt(listener.get(), SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse)) != 0 ||
        bind(listener.get(), reinterpret_cast<const sockaddr*>(&local), sizeof(local)) != 0 ||
        listen(listener.get(), kMaxWebClients) != 0) return Socket();
    return listener;
}

int initControlFd() {
#ifdef __ANDROID__
    return android_get_control_socket(kControlSocket);
#else
    // A Linux host can launch the bridge with the same inherited-FD contract.
    char name[64];
    std::snprintf(name, sizeof(name), "ANDROID_SOCKET_%s", kControlSocket);
    const char* value = std::getenv(name);
    if (value == nullptr || value[0] == '\0') return -1;
    char* end = nullptr;
    long fd = std::strtol(value, &end, 10);
    return *end == '\0' && fd >= 0 && fd <= INT32_MAX ? static_cast<int>(fd) : -1;
#endif
}

Socket connectGuest(int port) {
    Socket peer(socket(AF_INET, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0));
    if (!peer || setsockopt(peer.get(), SOL_SOCKET, SO_BINDTODEVICE, kTap, sizeof(kTap)) != 0) return Socket();
    const sockaddr_in remote = address(kGuestAddress, port);
    if (connect(peer.get(), reinterpret_cast<const sockaddr*>(&remote), sizeof(remote)) == 0) return peer;
    if (errno != EINPROGRESS) return Socket();
    pollfd ready{peer.get(), POLLOUT, 0};
    int error = 0;
    socklen_t length = sizeof(error);
    if (poll(&ready, 1, kConnectTimeoutMs) <= 0 ||
        getsockopt(peer.get(), SOL_SOCKET, SO_ERROR, &error, &length) != 0 || error != 0) return Socket();
    return peer;
}

bool setNonblocking(int fd, bool nonblocking) {
    const int flags = fcntl(fd, F_GETFL);
    return flags >= 0 && fcntl(fd, F_SETFL, nonblocking ? flags | O_NONBLOCK : flags & ~O_NONBLOCK) == 0;
}

struct Direction {
    std::array<char, 16384> buffer{};
    size_t offset = 0;
    size_t remaining = 0;
    bool eof = false;
};

void relay(int front, int guest) {
    if (!setNonblocking(front, true)) return;
    std::array<Direction, 2> buffers;
    std::array<pollfd, 2> connections{{{front, 0, 0}, {guest, 0, 0}}};
    while (!buffers[0].eof || !buffers[1].eof) {
        for (size_t i = 0; i < connections.size(); ++i) {
            connections[i].events = 0;
            if (!buffers[i].eof && buffers[i].remaining == 0) connections[i].events |= POLLIN;
            if (buffers[1 - i].remaining > 0) connections[i].events |= POLLOUT;
        }
        const int ready = poll(connections.data(), connections.size(), kWebIdleTimeoutMs);
        if (ready < 0 && errno == EINTR) continue;
        if (ready <= 0) return;
        for (size_t i = 0; i < connections.size(); ++i) {
            auto& from = buffers[i];
            auto& to = buffers[1 - i];
            const auto current = connections[i];
            if (current.revents & (POLLERR | POLLNVAL)) return;
            if ((current.revents & (POLLIN | POLLHUP)) && !from.eof && from.remaining == 0) {
                const ssize_t count = read(current.fd, from.buffer.data(), from.buffer.size());
                if (count == 0) {
                    from.eof = true;
                    shutdown(connections[1 - i].fd, SHUT_WR);
                } else if (count > 0) {
                    from.offset = 0;
                    from.remaining = count;
                } else if (errno != EAGAIN && errno != EINTR) {
                    return;
                }
            }
            if ((current.revents & POLLOUT) && to.remaining > 0) {
                const ssize_t sent = send(current.fd, to.buffer.data() + to.offset, to.remaining, MSG_NOSIGNAL);
                if (sent > 0) {
                    to.offset += sent;
                    to.remaining -= sent;
                } else if (sent < 0 && errno != EAGAIN && errno != EINTR) {
                    return;
                }
            }
        }
    }
}

std::string readLine(int fd, size_t limit) {
    const timeval timeout{3, 0};
    if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)) != 0 ||
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout)) != 0) return {};
    std::string line;
    std::array<char, 512> buffer{};
    while (line.size() < limit) {
        const ssize_t count = read(fd, buffer.data(), buffer.size());
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return {};
        const std::string_view chunk(buffer.data(), count);
        const auto end = chunk.find('\n');
        if (end != chunk.npos && (end + 1 != chunk.size() || line.size() + end >= limit)) return {};
        line += end == chunk.npos ? chunk : chunk.substr(0, end);
        if (end != chunk.npos) return line;
    }
    return {};
}

void handleControl(int caller, const std::string& key) {
    const std::string request = readLine(caller, kMaxRequest);
    if (request == "PING") {
        writeAll(caller, "{\"status\":\"AVAILABLE\"}\n");
        return;
    }
    const bool valid = request.find_first_not_of(
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789:/._- ") == request.npos &&
        (request == "STATUS" || request == "ENTRY" || request.rfind("UPDATE ", 0) == 0);
    if (!valid) {
        writeAll(caller, "{\"status\":\"FAILED\",\"error\":\"Invalid request\"}\n");
        return;
    }
    Socket peer = connectGuest(kGuestControlPort);
    if (!peer || !setNonblocking(peer.get(), false) || !writeAll(peer.get(), key + " " + request + "\n")) {
        writeAll(caller, "{\"status\":\"UNAVAILABLE\"}\n");
        return;
    }
    const std::string reply = readLine(peer.get(), kMaxResponse);
    writeAll(caller, reply.empty() ? "{\"status\":\"UNAVAILABLE\"}\n" : reply + "\n");
}

void ignorePipe(int) {}

}  // namespace

int main() {
    struct sigaction action{};
    action.sa_handler = ignorePipe;
    if (sigaction(SIGPIPE, &action, nullptr) != 0) return 1;
    const std::string key = loadControlKey();
    if (key.empty() || !prepareTap()) {
        std::fputs("Agent OS bridge could not prepare its control disk or TAP\n", stderr);
        return 1;
    }
    Socket control(initControlFd());
    Socket browser = browserListener();
    if (!control || !browser || listen(control.get(), kMaxControlClients) != 0) {
        std::fputs("Agent OS bridge could not open its listeners\n", stderr);
        return 1;
    }
    std::array<pollfd, 2> listeners{{{control.get(), POLLIN, 0}, {browser.get(), POLLIN, 0}}};
    static std::atomic<unsigned> counts[2];
    const unsigned limits[] = {kMaxControlClients, kMaxWebClients};
    while (true) {
        const int result = poll(listeners.data(), listeners.size(), -1);
        if (result < 0 && errno == EINTR) continue;
        if (result <= 0) return 1;
        for (size_t i = 0; i < listeners.size(); ++i) {
            if (listeners[i].revents & (POLLERR | POLLHUP | POLLNVAL)) return 1;
            if (!(listeners[i].revents & POLLIN)) continue;
            Socket caller(accept4(listeners[i].fd, nullptr, nullptr, SOCK_CLOEXEC));
            if (!caller || counts[i] >= limits[i]) continue;
            ++counts[i];
            std::thread([index = i, front = std::move(caller), key] {
                if (index == 0) {
                    handleControl(front.get(), key);
                } else {
                    Socket peer = connectGuest(kGuestWebPort);
                    if (peer) relay(front.get(), peer.get());
                }
                --counts[index];
            }).detach();
        }
    }
}
