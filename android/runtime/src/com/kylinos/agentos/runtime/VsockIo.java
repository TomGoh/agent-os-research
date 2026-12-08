/* SPDX-License-Identifier: Apache-2.0 */

package com.kylinos.agentos.runtime;

import android.os.SystemClock;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import android.system.StructPollfd;

import java.io.FileDescriptor;
import java.io.IOException;
import java.net.SocketTimeoutException;

final class VsockIo {
    private VsockIo() {}

    static StructPollfd pollDescriptor(FileDescriptor fd, int events) {
        StructPollfd value = new StructPollfd();
        value.fd = fd;
        value.events = (short) events;
        return value;
    }

    static void nonblocking(FileDescriptor fd) throws IOException {
        try {
            int flags = Os.fcntlInt(fd, OsConstants.F_GETFL, 0);
            Os.fcntlInt(fd, OsConstants.F_SETFL, flags | OsConstants.O_NONBLOCK);
        } catch (ErrnoException error) {
            throw error.rethrowAsIOException();
        }
    }

    static void waitUntil(StructPollfd[] descriptors, long deadline) throws IOException {
        while (true) {
            long remaining = deadline - SystemClock.elapsedRealtime();
            if (remaining <= 0) {
                throw new SocketTimeoutException("Agent OS socket timed out");
            }
            try {
                if (Os.poll(descriptors, (int) remaining) > 0) {
                    return;
                }
            } catch (ErrnoException error) {
                if (error.errno != OsConstants.EINTR) {
                    throw error.rethrowAsIOException();
                }
            }
        }
    }

    static int read(FileDescriptor fd, byte[] buffer) throws IOException {
        while (true) {
            try {
                return Os.read(fd, buffer, 0, buffer.length);
            } catch (ErrnoException error) {
                if (error.errno == OsConstants.EAGAIN) {
                    return -1;
                }
                if (error.errno != OsConstants.EINTR) {
                    throw error.rethrowAsIOException();
                }
            }
        }
    }

    static void write(FileDescriptor fd, byte[] buffer, int bytes, long deadline)
            throws IOException {
        StructPollfd[] writable = {pollDescriptor(fd, OsConstants.POLLOUT)};
        int written = 0;
        while (written < bytes) {
            try {
                int amount = Os.write(fd, buffer, written, bytes - written);
                if (amount == 0) {
                    throw new IOException("Agent OS socket closed while writing");
                }
                written += amount;
            } catch (ErrnoException error) {
                if (error.errno == OsConstants.EAGAIN) {
                    waitUntil(writable, deadline);
                } else if (error.errno != OsConstants.EINTR) {
                    throw error.rethrowAsIOException();
                }
            }
        }
    }
}
