/* SPDX-License-Identifier: Apache-2.0 */

package com.kylinos.agentos.runtime;

import android.os.ParcelFileDescriptor;
import android.os.RemoteException;
import android.os.ServiceSpecificException;
import android.os.SystemClock;
import android.system.OsConstants;
import android.system.StructPollfd;

import com.kylinos.xkernelvm.IXKernelVmControl;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.FileDescriptor;
import java.nio.charset.StandardCharsets;
import java.util.Set;
import java.util.regex.Pattern;

final class GuestControl {
    private static final int CONTROL_PORT = 3092;
    private static final int RESPONSE_TIMEOUT_MS = 2200;
    private static final int MAX_RESPONSE_BYTES = 4096;
    private static final Pattern WEB_ENTRY = Pattern.compile(
            "http://127\\.0\\.0\\.1:13080/\\?token=[A-Za-z0-9_-]{24,128}");
    private static final Pattern RELEASE_REPOSITORY = Pattern.compile(
            "https://github\\.com/[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]{1,100}");
    private static final Pattern RELEASE_TAG = Pattern.compile(
            "[A-Za-z0-9][A-Za-z0-9._-]{0,127}");
    private static final Set<String> UPDATE_STATES = Set.of(
            "IDLE", "CHECKING", "TESTING", "ACTIVATING", "SUCCEEDED", "FAILED");

    JSONObject getStatus(IXKernelVmControl service, long instance) throws IOException {
        return exchange(service, instance, "STATUS");
    }

    String getWebEntry(IXKernelVmControl service, long instance) throws IOException {
        JSONObject reply = exchange(service, instance, "ENTRY");
        String entry = reply.optString("entry");
        return "READY".equals(reply.optString("status")) && WEB_ENTRY.matcher(entry).matches()
                ? entry : "";
    }

    String getUpdateStatus(JSONObject status) {
        String reply = status.optString("updateStatus");
        return UPDATE_STATES.contains(reply) ? reply : "UNAVAILABLE";
    }

    JSONObject requestUpdate(IXKernelVmControl service, long instance, String repository,
            String tag) throws IOException {
        return exchange(service, instance, "UPDATE " + repository + " " + tag);
    }

    static boolean validRelease(String repository, String tag) {
        return repository != null && tag != null
                && RELEASE_REPOSITORY.matcher(repository).matches()
                && RELEASE_TAG.matcher(tag).matches()
                && !repository.endsWith("/.") && !repository.endsWith("/..")
                && !tag.contains("..") && !tag.contains("//")
                && !tag.endsWith(".") && !tag.endsWith("/");
    }

    private JSONObject exchange(IXKernelVmControl service, long instance, String command)
            throws IOException {
        try (ParcelFileDescriptor stream = service.connectAgentOsPort(instance, CONTROL_PORT)) {
            FileDescriptor fd = stream.getFileDescriptor();
            VsockIo.nonblocking(fd);
            long deadline = SystemClock.elapsedRealtime() + RESPONSE_TIMEOUT_MS;
            byte[] request = (command + "\n").getBytes(StandardCharsets.US_ASCII);
            VsockIo.write(fd, request, request.length, deadline);
            String response = readLine(fd, deadline);
            try {
                return new JSONObject(response);
            } catch (JSONException invalidResponse) {
                // Never include the reply in an exception. ENTRY can carry a credential.
                throw new IOException("Invalid Guest controller reply");
            }
        } catch (RemoteException | ServiceSpecificException unavailable) {
            throw new IOException("Guest control channel unavailable");
        }
    }

    private static String readLine(FileDescriptor fd, long deadline) throws IOException {
        ByteArrayOutputStream response = new ByteArrayOutputStream();
        byte[] buffer = new byte[512];
        StructPollfd[] readable = {VsockIo.pollDescriptor(fd, OsConstants.POLLIN)};
        while (response.size() < MAX_RESPONSE_BYTES) {
            VsockIo.waitUntil(readable, deadline);
            int size = VsockIo.read(fd, buffer);
            if (size == 0) {
                throw new EOFException("Incomplete Guest controller reply");
            }
            for (int index = 0; index < size && response.size() < MAX_RESPONSE_BYTES; ++index) {
                if (buffer[index] == '\n') {
                    return new String(response.toByteArray(), StandardCharsets.UTF_8);
                }
                response.write(buffer[index]);
            }
        }
        throw new IOException("Guest controller reply is too large");
    }
}
