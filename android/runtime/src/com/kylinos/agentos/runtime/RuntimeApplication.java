/* SPDX-License-Identifier: Apache-2.0 */

package com.kylinos.agentos.runtime;

import android.app.Application;

/** Keeps the Virtual tethering lease independent of the WebView activity. */
public final class RuntimeApplication extends Application {
    private VirtualNetwork network;

    @Override
    public void onCreate() {
        super.onCreate();
        network = new VirtualNetwork(this);
    }

    VirtualNetwork network() {
        return network;
    }
}
