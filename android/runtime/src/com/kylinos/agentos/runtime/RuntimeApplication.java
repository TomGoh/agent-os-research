/* SPDX-License-Identifier: Apache-2.0 */

package com.kylinos.agentos.runtime;

import android.app.Application;

/** Keeps the WebView's loopback endpoint independent of the activity. */
public final class RuntimeApplication extends Application {
    private WebRelay relay;

    @Override
    public void onCreate() {
        super.onCreate();
        relay = new WebRelay();
    }

    WebRelay relay() {
        return relay;
    }
}
