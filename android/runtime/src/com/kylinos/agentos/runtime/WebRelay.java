/* SPDX-License-Identifier: Apache-2.0 */

package com.kylinos.agentos.runtime;

import android.os.ParcelFileDescriptor;
import android.os.RemoteException;
import android.os.ServiceSpecificException;
import android.os.SystemClock;
import android.system.OsConstants;
import android.system.StructPollfd;
import android.util.Log;

import com.kylinos.xkernelvm.IXKernelVmControl;
import com.kylinos.xkernelvm.VmStatus;

import java.io.FileDescriptor;
import java.io.IOException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Semaphore;

/** An HTTP/WebSocket byte relay from Android loopback to the active VM's Web vsock port. */
final class WebRelay {
    private static final String TAG = "AgentOsWebRelay";
    private static final int HOST_PORT = 13080;
    private static final int GUEST_PORT = 3091;
    private static final int MAX_CONNECTIONS = 32;
    private static final long IDLE_TIMEOUT_MS = 120_000;
    private static final long WRITE_TIMEOUT_MS = 8_000;
    private static final byte[] UNAVAILABLE = (
            "HTTP/1.1 503 Service Unavailable\r\nConnection: close\r\n"
                    + "Content-Length: 0\r\n\r\n").getBytes(StandardCharsets.US_ASCII);
    private final ExecutorService clients = Executors.newFixedThreadPool(MAX_CONNECTIONS);
    private final Semaphore slots = new Semaphore(MAX_CONNECTIONS);
    private volatile boolean listening;

    WebRelay() {
        new Thread(this::serve, "agent-os-loopback").start();
    }

    boolean listening() {
        return listening;
    }

    private void serve() {
        try (ServerSocket server = new ServerSocket()) {
            server.setReuseAddress(true);
            InetAddress loopback = InetAddress.getByAddress(new byte[] {127, 0, 0, 1});
            server.bind(new InetSocketAddress(loopback, HOST_PORT), MAX_CONNECTIONS);
            listening = true;
            while (true) {
                Socket client = server.accept();
                if (slots.tryAcquire()) {
                    clients.execute(() -> handle(client));
                } else {
                    client.close();
                }
            }
        } catch (IOException error) {
            Log.e(TAG, "Agent OS loopback listener failed", error);
        } finally {
            listening = false;
        }
    }

    private void handle(Socket client) {
        try (client) {
            IXKernelVmControl service = RuntimeService.controller();
            VmStatus status = service == null ? null : service.getStatus();
            if (!RuntimeService.running(status)) {
                client.getOutputStream().write(UNAVAILABLE);
                return;
            }
            ParcelFileDescriptor guest;
            try {
                guest = service.connectAgentOsPort(status.instance, GUEST_PORT);
            } catch (ServiceSpecificException unavailable) {
                client.getOutputStream().write(UNAVAILABLE);
                return;
            }

            try (guest; ParcelFileDescriptor local = ParcelFileDescriptor.fromSocket(client)) {
                relay(local.getFileDescriptor(), guest.getFileDescriptor());
            }
        } catch (IOException | RemoteException closed) {
            // Browser navigation, an idle timeout, or a VM stop closes this stream.
        } finally {
            slots.release();
        }
    }

    private static void relay(FileDescriptor local, FileDescriptor guest) throws IOException {
        VsockIo.nonblocking(local);
        VsockIo.nonblocking(guest);
        StructPollfd[] readable = {
            VsockIo.pollDescriptor(local, OsConstants.POLLIN),
            VsockIo.pollDescriptor(guest, OsConstants.POLLIN)
        };
        byte[] buffer = new byte[16 * 1024];
        while (true) {
            VsockIo.waitUntil(readable, SystemClock.elapsedRealtime() + IDLE_TIMEOUT_MS);
            for (int source = 0; source < readable.length; ++source) {
                if (readable[source].revents == 0) continue;
                int bytes = VsockIo.read(readable[source].fd, buffer);
                if (bytes == 0) return;
                if (bytes > 0) {
                    VsockIo.write(readable[1 - source].fd, buffer, bytes,
                            SystemClock.elapsedRealtime() + WRITE_TIMEOUT_MS);
                }
            }
        }
    }
}
