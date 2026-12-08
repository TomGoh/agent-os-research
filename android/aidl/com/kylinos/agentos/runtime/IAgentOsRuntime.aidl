/* SPDX-License-Identifier: Apache-2.0 */

package com.kylinos.agentos.runtime;

/** Android client interface for the privileged Agent OS runtime service. */
interface IAgentOsRuntime {
    /** STOPPED, STARTING, READY, FAILED, UNAVAILABLE or STOPPING. */
    String getVmState();

    /** Start the configured instance. Returns once the operation has been accepted. */
    void requestStart();

    /** Stop the configured instance and release its resources asynchronously. */
    void requestStop();

    /** Return a restricted loopback entry for the current instance, or an empty string. */
    String getWebEntry();

    /** Stage and check a DSH version inside the Guest. Returns after acceptance. */
    void requestUpdate(String repository, String ref);

    /** Brief update status for display. This must not contain credentials or session data. */
    String getUpdateStatus();
}
