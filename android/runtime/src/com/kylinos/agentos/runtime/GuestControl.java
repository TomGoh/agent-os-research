/* SPDX-License-Identifier: Apache-2.0 */

package com.kylinos.agentos.runtime;

import android.net.LocalSocket;
import android.net.LocalSocketAddress;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.Set;
import java.util.regex.Pattern;

final class GuestControl {
    private static final LocalSocketAddress ADDRESS = new LocalSocketAddress(
            "agent_os_guest_control", LocalSocketAddress.Namespace.RESERVED);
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

    boolean isAvailable() throws IOException {
        return "AVAILABLE".equals(exchange("PING").optString("status"));
    }

    JSONObject getStatus() throws IOException {
        return exchange("STATUS");
    }

    String getWebEntry() throws IOException {
        JSONObject reply = exchange("ENTRY");
        String entry = reply.optString("entry");
        return "READY".equals(reply.optString("status")) && WEB_ENTRY.matcher(entry).matches()
                ? entry : "";
    }

    String getUpdateStatus(JSONObject status) {
        String reply = status.optString("updateStatus");
        return UPDATE_STATES.contains(reply) ? reply : "UNAVAILABLE";
    }

    JSONObject requestUpdate(String repository, String tag) throws IOException {
        return exchange("UPDATE " + repository + " " + tag);
    }

    static boolean validRelease(String repository, String tag) {
        return repository != null && tag != null
                && RELEASE_REPOSITORY.matcher(repository).matches()
                && RELEASE_TAG.matcher(tag).matches()
                && !repository.endsWith("/.") && !repository.endsWith("/..")
                && !tag.contains("..") && !tag.contains("//")
                && !tag.endsWith(".") && !tag.endsWith("/");
    }

    private JSONObject exchange(String command) throws IOException {
        try (LocalSocket socket = new LocalSocket()) {
            socket.connect(ADDRESS);
            socket.setSoTimeout(RESPONSE_TIMEOUT_MS);
            socket.getOutputStream().write((command + "\n").getBytes(StandardCharsets.US_ASCII));

            String response = readLine(socket.getInputStream());
            try {
                return new JSONObject(response);
            } catch (JSONException invalidResponse) {
                // Never include the reply in an exception. ENTRY can carry a credential.
                throw new IOException("Invalid Guest controller reply");
            }
        }
    }

    private static String readLine(InputStream input) throws IOException {
        ByteArrayOutputStream response = new ByteArrayOutputStream();
        for (int index = 0; index < MAX_RESPONSE_BYTES; ++index) {
            int next = input.read();
            if (next == '\n') {
                return new String(response.toByteArray(), StandardCharsets.UTF_8);
            }
            if (next == -1) {
                throw new EOFException("Incomplete Guest controller reply");
            }
            response.write(next);
        }
        throw new IOException("Guest controller reply is too large");
    }
}
