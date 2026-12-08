/* SPDX-License-Identifier: Apache-2.0 */

package com.kylinos.agentos;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.graphics.Color;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.RemoteException;
import android.text.InputType;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import android.widget.Toast;

import com.kylinos.agentos.runtime.IAgentOsRuntime;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.regex.Pattern;

public final class MainActivity extends Activity {
    private static final String RUNTIME_PACKAGE = "com.kylinos.agentos.runtime";
    private static final String RUNTIME_CLASS = RUNTIME_PACKAGE + ".RuntimeService";
    private static final long POLL_MS = 1250;
    private static final long WEB_TIMEOUT_MS = 30_000;
    private static final String DEFAULT_REPOSITORY = "https://github.com/TomGoh/deepseek-harness.git";
    private static final Pattern REPOSITORY = Pattern.compile(
            "https://github\\.com/[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})/[A-Za-z0-9_.-]{1,100}");
    private static final Pattern RELEASE_TAG = Pattern.compile("[A-Za-z0-9][A-Za-z0-9._-]{0,127}");

    private enum VmState {
        CONNECTING, UNAVAILABLE, STOPPED, STARTING, READY, STOPPING, FAILED;

        static VmState fromWire(String value) {
            if (value != null) {
                for (VmState state : values()) {
                    if (state != CONNECTING && state.name().equals(value)) {
                        return state;
                    }
                }
            }
            return UNAVAILABLE;
        }
    }

    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService calls = Executors.newSingleThreadExecutor();
    private final Runnable poll = this::queryRuntime;
    private final Runnable bindTimeout = this::onBindTimeout;
    private final Runnable webTimeout = this::onWebTimeout;

    private boolean visible;
    private boolean bound;
    private boolean autoStart = true;
    private boolean polling;
    private boolean requestInProgress;
    private boolean pageReady;
    private boolean pageFailed;
    private IAgentOsRuntime runtime;
    private VmState vmState = VmState.CONNECTING;
    private String updateState = "IDLE";

    private FrameLayout body;
    private LinearLayout statusPanel;
    private ProgressBar progress;
    private TextView message;
    private Button retryPage;
    private TextView toolbarState;
    private Button vmButton;
    private Button updateButton;
    private DshWebView web;
    private AlertDialog updateDialog;
    private TextView updateMessage;

