#!/usr/bin/env python3
"""Relay only DeepSeek API TLS connections through the existing local proxy."""

import argparse
from pathlib import Path
import select
import socket
from socketserver import BaseRequestHandler, ThreadingTCPServer


ALLOWED = b"api.deepseek.com:443"
UPSTREAM_PROXY = ("127.0.0.1", 7890)


def read_header(conn):
    data = bytearray()
    while b"\r\n\r\n" not in data:
        part = conn.recv(4096)
        if not part:
            raise OSError("peer closed during handshake")
        data.extend(part)
        if len(data) > 16384:
            raise OSError("handshake header too large")
    head, _, early_data = data.partition(b"\r\n\r\n")
    return head.split(b"\r\n", 1)[0].split(), early_data


class Relay(BaseRequestHandler):
    def handle(self):
        client = self.request
        client.settimeout(15)
        try:
            request, early_client = read_header(client)
            if len(request) != 3 or request[:2] != [b"CONNECT", ALLOWED]:
                client.sendall(b"HTTP/1.1 403 Forbidden\r\nConnection: close\r\nContent-Length: 0\r\n\r\n")
                return
            with socket.create_connection(UPSTREAM_PROXY, timeout=10) as upstream:
                upstream.sendall(b"CONNECT " + ALLOWED + b" HTTP/1.1\r\nHost: " + ALLOWED + b"\r\n\r\n")
                status, early_upstream = read_header(upstream)
                if len(status) < 2 or status[1] != b"200":
                    client.sendall(b"HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\nContent-Length: 0\r\n\r\n")
                    return
                client.sendall(b"HTTP/1.1 200 Connection Established\r\n\r\n" + early_upstream)
                if early_client:
                    upstream.sendall(early_client)
                print("DeepSeek API tunnel established", flush=True)
                self.copy_tunnel(client, upstream)
        except OSError:
            return

    @staticmethod
    def copy_tunnel(client, upstream):
        peers = {client: upstream, upstream: client}
        while peers:
            readable, _, _ = select.select(list(peers), [], [], 300)
            if not readable:
                return
            for source in readable:
                target = peers[source]
                data = source.recv(65536)
                if data:
                    target.sendall(data)
                else:
                    target.shutdown(socket.SHUT_WR)
                    del peers[source]


class Server(ThreadingTCPServer):
    daemon_threads = True


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("port_file", type=Path)
    args = parser.parse_args()
    with Server(("127.0.0.1", 0), Relay) as server:
        with args.port_file.open("x") as output:
            output.write(f"{server.server_address[1]}\n")
        print(f"Loopback port {server.server_address[1]}; allowed authority {ALLOWED.decode()}", flush=True)
        server.serve_forever()


if __name__ == "__main__":
    main()