    private final ServiceConnection service = new ServiceConnection() {
        @Override
        public void onServiceConnected(ComponentName name, IBinder binder) {
            if (visible && bound) {
                main.removeCallbacks(bindTimeout);
                runtime = IAgentOsRuntime.Stub.asInterface(binder);
                queryRuntime();
            }
        }

        @Override
        public void onServiceDisconnected(ComponentName name) {
            if (visible && bound) {
                loseRuntime();
            }
        }

        @Override
        public void onBindingDied(ComponentName name) {
            disconnect();
        }

        @Override
        public void onNullBinding(ComponentName name) {
            disconnect();
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        if (savedInstanceState != null) {
            autoStart = savedInstanceState.getBoolean("autoStart", true);
        }
        createUi();
        render();
    }

    @Override
    protected void onStart() {
        super.onStart();
        visible = true;
        connect();
    }

    @Override
    protected void onStop() {
        visible = false;
        unbind();
        if (web != null) {
            web.onPause();
        }
        super.onStop();
    }

    @Override
    protected void onDestroy() {
        calls.shutdownNow();
        if (updateDialog != null) {
            updateDialog.dismiss();
        }
        discardWebView();
        super.onDestroy();
    }

    @Override
    protected void onSaveInstanceState(Bundle outState) {
        super.onSaveInstanceState(outState);
        outState.putBoolean("autoStart", autoStart);
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        if (pageReady && web != null && web.canGoBack()) {
            web.goBack();
        } else {
            super.onBackPressed();
        }
    }

    private void connect() {
        if (!visible || bound) {
            return;
        }
        setVmState(VmState.CONNECTING);
        Intent intent = new Intent().setClassName(RUNTIME_PACKAGE, RUNTIME_CLASS);
        try {
            bound = bindService(intent, service, Context.BIND_AUTO_CREATE);
        } catch (SecurityException error) {
            bound = false;
        }
        if (bound) {
            main.postDelayed(bindTimeout, 5000);
        } else {
            loseRuntime();
        }
    }

    private void onBindTimeout() {
        if (runtime == null) {
            disconnect();
        }
    }

    private void disconnect() {
        unbind();
        loseRuntime();
    }

    private void unbind() {
        main.removeCallbacks(poll);
        main.removeCallbacks(bindTimeout);
        main.removeCallbacks(webTimeout);
        runtime = null;
        polling = false;
        requestInProgress = false;
        if (bound) {
            bound = false;
            unbindService(service);
        }
    }

    private void loseRuntime() {
        runtime = null;
        polling = false;
        requestInProgress = false;
        main.removeCallbacks(poll);
        setVmState(VmState.UNAVAILABLE);
    }

    private void queryRuntime() {
        if (!visible || runtime == null || polling) {
            return;
        }
        main.removeCallbacks(poll);
        IAgentOsRuntime target = runtime;
        boolean startIfStopped = autoStart;
        boolean needsEntry = web == null && !pageFailed;
        boolean checkUpdate = updateDialog != null || isUpdating(updateState);
        polling = true;
        calls.execute(() -> {
            try {
                VmState state = VmState.fromWire(target.getVmState());
                if (startIfStopped && state == VmState.STOPPED) {
                    target.requestStart();
                    state = VmState.STARTING;
                }
                String entry = state == VmState.READY && needsEntry ? target.getWebEntry() : null;
                String reportedUpdate = state == VmState.READY && checkUpdate
                        ? readUpdateStatus(target) : null;
                VmState result = state;
                main.post(() -> applySnapshot(target, result, entry, reportedUpdate));
            } catch (RemoteException | RuntimeException error) {
                main.post(() -> {
                    if (runtime == target) {
                        disconnect();
                    }
                });
            }
        });
    }

    private static String readUpdateStatus(IAgentOsRuntime target) {
        try {
            return target.getUpdateStatus();
        } catch (RemoteException | RuntimeException error) {
            return "UNAVAILABLE";
        }
    }

    private void applySnapshot(IAgentOsRuntime target, VmState state, String entry,
            String reportedUpdate) {
        if (!visible || runtime != target) {
            return;
        }
        polling = false;
        if (state != VmState.UNAVAILABLE) {
            autoStart = false;
        }
        boolean updated = "SUCCEEDED".equals(reportedUpdate) && isUpdating(updateState);
        if (reportedUpdate != null) {
            setUpdateState(reportedUpdate);
        }
        setVmState(state);
        if (updated && state == VmState.READY) {
            discardWebView();
            pageFailed = false;
            main.postDelayed(webTimeout, WEB_TIMEOUT_MS);
            render();
        }
        if (state == VmState.READY && web == null && !pageFailed && entry != null
                && !entry.isEmpty()) {
            if (DshWebView.isEntry(entry)) {
                openEntry(entry);
            } else {
                pageFailure();
            }
        }
        main.postDelayed(poll, POLL_MS);
    }

    private void setVmState(VmState state) {
        VmState previous = vmState;
        vmState = state;
        // Retain the page across a routine binding reconnect while the app resumes.
        if (state != VmState.READY && state != VmState.CONNECTING) {
            discardWebView();
            pageFailed = false;
        }
        if (state == VmState.READY && previous != VmState.READY) {
            if (web != null) {
                web.onResume();
            }
            if (!pageReady && !pageFailed) {
                main.postDelayed(webTimeout, WEB_TIMEOUT_MS);
            }
        }
        render();
    }

    private void openEntry(String entry) {
        pageReady = false;
        web = new DshWebView(this, view -> {
            if (web == view) {
                pageReady = true;
                main.removeCallbacks(webTimeout);
                render();
            }
        }, view -> {
            if (web == view) {
                pageFailure();
            }
        });
        body.addView(web, 0, new FrameLayout.LayoutParams(-1, -1));
        render();
        web.loadUrl(entry);
    }

    private void pageFailure() {
        pageFailed = true;
        discardWebView();
        render();
    }

    private void onWebTimeout() {
        if (visible && vmState == VmState.READY && !pageReady) {
            pageFailure();
        }
    }

    private void discardWebView() {
        main.removeCallbacks(webTimeout);
        pageReady = false;
        if (web != null) {
            DshWebView old = web;
            web = null;
            body.removeView(old);
            old.destroy();
        }
    }

    private void onVmButton() {
        switch (vmState) {
            case READY:
                new AlertDialog.Builder(this)
                        .setMessage(R.string.stop_confirmation)
                        .setNegativeButton(android.R.string.cancel, null)
                        .setPositiveButton(R.string.stop, (dialog, which) ->
                                submit(IAgentOsRuntime::requestStop, null))
                        .show();
                break;
            case STOPPED:
            case FAILED:
                autoStart = false;
                submit(IAgentOsRuntime::requestStart, null);
                break;
            case UNAVAILABLE:
                unbind();
                connect();
                break;
            default:
                break;
        }
    }

    private interface RuntimeRequest {
        void run(IAgentOsRuntime target) throws RemoteException;
    }

    private void submit(RuntimeRequest request, Runnable accepted) {
        IAgentOsRuntime target = runtime;
        if (target == null || requestInProgress) {
            return;
        }
        requestInProgress = true;
        render();
        calls.execute(() -> {
            boolean ok;
            try {
                request.run(target);
                ok = true;
            } catch (RemoteException | RuntimeException error) {
                ok = false;
            }
            boolean completed = ok;
            main.post(() -> {
                if (runtime != target) {
                    return;
                }
                requestInProgress = false;
                if (completed && accepted != null) {
                    accepted.run();
                } else if (!completed) {
                    Toast.makeText(this, R.string.request_failed, Toast.LENGTH_SHORT).show();
                }
                render();
                queryRuntime();
            });
        });
    }

    private void showUpdate() {
        if (vmState != VmState.READY || updateDialog != null) {
            return;
        }
        LinearLayout fields = column();
        fields.setPadding(dp(24), dp(8), dp(24), dp(12));
        EditText repo = new EditText(this);
        repo.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        repo.setHint(R.string.update_repo);
        repo.setText(getPreferences(MODE_PRIVATE).getString("repo", DEFAULT_REPOSITORY));
        fields.addView(repo);
        EditText ref = new EditText(this);
        ref.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        ref.setHint(R.string.update_ref);
        fields.addView(ref);
        updateMessage = new TextView(this);
        updateMessage.setPadding(0, dp(12), 0, 0);
        updateMessage.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        fields.addView(updateMessage);

        updateDialog = new AlertDialog.Builder(this)
                .setTitle(R.string.update)
                .setView(fields)
                .setNegativeButton(android.R.string.cancel, null)
                .setPositiveButton(R.string.update_submit, null)
                .create();
        updateDialog.setOnDismissListener(dialog -> {
            updateDialog = null;
            updateMessage = null;
        });
        updateDialog.show();
        updateDialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            String repository = repo.getText().toString().trim();
            String revision = ref.getText().toString().trim();
            if (!REPOSITORY.matcher(repository).matches() || repository.endsWith("/.")
                    || repository.endsWith("/..")) {
                repo.setError(getString(R.string.update_invalid_repo));
            } else if (!RELEASE_TAG.matcher(revision).matches() || revision.contains("..")
                    || revision.endsWith(".")) {
                ref.setError(getString(R.string.update_invalid_ref));
            } else {
                submit(target -> target.requestUpdate(repository, revision), () -> {
                    getPreferences(MODE_PRIVATE).edit().putString("repo", repository).apply();
                    setUpdateState("UPDATING");
                });
            }
        });
        renderUpdate();
        queryRuntime();
    }

    private void setUpdateState(String state) {
        updateState = state;
        renderUpdate();
    }

    private static boolean isUpdating(String state) {
        return "UPDATING".equals(state) || "CHECKING".equals(state) || "TESTING".equals(state)
                || "ACTIVATING".equals(state) || "STAGED".equals(state);
    }

    private void renderUpdate() {
        if (updateDialog == null || updateMessage == null) {
            return;
        }
        int text;
        switch (updateState) {
            case "UPDATING": text = R.string.update_running; break;
            case "CHECKING": text = R.string.update_checking; break;
            case "TESTING": text = R.string.update_testing; break;
            case "ACTIVATING": text = R.string.update_activating; break;
            case "STAGED": text = R.string.update_staged; break;
            case "SUCCEEDED": text = R.string.update_succeeded; break;
            case "FAILED": text = R.string.update_failed; break;
            case "UNAVAILABLE": text = R.string.update_unavailable; break;
            default: text = R.string.update_idle; break;
        }
        setTextIfChanged(updateMessage, text);
        updateDialog.getButton(AlertDialog.BUTTON_POSITIVE).setEnabled(
                vmState == VmState.READY && !requestInProgress && !isUpdating(updateState)
                        && !"UNAVAILABLE".equals(updateState));
    }

    private void render() {
        int label;
        int action = R.string.start;
        boolean busy = false;
        switch (vmState) {
            case CONNECTING: label = R.string.runtime_connecting; busy = true; break;
            case UNAVAILABLE: label = R.string.runtime_unavailable; action = R.string.retry; break;
            case STARTING: label = R.string.vm_starting; busy = true; break;
            case STOPPING: label = R.string.vm_stopping; busy = true; break;
            case READY: label = R.string.vm_ready; action = R.string.stop; break;
            case FAILED: label = R.string.vm_failed; action = R.string.retry; break;
            default: label = R.string.vm_stopped; break;
        }
        setTextIfChanged(toolbarState, label);
        setTextIfChanged(vmButton, action);
        vmButton.setEnabled(!busy && !requestInProgress);
        updateButton.setEnabled(vmState == VmState.READY);
        statusPanel.setVisibility(pageReady ? View.GONE : View.VISIBLE);
        if (vmState == VmState.READY && !pageReady) {
            setTextIfChanged(message, pageFailed ? R.string.web_unavailable : R.string.web_loading);
        } else {
            setTextIfChanged(message, label);
        }
        progress.setVisibility(busy || (vmState == VmState.READY && !pageFailed)
                ? View.VISIBLE : View.GONE);
        retryPage.setVisibility(pageFailed ? View.VISIBLE : View.GONE);
        renderUpdate();
    }

    private void createUi() {
        LinearLayout layout = column();
        layout.setBackgroundColor(0xfff1f4f8);
        LinearLayout toolbar = new LinearLayout(this);
        toolbar.setGravity(Gravity.CENTER_VERTICAL);
        toolbar.setPadding(dp(16), dp(6), dp(8), dp(6));
        toolbar.setBackgroundColor(0xff182840);
        layout.addView(toolbar, new LinearLayout.LayoutParams(-1, -2));

        LinearLayout heading = column();
        toolbar.addView(heading, new LinearLayout.LayoutParams(0, -2, 1));
        TextView appName = new TextView(this);
        appName.setText(R.string.app_name);
        appName.setTextColor(Color.WHITE);
        appName.setTextSize(20);
        heading.addView(appName);
        toolbarState = new TextView(this);
        toolbarState.setTextColor(0xffd5e2f5);
        toolbarState.setTextSize(12);
        heading.addView(toolbarState);
        updateButton = toolbarButton(R.string.update, () -> showUpdate());
        toolbar.addView(updateButton);
        vmButton = toolbarButton(R.string.start, () -> onVmButton());
        toolbar.addView(vmButton);

        body = new FrameLayout(this);
        layout.addView(body, new LinearLayout.LayoutParams(-1, 0, 1));
        statusPanel = column();
        statusPanel.setGravity(Gravity.CENTER);
        statusPanel.setBackgroundColor(0xfff1f4f8);
        statusPanel.setPadding(dp(24), dp(24), dp(24), dp(24));
        body.addView(statusPanel, new FrameLayout.LayoutParams(-1, -1));
        progress = new ProgressBar(this);
        progress.setIndeterminate(true);
        statusPanel.addView(progress, new LinearLayout.LayoutParams(dp(36), dp(36)));
        message = new TextView(this);
        message.setTextSize(20);
        message.setTextColor(0xff182840);
        message.setGravity(Gravity.CENTER);
        message.setPadding(0, dp(18), 0, dp(8));
        message.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        statusPanel.addView(message, new LinearLayout.LayoutParams(-1, -2));
        retryPage = new Button(this);
        retryPage.setText(R.string.retry_page);
        retryPage.setOnClickListener(view -> {
            pageFailed = false;
            main.postDelayed(webTimeout, WEB_TIMEOUT_MS);
            render();
            queryRuntime();
        });
        statusPanel.addView(retryPage);
        setContentView(layout, new ViewGroup.LayoutParams(-1, -1));
    }

    private LinearLayout column() {
        LinearLayout layout = new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        return layout;
    }

    private Button toolbarButton(int label, Runnable action) {
        Button button = new Button(this, null, android.R.attr.borderlessButtonStyle);
        button.setText(label);
        button.setAllCaps(false);
        button.setTextColor(0xffd5e2f5);
        button.setOnClickListener(view -> action.run());
        return button;
    }

    private int dp(int size) {
        return Math.round(size * getResources().getDisplayMetrics().density);
    }

    private void setTextIfChanged(TextView view, int id) {
        CharSequence text = getText(id);
        if (!TextUtils.equals(view.getText(), text)) {
            view.setText(text);
        }
    }
}
